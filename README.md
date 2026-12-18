<div align="center">

<img src="docs/icon.png" width="128" alt="F13 icon">

# F13

**Turns the keys you never use into keys you can. For the Mac.**

You never use some of your keys, like Caps Lock. F13 is a free, open-source Mac app that lets you use them for whatever you want: a shortcut that opens an app, mutes you in a call, or starts dictation.

### [Download for Mac](https://github.com/arkonelizarov/f13/releases/latest/download/F13.zip)

<img src="docs/screenshot.png" width="440" alt="The F13 window: eight function keys, two of them in use as right Command and Caps Lock">

</div>

## What it does

- **Your spare keys become shortcuts.** F13 turns them into F13 to F20, eight extra keys that macOS knows and few apps use.
- **One click, one press.** Click F13, press Caps Lock. Now Caps Lock is a shortcut for anything you like, in any app that lets you choose one.
- **Easy to undo.** The cross gives a key its normal job back.
- **It stays.** After restarts, sleep and on every keyboard you connect. For that, F13 opens when you log in.
- **Auto-update.** Once an hour F13 asks GitHub for a new version. It sends nothing about you.

That's all. One small window in the menu bar, and you can switch off both auto-launch and auto-update. No permissions, and nothing you type in other apps is read.

## Get started

1. [Download F13](https://github.com/arkonelizarov/f13/releases/latest/download/F13.zip), move it to Applications and open it.
2. Click a key in the window, then press the one to give away.
3. Use the new key wherever an app lets you choose a shortcut.

## Good to know

- Good keys to give away: Caps Lock, right ⌘ and right ⌥.
- F14 and F15 may also change the screen brightness.
- Key mappings from other tools are kept, except for the keys you give to F13 or take back from it.
- If you quit F13, your keys stay as they are until you restart the Mac or reconnect the keyboard. To remove F13, click the crosses first, then quit it and delete the app. Only a small settings file stays in `~/Library/Preferences`.

F13 needs a Mac with Apple silicon and macOS 14 or later.

## Questions

**What are F13 to F20 good for?**
Shortcuts of your own. Few apps use these keys, so they rarely clash with anything: open an app, mute yourself in a call, or start dictation, for example in [Parrot](https://superdone.co/parrot).

**Which keys can I give away?**
Caps Lock, right ⌘, ⌥, ⇧ and ⌃, Home, End, Page Up, Page Down, forward delete, and a few more found on large keyboards. Letters, digits and the other keys you type with stay as they are.

**What does it cost?**
Nothing. There is no trial, no subscription and no account.

**Does it work without the internet?**
Yes. F13 goes online only to ask GitHub for new versions, and you can turn that off.

**Does it see what I type?**
No. It notices a key only in its own window, while you choose one. macOS does the swap itself, so F13 needs no special permission.

**Why does it stop at F20?**
Because macOS does. Keyboards can send F21 to F24, but Mac apps never see them.

---

<sub>[For developers](docs/DEVELOPMENT.md) · [MIT License](LICENSE) · Icons by [Lucide](Sources/F13/Lucide-LICENSE.txt)</sub>
