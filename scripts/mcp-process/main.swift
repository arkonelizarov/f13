// A stand-in for F13, built from the shared MCP file and F13Core, to test the processes: what stays after SIGKILL, a
// closed input, signals, and several programs replacing one app at once. It never touches F13's own folders or settings:
// every path comes in the request. Built and run by scripts/test-mcp-process.sh.
import Foundation

/// Swaps `target` for a copy of `source` under the lock in the same folder, as an update does.
@MainActor
func replace(_ target: URL, with source: URL, stamp: String) throws {
    let folder = target.deletingLastPathComponent()
    guard let held = FileLock(folder.appending(path: "update.lock"), waiting: .seconds(30)) else { throw UpdateError("No lock.") }
    try withExtendedLifetime(held) {
        let staged = FileManager.default.temporaryDirectory.appending(path: "F13-update-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        let app = staged.appending(path: target.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: app)
        try Data(stamp.utf8).write(to: app.appending(path: "stamp"))
        _ = try FileManager.default.replaceItemAt(target, withItemAt: app)
    }
}

@MainActor
func app() -> MCPApp {
    let slow = MCPTool(name: "slow_replace", title: "Slow replace", description: "Waits, then replaces an app the way an update does.",
                       hints: .init(readOnly: false, destructive: false, idempotent: true, openWorld: false),
                       arguments: [MCPArgument("target", "The app to replace.", .string(minLength: 2, maxLength: 1024, prefix: "/"), isRequired: true),
                                   MCPArgument("source", "The new app.", .string(minLength: 2, maxLength: 1024, prefix: "/"), isRequired: true),
                                   MCPArgument("wait", "Milliseconds before it begins.", .integer(minimum: 0, maximum: 10_000))]) { arguments, call in
        try? await Task.sleep(for: .milliseconds(arguments["wait"]?.int ?? 0))
        guard !call.isStopped, let target = arguments["target"]?.string, let source = arguments["source"]?.string else {
            return .message("Stopped before it began.", isError: true)
        }
        do {
            try replace(URL(filePath: target), with: URL(filePath: source), stamp: "new")
            return .message("Replaced.", isError: false)
        } catch {
            return .message("Failed.", isError: true)
        }
    }
    let many = MCPTool(name: "replace_many", title: "Replace many times", description: "Replaces an app again and again, counting.",
                       hints: .init(readOnly: false, destructive: false, idempotent: false, openWorld: false),
                       arguments: [MCPArgument("target", "The app to replace.", .string(minLength: 2, maxLength: 1024, prefix: "/"), isRequired: true),
                                   MCPArgument("count", "How many times.", .integer(minimum: 1, maximum: 100), isRequired: true)]) { arguments, _ in
        let target = URL(filePath: arguments["target"]?.string ?? "/nonexistent"), count = arguments["count"]?.int ?? 0
        var done = 0
        for _ in 0..<count {
            // Under the lock, what was there is read and the next number put in its place: nothing may get lost.
            guard let number = try? Int(String(contentsOf: target.appending(path: "stamp"), encoding: .utf8)) else { break }
            let source = FileManager.default.temporaryDirectory.appending(path: "F13-source-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: source) }
            do {
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                let folder = target.deletingLastPathComponent()
                guard let held = FileLock(folder.appending(path: "update.lock"), waiting: .seconds(30)) else { break }
                try withExtendedLifetime(held) {
                    let now = try Int(String(contentsOf: target.appending(path: "stamp"), encoding: .utf8)) ?? number
                    let app = source.appending(path: target.lastPathComponent)
                    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
                    try Data(String(now + 1).utf8).write(to: app.appending(path: "stamp"))
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: app)
                }
                done += 1
            } catch { break }
        }
        return MCPResult(["replaced": .int(done)])
    }
    return MCPApp(name: "test", title: "Test", version: "1", instructions: "", tools: [slow, many], isAllowed: { true },
                  whereToAllow: "", replacedBy: { nil })
}

switch MCPMode.asked(CommandLine.arguments) {
case .yes: MCPMode.run { app() }
case .wrongly, .no:
    FileHandle.standardError.write(Data("Usage: mcp-process --mcp\n".utf8))
    exit(64)
}
