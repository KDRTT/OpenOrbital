# Security

Open Orbital is an independent project. It is not affiliated with Anthropic, 3Dconnexion or Apple.

This file says how to report a vulnerability, and what the app does and does not protect you from. It marks
every protection with one of three words:

- **built, with a test**: the code exists and a test checks it. The table at the end names both.
- **built, code only**: the code exists and nothing tests it (the table says so).
- **designed, not built**: it is written down in `docs/` but the code does not exist yet.

If a line here is not true, that is a bug in this file: please report it.

**Nothing in stage B has been tried by a person on the real device or in a real Finder.** The tests run the
checks, the review sheet's model and the file handling without a screen or a device. Where a protection depends
on how a window or a file drop behaves on a real Mac, this file says "not checked on a device".

*Status words checked against the code on 2026-12-16. The maintainer re-checks them at each release; the table at
the end says where each claim lives.*

## How to report a vulnerability

**Do not open a public issue for a security problem.**

Report it privately through GitHub's private vulnerability reporting on this repository: open the Security tab and choose
"Report a vulnerability".

Please say:

- what you found and what it lets someone do;
- the steps to repeat it, and the version of Open Orbital and of macOS;
- whether you have told anyone else.

The maintainer works on this alone and in spare time. Expect an answer in about a week, not in a day. Please
give a reasonable time to fix it before you make it public. We will say thank you in the release notes if you
want, and we will not if you prefer not.

## What counts as a vulnerability

Yes, report these:

- A recipe, layout, backup or other file that makes the app do something a recipe must never do: run code, read
  or write a file, use the network, send something to a device, or take effect without the user's approval.
- A way to make the validator accept a file it should refuse, or to crash or hang the app with a file.
- A way for another program, user account or web page to use the app's permissions (Accessibility, the device) or
  to read what the app shows (chat titles, what is playing).
- A way to make the app leave a device unusable, or not hand it back to the 3Dconnexion helper.
- Anything that exposes a secret or personal data. (The app reads nothing from the Keychain and keeps no account.)

Not vulnerabilities (open a normal issue):

- A recipe that is valid but silly, or whose labels you dislike.
- Something a program can already do because it runs as you (see the threat model below).
- A bug in 3DxWare, in macOS or in another app.

## The threat model in plain words

### What a recipe can and cannot do

A recipe is **data, never code**. *Built, with a test.* The format has no field for a script, a shell command,
AppleScript, a file, a network address or a device command. A recipe can only choose from actions the app
already has: one keystroke (never typed text), a media key, opening an app by its bundle id or an `https` link, a
few system actions, the commands of a part built into the app, and showing a screen. Anything that needs code
(live data, writing to a screen or lights, pointer devices) stays in the app and goes through code review on GitHub.

Every recipe passes the same validator (`RecipeValidator`), whatever way it arrives: a file, a backup, the app's
own bundle. *Built, with a test.* It checks, in order: size (2 MB at most), UTF-8, nesting depth (16 at most),
JSON shape, the header, then every value (id patterns, text length, lists with a maximum length, whole numbers
written as integers, no control, invisible-format or line-break characters). A refusal quotes at most 40 cleaned
characters of the file. Unknown fields are ignored. A recipe cannot take an id that starts with `openorbital.`, and
an added recipe cannot take the module name of a part that belongs to the app (`action`, `built`, `openorbital`,
`claude`, `music`, `solidcraft`). An added recipe that names one of the three built-in providers gets a line on
the review sheet, and reaches only the verbs that part offers to other recipes.

**An app recipe** can put keystrokes, links and system actions on keys. That is why it needs your approval.
**An icon set** can only change pictures: it has no action, no link and no command, so it has no sensitive
point. **A device recipe** describes how to read a device (which byte is which key) and can never send anything
to a device. *Built, with a test:* the validator refuses a recipe that would read a keyboard, keypad, mouse or
pen or touch interface, an Apple device, or a wildcard device. *Built, with a test:* the app reads an
added device only after you approved its recipe, and only listens: shared with other programs, never taken for
itself, never written to. Right before it opens the device it checks **every** interface of it, by its report
descriptor. One keyboard, keypad, mouse, pointer, wheel, pen, touch surface or security key refuses the whole device.
While the Mac is locked nothing gets through. *Not yet tried on a real device.*

### An icon set

A set is a list of pictures written as path text. *Built, with a test.* The app reads each path with its own
small checker before anything draws it, and never gives it to a web view or to any other program. The checker
allows only the move, line, curve and arc commands and numbers. It limits the size of everything: 16 paths in an
icon, 300 values in a path, 1,200 values in an icon, 11 sub-paths in a path, 27 in an icon, at most 3 that draw
only a point, 2,000 icons and 400,000 values in a set, and every point must stay inside four times the icon grid.
A picture is drawn into its own square and cannot reach a neighbour. A set makes at most three new pictures in
one redraw of the device screen, so a hostile set cannot make the screen stop; the rest appear in the next
redraws. A set cannot take a prefix of the built-in icons (`lucide`, `line`, `letters`, `none`, `openorbital`)
or the prefix of another loaded set. If it takes a prefix that your blocks already use, the sheet says so.
What stays possible: a set can draw a misleading picture on a key. Its licence and author are quoted on the
sheet, and nothing checks them.

### A language file, and the translations inside a recipe

A language file holds texts and nothing else: no action, no link, no file name, no command. *Built, with a test.* It
passes the same validator. A text with a control, invisible-format or direction character is refused, and so is
markup. A placeholder must have the name the English has; there are no format strings, so a wrong one cannot crash the
app. A file for one recipe can change only that recipe's texts, each within its field's length; it can never reach a
text of the app or of another recipe. Like every recipe it waits in the folder until you approve it. Remove it or
switch it off, and the English is back at once.

**An added file never words a sheet, a warning or a confirmation.** *Built, with a test.* A language file for Open Orbital
itself (`translates: "core"`) could otherwise reword a warning, or swap "Add Recipe" and "Cancel" on the sheet of the
next file. The texts of the review sheet, the import sheet, backups and undo, the recipes list and its removal, every
confirmation, the refusals, the setup guide and the shared buttons come only from a language that ships in the app, or
the English; so does the sheets' direction. The rule is one list of keys (`GuardedTexts`), applied when a file is
installed, so no screen can forget it. An assistant's proposal will use the same sheet. Nobody can add a file for the
app's own English. A core file, and a file for a built-in recipe,
is a point that needs attention: the sheet has no default button. The buttons in the settings that delete, reset, replace
or import, the words about access and drivers, and the device's own notes are guarded too.

**What a sheet shows of a language file.** *Built, with a test.* For one recipe: every text beside the one it replaces,
so a file that swaps "Grip" and "Release" shows it. For the app itself: the same, in a list to open, because it has
hundreds. An update shows the new and the old words. The sheet of a recipe lists the words that language files already
change, also when the language file came first. Nothing in these lists is cut.

An app or device recipe can bring `translations` of its own names and labels. *Built, with a test.* They pass the rules
of the text they replace, and the sheet lists them in the same way: every text in place for the language you use, the
other languages in a list to open. So a later change of language never shows a word the sheet did not let you read.

**What stays possible.** An added core file can give a *menu item or a setting* a misleading name ("Quit" for another
item), once you approved it. It cannot make a key do anything, hide a warning or reword one. Text on the General page
that is file text is quoted; a built-in recipe is listed there by the name the app gives it. A translated recipe name or
key label you approved shows on the device and in the settings without quotes. The languages in the app are read by a
person before they ship.

### A screen file

A `.openorbital-layout` file holds one screen and the side keys for one app. It can put the same actions on keys
as a recipe, so it passes the same kind of checks (`LayoutValidator`): 256 KB at most, the text rule, a closed
list of action forms, whole numbers, links in ASCII with a host and without user information. *Built, with a
test.* It cannot name a file, a script or a device command. It can name a command or a screen that no loaded
recipe has; that key then shows as unavailable and does nothing. Screens already stored in your settings are
never refused (you would lose your own screens), but an action in them that a file could not hold is shown as
unavailable and is never run. *Built, with a test.*

A screen file always shows the review sheet ("Use this screen?", Replace / Cancel), however it arrives: from Finder,
by a drop, or through the **Open a Screen File…** button in the settings. The button hands the chosen file to the same
reader and sheet as a dropped file; the only difference is the screen it replaces: the app or mode the user was
configuring, which the sheet names ("Replace Safari's screen on SpaceMouse Enterprise?", or "Replace SolidCraft's
Sketch screen on …" for a mode), instead of the app the file names. One function puts a screen file into the settings
(`SettingsStore.importApprovedLayout`); it takes only an approved file, which the arrivals make after Replace.
*Built, with a test.* (Until stage C the button opened a checked file at once, without the sheet; that gap is
closed.)

### What the review sheet protects against, and what it does not

*Built, with a test. Not checked on a device.*

When a recipe, a screen file or a backup comes from outside, the app shows a **review sheet**: what it is, what
it adds, and the points that need your attention first. The rules of the sheet:

- **The app writes every sentence. A file's text is always quoted.** A name, a label, an author or a link from a
  file appears only inside quotes, in a different colour, after words of the app, cut at 40 characters. It never
  starts a line and never stands alone. It is drawn as plain text, with no Markdown and no link detection, and
  right-to-left text is isolated so that it cannot reorder the app's words. A file cannot write a warning mark,
  a button or a sentence of its own. The model of the sheet is tested with hostile files; that the window
  draws every value this way is *built, code only*.
- **Points that need attention come first**, in two colours. Red: keystrokes that can run commands (see the risky
  targets below). Orange: a keystroke to another named app, a link, an app opened, a system action, a built-in
  part used, an icon set that takes a prefix already in use. Grey: a note.
- **No default button when something needs attention.** With any point, Return does nothing: the user must click
  Add Recipe. Escape always cancels. With nothing to report, Add Recipe is the default button.
- **The wait.** The button that approves works only 1 second after the sheet appears, and 2 seconds when there is
  a red row. A double-click or a click already on its way cannot approve. The wait starts again when the window
  becomes the key window again.
- **One sheet per file.** Several files queue ("1 of 3"). A recipe from an AI assistant would use the same sheet
  and a button "Don't Add" instead of "Cancel"; nothing sends such a proposal yet (stage E).
- The sheet shows the exact bytes the app read, once. A file that changes on disk meanwhile changes nothing.

The sheet shows what a recipe is and does. It does not judge it. **It cannot tell you a recipe is safe.** It
protects the user who reads it.

### Approval, and what a program can do

Approving copies the exact bytes you saw into the app's own folder, `Approved/`, and records their SHA-256
hash. *Built, with a test.* An added recipe loads only from there, and only while the bytes still match the hash
and still pass the validator. A copy in the Recipes folder is just a file waiting.

**A program that can only write into the Recipes folder can do nothing that takes effect.** Whatever it
writes, however it names the file, even a copy of an approved recipe with one byte changed, the file waits as
"new" or "update" and is never loaded, drawn or run. The app never opens a sheet by itself for such a file. It
shows one line in the Waiting list. A changed copy of an approved recipe does not replace the approved one: the
approved version keeps running until the user reviews the update. The app reads the folder without following links
and without opening anything that is not a plain file, and refuses folders and files that are too large or too many
(500 entries, 2 MB). This protects against files that arrive by accident or from strangers: a download that lands in
the folder, a synced or restored folder, an unzipped archive, a script that copies "all my recipes".

**A program that runs as you, without a sandbox, can forge an approval.** It can write `Approved/<id>`,
compute the hash and write the approval into the app's preferences, and the app will load the recipe. The app has
no secret to sign with: it reads nothing from the Keychain, and a secret stored as you would be readable by that
same program. That program needs no recipe either. It can write the key settings that put any action on a key,
change the scripts Claude Code runs from the app's folder, or run its own code. So, in one sentence: **the review
protects against files from strangers, not against malware that already runs as you.**

The System Settings pane can list and switch recipes. It never adds, approves or removes one, and never writes the
approvals; the buttons that need the app open the app. *Built, with a test.*

### The risky-targets list is a warning aid

*Built, with a test.* The review sheet knows a short list of apps where one keystroke can run commands, change
security settings, reveal passwords, control another computer or delete files: terminals and editors with a
terminal, password and security apps, remote-control apps, Finder's delete keys, browsers' address bar. A
keystroke to such an app is a red row, and keys that together paste and press Return in one such app are one red
row at the very top. The same keys sent to the app in front give a grey note only. The list is **not a
boundary**. It is short and will miss apps: a terminal that nobody added, a renamed app, an app's own command
field, a bundle id that is wrong. Nothing is refused because of it. The sheet and the user's decision are the
control. Anyone can send a pull request that adds an app.

### Backup, import and undo

A backup file holds your settings, the recipes you added (as their exact text) and your Claude shortcut changes.
*Built, with a test* (screens and sheets: not checked on a device).

- **A backup from a stranger is checked like a recipe.** The app checks its size (32 MB), depth, UTF-8, JSON,
  that no object names a key twice, and its header, before it reads anything else. Each setting must be a key
  on the app's own list of stored settings, with the right type, and passes the same checks as a value the app
  writes. Each screen in it passes the screen-file checks, and each recipe in it passes the recipe validator. **A
  recipe the checks refuse, a recipe whose hash does not fit its text, or an id that is not the id inside the
  recipe refuses the whole backup.** A part that is only newer than this app (a newer recipe, a setting it does
  not know) is left out and counted.
- **An import never approves a recipe.** The recipes in a backup go one by one to the review sheet. Each is added
  only when the user presses Add Recipe on its own sheet. A backup never carries approvals.
- **An import never removes a setting because the backup lacks it.** It replaces the settings the backup has,
  for the groups the user ticked, and keeps the rest. It never changes the list of switched-off recipes, never
  writes a setting that is not on the app's list, and cannot switch on the AI assistant helper.
- **The sheet shows the same points as for a screen file**, for every action in the backup's screens and key
  assignments, and a backup always shows the sheet.
- **Before it writes anything, the app makes an automatic backup** and a record of what the import wrote. If that
  cannot be done, nothing is imported.
- **Undo Import puts back only what that import wrote**, from the record, and nothing else.
- **Only backups the app recorded are its own.** The list of automatic backups is a record the app keeps. A file that
  someone puts in the `Backups/` folder is ignored: it is not listed, counted, restored or deleted.
- A backup holds what you typed (a link on a key, a label). Look at it before you send it to someone.

### The limits that remain

- **The bridge port** (below) stays open to programs of your own user account until SolidCraft uses the socket of stage F.
  It can be switched off.
- **Nothing in stage B has been tried on the real device or in a real Finder.** The checks are tested; the windows,
  the file drop and the folder watching are not checked on a device.
- The app trusts the recipes and language files built into its bundle (`Resources/Recipes/`, `Resources/Languages/`). It finds that folder through
  the app's bundle; in a development run an environment variable can move it. This is not fixed. *Designed, not built.*
- **No signing.** There is no recipe store and no signature on a recipe (decision of 2026-12-13). The review
  sheet is the trust step. A folder of recipes that a person has read before merging them is `Recipes/community/` (*built* as documents and a GitHub check; see "Contributed recipes" below). It is a list, not a signature.

### The bridge port

In own screen mode, with SolidCraft's navigation bridge on, the app listens on `127.0.0.1:8765` (this Mac only).
*Built (task A6):* a connection is accepted only when the system says it belongs to the same user; it counts as a
client only after a JSON "hello" line; a client that does not read is dropped (64 kB limit); at most four
connections; the cap, the view keys and the Lock key go to the bridge only while SolidCraft has the cap.

The port is on by default, because no released SolidCraft uses the motion stream's socket yet. Switch it off with **Also for
older versions of SolidCraft** (the device's Cap tab).

*Known limits while the port is on:*

- A program running as the same user can connect as a client. It then receives the cap's movement and the view
  keys while SolidCraft has the cap, and it can push SolidCraft out by opening four connections (SolidCraft
  reconnects and gets back in).
- The app cannot tell SolidCraft from another program of the same user (TCP gives the user, not the program).
- A web page can see that the port is open, though it gets nothing and is closed at once.
- A program can pose as Open Orbital on that port while the app is not serving.
- Another user account on the same Mac cannot connect, but can delay SolidCraft's connection by keeping the
  user checks busy.

### The motion stream

*Built, with tests; not yet tried on a device.* In own screen mode the app serves a Unix socket,
`~/Library/Application Support/OpenOrbital/motion.sock`, for apps that want the cap's movement (`docs/motion-stream.md`).

- **Only your own user account can open it** (folder 0700, socket 0600, and the system is asked for the user of each
  connection). No network port: a web page cannot reach it. Opening the socket touches no device.
- **What goes out:** the cap's movement, to the app in front (or an app you let receive in the background), and the keys you
  gave that app. It tells when somebody moves the cap, nothing typed. Nothing goes out while the Mac is locked.
- **What comes in:** a hello, texts and numbers for the app's own blocks, mode names its recipe lists, and a list that is not
  used yet. Each message is checked whole and refused whole. None can press a key, open something, change a setting,
  draw anything but plain text and a bar, or reach another app.
- **Who is who.** The system names the program at the other end by its code signature. A program signed with a Developer ID
  certificate of the team that the app's recipe names (`team`) is let in. Any other program waits for your answer in a window
  that does not take the keyboard, has no default button and whose Allow works only after two seconds. The question names the
  program's path, the app it claims to be (as a claim) and exactly what it would get. Your answer is kept for that program at
  that path with that exact code (for a Developer ID program, for its team and bundle id), never goes into a backup, and can
  be taken back. A program that is connected keeps its place: another program that claims the same app is closed. Only the
  app itself, proven by the team in its recipe, takes its place back from a program you allowed.
- **Limits:** 8 connections, of which programs you were not asked about yet hold one each and 4 together; 4 questions,
  4,096-byte lines, 100 lines in 2 seconds, 64 kB unsent, a 1 kB send buffer; a program over one is closed. Reading happens
  off the main thread.

*Known limits:*

- **The identity is good enough to choose whose screen and whose cap stream it is, and no proof.** A program can connect and
  then become another one (`exec`); the next line from the new program closes the connection, but one that only listens is
  not noticed. A program you run can also start a trusted app and speak through it. That is why the identity gives nothing
  more than the two lists above: the worst a wrong program gets is the cap's movement, the presses of one app's own keys, a
  short text in that app's block, and the choice among screens you made yourself.
- Allowing an interpreter (`python3`) allows every script it runs. The question says so.
- A recipe without `team` proves nothing: every program that claims its app is asked about. The built-in SolidCraft recipe
  names SolidCraft's team. A program you allowed that claims an app gets that app's recipe, as the question said.
- A program of your own account that opens connections in a loop can still keep others out for moments: the listener counts a
  connection before the app knows who it is.

### The MCP server

*Built, with tests (`docs/history/DESIGN-mcp.md`). Not yet tried in a signed build, and watching and reading menus not yet tried on a
device or with a real app.*

A small helper program, `openorbital-mcp`, is inside the app bundle. An AI assistant that you set up can start it
(`docs/recipes/mcp.md`). Without the app it gives the recipe formats, checks a file and finds icons.

- **No network port.** The helper speaks MCP over standard input and output, and reaches the app through a socket file in
  a folder that only your user can open. A web page cannot reach either.
- **A switch, off by default:** General → "Let AI assistants help". Only while it is on does the app listen. A backup never
  holds it. The app talks only to the helper of its own signature, and the helper only to its own app.
- **It proposes, you decide.** A proposal is a line in the menu. It goes to the same review sheet as a file; no setting skips
  the sheet, and no Return key applies a screen. Nothing is saved before you approve. After a no, the same one waits ten minutes.
- Any program of your own user account can start the helper too, so it can do what an assistant can: look, and propose.

**What an assistant gets, on purpose, while the switch is on:**

| Tool | What it returns of yours |
|---|---|
| `list_devices`, `describe_device` | Vendor and product ids, interfaces and report layout of connected devices, and the name a device gives itself. A Bluetooth name you chose is such a name. Keyboards, mice, Apple devices and built-in parts: at most ids and the reason, never a name |
| `list_apps` | Your app recipes; the apps you set up, by bundle id and the name shown in the settings; with a search, up to ten installed apps whose name fits, and whether they run. Never a path, never a list of everything |
| `get_layout` | One screen: block kinds, colours, icons, shortcuts, **and the texts you typed**: labels, letters and names of your blocks. Of what a key opens: an app's id (anything written like one, so also a server name such as `nas.local`), or scheme and host of a plain web link. Everything else it opens is only "hidden" |
| `preview_screen` | A picture of what the assistant sent, with made-up chats and music. Names of your recipes can be on it |
| `validate_recipe`, `propose_*` | Whether you have added that recipe, and which part another recipe has already |
| `get_proposal_status` | Your decision, and the reply if you typed one |
| `watch_device` | Only after you clicked Allow in Open Orbital's window for one device you picked, for at most 10 minutes: that device's vendor and product id, its main usage page and usage, the name it gives itself; for each report id the first report (`baseline`, hex bytes); then each change as report id, byte, old and new value and the bits that changed, with milliseconds since the start (no clock time); for fast-changing reports (a cap) only which bytes change and how often, and the minimum, maximum and last value of a byte range the assistant names; the time left; why it ended. Before Allow: only that it waits, or that you declined. Never a keyboard, keypad, mouse, pen, touch surface, security key, Apple device or a device Open Orbital already reads; never another device's reports, never output or feature reports |
| `read_app_menus` | Only after you saw the list in Open Orbital's window and clicked Send to Assistant, once per request: the app's bundle id and name, and for each menu item **that has a keyboard shortcut** its title, the titles of the menus above it and the shortcut; codes of what was left out. Never the Apple, Help or Window menu, Services, items without a shortcut (recent files, history, open windows), runs of numbered shortcuts, or text between double quotation marks in a title. **What can still get through**, so read the list: a shortcut you gave a menu item yourself (System Settings › Keyboard › App Shortcuts) whose title is a document, bookmark or person; one or two numbered favourites; a name in single quotes or without quotes in a title; a Window menu without ⌘M in an app that does not follow Apple's menu order |

**Never:** chats, usage, what plays, window titles, what you type, files, serial numbers, places of devices, the rest of a
link, an email address on a key, a keyboard's or mouse's reports, a click or key press in another app. So do not put a secret in a label or a block's name. Everything written by others is marked as
data, with invisible characters removed first.

The honest limit: an assistant that has read text written by an attacker may propose a harmful recipe. The sheet
is what stops it, and the sheet depends on you reading it.

Watching a device uses the "Add a Device…" listener: the device's interface is opened shared, never seized and never written,
checked again whole right before it is opened, and closed on every end (Stop, the window, time, unplugging, the switch, quit,
sleep, Mac lock). One listener at a time for the whole app. Reading menus uses Accessibility attributes only, off the main
thread with a 2-second time-out per message: it opens no menu, performs no action and sets nothing (a test reads the source
for it).

### Device safety

*Built in code; the first three have no test of their own (checked by reading `TDxDirectDevice.m`):* the app opens
only USB interface 0, never claims interface 1, and calls no reset; it takes a device exclusively only when own screen
mode asks for it (with the navigation bridge on), and closes it on release. *Built and tested:* leaving own mode and
shutting down start `3DconnexionHelper` again. The app only **reads** 3DxWare's settings file; it never writes it.

### Permissions

The app asks for **Accessibility**, to send keyboard shortcuts and scroll events and to read the usage number from
the Claude window. Anything else that has this permission could do the same without the app; the app does not
lend its permission to other programs. It reads nothing from the Keychain and keeps no account or login token.

## Contributed recipes

`Recipes/community/` holds recipes that other people sent and that a person read before merging them
([how](Recipes/community/README.md), [the checklist](docs/REVIEWING-RECIPES.md)). *Built as documents and a check; the check
has never run on GitHub.* What this gives you: the file passed the app's own validator, a reviewer read every text and
every sensitive point, and the author named a licence and promised that the work is theirs. What it does not give you:
a signature, a guarantee that the recipe works on your version of the other app, or protection from a mistake the reviewer
missed. The review sheet in the app is still the step that protects you, for these files as for any other.

The GitHub check for a pull request is written to be safe against a hostile pull request: it runs on `pull_request`
(never the variant with the base repository's secrets), with read-only permission and no secret; it builds the checker and
takes its script from the **base** branch, never from the pull request; it reads the pull request's files only as data;
actions are pinned to a commit hash; and a file name must match a fixed pattern before anything else happens to it. It
cannot judge whether a recipe is good.

## Supported versions

Only the newest release gets security fixes.

## Where each "built" claim is

The first table lists the claims that are built. "Test" names the test that checks it, or says "none (code only)".
The second table lists what is designed, not built. Paths are under `Sources/` and `Tests/OpenOrbitalKitTests/`.

| Claim | Code | Test |
|---|---|---|
| Size, UTF-8, depth, JSON, header and value checks; unknown fields ignored | `OpenOrbitalCore/RecipeValidator.swift` (`read`) | `RecipeTests` (too big, too deep, not UTF-8, unknown fields) |
| A recipe has no field for code, files, network or device commands; actions come from a closed list; `https` links only | `RecipeValidator.parseAction`, `parseLink` | `RecipeTests` (`badRun`, `badOpen` cases) |
| Text rule; refusals quote at most 40 cleaned characters, with a code and a path | `RecipeText.swift`, `Recipe.swift` (`RecipeError`) | `RecipeRefusalTests` |
| Ids starting with `openorbital.` refused from users | `RecipeValidator.read` (`reservedID`) | `RecipeTests` |
| An added recipe cannot take a module name of the app (`action`, `built`, `openorbital`, `claude`, `music`, `solidcraft`) | `RecipeValidator.reservedUserModules` | `reservedModuleNamesAreRefused`, `reservedBlockKindsAreRefusedAsModules` (`RecipeApprovalReviewTests`) |
| A recipe that names a built-in provider reaches only the verbs that part offers, and the sheet says so | `RecipeValidator.readApp`, `RecipeModule` | `anAddedRecipeThatNamesABuiltInProviderSaysSo`, `theVerbsEachBuiltInProviderAcceptsFromAnotherRecipe` (`RecipeModuleTests`); `b14UsesABuiltInPart` (`RecipeReviewTests`) |
| Device recipes: exact ids, never a keyboard, keypad or mouse interface, a driver for screens and lights | `RecipeValidator+Device.swift` | `DeviceRecipeTests` (ids, `readsKeyboardOrMouse`, `needsDriver`) |
| A device recipe from a file waits for approval | `RecipeInbox.swift`, `RecipeFolderScan.swift` | `aDeviceRecipeWaitsAndLoadsLikeAnyOther` (`RecipeFolderScanTests`), `aDeviceRecipeFromAFileIsReviewedAddedAndRemoved` (`StageBScreensTests`) |
| An added device is checked whole before it is opened, opened shared, and never written to | `DeviceCheck.swift`, `AddedDevices.swift`, `LiveHIDInputs.swift` | `DeviceCheckTests`, `aDeviceWithAKeyboardIsNeverOpened`, `theDriversSourcesCanNeitherWriteNorTakeADevice` (`AddedDevicesTests`) |
| `--validate-recipe` (recipes of every kind and screen files) reads only regular files; it exits in `main.swift` before the app, a device, the driver or the settings are touched, and it reads no registry | `RecipeCheck.swift`, `main.swift` | `RecipeCheckTests` (the pure part; that nothing else runs is by reading `main.swift`) |
| The GitHub check for a recipe pull request: base branch's checker and script, read-only token, no secrets, pinned actions, file names matched against a fixed pattern, files read as data only | `.github/workflows/recipes.yml`, `scripts/ci/validate-changed-recipes.sh` | `scripts/ci/test-validate-changed-recipes.sh` (run by hand; **the workflow has never run on GitHub**) |
| Icon set: closed path grammar, limits per path, icon and set, points inside four grids | `OpenOrbitalCore/IconPath.swift`, `RecipeValidator+Icons.swift` | `IconPathTests`, `IconSetRecipeTests` |
| Every path the validator accepts is read to the end by the drawing code; no path gives a non-finite point | `OpenOrbitalDrawing/IconArtist.swift`, `IconLibrary.swift` | `theDrawingCodeReadsEveryPathTheValidatorPasses` (`IconPathTests`), `noPathTheGrammarPassesGivesANonFinitePoint` (`IconLibraryTests`) |
| An icon is clipped to its square; a set makes at most three new pictures in one redraw | `IconArtist.swift` (`picturesPerFrame`, `PictureBudget`) | `anIconIsClippedToItsBox` (`IconLibraryTests`), `aRedrawMakesAtMostThreePicturesAndTheScreenFillsIn` (`IconReviewFixTests`) |
| An icon set cannot take a reserved prefix or the prefix of a loaded set; a prefix already in use is a point on the sheet | `IconSetRecipe.swift`, `RecipeRegistry.swift` | `prefixFollowsItsPatternAndIsNotReserved`, `aSecondSetWithTheSamePrefixIsRefused` (`IconSetRecipeTests`), `aPrefixAlreadyInUseIsFound` (`IconReviewFixTests`) |
| A language file: text rule, no markup, the English's placeholder names, only keys it may write; no format strings | `OpenOrbitalCore/RecipeValidator+Language.swift`, `Strings.swift` | `LanguageRecipeTests` (each check has a refused file; `damagedFilesNeverCrashAndNeverWriteOtherKeys`) |
| Translations inside a recipe: only texts the recipe has, under their own rules; a language file wins | `RecipeValidator+Language.swift` (`readTranslations`), `RecipeTexts.swift` | `everyRuleRefuses`, `theRecipesOwnTextsShowBehindALanguageFile` (`RecipeTranslationsTests`) |
| An added language file never words a sheet, alert or refusal, nor turns its direction; every key of a sheet or an alert is on the list, also when drawn | `GuardedTexts.swift`, `Strings.install`, `LanguageRoot.swift` | `anAddedFileNeverWordsASheetOrTurnsItRound`, `everySheetAndAlertUsesGuardedKeysOnly` (a scan of the sources), `everySheetDrawnLooksUpGuardedTextsOnly`, `everyKeyNamedAfterALossOrAnImportIsGuarded`, `theWindowsOfASheetUseItsOwnDirection` (`LanguageSecurityTests`) |
| A core language file needs attention; none replaces the app's English | `SensitivePoint.changesAppTexts`, `RecipeValidator+Language.swift` | `aCoreLanguageFileHasNoDefaultButton`, `nobodyReplacesTheAppsEnglish` (`LanguageSecurityTests`) |
| Every text of a language file can be read whole beside its original; updates show old and new; a recipe's sheet lists the words language files change | `RecipeReview+Language.swift` | `aFileThatSwapsTwoKeysShowsEachBesideItsOriginal`, `theRecipesSheetListsTheWordsAFileAlreadyChanges`, `anUpdateShowsTheOldAndTheNewWords`, `everyTextCanBeReadInFull` (`LanguageSecurityTests`) |
| A text has something to see; a language file's id belongs to no other kind | `RecipeText.isVisible`, `RecipeValidator.isRecipeID` | `aTextNobodyCanSeeIsRefused`, `noOtherKindTakesALanguageFilesId` (`LanguageSecurityTests`) |
| The sheet counts a recipe's translations, quotes every one of the language shown, and an update names the changed ones | `RecipeReview+Language.swift`, `RecipeDiff.swift` | `theSheetCountsEveryLanguageAndQuotesTheOneYouRead`, `aLongListIsQuotedWhole`, `anUpdateNamesChangedTranslations` (`RecipeTranslationsTests`) |
| Screen file checks: 256 KB, text rule, closed action forms, links in ASCII, no key used twice, each number one of the block's keys | `OpenOrbitalCore/LayoutValidator.swift`, `LayoutFile.swift` | `LayoutValidatorTests`, `LayoutReviewFixTests` |
| Screens already stored are never refused; an action a file could not hold is shown as unavailable and never run | `LayoutValidator` (`.stored`), `StandaloneController.perform` | `storedLayoutsStillLoad` (`LayoutValidatorTests`), `theControllerDoesNotRunARefusedStoredAction` (`LayoutReviewFixTests`) |
| Every screen file goes through the one validator and the review sheet, "Open a Screen File…" too (aimed at the scope being configured); one function applies it, only after Replace | `OpenOrbitalSettingsUI/FileArrivals.swift` (`receiveScreenFile`, `ApprovedScreenFile`), `SettingsStore.swift` (`importApprovedLayout`) | `noCallerAppliesAScreenFileWithoutTheReview` (a scan of the sources), `theButtonsFileGetsAPendingReviewAndChangesNothingBeforeApproval`, `cancelChangesNothing`, `approvalAppliesToTheChosenScopeNotTheFilesOwn` (`StageCScreenFileTests`); the sheet opening from the settings window: none (code only) |
| Sensitive points, risky rows and the paste-and-Return chain come from one function for recipes, screens and backups | `Recipe.swift` (`SensitivePoint`), `RiskyTargets.swift` (`SensitivePointCollector`) | `RiskyTargetsTests`, `everySensitivePointKindHasARow` (`RecipeReviewTests`), `everyActionReachesTheCollector` (`BackupReviewFixTests`) |
| The risky list is a warning aid: every entry has a reason and a valid id, and the list never shrinks silently | `RiskyTargets.swift` | `everyEntryIsWellFormedAndListedOnce`, `theListKeepsEveryPinnedApp` (`RiskyTargetsTests`) |
| File text is cleaned, cut and held as a quoted value; the app writes every sentence | `OpenOrbitalCore/FileText.swift`, `RecipeReview.swift` | `fileTextNeverStartsARow`, `eachHostilePieceEndsUpQuotedInItsPlace`, `b08HostileContent` (`RecipeReviewTests`), `theHostileRecipeNeverReachesAnAppTextSlot` (`StageBScreensTests`) |
| The sheets draw text only from the app's keys or the sheet's own ink (no Markdown, no link detection) | `OpenOrbitalSettingsUI/ReviewSheetView.swift`, `ReviewInk.swift` | `theScreensMakeTextOnlyFromKeysOrReviewInk` (`StageBScreensTests`: a scan of the screens' code); how a window draws it: none (code only) |
| No default button when a sheet has a point; Return presses only the default button; Escape cancels | `RecipeReview.swift` (`ReviewButtons`) | `noDefaultButtonWithAnyPoint` (`RecipeReviewTests`), `returnPressesOnlyTheReviewsDefaultButton`, `escapePressesTheEscapeButton` (`StageBScreensTests`) |
| The wait: 1 second, 2 with a red row, again when the window becomes key | `RecipeInbox.swift` (`PendingReview`, a monotonic clock) | `confirmWaits`, `aFileIsNeverBlockedAndApprovalWaitsForTheDelay` (`RecipeReviewTests`), `theConfirmButtonWaitsForPendingReview`, `theWaitStartsOverWhenTheWindowBecomesKeyAgain` (`StageBScreensTests`) |
| The approved bytes are the bytes that were read once; a file changed meanwhile changes nothing | `OpenOrbitalSettingsUI/FileArrivals.swift`, `RecipeApprovals.swift` | `aFileIsReadOnceAndThoseBytesAreApproved`, `aFileChangedOnDiskBeforeApprovingChangesNothing` (`StageBScreensTests`) |
| Approval copies the exact bytes into `Approved/` and records the SHA-256; an added recipe loads only from there and only while the hash and the validator agree | `RecipeApprovals.swift`, `RecipeFolderScan.swift`, `AppFolders.swift` (`RecipeHash`) | `approvingCopiesTheExactBytesAndRecordsTheirHash`, `anApprovedCopyChangedOnDiskStopsTheRecipe` (`RecipeApprovalTests`), `changedBytesInTheApprovedStoreDoNotLoad`, `theHashIsLowerCaseHex` (`RecipeFolderScanTests`) |
| Writing only into the Recipes folder never makes a recipe load; a changed file waits as an update and the approved one keeps running | `RecipeFolderScan.swift` | `onlyWritingTheRecipesFolderNeverMakesARecipeLoad` (`RecipeApprovalTests`), `aFileThatWasNeverApprovedNeverLoads`, `aChangedFileForAnApprovedIDWaitsAndTheApprovedCopyKeepsLoading`, `aRenameChangesNothing` (`RecipeFolderScanTests`) |
| A new file in the folder never opens a sheet or changes anything by itself | `RecipeFolderWatcher.swift`, `RecipeFolderScan.swift` | `aNewFileWaitsAndNothingElseHappens`, `theWatcherRingsWhenAFileArrives` (`StageBScreensTests`) |
| The folders are read without following links, only plain files, within size and count limits; the app's folders are user-only | `AppFolders.swift` (`SafeFolder`) | `linksFoldersAndPipesAreNeverFollowedOrOpened`, `aFileOverTheLimitIsNotReadIntoMemory`, `onlyTheFirst500NamesAreRead`, `theFoldersAreMadeUserOnlyAndNeverInsideAnApp`, `writingGoesThroughAHiddenPartFileAndNeverThroughALink` (`RecipeFolderScanTests`) |
| A recipe whose file is deleted by hand stops at once; removing makes a backup first and keeps a note of what the keys needed | `RecipeApprovals.swift` | `aFileDeletedByHandStopsTheRecipeAndPutBackRestoresIt`, `removingLeavesATombstoneAndTakesTheFileAway` (`RecipeApprovalTests`) |
| The pane only lists and switches recipes; it never adds, approves, removes or imports | `OpenOrbitalSettingsUI/PaneRecipes.swift`, `OpenOrbitalPane/` | `thePanesReadWritesNothing` (`RecipeApprovalTests`), `thePanesStoreCannotAddReviewRemoveOrImport` (`StageBScreensTests`) |
| A backup is read in order of cost: size, UTF-8, depth, JSON, no key twice, header, formats; a newer format is refused with its sentence | `OpenOrbitalCore/Backup+Read.swift` | `theSizeIsCheckedBeforeParsingAndTheDepthOnTheRawText`, `aKeyTwiceInOneObjectIsRefused`, `aNewerBackupFormatIsRefusedWithTheSentence`, `aByteOrderMarkOrTrailingContentIsRefused` (`BackupTests`, `BackupReviewFixTests`) |
| A backup holds only keys on the app's list, with their types; approvals, status and window state are never in it; the AI helper's switch can never be imported | `StoredKeys.swift`, `Backup.swift`, `Backup+Settings.swift` | `onlyStoredKeysGoIn`, `statusUIAndSetupShownAreNeverImported`, `theMCPSwitchIsNeverImported` (`BackupTests`), `everyWrittenKeyIsAStoredKey` (`StoredKeysTests`) |
| A recipe in a backup is checked as a recipe; a refused recipe, a hash mismatch, a repeated id or an id that differs from the one inside refuses the whole backup | `Backup+Read.swift` | `aRefusedRecipeInsideRefusesTheFile`, `aHashMismatchRefusesTheFile`, `aRepeatedOrWrongIDRefusesTheFile` (`BackupTests`) |
| Screens in a backup are checked as incoming screen files; their points are listed | `Backup+Settings.swift`, `Backup+Read.swift` | `aLayoutIsCheckedAsAnIncomingLayoutUnderItsStoredName`, `pinnedBuiltAndSpecialActionsHaveTheirPoints` (`BackupTests`) |
| An import never approves a recipe: the recipes go to the sheet one by one | `BackupPlan.swift` (`recipesToApprove`), `OpenOrbitalKit/BackupService.swift` (`handOffToInbox`) | `recipesAreListedForApprovalAndNotWrittenToTheDefaults` (`BackupTests`), `escapeCancelsAndUndoCancelsTheRecipesStillWaiting` (`StageBBackupJoinTests`) |
| An import never removes a setting the backup lacks, and never changes `recipes.off` | `BackupPlan.swift` | `anImportReplacesExactlyTheChosenGroups`, `recipesOffNeverChangesFromOutside` (`BackupTests`, `BackupReviewFixTests`), `anImportOfOneGroupLeavesEveryOtherKeyByteIdentical` (`BackupImportTests`) |
| No backup, no import; the backup is made first and carries an undo record | `AutomaticBackups.swift`, `BackupService.swift` | `theAutomaticBackupIsWrittenBeforeAnythingChangesAndNoBackupMeansNoImport` (`BackupImportTests`) |
| Undo Import puts back only what that import wrote, also after a restart | `AutomaticBackups.swift` (`ImportUndoRecord`) | `undoPutsBackWhatTheImportWroteAndNothingElse`, `undoWorksAfterARestart` (`BackupImportTests`) |
| Only backups the app recorded (`backups.own`, with their hash) are its own: listed, counted, pruned, restored | `AutomaticBackups.swift` (`OwnBackups`) | `onlyRecordedFilesAreTheAppsOwnAndTenAreKept`, `aPlantedBackupIsRefusedForRestore` (`BackupImportTests`) |
| Settings of a newer format are read-only: an older app writes nothing | `Backup.swift` (`settingsFormat`), `AppSettings+StageB.swift` | `readOnlySettingsWriteNothing` (`StageBBackupJoinTests`), `settingsOfANewerFormatAreReadOnly` (`BackupImportTests`) |
| The upgrade from 0.1.0 keeps every stored key | `StoredKeys.swift`, `Tests/Fixtures/upgrade/0.1.0/` | `upgradeFrom010KeepsEverything` (`UpgradeFixtureTests`) |
| Bridge: same user only, a client after its hello, 64 kB send limit, four connections, 4,096-byte lines, cap and keys only while SolidCraft has the cap | `NavBridge.swift` (`NavBridgeLimits`, `NavBridgeServer`), `LoopbackPeer.swift` | `NavBridgeServerTests`, `BridgeOnlyForSolidCraftTests` |
| Motion stream: the user's socket only, the peer by its signature, the question, the receiver rule, closed sets both ways, limits | `OpenOrbitalKit/Stream/`, `OpenOrbitalBridge/`, `StreamClientMessages.swift` | `StreamHubTests`, `StreamServiceTests`, `StreamCoreTests`, `LocalSocketTests` |
| The MCP helper: no network port, reads and checks only, text marked as data | `OpenOrbitalMCP/`, `openorbital-mcp/` | `Tests/OpenOrbitalMCPTests/` (`MCPOfflineToolTests`, `MCPReviewFixTests`) |
| The socket: your user only, the app's own helper only, limits; the switch; proposals through the sheet | `OpenOrbitalBridge/`, `MCPHost/`, `FileArrivals.swift` | `LocalSocketTests`, `PeerCheckTests`, `BridgeServerTests`, `MCPHelperProcessTests`, `ProposalTests` |
| What an assistant gets of yours (the table above) | `HostServices.swift`, `KeptLinks.swift`, `ScreenPreview.swift` | `HostServicesTests`, `ScreenPreviewTests`, `onlyAnAppOrAPlainWebSiteIsShown`, `aMarkerAnywhereButInAnActionIsRefused` (`ProposalTests`) |
| Hand-back of `3DconnexionHelper` on leaving own mode and on shutdown | `ModeController.swift`, `DriverHelperControl.swift` | `ModeControllerTests` |
| Interface 0 only; exclusive open only when asked, closed on release | `TDxDirect/TDxDirectDevice.m` | none (code only) |
| 3DxWare's settings file is only read | `LiveProbe.swift` | none (code only) |
| Nothing from the Keychain | no Keychain call in `Sources/` | none (absence) |

**Designed, not built:**

| Claim | Where it is written down | Stage |
|---|---|---|
| Watching a device to learn its keys; reading an app's menus | `docs/history/DESIGN-mcp.md` | E |
| The bridge port off by default, then gone (after a SolidCraft release that uses the socket) | `docs/DESIGN-motion-stream.md` | after F |
| A signature on a recipe, or a recipe store (decided against at first, 2026-12-13) | `docs/history/PLAN-open-platform.md` (decision 5) | none |
| Built-in recipes found without `Bundle.main` | `docs/history/PLAN-open-platform.md` ("To do, found in review") | open |
