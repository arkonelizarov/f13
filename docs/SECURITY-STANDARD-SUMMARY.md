# F13 security in short

The details: [SECURITY-STANDARD.md](SECURITY-STANDARD.md).

## Common to all Superdone apps

- No analytics, no ads, no crash reports sent anywhere.
- The app asks GitHub for its latest release and downloads it from there. You can turn this off with Auto-update.
- An update is installed only if it is signed by the same developer, notarized by Apple and newer than the installed version. The check is repeated right before the app is replaced.
- Passwords, keys and what you type or dictate are never written to the log.
- Every release is reviewed for security before it is published.
- To report a vulnerability privately, see [SECURITY.md](../SECURITY.md).

## What we protect

What you type, and a keyboard that works.

## How it is protected

- macOS reassigns the keys, so your key presses do not pass through F13.
- F13 sees a key press only in its own window, while you choose a key.
- Only keys from a fixed list can be reassigned, and each can be undone with the mouse.
- Reassignments made by other tools are kept, except for a key you assign in F13 or take back there.
- After a restart without F13, the keyboard is back to normal.
- Claude can only check for an update of F13 and install it, and only after you turn Claude access on in the window. It cannot see or change your keys, and its AI service gets only version numbers.

## What is stored

Your key assignments and the two switches. Also what another tool had set for a key, so that it can be put back, and saved keys that were damaged, until you delete the settings file.

## Permissions

None.

## Network connections

None beyond the update check, which Claude can also ask for while Claude access is on.

## What this does not protect from

Another program can reassign keys too. Claude may misread a request; with access on, it can install a signed update without asking you.
