# Open Orbital

Open Orbital is a macOS menu-bar app that puts your own screens and actions on 3Dconnexion SpaceMouse devices. On the
SpaceMouse Enterprise it draws the 640×150 display and gives each app its own keys, screen and cap behaviour: a Claude
screen with your recent chats, an Apple Music screen, blocks you build yourself, and the view of SolidCraft (a separate
open-source CAD app) moved by the cap. Apps, devices, icon sets and languages come from small recipe files that anyone
can write, and any app on your Mac can receive the cap's movement.

<p align="center">
  <img src="docs/images/screen-claude.png" width="640" alt="The SpaceMouse Enterprise's display with the Claude screen: recent chats with their state, New chat, Accept, Voice, Send and a usage gauge.">
  <br><em>The Claude screen on the SpaceMouse Enterprise's display.</em>
</p>
<p align="center">
  <img src="docs/images/screen-music.png" width="640" alt="The Apple Music screen: the track with its progress and volume, then Previous, Pause, Next, Vol –, Vol + and Music.">
  <br><em>The Apple Music screen.</em>
</p>

> Open Orbital is an independent project. It is not affiliated with, endorsed or sponsored by Anthropic, 3Dconnexion or
> Apple. "Claude" is a trademark of Anthropic; "3Dconnexion" and "SpaceMouse" are trademarks of 3Dconnexion; "Apple
> Music" is a trademark of Apple Inc.

## Status

Public beta. The last released version is 0.9.3; nothing on this page waits under
**Unreleased** in the [CHANGELOG](CHANGELOG.md). 1.0.0 follows after the first outside feedback. It is built and tested on
a **SpaceMouse Enterprise** and a **SpaceMouse Wireless** (through its USB receiver). The CadMouse Pro Wireless is supported with less testing. Other 3Dconnexion devices are not supported
yet, but can be described in a device recipe. Much of what is newest (recipes from files, the review sheet, backup, the
motion stream, the AI-assistant helper) is covered by the automatic tests but has had little use by people so far.
Please report what you find.

## Requirements

- macOS 13 or later, Apple silicon or Intel.
- A SpaceMouse Enterprise for the screens. The SpaceMouse Wireless and the CadMouse Pro Wireless work beside it.
- **Own screen mode** needs no 3Dconnexion driver. If 3DxWare is installed, Open Orbital quits its helper while this mode
  runs and starts it again afterwards.
- **3DxWare mode** needs the 3DxWare driver from [3dconnexion.com](https://3dconnexion.com/drivers/).
- For the Claude screen: the Claude desktop app. For SolidCraft navigation: a SolidCraft with its navigation bridge.

## Install

1. Download the DMG from the [latest release](https://github.com/KDRTT/OpenOrbital/releases/latest).
2. Drag **Open Orbital** to Applications and open it. Release builds are signed and notarised by Apple, so Gatekeeper
   opens them normally. A copy you build yourself without a Developer ID certificate is signed ad hoc: open it the first
   time with Control-click › Open.
3. The setup guide opens on the first start and checks each step. A new install starts in 3DxWare mode; without
   3DxWare, choose **Mode › Own Screen** in the menu-bar menu.

The DMG holds the app and the System Settings pane. To add the pane, double-click `OpenOrbital.prefPane` in the disk image
(a note beside it says how); the app works without it.

<p align="center">
  <img src="docs/images/setup-window.png" width="420" alt="The Set up Open Orbital window: green checks for the driver, Accessibility and the Claude app, an orange line for a SpaceMouse that is not plugged in.">
  &nbsp;
  <img src="docs/images/menu-bar-menu.png" width="420" alt="The Open Orbital menu: status lines, Mode, Claude, Add Recipe, Settings, Setup Guide, Start at Login, About and Quit.">
  <br><em>The setup guide and the menu-bar menu (here with no SpaceMouse plugged in).</em>
</p>

## Two modes

- **Own screen mode.** Open Orbital draws the whole display of the SpaceMouse Enterprise over USB and reads its keys
  and cap itself. Screens follow the app in front; V1 shows Claude, V2 shows Apple Music, and you can build screens for
  any app.
- **3DxWare mode.** While the Claude desktop app is in front, Open Orbital publishes a command set through 3Dconnexion's
  Navigation Library, and you assign the commands to keys in the 3Dconnexion settings.

<p align="center">
  <img src="docs/images/screen-tab.png" width="560" alt="Settings for Xcode: the Screen tab with the display's keys, a Build block on key 3 and its editor below.">
  <br><em>Settings: each app gets its own screen, keys and cap behaviour; here a Build block for Xcode.</em>
</p>

Switch between them from the menu-bar icon. Every screen, key, setting and menu item is described in the
[user guide](docs/GUIDE.md).

## What it does to your Mac and your device

- **Own screen mode quits 3Dconnexion's `3DconnexionHelper`** while it runs, and starts it again on every way out:
  handing back, quitting (also during a mode switch; a quit waits at most 20 seconds for the hand-back), logging out,
  Ctrl-C or `kill`. With no SpaceMouse Enterprise plugged in, own mode does not start and the helper is left alone.
- **After a crash or a Force Quit** a small watchdog started with own mode opens the helper again, and the next launch
  does too. Both act only while a flag file (`~/Library/Application Support/OpenOrbital/helper-released`) says the
  helper was quit and not started again.
- **An unplugged SpaceMouse Enterprise ends own screen mode at once** and hands back.
- **It holds a SpaceMouse** (and the SpaceMouse Wireless's receiver) only while SolidCraft's view bridge is on in own
  screen mode, so the cap does not also move the pointer; every exit lets go. If macOS refuses, the menu says so. A
  receiver whose interface looks like a mouse or keyboard is never held.
- **It never resets a device** and never claims a device's HID interface over USB. Devices added from a recipe are only
  listened to, never written to.
- **It never writes 3DxWare's settings files.**
- **Recover by hand:** open `/Applications/3DconnexionHelper.app`, or log out and in. If the menu says the receiver is
  not ready, unplug it and plug it in again.

Own screen mode talks to the device with a USB protocol worked out by observation. 3Dconnexion has not approved it.
Use it at your own risk.

## Privacy

Open Orbital has no account, no analytics, no crash reports and no telemetry.

- **What leaves your Mac:** one thing. When Apple Music does not share the cover of a streamed track, the app asks
  Apple's public iTunes Search service (`itunes.apple.com`) for it, with the track's artist and title, once per track
  while the app runs. Nothing else goes on the network. SolidCraft's bridge listens on `127.0.0.1` only; the motion
  stream and the AI helper use files in your user folder that only your account can open.
- **What it reads:** your devices' keys and cap; which app is in front; for the Claude screen, the chat titles and dates
  from files the Claude desktop app keeps on your Mac, and the usage number from the Claude window (Accessibility) or
  from Claude Code's status line if you installed it; what Apple Music is playing (Automation). It reads nothing from
  the Keychain and asks for no password or token.
- **What it stores:** your settings in its preferences, and recipes, approved copies and the ten newest automatic
  backups in `~/Library/Application Support/OpenOrbital/`. It keeps a small local log in `~/Library/Logs/OpenOrbital/`
  (at most about 1 MB: no key presses, nothing of Claude, the home folder written as `~`).
- **Diagnostic report:** made only when you ask for one, shown to you whole, and saved only where you choose. The app
  never sends the log or the report anywhere. An AI assistant you let in can read the same report. The key log is
  written only while you switch it on, and is never part of the report.
- **Optional Claude Code hooks and status line:** the setup guide can add them to `~/.claude/settings.json`, after
  making a backup of that file. They let the device know when a chat needs you, and show real usage numbers.

Permissions it may ask for: Accessibility, Automation (Music), and Input Monitoring (only for Add a Device and when an
AI assistant watches a device). The [user guide](docs/GUIDE.md#permissions) says what each is for.

## For makers

- **Recipes**: describe an app, a device, an icon set or a language in a JSON file; no code, checked and shown on a
  review sheet before it takes effect. An app recipe can replace the built-in one for the same app by saying so (`replaces`). Each format
  has a version policy in its guide. [Guides](docs/recipes/README.md).
- **Motion stream**: any app on this Mac can receive the cap's six axes and keys, and show its own blocks on the screen.
  [Specification](docs/motion-stream.md).
- **AI-assistant helper**: `openorbital-mcp`, inside the app, lets an MCP client read the formats, validate a file and,
  when you allow it, propose a recipe for you to approve. [Setup](docs/recipes/mcp.md).
- **Demo**: [Moon Excavator](Demos/Excavator/README.md) (two caps drive one machine). It is a separate package that
  only speaks the motion stream.
- **Community recipes** live in [`Recipes/community/`](Recipes/community/README.md). Check yours with
  `OpenOrbital --validate-recipe <file>` before you send it.


<p align="center">
  <img src="docs/images/review-sheet.png" width="300" alt="The review sheet Add this recipe? with one orange row: the recipe sends keystrokes to Safari.">
  &nbsp;
  <img src="docs/images/moon-excavator.jpg" width="520" alt="The Moon Excavator demo: an excavator on the Moon with one SpaceMouse on the arm and another on the drive.">
  <br><em>Every recipe goes through the review sheet first. Right: the Moon Excavator demo, two caps driving one machine.</em>
</p>
## Something doesn't work?

- **The cap does nothing in SolidCraft** in own screen mode: in SolidCraft, turn on **Navigate with a device app on this
  computer** (Preferences › 3D mouse › Advanced). It is off when SolidCraft is new. Open Orbital warns you when
  SolidCraft is open but not connected.
- **Send a report with your question:** **Help › Save Diagnostic Report…** in the menu-bar menu. More in the
  [user guide](docs/GUIDE.md#troubleshooting) and on the
  [Troubleshooting page](https://kdrtt.github.io/OpenOrbital/troubleshooting.html).

## Building from source

Needs Swift 6.3 or later (Xcode 26.4 or later, or its Command Line Tools).

```bash
scripts/test.sh     # the tests and the language checks
scripts/build.sh    # build/OpenOrbital.app and build/OpenOrbital.prefPane (universal)
scripts/install.sh  # build and copy to /Applications
scripts/run.sh      # build and run in the foreground with logs
```

- Without the maintainer's certificate, sign ad hoc: `SIGN_IDENTITY=- scripts/build.sh`.
- Without the 3Dconnexion driver installed, build without 3DxWare mode:
  `OPENORBITAL_NO_NAVLIB=1 ALLOW_STUB=1 scripts/build.sh`.
- How the code fits together: [ARCHITECTURE.md](ARCHITECTURE.md). Releases: [docs/RELEASE.md](docs/RELEASE.md).

## Contributing, security, licence

- [CONTRIBUTING.md](CONTRIBUTING.md): code, recipes and translations. Please read the device-safety rules first.
- [SECURITY.md](SECURITY.md): how to report a problem privately, and what the review sheet protects against.
- [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
- Questions and bugs: [GitHub Issues](https://github.com/KDRTT/OpenOrbital/issues) (Discussions are not used).
- Community: [Discord](https://discord.gg/8VnjCmJ9xg).
- Licence: [MIT](LICENSE). The built-in icons are [Lucide](https://lucide.dev) (ISC licence, shipped whole in the app)
  and our own CAD icons (MIT).
  The device pictures are the project's own illustrations. See [NOTICE](NOTICE).

Much of the code was written with AI assistance and reviewed by the maintainer.
