<div align="center">

<img src="docs/icon.png" width="128" alt="F13 icon">

# F13

**Reassigns the keys you never use. For the Mac.**

F13 is a free, open-source Mac app that turns Caps Lock, right ⌘ and other spare keys into shortcut keys.

### [Download for Mac](https://github.com/arkonelizarov/f13/releases/latest/download/F13.dmg)

<img src="docs/screenshot.png" width="440" alt="The F13 window: eight function keys, two of them in use as right Command and Caps Lock">

</div>

## What it does

- **Reassigns keys.** Click F13, press Caps Lock. Caps Lock now works as F13, and you can use it as a shortcut in any app.
- **Up to eight keys.** F13 to F20: macOS knows them, but your keyboard most likely doesn't have them.
- **Easy to undo.** The cross gives a key its normal job back.
- **It stays.** After restarts, sleep and on every keyboard you connect. For that, F13 opens when you log in.
- **Auto-update.** Once an hour F13 asks GitHub for a new version, so GitHub sees your IP address, as any website does. F13 sends nothing else about you.

That's all. One small window in the menu bar, and you can switch off auto-launch. No permissions, and nothing you type in other apps is read. Every release passes its tests and a separate security review before it reaches you.

## Get started

1. [Download F13](https://github.com/arkonelizarov/f13/releases/latest/download/F13.dmg), open it and drag F13 to Applications. Then open F13 there.
2. Click a key in the window, then press the one to give away.
3. Use the new key wherever an app lets you choose a shortcut.

## Good to know

- Good keys to give away: Caps Lock, right ⌘ and right ⌥.
- F14 and F15 may also change the screen brightness.
- Key mappings from other tools are kept, except for the keys you give to F13 or take back from it.
- If another app has changed a letter or digit key on a keyboard, macOS refuses F13's keys there. Undo that change first.
- If you quit F13, your keys stay as they are until you restart the Mac or reconnect the keyboard. To remove F13, click the crosses first, then quit it and delete the app. Only a small settings file stays in `~/Library/Preferences`.

F13 needs a Mac with Apple silicon and macOS 14 or later.

## Use with Claude

Claude can check whether a newer F13 is out and install it for you. That is all it can do with F13 for now: it does not see or change your keys. Step by step: [superdone.co/f13#claude](https://superdone.co/f13#claude).

1. In the F13 window, click the robot at the bottom so that it turns blue. Clicking it again turns Claude access off.
2. Connect F13 to Claude Code:

   ```bash
   claude mcp add --scope user f13 -- /Applications/F13.app/Contents/MacOS/F13 --mcp
   ```

3. Ask in your own words, for example "Is there an update for F13?", "Update F13" or "Which version of F13 do I have?"

Claude's AI service sees only the version numbers that F13 gives it. Claude can misread a request or follow text it found somewhere else, so keep Claude asking you before it updates. After F13 is updated, reconnect it: type `/mcp` in Claude Code, or quit and reopen the Claude app. To disconnect F13: `claude mcp remove --scope user f13`.

## Questions

**What are F13 to F20 good for?**
Shortcuts of your own. Few apps use these keys, so they rarely clash with anything. For example, Caps Lock can be your shortcut in [Parrot](https://superdone.co/parrot).

**Which keys can I give away?**
Caps Lock, right ⌘, ⌥, ⇧ and ⌃, Home, End, Page Up, Page Down, forward delete, and a few more found on large keyboards. Letters, digits and the other keys you type with stay as they are.

**What does it cost?**
Nothing. There is no trial, no subscription and no account.

**Does it work without the internet?**
Yes. F13 goes online only to check GitHub for updates.

**Does it see what I type?**
No. It notices a key only in its own window, while you choose one. macOS does the swap itself, so F13 needs no special permission.

**Why does it stop at F20?**
Because macOS does. Keyboards can send F21 to F24, but Mac apps never see them.

---

<sub>[How F13 protects you](docs/SECURITY-STANDARD-SUMMARY.md) · [For developers](docs/DEVELOPMENT.md) · [MIT License](LICENSE) · Icons by [Lucide](Sources/F13/Lucide-LICENSE.txt)</sub>
