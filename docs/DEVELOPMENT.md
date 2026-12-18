# Development

You need Xcode and XcodeGen (`brew install xcodegen`).

| Command | What it does |
| --- | --- |
| `scripts/build.sh` | Builds F13 for this Mac. `--install` also copies it to Applications. |
| `scripts/build.sh --test` | Runs the tests. They use made-up keyboards and never touch real keys. |
| `scripts/build.sh --screenshot` | Draws the window and the logo into `build/pictures` and updates those in `docs`, without opening anything. |
| `scripts/build.sh --release` | Makes `build/F13.zip`, signed and notarized, for any Mac. |

A release needs `Config/Local.xcconfig`; see `Config/Signing.xcconfig` for what goes into it.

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
`F13_UPDATE_REPOSITORY`. It downloads `F13.zip`, never more than the size the release names, and installs it only if the app
is signed by the same team's Developer ID, notarized by Apple and newer. The check is repeated right before the app is
replaced, once the window is closed or was left alone for five minutes. Without that setting F13 never goes online.

## The old identifier

Until it became `co.superdone.f13`, F13 was `com.arkonelizarov.f13`, which is another app to macOS. At the first start F13
quits a copy with the old identifier and brings its settings over (`Move.swift`). The keys keep working meanwhile, because
macOS holds the mapping and not the app.
