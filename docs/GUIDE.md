# Open Orbital user guide

What every screen, key, setting and menu item does. For what Open Orbital is, what it needs and how to install it,
read the [README](../README.md) first.

Open Orbital is an independent project. It is not affiliated with Anthropic, 3Dconnexion or Apple.

## The settings window

Menu-bar icon › **Settings…**. The window has two toolbar tabs:

- **General**: language, Start at Login, your recipes (waiting, added, built in, problems), backup, the switch
  **Let AI assistants help**, the programs you allowed to receive the cap, and the Claude Code hooks.
- **Devices**: pick a device. Each device page has its own bar. A device with a screen or with keys per app (the
  SpaceMouse Enterprise) has **Device | Apps | Tools**; other devices show the tabs their hardware needs (the CadMouse
  Pro Wireless: Scrolling and Buttons).
  - **Device**: the mode, and what is connected.
  - **Apps**: **Any Application** first ("For every app": what the device does where an app has nothing of its own),
    then Claude, Music and SolidCraft (built in), the apps of recipes you added, and every app you add with
    **Add Application…**; then the screens V1–V3 and what the Lock key holds.
  - **Tools**: status and permissions (Accessibility), and on the CadMouse Export…, Import… and Restore Defaults.

An app's page has its own bar: **Overview | Screen | Keys | Special | Cap** (Any Application's has no Overview). The
pop-up with the app's name switches to another app and keeps the segment. Each segment starts with one line that says
whose part it is (the app's own or Any Application's) and the one button that changes that. An app with modes (such as
SolidCraft's sketch) has **Mode:** on Screen and Keys. An app whose recipe is switched off stays on the list with its
settings, marked "Recipe off".

- **Overview**: what the app uses of each part, and how the device follows it (magnetic or on request, jump when a chat
  waits, keep a part on the app). **Remove** deletes an added app's layout; a built-in app is **reset** to its own
  screen and keys.
- **Screen**: click a display key and choose its action: a command of Claude or Music (they always go to that app), a
  live tile (recent chats, now playing, usage) in the sizes it comes in, a keystroke (recorded; sent to the app in front
  or to an app you name), a media key, opening an app or a link, showing a screen, locking the Mac, or nothing. A key
  can have its own label. **Keep on every screen** pins a key over every app's screen. An app without its own screen
  starts empty, or as a copy of Any Application's.
- **Keys**: the same choices for the side keys. A key an app leaves unset uses Any Application's. V1–V3 and Lock stay
  reserved.
- **Special**: the special actions (below), per app.
- **Cap**: what the cap does in that app, from its recipe: SolidCraft's navigation and axes, an app's stream axes and
  **Also in the background**, tilt scrolling in Claude, or nothing. **Customise for *app*** gives the app its own
  overall speed (in Claude: scroll direction); **Use Any Application's** takes it back.

The same pages are in the System Settings pane, when it is installed (it comes in the disk image: double-click `OpenOrbital.prefPane`; see the README). The
pane never touches a device; adding, reviewing and removing recipes happen in the app.

## Own screen mode

The app draws the whole 640×150 display of the SpaceMouse Enterprise and reads its keys and cap itself.

- **V1: the Claude screen.** The six newest Claude Code chats of the Claude desktop app on keys 1–3 and 7–9 (a press
  opens the chat), New chat (4), Accept suggestion (5), Voice on/off (6), Send (12), and a usage tile on keys 10–11. A
  chat that waits for you gets a blue border, and the LED ring pulses (needs the Claude Code hooks, below).
- **V2: the Apple Music screen.** Cover, title, artist, progress, Previous / Play-Pause / Next, volume.
- Tilting the cap scrolls the app in front.
- **Lock key.** Locks the device onto the app in front: its keys and screen stay with that app whatever comes to the
  front. Press again to release. In SolidCraft it locks rotation.

### Which screen is shown

When own screen mode starts, the screen follows the apps. Until an app with a screen comes to the front it shows your Any
Application screen, or else V1's.

V1 and V2 show their screen over every app, and it stays until you leave it. Press the key of the screen that is shown
to leave it: the screen then follows the apps, starting from the screen it showed.

- An app with a screen (Claude, Music, or one you set up) is **magnetic**: when it comes to the front, the device
  switches to its screen.
- An app set to **on request** does not switch it by itself; lock onto it to see its screen.
- An app without a screen is ignored: switching to Finder keeps the screen you had.
- The Lock wins over the app in front.
- **Jump to Claude** (attention snap, off by default): when a Claude chat waits for you, the screen jumps to the Claude
  screen over any screen or lock, and goes back by itself once no chat waits. V1 or V2 sends it back at once.

Set this in Settings › Devices › the device › Apps › an app › **Overview**, and what the Lock holds on the Apps list.
The stored names, for scripts:

- `focus.spaceMouseEnterprise.app.<bundle id>.behaviour` `request` (default: magnetic);
- `focus.spaceMouseEnterprise.part.cap` `io.tangencylabs.solidcraft`: the cap stays on SolidCraft while the screen
  follows Claude (also `part.display`, `part.keys`);
- `focus.spaceMouseEnterprise.lock` `-array display keys cap`: the parts the Lock pins (default: all);
- `focus.spaceMouseEnterprise.app.com.anthropic.claudefordesktop.snap` `-bool true`: attention snap.

### Special actions

Hold one key and press another to run an action; neither key's own job runs then.

- **Hold Shift + press Lock**, or **hold Fit + press Lock**: lock the Mac (the app posts ⌃⌘Q, as the keyboard shortcut
  does; needs Accessibility).
- The key you hold first does its own job **when you let it go** (Fit still fits the view in SolidCraft, on release).
  Every other key acts at once.
- Nothing works while the Mac is locked, and nothing unlocks it.
- Change them in Apps › **Any Application** › **Special**: switch a default pair off, add your own (the key you hold,
  the key you press, then the action), remove it again. One app can switch a pair off for itself, or have pairs of its
  own: Apps › the app › **Special**.
- Stored as `special.spaceMouseEnterprise.pair.<first>.<second> <action>`, an app's as
  `special.spaceMouseEnterprise.pair.<first>.<second>.app.<bundle id> <action>` (key names as in the
  `device.spaceMouseEnterprise.key.<name>` settings: `shift`, `fit`, `lock`, `esc`, `display1` …). Actions:
  `system:lockMac`, `system:sleepDisplay`, `system:handBack` (back to 3DxWare), `media:mute`, `layer:<screen>`,
  `command:<id>`, `key:<shortcut>@front`; `none` switches a pair off.
- The first key cannot be T/B, F/BK or R/L (they have a long press), keys 11 and 12, Enter, Delete, Tab, Space or V1–V3:
  the device cannot report their release while another key is down.

### Blocks and icons

Under the screen (an app › Screen) are the **blocks**: every module's blocks (Claude, Music, SolidCraft), your own
blocks and blocks for any app. Choose a key and click a block, or drag a block onto a key. A block shows the sizes it
comes in (1, 2, 3 or 6 keys).

- **New Block…** opens the block editor: icon (line weight, size, colour), text (label, size, weight, place, colour),
  tile (background, outline, corners) and behaviour (what a press does and where it goes, the pressed look, when it
  shows as active). The preview is drawn by the device's own code, at its pixels and in its 16-bit colour. Changing a
  block in the library changes it on every screen it is on.
- **Icons**: about 1,860 line icons from Lucide 1.50.0, searchable by name and by other words for the same thing
  (search "home" finds "house"), in categories; or letters instead. No brand logos. Lucide's licence ships whole in the
  app and shows in **About Open Orbital**. The app's own 90 CAD icons are there too
  (`openorbital.<name>`, MIT). Icon sets from recipes add more, as `<prefix>.<name>`.
- **Save Screen to a File… / Open a Screen File…**: a screen, its side keys and the blocks you built for it, in one
  `.openorbital-layout` file, for another Mac or another app. Opening one shows the review sheet first.

## SolidCraft navigation

SolidCraft is a separate open-source CAD app. In own screen mode Open
Orbital serves SolidCraft's navigation bridge on `127.0.0.1:8765`.

1. In SolidCraft, switch on **Navigate with a device app on this computer** (Preferences › 3D mouse, under Advanced;
   Preferences › Input › 3D mouse in some versions). It is off when SolidCraft is new, and without it the SpaceMouse does
   nothing in SolidCraft in own screen mode.
2. In Open Orbital, **Move SolidCraft's view** is on by default (Settings › Devices › the device › Apps › SolidCraft ›
   **Cap**; on the SpaceMouse Wireless: Cap › Configure: SolidCraft). Switching it applies the next time own mode starts.

The cap then pans, orbits, zooms and rolls the view (roll needs a SolidCraft with the bridge's `roll` message).

When SolidCraft is open but not connected, Open Orbital says so: the setup guide has a **SolidCraft navigation** to-do,
the device's page and SolidCraft's page show a warning, Tools › Status says "Open, not connected", and the device's
screen says "SolidCraft is not connected" when the cap moves.

- While this runs, Open Orbital holds each SpaceMouse exclusively, so the cap moves only SolidCraft's view and never the
  pointer. Leaving own mode lets go.
- Each SpaceMouse has its own **Axes** table (which cap movement drives pan, zoom, orbit and roll, which way, how fast)
  and **Overall speed**: Any Application's, which SolidCraft uses until you press **Customise for SolidCraft**.
  While neither is set, SolidCraft starts at 1.5× (other apps at 1×); a speed you set always wins.
- Roll reacts only to a deliberate sideways tilt, so pushing or twisting the cap does not wobble the view.
- The Enterprise's view keys (T/B, F/BK, R/L, ISO, FIT) pick SolidCraft's standard views; hold for the opposite view.
  In SolidCraft the Lock key locks rotation.
- The cap, the view keys and the Lock key reach SolidCraft only while SolidCraft has the cap: it is in front, the device
  is locked onto it, or the cap is kept on it (**Keep the cap on SolidCraft**). Elsewhere they do their own job.
- The bridge accepts only programs of your own user account that start with a bridge hello (as SolidCraft does).
  Anything else, or nothing for 5 seconds, is disconnected. At most four connections at a time; a program that stops
  reading is disconnected.
- **Also for older versions of SolidCraft** keeps the port open. A SolidCraft that connects over the motion stream's
  socket does not need it; turn it off then.
- **A screen per mode.** A SolidCraft that reports its mode (sketch, Sheet Metal, a drawing …) makes the device follow it:
  give a mode its own screen or side keys under Settings › Devices › the device › Apps › SolidCraft › **Screen** or
  **Keys** › **Mode:**. A mode without its own shows SolidCraft's screen. Keys whose command cannot start now are grey.
  SolidCraft 0.69.2 and older do not report their mode (the nightly builds since 22 December 2026 do): there the device
  keeps SolidCraft's own screen and no key turns grey. Nothing has to be switched on or off for either.
- **Ready-made screens.** Settings › Devices › the device › Apps › SolidCraft › **Overview** › **Add Screens…** offers a
  screen for SolidCraft and one for each of its modes, only where you have no screen and no keys of your own. You see every
  key first; nothing changes before **Add Screens**.
- **Keys for every mode.** The action list has SolidCraft's surface, sheet metal, weldment, assembly, form, insert, inspect,
  annotate, manage, drawing and render commands. A key sends SolidCraft a keyboard shortcut, and SolidCraft has none for
  most of these commands. [`solidcraft-shortcuts.json`](solidcraft-shortcuts.json) (also **Save Shortcuts File…** on
  SolidCraft's Overview) gives them one: in SolidCraft choose File ›
  Keyboard Shortcuts › **Import**. Importing replaces the shortcuts you changed yourself: export yours first, and put them
  into the file's list if you want to keep them. Without the file such a key does nothing.

## The motion stream, for other apps

In own screen mode any app on this Mac that is made for it can receive the cap's six axes and the keys you give it,
show values in its own blocks on the screen, and say which mode it is in. [`motion-stream.md`](motion-stream.md) is
the specification; [`Demos/Excavator`](../Demos/Excavator/README.md) is a whole app.

- The app in front gets the cap. An app can also get it in the background (an app › Cap › **Also in the background**),
  off unless its recipe asked for it and you approved that.
- An app signed by its maker that has a recipe connects by itself. For any other program Open Orbital asks you once.
  The programs you allowed are listed in Settings › General, where you can remove them.
- It is a file only your user account can open, not a network port.

## Recipes, screen files and backup

Every file here is plain JSON text, and none of them can run code. The guides are in [`recipes/`](recipes/README.md).

- **A recipe adds an app, a device, an icon set or a language.** Add one with a double-click, a drop on the settings
  window or the menu-bar icon, **Add Recipe…**, or by putting the file in the Recipes folder
  (`~/Library/Application Support/OpenOrbital/Recipes/`, **Show Recipes Folder**). A file in the folder only waits: it
  does nothing until you approve it, and the menu-bar icon shows a dot meanwhile. The folder is watched, so an approved
  recipe works without a restart. You can update, switch off and remove a recipe; a removed one goes to the Trash.
- **An app recipe can replace the built-in one for the same app** by saying so (`replaces`). While it is on, the built-in recipe is set
  aside, and its row under "Recipes that come with Open Orbital" says "Replaced by" and the recipe's name.
- **An added device** is only listened to, next to macOS and other programs, never written to. Open Orbital checks
  every part of the device first: one with a keyboard, a mouse, a touch surface or a security key in it is never
  opened. **Add a Device…** (Settings › Devices) learns a new device by watching it while you press its keys; it asks
  for the Input Monitoring permission.
- **The review sheet.** Before anything takes effect, a sheet shows what the file is and does. The app writes every
  sentence; text from the file is always quoted. What needs your attention comes first: keystrokes to another app,
  links, system actions, and, in red, keystrokes that can run commands (to a terminal, for example). The approve button
  works only after a short wait. What this protects against, and what it does not: [`SECURITY.md`](../SECURITY.md).
- **Backup.** **Export Everything…** writes one file with your settings, screens, built blocks, added recipes and Claude
  shortcuts. **Import…** shows what is in it, by group, and changes nothing until you press Import. An import never
  approves a recipe and never removes a setting the backup lacks. The app makes an automatic backup before an import, a
  removal or an update, keeps the ten newest, and **Undo Import** puts back only what that import wrote.
- **Languages.** Open Orbital follows macOS's language, or your choice (General › Language), for the languages it has:
  English and a first Dutch version. A text without a translation is English. Anyone can add a language, or translate
  one recipe, with a file ([how](recipes/language.md)).
- `OpenOrbital --validate-recipe <file>…` (the binary inside the app) checks files with the app's own validator.

## AI assistants

A helper program inside the app, `openorbital-mcp`, lets an AI assistant (an MCP client) read the recipe formats and
check a file with the app's validator. With **Let AI assistants help** on (Settings › General; off until you turn it
on) it can also see your recipes and screens, propose a recipe or a screen, watch a device you choose (you start that
in the app; it asks for Input Monitoring), read an app's menu shortcuts after you saw the exact list, and
read the diagnostic report. A proposal only
adds a line to the menu; nothing is saved before you read the review sheet and approve. Setup: [`recipes/mcp.md`](recipes/mcp.md).

## The menu-bar menu

The first line shows the device that has the screen and the mode ("SpaceMouse Enterprise · Own screen"), and the last
problem when there is one. Then:

- **Screen** (own screen mode): **Follows the Apps**, then each screen a V key shows. The check mark is on what the
  device shows now.
- **Lock to *app in front*** / **Unlock from *app*** (own screen mode); **Lock Rotation** while SolidCraft has the cap.
- **Mode**: Own Screen or 3DxWare.
- One line per connected device (battery or connection at the right) with its quick switches (SpaceMouse Enterprise:
  Reverse Scroll Direction; CadMouse: Smooth Scrolling) and **Settings…**.
- One line per app with quick switches (Claude: Chats on the Keys, the usage limit the tile shows, Pulse the Ring).
- Proposals from your assistant, when there are any.
- **Help**: Save Diagnostic Report…, Show Log in Finder.
- Settings…, Setup Guide…, Start at Login, About Open Orbital, Quit Open Orbital.

## Devices

| Device | Connection | What Open Orbital does |
|---|---|---|
| SpaceMouse Enterprise | USB `256F:C633` | Display screens, keys, LED ring, cap scrolling, SolidCraft navigation |
| SpaceMouse Wireless | USB Universal Receiver `256F:C652` | SolidCraft navigation (own axes and speed), two assignable buttons, battery level |
| CadMouse Pro Wireless | Bluetooth `256F:C654` | Smooth scrolling (speed, acceleration, momentum, excluded apps), button assignments, battery level |

- The SpaceMouse Wireless moves SolidCraft's view in own screen mode, next to the Enterprise. Its buttons default to
  Isometric View (left) and Fit All (right) in SolidCraft, or send a keystroke to the app in front. The receiver shows
  as connected even when the SpaceMouse is switched off. A CadMouse paired to the same receiver is not supported yet.
- If the menu says the receiver "was left alone", the interface Open Orbital would hold also looks like a mouse or a
  keyboard, so it is not held. Please send the `receiver page 0xFF00 … seize check` line from Console with an issue.
- The CadMouse Pro Wireless has had less testing than the two SpaceMice.

## 3DxWare mode: assigning keys

While the Claude desktop app is in front, Open Orbital publishes a "Claude" command set through 3Dconnexion's
Navigation Library.

1. Open the 3Dconnexion settings, choose **Configure › Add Application…** and pick `OpenOrbital.app`. ("Exported
   Commands" only exists for profiles added this way.)
2. On the **Buttons** tab choose a key, set **Mapping** to **Exported Commands** and pick a command.
3. Bring Claude to the front. The labels and icons show on the display.

## Permissions

- **Accessibility**: to send keyboard shortcuts and scroll events (also ⌃⌘Q for "lock the Mac"), and to read the usage
  number and the voice button from the Claude window. System Settings › Privacy & Security › Accessibility.
- **Automation (Music)**: asked the first time the Music screen asks Music what is playing.
- **Input Monitoring**: asked by **Add a Device…** and when an assistant watches a device, not by own screen mode.
- **Claude Code hooks (optional)**: the setup guide can add hooks to `~/.claude/settings.json` (with a backup) so the
  app knows when a chat needs you. Remove them with **Remove the Claude Code hooks** (Settings › General).
- **Claude Code status line (optional)**: for the real usage numbers on the usage tile, the setup guide (or
  `scripts/install-statusline.sh`) adds a `statusLine` to `~/.claude/settings.json`, with a backup. It never replaces
  a status line you already have.

## Troubleshooting

- **The 3DxWare helper did not come back**: open `/Applications/3DconnexionHelper.app`, or log out and in.
- **The SpaceMouse was unplugged in own screen mode**: 3DxWare takes over, and own screen mode comes back by itself a few
  seconds after you plug it in again (also after the Mac slept, or when you plug it in after the app started). It does not
  when you chose 3DxWare mode meanwhile, or when the device drops out more than three times in a minute: choose own screen
  mode in the menu then.
- **The receiver is "not ready"**: unplug it and plug it in again.
- **The cap does nothing in SolidCraft**: see [SolidCraft navigation](#solidcraft-navigation), step 1.
- **Diagnostic report**: **Help › Save Diagnostic Report…** in the menu, or **Save Report…** in Settings › General ›
  Troubleshooting. The whole report is shown first; **Save…** asks where it goes. It has the app, macOS and chip
  versions, the mode, devices by model and connection, 3DxWare and its helper, the SolidCraft link, the apps with
  screens, the setup checks and the last 300 lines of the log. No key presses, serial numbers, USB locations or Claude
  content; the home folder is written as `~`, and names, the computer's names and e-mail addresses are taken out.
- **Log**: always on, `~/Library/Logs/OpenOrbital/OpenOrbital.log` (**Help › Show Log in Finder**). At 512 KB it moves to
  `OpenOrbital.1.log` and starts again. It has the app's start and version, mode switches, devices (model only),
  3DconnexionHelper quit and started, the bridge's clients, and errors.
- **Key log**: Settings › General › Troubleshooting › **Key log** (the same switch as
  `defaults write com.kdrtt.openorbital debugKeys -bool true`). It writes every key press to
  `~/Library/Application Support/OpenOrbital/keys.log`, with how long each was held back. Off by default; a change
  applies the next time own screen mode starts. Never part of the report.
- **From source**: `CSM_DEBUG=1 scripts/run.sh` logs device diagnostics to the terminal.
- Measured key and cap maps of the Enterprise: [`enterprise-keymap.json`](enterprise-keymap.json),
  [`enterprise-motion.json`](enterprise-motion.json).
