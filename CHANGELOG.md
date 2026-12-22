# Release notes

One section per version, newest first. Patch = fixes, minor = new features, major = breaking changes
(see `docs/RELEASE.md`). Work that is built but not released sits under **Unreleased**.

## 0.9.3 — 2026-12-22

The screen follows your apps from the start, own screen mode survives a replug, and SolidCraft gets keys, icons and
ready-made screens for all its modes. There was no public 0.9.2: everything since 0.9.1 is here.

- **The screen follows the apps from the start.** Own screen mode started with the Claude screen (V1's) on top of every app,
  so the device stayed on Claude until V1 was pressed. Now an app with a screen switches the device at once. V1, V2 and V3
  still put their screen on top until you leave it. Reported by a user.
- **Own screen mode comes back when the SpaceMouse is plugged in again.** It stayed in 3DxWare mode after an unplug, a sleep
  that cut the USB power, or a start without the device. A mode you choose meanwhile wins.
- **SolidCraft's keys work on every keyboard layout.** On a Belgian or French keyboard Undo arrived in SolidCraft as
  Command-W (Close), and Move and Material did nothing or something else: a key was sent by its place on a US keyboard. A
  recipe's keystroke now goes to the place of its letter. Keystrokes you recorded yourself are sent as before.
- **128 more SolidCraft commands for keys**: surface, sheet metal, weldments, assembly, form, insert, inspect, annotate,
  manage, drawing and render. **Most need a shortcut in SolidCraft first**: SolidCraft › Overview › **Save Shortcuts File…**,
  then in SolidCraft File › Keyboard Shortcuts › **Import**. **Importing replaces the shortcuts you changed yourself**, so
  export yours first.
- **CAD icons on SolidCraft's keys.** 94 commands show an icon of what they do (Extrude, Fillet, Flange, Joint, Section, the
  six views) instead of a general one. They are our own drawings, 90 in all, and you can pick them for your own keys too.
  Keys whose icon you chose yourself keep it.
- **Ready-made screens for SolidCraft and its modes**: SolidCraft › Overview › **Add Screens…**. An offer, not a default: only
  where you have nothing yet, and you see every key first.
- **Every SolidCraft mode in the Mode: menu**: Surface, Weldments, Form, Insert, Annotate, Manage, View, Assemble Mode,
  Drawing (and its four tabs) and Render, next to Model, Sketch, Sheet Metal, Assemble and Inspect. The device follows the
  mode with a SolidCraft that reports it: nightly builds since 22 December 2026, not 0.69.2 and older. With an older
  SolidCraft the device keeps SolidCraft's own screen.
- **A key that works no longer covers the lower keys.** Since 0.9.1 every shortcut showed for 3 seconds in an orange strip.
  The strip now shows only problems and changes you can't see otherwise, such as Rotation locked.
- With two copies of SolidCraft open, a key goes to the one in front.
- The new SolidCraft commands have Dutch labels.

### Formats

No file format, protocol or stored setting changed. Files and settings of 0.9.0 and 0.9.1 work as they are. A screen file
that uses one of the new SolidCraft commands needs 0.9.3. The icon names `openorbital.<name>` are new: an older Open Orbital
shows a dashed square for one in a screen file. The prefix stays reserved: an added icon set can't use it.

## 0.9.1 — 2026-12-21

Help when something doesn't work, prompted by the first outside question: the cap did nothing in SolidCraft.

- **Open Orbital says when SolidCraft is not connected.** SolidCraft's own switch, **Navigate with a device app on this
  computer** (Preferences › 3D mouse › Advanced), is off when SolidCraft is new, and then the cap does nothing there in
  own screen mode. The setup guide has a to-do for it, the device's page and SolidCraft's page show a warning with what to
  do, Tools › Status says "Open, not connected", and the device's screen says so when the cap moves.
- **Help › Save Diagnostic Report…** makes a report to send with a question. You see the whole text first and choose where
  it is saved; the app never sends it. No key presses, serial numbers or Claude content are in it; names, the computer's
  names and e-mail addresses are taken out.
- **A small local log**, always on: `~/Library/Logs/OpenOrbital/OpenOrbital.log`, at most about 1 MB (**Help › Show Log in
  Finder**).
- **The key log has a switch**: Settings › General › Troubleshooting. Off by default.
- **AI assistants** you let in can read the same report (`get_diagnostics`).
- **A note shows on every screen of the device**, for 3 seconds, also on screens without a status tile.

### Formats

No file format, protocol or stored setting changed: files and settings of 0.9.0 work as they are, and the other way round.

## 0.9.0 — 2026-12-20

The first public release, a public beta: feature-complete, with the file formats, protocols and stored identifiers frozen
from this version on. 1.0.0 follows after the first outside feedback.

- **SolidCraft starts at 1.5×** on every SpaceMouse while neither SolidCraft nor Any Application has a speed set
  (1× felt sluggish); apps that receive the cap's movement keep 1×, and a stored speed always wins.
- **The disk image ships the System Settings pane**, with a short note on how to install it. Only the Moon Excavator
  demo ships; the Robot Arm demo is gone.

Work that is built and tested but not released. **Nothing from stage B has been tried by a person on a real
device or in a real Finder yet**: the checks run in tests, and the windows and the file handling are not checked on
a device.

### Settings: each app has its own Screen, Keys, Special and Cap

- **The device bar is Device | Apps | Tools.** Screen, Keys, Special and Cap moved under each app: Settings › the
  device › Apps › an app has its own bar, **Overview | Screen | Keys | Special | Cap**, and **Any Application** (first
  on the Apps list, under "For every app") holds the same four for every app. Each segment says in one line whose part
  it is and how to change that. An app's name is a pop-up that switches app and keeps the segment. Apps with modes
  choose the mode with **Mode:** on Screen and Keys. A tab you left open on Screen, Keys, Special or Cap opens Apps on
  that segment.
- **The cap per app.** An app's Cap says what the cap does there (from its recipe): SolidCraft's navigation and axes,
  an app's stream axes and "Also in the background", tilt scrolling in Claude, or nothing. **Customise for X** gives an
  app its own overall speed (or, in Claude, scroll direction); **Use Any Application's** takes it back. The overall
  speed now also scales apps that receive the cap's movement (nothing changes at 1×). New stored settings:
  `device.<device>.app.<bundle>.capSpeed` and `.scrollInverted`.
- **Special actions per app.** An app can switch one of Any Application's pairs off for itself, or have pairs of its
  own: `special.<device>.pair.<first>.<second>.app.<bundle>` (an added device's `device.<device>.pair.….app.<bundle>`).
- An app whose recipe is off stays on the list with its settings ("Recipe off"). The SpaceMouse Wireless keeps its Cap
  tab, now with **Configure:** to choose Any Application or SolidCraft; the CadMouse is unchanged.
- Your settings stay as they were: what you set before is Any Application's. Decisions taken for the owner, each
  reversible, are in `docs/history/PLAN-app-layouts.md` ("An app's own bar"). Not yet clicked through by a person, and the
  per-app speed, direction and pairs were not tried on a device.

### Device safety (release review)

- **The hand-back always happens:** quitting during a mode switch waits for it and starts `3DconnexionHelper` again;
  after a crash, a Force Quit or a `kill -9` a watchdog and the next launch start it again; a closed terminal (SIGHUP)
  and SIGQUIT quit the normal way. On a Mac without 3DxWare nothing waits for a helper that isn't there, and choosing
  own screen mode with no SpaceMouse Enterprise plugged in no longer quits the helper. `scripts/install.sh` waits up to
  20 seconds for the running copy to hand back.
- **An unplugged SpaceMouse Enterprise ends own screen mode at once** and hands back; a frame that did not reach the
  screen is written again. After a failed write the screen's USB pipe is reset before the next frame (to be tried on the
  device).
- **Two Enterprises:** screen, keys, cap, LEDs and the hold all go to the same one; a second one is never held.
- **The view bridge runs only while the SpaceMouse is really held**; the menu and the settings say when it could not be.
- **The SpaceMouse Wireless's receiver** is never held when the interface it would hold reads as a mouse, keyboard or
  touch surface, and the menu says when it could not be held or is not ready ("unplug it and plug it in again").
- 3DxWare mode keeps the previous command list alive until the new one is published.

### Dutch

- **Open Orbital in Dutch.** Every text of the app, its settings and the device's screen, and the names in the six
  built-in recipes. It shows when Dutch comes before English in macOS's languages. A first version: the words "kap"
  (cap), "Elke app" (Any Application) and "Terugvaloptie" (Fallback) are still to be confirmed.
### Devices

- **The SpaceMouse Enterprise and the SpaceMouse Wireless are read as their recipes describe them**, with the same keys
  and cap movement as before. Not yet tried on the devices.
- **A device recipe from a file adds a device**, after the same review sheet as any recipe. Open Orbital only listens to
  it, next to macOS and other programs, and checks every part of the device first: one with a keyboard, a mouse, a touch
  surface or a security key in it is never opened. It works in both modes, also without a SpaceMouse Enterprise or
  3DxWare. Not yet tried on a device.
- **One settings page for every device**, made from what the device has. An added device gets its keys on its own drawing,
  per app, its special actions, and its cap's axes, speed and scroll direction.

### SolidCraft's modes

- **The device can follow SolidCraft's mode** (sketch, Sheet Metal, a drawing…) and draws keys grey whose command can't start
  now. It needs a SolidCraft that says where you are: their pull request 32045, not in a release yet. With today's SolidCraft
  nothing changes.

### Recipes you add

- **Add an app or an icon set from a file.** Double-click a `.openorbital-recipe` file, drop it on the settings
  window or the menu-bar icon, use **Add Recipe…**, or put it in the Recipes folder
  (`~/Library/Application Support/OpenOrbital/Recipes/`, open it with **Show Recipes Folder**). A file in the folder
  only waits: it does nothing until you approve it, and the app never opens a sheet by itself for it. The menu-bar icon
  shows a dot while a file waits.
- **It works without a restart.** The folder is watched. An added app recipe's commands run on the keys, and its
  blocks show one key per command. When the app a key sends to is not running, the screen names the app.
  SolidCraft's tool keys and blocks come from its recipe now; they look and work as before.
- **Update, switch off, remove.** A changed file of an approved recipe waits as an update, and the approved version
  keeps running. A recipe can be switched off and back on. Removing one moves its file to the Trash and keeps a
  note, so a key that needs it says which recipe it needs. A file you delete by hand stops its recipe at once;
  **Put Back** brings it back.
- **A file is checked first.** Size, text, every value and every action, with a sentence that says why when it is
  refused. A recipe cannot take a name that belongs to the app (`openorbital.…` ids; the module names `action`,
  `built`, `openorbital`, `claude`, `music`, `solidcraft`).
- `OpenOrbital --validate-recipe <file>…` checks files and prints the sensitive points; `OpenOrbital --version`
  names the build.

### The review sheet

- Shows what a recipe, an icon set, a screen file or a backup is and does, before anything takes effect. **Every
  sentence is the app's. Text from the file appears only in quotes, after an app word.**
- **What needs your attention comes first.** In red: keystrokes that can run commands (to a terminal, a security app,
  a remote-control app, a delete shortcut to Finder, or the keys that paste and press Return in one such app
  together). In orange: a keystroke to another app, a link, an app opened, a system action, a built-in part used, an
  icon set that takes a prefix already in use. The list of risky apps is short and is only a warning.
- **No default button when something needs attention.** The button that approves works 1 second after the sheet
  appears, 2 seconds with a red row. Escape always cancels. Buttons: Add Recipe / Cancel, Update / Keep Current
  Version, Replace / Cancel, Import / Cancel.
- Several files queue ("1 of 3"). An update shows what changed.

### The General page

- A new first page in the settings window and the System Settings pane. **Recipes**: waiting for you, added,
  built in, and problems, each with its buttons (switch, remove, Put Back, Review…). **Backup**: Export Everything…,
  Import…, Automatic Backups…. **Start at Login** (also still in the menu).
- The pane lists and switches recipes only. Adding, reviewing, removing and importing open the app.
- **Language** follows macOS or your choice. **Let AI assistants help** (off until you turn it on) lets the assistant helper
  reach the running app.

### Languages

- **Every text goes through one lookup**, with English when a translation is missing. A language is a file: put a
  language file in the Recipes folder, approve it, and choose it under General › Language. No restart; the device's
  keys change at once ([guide](docs/recipes/language.md)).
- **An app recipe can bring its own translations** (`translations`, as device recipes do). A separate language file
  for the recipe wins over it. The review sheet lists the languages and quotes every text of the one you read beside
  the text it replaces.
- **A language file from outside never words the app's sheets, warnings and confirmations.** They keep the app's own
  languages. Its sheet shows every text beside the one it replaces, and an update shows the old words too.
- An icon set's search words in your language are found in the icon picker.
- On the device: long labels shrink to fit their key, and "Hand back", "Lock Mac" and "Sleep display" are short
  names for a key. A text with a count has its singular ("1 block", not "1 blocks").
- The labels 3DxWare shows in 3DxWare mode stay English.
- For translators: `scripts/dev/snapshot-all.py` draws the screens in any language and lists which text is on which
  picture.

### Icon sets

- A recipe of kind `icons` adds icons for keys and blocks. They are named `<prefix>.<name>` (for example
  `cad.fillet`) and appear in the icon picker in their own section, with the set's name and licence. They can be
  used in your blocks and in app recipes' commands.
- A set is only pictures. It has no action and no link. Its paths are read by the app's own checker, limited in size,
  drawn inside the icon's square, and a redraw makes at most three new pictures, so a large set cannot slow the
  screen.

### Backup, import and undo

- **Export Everything…** writes one file (`.openorbital-backup`) with your settings, screens, built blocks, added
  recipes and Claude shortcut changes. **Import…** shows what is in it, with a tick box per group (general settings,
  each device, blocks you built, each recipe, Claude shortcuts), and changes nothing until you press Import.
- **An import never approves a recipe**: each one goes to the review sheet. **It never removes a setting** that the
  backup does not have. A backup from someone else is checked like a recipe; a recipe inside that fails the check
  refuses the whole file.
- **Automatic backups** are made before an import, a recipe's removal and update, and a format conversion. The ten
  newest are kept (`Automatic Backups…`, **Restore…**). **Undo Import** puts back only what that import wrote, also after
  a restart. If no backup can be made first, nothing is imported.
- An older Open Orbital that finds settings saved by a newer one reads them and writes nothing, and says so.

### A screen per mode (developer preview)

- A screen file or a stored screen can belong to a mode (`context`) of an app. The device shows the screen of the app's
  current mode, then the app's own screen, then Any Application's. Only a developer command sets the mode
  (`OpenOrbital --set-context <bundle id> <id>…`). In the Configure picker an app with modes has a second level: one entry per mode, a mode without its own screen
  shows the app's screen dimmed with a button to make a copy, and a mode's screen can be removed. Five SolidCraft modes
  are named (Model, Sketch, Sheet Metal, Assemble, Inspect); an app without modes looks as before.

### Safety

- Screen files (`.openorbital-layout`) are checked like recipes when you open them: 256 KB, the text rule, only the
  allowed actions, links in ASCII. Screens already in your settings are never refused; a key whose action breaks the
  rules shows as unavailable and does nothing.
- The text rule, the folder reads (no links followed, size and count limits) and the backup reader (size, depth, no
  key named twice) are described in `SECURITY.md`, with each claim, its code and its test.
- **Open a Screen File…** in the Screen settings shows the review sheet too ("Use this screen?", Replace / Cancel),
  like a file from Finder or a drop. The file replaces the app or mode you were configuring, and the sheet names it;
  nothing changes before Replace. (It used to open a checked file at once, without the sheet.) The System Settings
  pane no longer shows the button: the pane never receives a file; use the app's settings window.
- A helper for AI assistants (MCP), `OpenOrbital.app/Contents/Helpers/openorbital-mcp`: Claude Code, Claude Desktop,
  Cursor, VS Code, Gemini CLI, Codex CLI and Grok Build CLI can start it. An assistant can read the recipe formats,
  check a recipe or a layout with Open Orbital's own validator and find icons. It cannot install, change or press
  anything. With **Let AI assistants help** on, it can also see your recipes and screens and propose one for you to approve. Setup: `docs/recipes/mcp.md`. The chat apps of ChatGPT, Grok and
  Gemini cannot use it.
- **An AI assistant can learn a device's keys with you** (`watch_device`). It only asks: a line in the menu opens a window
  with its name and reason in quotes; you pick the device and click Allow for 10 Minutes. It then sees which bytes change
  when you press a key, never a keyboard or a mouse, and the device's keys do nothing else meanwhile. Stop, the window,
  time, unplugging, sleep and locking end it. Never while "Add a Device…" listens. Not yet tried on a device.
- **An AI assistant can read an app's menu shortcuts** (`read_app_menus`) after you saw the exact list and sent it, once per
  request: only items with a shortcut, never the Window or Help menu, Services, recent files or history. Not yet tried with
  a real app.
- For contributors: `CONTRIBUTING.md`, `SECURITY.md`, a code of conduct, issue templates and workflows; the app
  builds without the 3DxWare driver only with `OPENORBITAL_NO_NAVLIB=1`, and a release refuses that build.

### Motion stream (stage F)

- **An app on this Mac can receive the cap's movement and your keys from Open Orbital**, in own screen mode, over a socket in
  your user folder (`docs/motion-stream.md`, with a Python example). The app in front gets the cap; **Also in the
  background** is a switch per app. It takes the movement of every device the app reads. Not yet tried on a device.
- **A program no recipe vouches for asks first.** A window shows its name and path; the programs you allowed are listed in
  Settings › General, with **Remove**.
- **Live blocks** show the title, line, number and bar their app sends, and "–" when it is not connected. The app can say
  which **mode** it is in, and the device shows the screen you made for that mode.
- **SolidCraft** can use the same socket with today's messages. The port 8765 stays as it was, behind a new switch that is on:
  **Also for older versions of SolidCraft**.
- The names of SolidCraft's modes moved from the app's code to its recipe. Screens you made for a mode keep working.
- **Robot Arm demo:** speaks the motion stream; its recipe is format version 2. Tilting the cap forward and to the right now
  moves the arm as its guide says (both were the wrong way round).
- New stored settings: `navBridgePort`; `stream.approved` and `stream.app.<app>.background`, which are never in a backup.
- **Motion stream version 2:** an app that asks (`"stream":2`, `want.devices`) gets each device's cap on its own, each motion
  message naming its device, and the list of devices in its hello. Version 1 apps get exactly what they got before, except
  that the version error now says `"max":2`. Not yet tried on a device.
- **One file for all of an app's screens:** a screen file of format version 2 holds the app's own screen and one per mode,
  on one review sheet that names each screen and whether it replaces yours, with every changed key spelled out as for one
  screen and the warnings worked out for the whole file (a chain of keys across screens stays red), added all together;
  **Save All Its Screens…** writes one (at most 33 screens). Schema `layout-2.schema.json`; version 1 files are read as before.
- **A tone and an icon for a live block:** with stream version 2 a `show` may say `tone` (`neutral`, `go`, `warn`, `alert`,
  `gold`: fixed colours for the bar and the title) and `icon` (an icon you have installed, drawn before the title). A
  version 1 app's block looks as before, except that a one-key live block with a number and no line now draws the number large (for every app).
- **The stream says what it refused:** a version 2 app hears, once per distinct refusal and 16 times at most, which of its
  lines was refused and why (`{"t":"refused",…}`: a block the installed recipe lacks, a mode it does not list, a missing
  grant, a bad field), and the `bye` of the limit names the last code. Before, it only heard `limit`. Version 1 apps get
  nothing new.
- **A pulsing tile:** a built block's `tile.pulse` (and the editor's **Pulse** switch) makes its tile breathe slowly, at most
  two a screen (a saved file keeps only those two), 2.5 screen frames a second while it shows; with Reduce motion it stays
  bright and still.
- **A built block whose command its app reports as unavailable is drawn grey**, like a recipe's key. None of these four has
  been seen on the device's panel yet.

- **App recipe format version 2** for an app that will receive the cap's movement over Open Orbital's motion stream:
  `motion`, `run: "stream"`, `live` blocks and `contexts` (the app's modes, offered in Configure). The review sheet says
  what the app receives, and warns when it asks for movement while another app is in front. Version 1 recipes load as
  before. Schema `recipe-app-2.schema.json`, guide `app.md`.
- The stream's messages, limits and axis table exist as tested code (`Tests/Fixtures/stream/1/`). New stored setting:
  `device.<device>.app.<app>.streamAxes`.
- **Cap tab:** when the program on the SolidCraft bridge calls itself something else than SolidCraft, or gives no
  name, the status says so.
- A recipe, screen file or backup in UTF-16 or UTF-32 is refused as "not UTF-8". (It could slip past the nesting limit.)

### Earlier in this version (stages 1 to A)

- **A new menu-bar menu.** It no longer reads as a Claude app: a status line (the device with the screen and the
  mode), **Screen** (Follows the Apps, or a V key's screen, with its key; own mode), **Lock to *app*** / **Unlock
  from *app*** (the Lock key's job, the rotation lock while SolidCraft has the cap; own mode), **Mode**, one line per
  connected device with its battery or connection, its quick switches and **Settings…** (opens that device's page),
  and one line per app with quick switches (Claude: Chats on the Keys, the usage limit, Pulse the Ring). A recipe
  that is switched off has no line. The CadMouse's scrolling style is only in Settings now. The items use Title Case.
  The menu is a tested model (`StatusMenu`); its screen and lock items go through the keys' own paths.

- **The SolidCraft bridge is hardened (stage A6).** Port, messages and SolidCraft's side are unchanged. The bridge on
  `127.0.0.1:8765` accepts only programs of your own user account (read from macOS's table of TCP connections) and
  counts a program as a client only once it sends a bridge hello; an HTTP request, noise, a line over 4,096 bytes or
  5 seconds of silence close the connection. At most four connections (a newcomer replaces the oldest that has not said
  hello, or else the oldest); a client that stops reading is dropped once 64 kB wait for it. The user check runs off
  the main thread. SolidCraft's rotation lock lights the Lock LED only while SolidCraft has the cap. **Changed:** the cap, the view keys and the Lock key go to SolidCraft only while SolidCraft has
  the cap (in front, locked into, or the cap kept on it), for the Enterprise and the SpaceMouse Wireless; before, any
  connected program took them in every app. Use **Keep the cap on SolidCraft** (Settings › Apps › SolidCraft) to drive it from behind
  another window.

- **Recipe checks (stage A6).** The text rule also refuses invisible format characters and line and paragraph
  separators (U+00AD, U+200B, U+FEFF, U+2028, U+2029, …), keeping U+200C and U+200D for Persian and the Indic scripts.
  A refusal quotes at most 40 characters of the file, cleaned, and carries a stable code and the field path. Numbers
  must be written as integers (`10`, not `10.0`). A device `match` with `usage` needs `usagePage`, page `0x0001` needs
  a `usage`, page `0x000D` (pens, touch) is refused, a recipe with `input` names its usage page (unless a built-in
  driver reads the device), and a recipe for a pointer driver can't describe its input.

- **Fixes after the A2 review.** CadMouse scrolling starts once Accessibility is granted after launch (it is retried
  every 2 seconds). Own mode that ends because the Enterprise's recipe was switched off saves 3DxWare mode as the
  chosen mode. In 3DxWare mode, switching the Enterprise's recipe off releases the lock and closes the session. The
  CadMouse menu items are hidden while its recipe is off.

- **Devices as recipes (stage A2).** The SpaceMouse Enterprise, the CadMouse Pro Wireless and the SpaceMouse Wireless
  are now device recipes (`Resources/Recipes/openorbital.{spacemouse-enterprise,cadmouse-pro-wireless,spacemouse-wireless}`):
  ids, keys, screen, cap, default pairs, how their reports are read, and the drawings in the settings. Key names, the
  device list and the drawings come from them; the drivers stay core code and read their ids from one table. Each
  device page's Device tab has a switch for its recipe (in `recipes.off`): off, Open Orbital leaves that device alone
  (no own mode for the Enterprise, which hands back to 3DxWare; no lights; no CadMouse buttons or scrolling; no
  receiver). With every recipe on, nothing changes.

- **Recipes (open platform, stage A1).** What the app knows about Claude, Music and SolidCraft now comes from three
  app recipes (`Resources/Recipes/*.openorbital-recipe`, format version 1) read through one validator into a
  registry. No change in behaviour: the same command ids, blocks and screens.
- **Built-in apps can be switched off (stage A4).** Settings › Apps has a switch for Claude, Music and SolidCraft
  (stored in `recipes.off`). Off takes effect at once: its screen, commands, blocks, menu items, setup steps and live
  parts (Claude's chats, usage and hooks; SolidCraft's bridge; 3DxWare mode for Claude) stop. Keys that use it stay
  stored, show as unavailable on the device and in the settings, and work again when it is back on.
- **V1, V2 and V3 show the screen you choose (stage A3).** Settings › Apps › Layers over all apps has a picker per key:
  any loaded app's screen, or nothing (stored in `layout.<device>._screenKeys`). By default each app's recipe names its
  key: V1 Claude and V2 Music, as before. Claude's and Music's default screens come from their providers.
- **Block editor and icon library (stage 4b, waiting for the device test).** Build your own blocks for the
  SpaceMouse Enterprise's screen (icon, text, tile, what a press does, pressed and active looks) with a preview
  drawn by the device's own code; place blocks from a library by clicking or dragging, in the sizes they come in.
  About 1,860 Lucide line icons (1.50.0, ISC; no brand logos), searchable by name and other words; Lucide's licence
  is in the new About window. SolidCraft keys and blocks (views, fit, rotation lock, tools). Screens can be saved to
  and opened from a `.openorbital-layout` file, with the blocks they use.
- **Settings for apps, screens and keys (stage 4, waiting for the device test).** SpaceMouse Enterprise
  settings get Apps, Screen, Keys and Special tabs, in the window and the System Settings pane: add any
  app, build its screen and side keys from a menu of actions (module commands, live tiles, recorded
  keystrokes, media keys, open an app or link, show a screen, lock the Mac), label keys, pin keys over
  every app, set how each app pulls the device (magnetic, on request, jump when a chat waits, keep a
  part on it), and add or switch off special actions. The LED-pulse switch moved to Claude's page.
- **Special actions (stage 3b, waiting for the device test).** Hold one key and press another to run an action in
  every app: hold Shift or Fit and press Lock to lock the Mac (posts ⌃⌘Q; needs Accessibility). Keys that start no
  pair act at once; Shift and Fit now act on release. Own mode also reads the keys' second report (report 3).
- **Focus modes (stage 3, waiting for the device test).** The screen, side keys and cap can follow the apps:
  magnetic apps switch to their layout, apps on request only when chosen, apps without a layout change nothing.
  Lock works for any app and can pin single parts; the cap can stay on SolidCraft while the display follows
  Claude; attention snap jumps to a waiting Claude chat and back (off by default).
- **Layouts (stage 2).** Screens and keys are drawn and run from layouts; layouts are stored per device and app
  (`layout.*`), with pinned blocks and every action kind (command, keystroke, media key, open, show a layer).
  Settings from 0.1.0 are moved over once.
- **Modules (stage 1).** Claude, Apple Music and SolidCraft are modules of their own.
- Cap axes are stored per app; the lock LED stays on with SolidCraft's rotation lock.
- Apple Music: progress bar back; covers of streamed tracks from Apple's iTunes Search when Music shares none.
- Claude usage reads the Claude app's new wording ("of 5-hour limit").
- SpaceMouse Wireless (USB receiver) drives SolidCraft's navigation bridge in own screen mode.
- CadMouse Pro Wireless: smooth scrolling, button actions and settings; a System Settings pane; device pictures.
- SolidCraft's view is driven through its navigation bridge; the devices are blocked while the Mac is locked.

### Formats

Every format fact a recipe writer or a later version needs. Guides: `docs/recipes/`. Schemas: `Schemas/`. The exact
rules: `docs/history/PLAN-open-platform.md`, "Stage A contract" and "Stage B contract".

- **Versions:** recipe 1 (an app recipe also 2), screen file (layout) 1 and 2 (every screen of one app, 2026-12-20), backup 1,
  stored settings 1, motion stream 1 and 2. A newer number in a file is refused with
  "update Open Orbital". A field in a released format is never renamed or given a new meaning.
- **Text rule (all files):** no control, invisible format, line separator or paragraph separator character (U+200C and
  U+200D allowed); no variation selectors (except emoji ones) or invisible fillers. Too long is refused, never cut.
  Whole numbers are written as integers (`1`, not `1.0`). A refusal quotes at most 40 cleaned characters, with a stable
  code and the field path.
- **Links (recipes and screens):** printable ASCII, the scheme in lower case, no backslash, a host, no user information.
  Recipes take `https` links and bundle ids. Screens also take `http` and `mailto` (one address, none of `? & , ; /`).
- **Recipe kind `app`:** the command `icon` is a built-in name or `<prefix>.<name>` of an icon set
  (`^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`). The module names `action` and `built` are reserved, and for an added
  recipe also `openorbital`, `claude`, `music` and `solidcraft`. Ids starting with `openorbital.` are for built-in
  recipes. Schema `Schemas/recipe-app-1.schema.json`, guide `app.md`.
- **Recipe kind `icons`, version 1** (new): a licence is required; a `prefix` (not `lucide`, `openorbital`, `line`,
  `letters`, `none`, and not another loaded set's); 1 to 2,000 icons of 1 to 16 paths on a 24 grid; a path of 4,000
  characters, 300 values and 11 sub-paths at most; an icon of 1,200 values, 27 sub-paths and 3 point-only sub-paths at
  most; 400,000 values in a set; numbers within ±96 (arc rotation ±360) and every point within ±96 after relative moves;
  `filled` names paths by index; `tags` and `translations` for search words. Schema `recipe-icons-1.schema.json`,
  guide `icons.md`.
- **Recipe kind `device`, version 1:** both Apple vendor ids are refused; report id 0 only alone; `full` is
  1–999,999,999; a `match` with `usage` needs `usagePage`, page `0x0001` needs a `usage`, page `0x000D` is refused, and a
  recipe for a pointer driver can't describe its input. Stored
  names unchanged: every `settingsKey`, key id and settings key. `ui.device` stores the device's settings key and still
  reads the old `cadMouse`, `enterprise`, `wireless`. Schema `recipe-device-1.schema.json`, guide `device.md`.
- **Screen file `.openorbital-layout`, version 1** (new checks; no released version wrote them): at most 256 KB, 64
  blocks, 128 side keys, 200 built blocks; the field is `version`; `device` is required and must be the device it is
  opened onto; `context` only with `app`; key numbers 1 to 12, no key twice in the file; a block's `actions` and
  `labels` name only its own keys; `built` is required with kind `built` and refused with any other; built-block
  numbers out of range are refused. Unknown commands, screens and block kinds load and show as unavailable. Schema
  `layout-1.schema.json`, guide `screen.md`.
- **Backup `.openorbital-backup`, version 1** (new): at most 32 MB, 32 levels deep, 5,000 settings, 64 recipes; only
  keys from the app's list of stored settings; recipes as their exact text with a SHA-256 hash; no object names a key
  twice; a refused recipe, a hash mismatch, a repeated id or an id that differs from the one inside refuses the whole
  file; `recipes.approved` and `backups.own` are never in it; `settings.formatVersion` is written but never imported.
  Schema `backup-1.schema.json`, page `backup.md`.
- **Undo record** `<backup name>.openorbital-undo` (format `openorbital.undo`, version 1): a binary property list that
  the app writes next to a "before import" backup and only the app reads. Not for hand-writing.
- **Folders** under `~/Library/Application Support/OpenOrbital/`: `Recipes/` (yours, watched, at most 500 files, 2 MB
  each, not subfolders), `Approved/` (the app's copy of each approved file, named `<id>.openorbital-recipe`), `Backups/`
  (automatic backups, named like `2026-12-13 14.05.22 before import.openorbital-backup`).
- **Stored settings added:** `settings.formatVersion`, `recipes.approved` (id → hash, date, source), `recipes.removed`
  (a note of what a removed recipe provided; at most 100), `backups.own` (the app's record of its own backups; at
  most 64), and `layout.<device>.<app>@<context>` for a screen of an app's mode (stored without an `id` field). The
  settings are one list in code (`StoredKeys`); an upgrade fixture of 0.1.0 is tested.
- **Files the app takes:** `.openorbital-recipe` (`com.kdrtt.openorbital.recipe`), `.openorbital-layout`
  (`com.kdrtt.openorbital.layout`), `.openorbital-backup` (`com.kdrtt.openorbital.backup`), each a kind of JSON text.
  Notices between the app and the pane: `com.kdrtt.openorbital.recipesChanged` and `com.kdrtt.openorbital.showRecipes`.

## 0.1.0 — 2026-11-09

- First version under the name Open Orbital: own screen mode (Claude and Apple Music screens on the SpaceMouse
  Enterprise display) and 3DxWare mode (Claude's commands through the vendor driver while Claude is in front).
