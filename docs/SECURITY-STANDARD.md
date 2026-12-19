# F13 security

What F13 promises, in detail. The short version: [SECURITY-STANDARD-SUMMARY.md](SECURITY-STANDARD-SUMMARY.md).

## Common to all Superdone apps

- No analytics, no ads, no crash reports sent anywhere.
- The app asks GitHub for its latest release and downloads it from there. You can turn this off with Auto-update.
- An update is installed only if it is signed by the same developer, notarized by Apple and newer than the installed version. The check is repeated right before the app is replaced.
- Passwords, keys and what you type or dictate are never written to the log.
- Every release is reviewed for security before it is published.
- To report a vulnerability privately, see [SECURITY.md](../SECURITY.md).

## 1. What we protect

- 1.1. What you type.
- 1.2. A working keyboard.

## 2. Who we protect it from

- 2.1. Another program on the Mac that would like to learn your key presses through F13.
- 2.2. Our own mistake that leaves a key not working.

## 3. Rules

### Input

- 3.1. macOS reassigns the keys. Your key presses do not pass through F13.
- 3.2. F13 sees a key press only in its own window and only while it waits for your choice. It stops as soon as you let go of the key you chose, cancel or close the window.
- 3.3. There is no `CGEventTap` and no global monitor.
- 3.4. Only the number of the chosen key is remembered.

### Keyboard

- 3.5. Only keys from a fixed list can be assigned.
- 3.6. F13 changes only its own entries. Other reassignments are kept, except for a key you assign in F13 or take back there.
- 3.7. Every assignment can be undone with the mouse.
- 3.8. A reassignment lasts until the Mac restarts. Without F13, the keyboard is then back to normal.
- 3.9. The key you choose is not changed while you hold it down. If you hold it for more than five seconds, the choice is cancelled. Caps Lock is the exception: it changes after 0.3 seconds, because holding it does nothing.

## 4. macOS permissions

- 4.1. None needed. A request for Accessibility or Input Monitoring would be a bug.

## 5. What is stored

- 5.1. The key assignments and the switches. For connected keyboards, also what another tool had set for a key, so that it can be put back. Saved keys that were damaged are kept beside them until you delete the settings file.

## 6. Network connections beyond the common ones

- 6.1. None.

## 7. What this does not protect from

- 7.1. Another program can reassign keys too.

## 8. Checklist

- [ ] 8.1. F13 gets no key presses except while a key is being chosen.
- [ ] 8.2. Closing the window in the middle of a choice removes the monitor.
- [ ] 8.3. Other tools' reassignments are intact.
- [ ] 8.4. Everything can be undone with the mouse.
- [ ] 8.5. Damaged settings do not change the keyboard.
