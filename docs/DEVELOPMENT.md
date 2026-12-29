# Development

You need Xcode and XcodeGen (`brew install xcodegen`).

| Command | What it does |
| --- | --- |
| `scripts/build.sh` | Builds F13 for this Mac. `--install` also copies it to Applications. |
| `scripts/build.sh --test` | Runs the tests. They use made-up keyboards and never touch real keys. Then `scripts/test-mcp-process.sh` starts a stand-in for the `--mcp` program, built from `F13Core`, and checks it after SIGKILL, signals, a closed input and three at once. |
| `scripts/build.sh --screenshot` | Draws the window and the logo into `build/pictures` and updates those in `docs`, without opening anything. |
| `scripts/build.sh --release` | Makes `build/F13.dmg`, which people download, and `build/F13.zip`, which updates use. Both hold the same signed and notarized app. Keeps its debug symbols in `symbols`, outside git. |

A release needs `Config/Local.xcconfig`; see `Config/Signing.xcconfig` for what goes into it.

The build number (`CURRENT_PROJECT_VERSION` in `project.yml`) is the release's place among all of F13's releases on
GitHub: 0.1.0 was 1, 1.0.1 is 8. Each release raises it by exactly one and never resets it. The version is shown as
Apple shows it, such as "1.0.1 (8)": in the app, in the release title ("F13 1.0.1 (8)") and in the release notes. The
tag and the file names have no build number: `v1.0.1`, `F13.dmg`, `F13.zip`.

## Architecture

F13 is one process with the rights of the person who opened it. It has no helper, no entitlements and no macOS
permissions, and it is not sandboxed. macOS opens it at login, or a person does; if it ends, the keys keep working until
the next restart.

```mermaid
flowchart LR
  Window["Window<br>PanelView, F13App"] --> Model["AppModel"]
  Model --> Remapper["Remapper, Assignments<br>(F13Core)"]
  Model --> Login["LoginItem"]
  Model --> Updater["Updater"]
  Updater --> Checks["Release, Version, Unpack, Reopen<br>(F13Core)"]
  Remapper --> Keyboards["SystemKeyboard<br>macOS key mapping"]
  Remapper --> Settings[("Settings")]
  Updater --> GitHub(("GitHub"))
  Claude(("Claude")) -- "stdin, stdout" --> Mode["F13 --mcp<br>ClaudeMode"]
  Mode --> Tools["MCP, ClaudeUpdate<br>(F13Core)"]
  Mode --> Updater
  Mode -. "updateNow, no content" .-> Model
```

- **Parts.** The window only shows `AppModel` and calls it. `Assignments` decides what a keyboard should have, and `Remapper`
  writes it. `F13Core` knows nothing of the window, and the tests give it made-up keyboards.
- **From start to end.** F13 quits any other running copy of itself, also one with the old identifier (`Copies.swift`: the copy
  that was started last stays), brings old settings over, sets the keys, and then waits for
  keyboards, for waking up and for the window. Quitting does not take the keys back. Opened from the disk image, F13 works
  but asks to be moved, and does not turn Auto-launch on.
- **Without the icon.** If the menu bar does not show it, opening F13 again opens the window in the top right corner (`WindowPlace.swift`).
- **Claude.** Claude starts the same program with the single argument `--mcp`, which `main()` looks for first, before
  anything else. That program has no window, icon or `AppModel`: it sets no keys, writes no settings and leaves the login
  item alone. It answers in the Model Context Protocol (`MCP.swift`, the same file in every Superdone app) and has two
  tools, `check_for_update` and `update`, listed in `docs/mcp-tools.json`. Both work only while Claude access is on in
  the window, which is read again before every call. It hands its work to a second copy of itself in a session of its own,
  so that a request that has begun is finished even if Claude ends the first one. With F13 open, it only asks the open
  app to check now, and the app installs by its own rules. With F13 closed, it installs the update itself, the same way,
  and does not open F13. The app and that program replace F13 one after the other, under `update.lock`.
- **Other processes.** Only for an update: `ditto` unpacks it and is stopped if that takes over a minute. A short `sh` script
  opens the new copy once the old one is gone, then ends.

| Data | Where | Who reads it |
| --- | --- | --- |
| Chosen keys, other tools' entries that were put aside, switches | `~/Library/Preferences/co.superdone.f13.plist` | F13 |
| Saved keys that could not be read, kept as they were | `damagedAssignments1` and so on in the same file | Nobody; for a person to look at |
| An update on its way | `F13-update-…` in the temporary folder, removed afterwards | F13 |
| Claude access, and whether "Show How" was pressed | `claudeAccess`, `claudeConnectShown` in the settings file | F13, its `--mcp` program |
| One update at a time | `~/Library/Application Support/co.superdone.f13/update.lock`, an empty file, 0600 | F13, its `--mcp` program |

The settings are a property list that macOS writes; `assignments` in it is JSON. Only your account can read the file (0600), and
Time Machine copies it like any other. Damaged keys stay there until someone deletes the file.

**Network.** Only GitHub, and only with auto-update on, or when Claude is asked: `github.com/…/releases/latest`, whose redirect names the version, then the
`F13.zip` of that version. `api.github.com` is not used: it allows 60 questions an hour from one internet address.

**What F13 does not trust, and where it is checked**

| From outside | Checked in |
| --- | --- |
| GitHub's answer | `Release.swift`: address, version, size. `Updater`: only https |
| The downloaded archive | `Unpack.swift`: size, time, only readable folders, the app is no link. `Release.isAlone`: nothing beside the app. `Updater.verify`: signature, team, identifier, notarization, version, and a build number above the installed one |
| Saved settings | `Remapper.init`, `Assignments.dropUnknownKeys`; damage is mentioned once in the window |
| Mappings of other tools | `SystemKeyboard.parse`, then kept as they are |

**Decisions that are hard to undo**

- macOS's own key mapping instead of a driver or of watching key presses: it needs no permission, and F13 sees nothing typed.
- Swift and SwiftUI without libraries: nearly all of F13 is calls to macOS.
- An updater of its own instead of a library: GitHub's releases and Apple's signature are enough.
- The saved keys have no version number. Their form is the one of 0.1.0, and a test reads it.

## How it works

F13 sets macOS's own `UserKeyMapping`, the same setting as `hidutil property --set`. There is no driver and no
background process that sees key presses; macOS itself does the swap.

- **Merging.** Each keyboard's mapping is read first, and entries from other tools are written back unchanged.
  A key that another tool turned into F13 to F20 on all keyboards is taken over; on a single keyboard it is only shown.
- **Checking.** Every write is read back. macOS silently ignores a whole mapping if it holds a letter, a digit or a number
  pad sign and the app has no Input Monitoring permission, so F13 does not offer those keys.
- **Staying.** macOS forgets the mapping at restart, and a new keyboard starts without one. So F13 sets it at launch
  (and again up to a minute later, after other login scripts), after sleep, and when a keyboard is connected.
- **Choosing.** While F13 waits for a key, all keys it offers act as themselves, also those changed by other tools. What was set
  aside is saved first, so a crash loses nothing.
- **Limit.** Keyboards define F13 to F24, but macOS has no key codes after F20, so apps would not see the rest.

## Updates

A minute after it starts, then every hour, and whenever auto-update is turned on, F13 asks GitHub for the latest release of
`F13_UPDATE_REPOSITORY`. It downloads `F13.zip`, never more than the size GitHub promised, unpacks at most 50 MB, and
installs it only if the app is signed by the same team's Developer ID, notarized by Apple, and newer in both version and
build number. The check is repeated right before the app is replaced, once the window is closed or was left alone for five minutes. Without that setting F13
never goes online.

## The old identifier

Until it became `co.superdone.f13`, F13 was `com.arkonelizarov.f13`, which is another app to macOS. At the first start F13
quits a copy with the old identifier and brings its settings over (`Move.swift`). The keys keep working meanwhile, because
macOS holds the mapping and not the app.
