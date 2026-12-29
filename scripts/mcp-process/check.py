"""Drives the stand-in from main.swift as Claude Code would, and checks what is left. Run by scripts/test-mcp-process.sh."""
import json, os, signal, subprocess, sys, time

work = sys.argv[1]
program = os.path.join(work, "mcp-process")
failures = []


def check(condition, what):
    print(("ok   " if condition else "FAIL ") + what)
    if not condition:
        failures.append(what)


def message(id, method, params=None):
    body = {"jsonrpc": "2.0", "id": id, "method": method}
    if params is not None:
        body["params"] = params
    return (json.dumps(body) + "\n").encode()


START = message(1, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "check", "version": "1"}})


def call(id, tool, arguments):
    return message(id, "tools/call", {"name": tool, "arguments": arguments})


def start():
    # The temporary folder of the stand-in is ours too, so that nothing is left outside it.
    environment = dict(os.environ, TMPDIR=os.path.join(work, "tmp") + "/")
    return subprocess.Popen([program, "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=environment)


def workers():
    found = subprocess.run(["pgrep", "-f", program + " --mcp"], capture_output=True, text=True).stdout.split()
    return [int(pid) for pid in found]


def wait_gone(limit=30):
    end = time.time() + limit
    while time.time() < end:
        if not workers():
            return True
        time.sleep(0.1)
    return False


def only_protocol(out, what):
    lines = [line for line in out.decode(errors="replace").split("\n") if line]
    fine = all(json.loads(line).get("jsonrpc") == "2.0" for line in lines)
    check(fine, what + ": stdout holds only protocol messages")
    return [json.loads(line) for line in lines]


def app(folder, stamp):
    """A made-up app: a large file, so that copying it takes a while, and a stamp that says which one it is."""
    path = os.path.join(folder, "F13.app")
    os.makedirs(path)
    with open(os.path.join(path, "large"), "wb") as file:
        file.write(os.urandom(64 * 1024 * 1024))
    with open(os.path.join(path, "stamp"), "w") as file:
        file.write(stamp)
    return path


def state(folder):
    """Which app is there, whether it is whole, and what else lies beside it."""
    target = os.path.join(folder, "F13.app")
    stamp = open(os.path.join(target, "stamp")).read() if os.path.exists(os.path.join(target, "stamp")) else None
    size = os.path.getsize(os.path.join(target, "large")) if os.path.exists(os.path.join(target, "large")) else -1
    others = sorted(name for name in os.listdir(folder) if name not in ("F13.app", "update.lock"))
    return stamp, size == 64 * 1024 * 1024, others


os.makedirs(os.path.join(work, "tmp"))
source = app(os.path.join(work, "source"), "new")


def place(name):
    folder = os.path.join(work, name)
    app(folder, "old")
    return folder


# 1. SIGKILL of the first process before and in the middle of replacing, then Claude closes the input.
for case, wait in (("killed before it began", 600), ("killed while replacing", 0)):
    folder = place("apps-" + str(wait))
    process = start()
    process.stdin.write(START + call(2, "slow_replace", {"target": os.path.join(folder, "F13.app"), "source": source, "wait": wait}))
    process.stdin.flush()
    time.sleep(0.3)
    process.kill()
    process.stdin.close()
    check(wait_gone(), case + ": the second process ends")
    stamp, whole, others = state(folder)
    check(whole and stamp in ("old", "new") and not others, case + ": one whole app, nothing beside it (%s, %s)" % (stamp, others))
    if wait:
        check(stamp == "old", case + ": nothing new began after the input closed")

# 2. The input closes while an action runs: what has begun is finished and answered.
folder = place("apps-closed")
process = start()
target = os.path.join(folder, "F13.app")
process.stdin.write(START + call(2, "slow_replace", {"target": target, "source": source, "wait": 200})
                    + call(3, "slow_replace", {"target": target, "source": source, "wait": 0}))
process.stdin.close()
out, err = process.communicate(timeout=120)
answers = only_protocol(out, "input closed")
check([answer.get("id") for answer in answers] == [1, 2], "input closed: the call that had begun is answered, the next one never begins")
stamp, whole, others = state(folder)
# Its wait is cut short by the closed input, so it may stop before it begins; either way one whole app stays.
check(whole and stamp in ("old", "new") and not others, "input closed: one whole app, nothing beside it (%s, %s)" % (stamp, others))
check(wait_gone(), "input closed: the second process ends")

# 3. SIGINT, then SIGTERM after 100 ms, as Claude Code does: the replacement that has begun is not cut in half.
folder = place("apps-signals")
process = start()
process.stdin.write(START + call(2, "slow_replace", {"target": os.path.join(folder, "F13.app"), "source": source, "wait": 100}))
process.stdin.flush()
time.sleep(0.3)
process.send_signal(signal.SIGINT)
time.sleep(0.1)
process.send_signal(signal.SIGTERM)
time.sleep(0.4)
process.kill()
process.stdin.close()
check(wait_gone(), "signals: the second process ends")
stamp, whole, others = state(folder)
check(whole and stamp in ("old", "new") and not others, "signals: one whole app, nothing beside it (%s)" % stamp)

# 4. Three programs replace one app at once, one after the other under the lock: no replacement gets lost.
folder = os.path.join(work, "apps-many")
os.makedirs(os.path.join(folder, "F13.app"))
with open(os.path.join(folder, "F13.app", "stamp"), "w") as file:
    file.write("0")
processes = [start() for _ in range(3)]
for process in processes:
    process.stdin.write(START + call(2, "replace_many", {"target": os.path.join(folder, "F13.app"), "count": 30}))
    process.stdin.close()
replaced = 0
for number, process in enumerate(processes):
    out, err = process.communicate(timeout=120)
    for answer in only_protocol(out, "program %d" % number):
        replaced += answer.get("result", {}).get("structuredContent", {}).get("replaced", 0)
final = open(os.path.join(folder, "F13.app", "stamp")).read()
check(replaced == 90 and final == "90", "three programs: all 90 replacements counted (%d answered, %s on the disk)" % (replaced, final))
check(sorted(os.listdir(folder)) == ["F13.app", "update.lock"], "three programs: nothing beside the app")
mode = os.stat(os.path.join(folder, "update.lock")).st_mode & 0o777
check(mode == 0o600, "three programs: the lock is its owner's only (%o)" % mode)

# 5. Nothing but protocol on stdout, whatever comes in.
process = start()
noise = START + b"not json\n" + bytes(range(256)) + b"\n" + b"\xff\xfe\n" + b"[]\n" + b"{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"tools/list\"}\n"
out, err = process.communicate(noise, timeout=30)
only_protocol(out, "noise")

check(wait_gone(), "at the end no process is left")
leftover = os.listdir(os.path.join(work, "tmp"))
check(not [name for name in leftover if name.startswith("F13-")], "no temporary folder is left (%s)" % leftover)

print("%d failed" % len(failures) if failures else "all passed")
sys.exit(1 if failures else 0)
