History: a working document from the development, kept for reference; it may be out of date.

# Design: stage B — recipes from outside, and backup

Status: **proposal, 2026-12-13**, for the maintainer's review. Nothing here is built. It works to
`docs/history/PLAN-open-platform.md` (stage B, "The checks, in order", "Not breaking users and contributors", "Updating the
app keeps everything", "Two build targets", the contract and its rulings) and `docs/history/DESIGN-device-recipe.md`. File
and line references are to commit `4424038`.

Stage B in one paragraph: a recipe can come from a file. It reaches the user's Mac in one of five ways. Whatever the
way, it is read by the one validator, shown on one review sheet, and only then copied into the app's own store. Files
that appear in the Recipes folder by themselves wait until the user reviews them. The folder is watched, so nothing
needs a restart. "Export Everything…" writes one backup file; "Import…" reads it back through the same validator and
a review, after an automatic backup.

## 0. Findings in today's code that work against this design

These must be fixed by the build plan (section 9). Most are small.

1. **An added app recipe would do nothing.** `ModuleInfo.init(_:)` (`ModuleCatalog.swift:55`) drops each command's
   `run`, `icon` and `hint` and each block's `keys`. `StandaloneController.perform` (`StandaloneController.swift:522`)
   only asks the Kit's modules (Claude, Music, SolidCraft) to run a `command:`; any other id says "Unknown command".
   The renderer draws an unknown block kind as nothing (`ScreenRenderer.swift:220`). So the robot-arm fixture, added
   today, would place empty, dead keys. Stage B needs one generic module for recipes without a provider.
2. **The refusal sentence repeats the file's text, unchecked.** `RecipeError.description` (`Recipe.swift:202-219`)
   quotes values that failed their check: `badID`, `badValue`, `unknownKind`, `badBlockKeys` (a `keys` name and a
   command id), `wrongType` paths that contain a `keys` name. These values have no length limit and may hold control
   or direction characters, because they are exactly the values that failed. A refusal must quote them cut and
   cleaned.
3. **The text rule lets line breaks through.** `hasBadCharacter` (`RecipeValidator.swift:238`) refuses general
   category `Cc` and eleven direction marks. U+2028 and U+2029 (line and paragraph separators, categories `Zl`,
   `Zp`) pass, and so do invisible format characters (`Cf`: U+200B, U+FEFF, U+061C). A 40-character label can then
   span two lines on a sheet and fake a row.
4. **The registry is built for built-in recipes only.** One loader, for the bundle (`RecipeRegistry.swift:52`).
   `problems` is `[String]` (`:190`), too poor for a list with buttons. `add` posts one change notice per recipe
   (`:77`). The clash check counts switched-off recipes (`insert`, `:107`), so a user's recipe can never stand in for a
   switched-off built-in one. `remove` leaves no trace, and "unavailable" is computed only from switched-off recipes
   (`StandaloneController.swift:120`), so after a removal the screen cannot say which recipe a key needs.
5. **The pane has its own registry in another process.** `RecipeRegistry.didChange` is an in-process notice.
   `SettingsStore.reload()` (`SettingsStore.swift:154`) reads the defaults again but not the recipes. The pane would
   not see a recipe the app added. (Checked: System Settings' `legacyLoader-arm64.xpc` has no sandbox entitlement,
   only `disable-library-validation`, so the pane can read `~/Library/Application Support/OpenOrbital/`.)
6. **The app cannot receive a file.** `Resources/Info.plist` declares no document types and no exported type, so a
   double-click on a `.openorbital-recipe` file does not reach the app. The app is `LSUIElement`: it has no menu bar
   of its own, so there is no File menu. Its menus are the menu-bar icon's menu and the settings window.
7. **One defaults domain holds settings, status and window state.** `status.*` (battery, firmware, connected devices),
   `ui.*` and AppKit's own keys sit next to the settings. The only complete list of settings keys is the expected
   list inside the test `storedSettingsKeysNeverChange`. A backup needs that list as code.
8. **`.openorbital-layout` files have weaker checks than recipes.** `LayoutFile.read` (`LayoutFile.swift:55`) has no
   size or depth limit and no text rule, and an opened layout can put `open:`, `system:` and keystrokes to any app
   on the keys without any review. That is the same power a recipe needs a review for.
9. **No stored format version.** The plan says a newer app converts stored formats after a backup, and an older app
   refuses to write formats it does not know. Nothing in the defaults says which format they are in.
10. **The icon set is one fixed set.** `IconSet.init` is internal, `IconSet.lucide` is the only instance, and
    `BlockArtist.draw` defaults to it. `IconArtist.draw` does not clip, so a path far outside the 24 grid would draw
    over the next tile. The app recipe's `icon` pattern `^[a-z0-9-]{1,60}$` leaves no room for a set's name.
11. **Scratch suites.** `exportCadMouse` and `importCadMouse` (`SettingsStore.swift:386, 397`) make a new
    `UserDefaults(suiteName:)` with a random name each time and never remove it. None was found in
    `~/Library/Preferences` on the maintainer's Mac, so it may be harmless, but the backup code must not copy the
    pattern: it works on plain dictionaries.
12. **The Application Support folder already runs code.** `attention.sh` and `statusline.sh` live in
    `~/Library/Application Support/OpenOrbital/` and Claude Code runs them. A program that can write to that folder
    can already get code run. The approval step (section 1.3) is honest about this.

## 1. Adding a recipe from a file

### 1.1 The places on disk

| Path | Who writes it | What it is |
|---|---|---|
| `~/Library/Application Support/OpenOrbital/Recipes/` | the user, other programs, and the app | The **Recipes folder**. The user can see it ("Show Recipes Folder") and put files in it. Watched. Nothing here is trusted by being here. |
| `~/Library/Application Support/OpenOrbital/Approved/` | the app only | The **approved store**: one file per approved recipe, `<id>.openorbital-recipe`, the exact bytes the user approved. The app loads added recipes only from here. Not watched. |
| `~/Library/Application Support/OpenOrbital/Backups/` | the app only | Automatic backups (section 6.5). |
| defaults key `recipes.approved` | the app only | The approvals (below). |
| defaults key `recipes.removed` | the app only | Names of removed recipes, so keys can say what they need (section 3.4). |

The app keeps the approved copy apart from the Recipes folder for four reasons. An approved recipe keeps running
while a changed file waits for review. An update sheet can show what changed. A file deleted by mistake can be put
back. And the folder stays a plain folder the user can tidy.

### 1.2 The ways a file arrives

Every way ends in the same function, `RecipeInbox.receive(_ data: Data, fileName: String, from: Arrival)`, which reads
on a background queue (`RecipeValidator.read`, source `.user`) and then shows the review sheet on the main thread.
`Arrival` is `.chosen`, `.opened`, `.dropped`, `.folder` or (stage E) `.assistant`; the sheet's last line names it.

| Way | Where | What happens |
|---|---|---|
| **Add Recipe… (a button)** | The menu-bar icon's menu: "Add Recipe…". Settings › Recipes: "Add Recipe…". | An open panel, filtered to `.openorbital-recipe`, several files allowed. Each file goes to the inbox; the sheets come one after the other ("1 of 3"). |
| **Double-click** | Finder, Mail, a browser's downloads list | Launch Services starts the app if needed and calls `application(_:open:)` with the URLs. The app comes to the front and shows the sheet in its own small window (the app has no other window to hang a sheet on). Needs the document type in `Info.plist` (section 9, step B8). |
| **Drop on the settings window** | Anywhere on Settings › Recipes; on other pages a drop of a recipe file switches to Recipes first | Same as Add Recipe…. A dropped `.openorbital-backup` goes to Import… (section 6). A dropped `.openorbital-layout` opens the Screen tab with "Open this screen file onto: [app ▾]". |
| **Drop on the menu-bar icon** | The status item's button registers for file drags | Same as double-click. The icon highlights only for files whose extension the app knows. |
| **A file put in the Recipes folder** | By hand in Finder, or by another program | **Not trusted.** The watcher (section 4) reads it and lists it under "Waiting for you" in Settings › Recipes. The menu-bar icon gets a small dot and its menu says "1 recipe waits for your review…". The app never opens a sheet by itself for a folder arrival: a program that can drop files must not be able to pop a sheet at the moment the user clicks. The user opens the review. |

Not trusted also means: a waiting file is never loaded, never drawn, never run, and its text is shown nowhere except
the review sheet and one line in the "Waiting" list (its file name and, once read, its quoted name).

The pane (System Settings) cannot show a review: it runs in another process, and the app is the one writer of the
approved store. The pane lists recipes and switches them on and off. Its "Add Recipe…" and "Review…" buttons open
the app on Settings › Recipes (a distributed notice `com.kdrtt.openorbital.showRecipes`, then `openApp()`).

### 1.3 What approving does, where "approved" is stored, and what it protects

When the user clicks **Add Recipe** (or **Update**):

1. The app writes the exact bytes it validated to `Approved/<id>.openorbital-recipe` (write to
   `Approved/.<id>.part`, then rename, so a half-written file never has the real name).
2. It records the approval in the defaults key `recipes.approved`:
   `{ "<id>": { "sha256": "<64 hex>", "date": <Date>, "from": "file" | "folder" | "backup" | "assistant" } }`.
3. It writes the same bytes to `Recipes/<id>.openorbital-recipe` if no file there has them, so the folder shows
   what is installed. A waiting file the user approved is renamed to that name.
4. It loads the recipe into the registry (one change, one notice; section 4.3).

**Loading** reads `Approved/<id>.openorbital-recipe`, hashes it, and loads it only if the hash equals
`recipes.approved[<id>].sha256` and the validator passes it again. Otherwise the recipe is not loaded and is listed as
a problem: "Robot Arm's approved copy changed outside Open Orbital. It is off until you review it again."

**What this protects against.** The approval lives in the preferences, which are written through `cfprefsd`, not in
the folder. A writer that can only put files into the folder cannot make a recipe load: a download that lands
there, a sync or restore of the folder, an unzip, a script that copies "all my recipes", a sandboxed app that the
user gave that folder (a sandboxed app cannot write another app's preferences domain). Every way a person adds a
recipe goes through the sheet.

**What it does not protect against.** A program that runs unsandboxed as the user can write `Approved/`, compute the
hash, and run `defaults write com.kdrtt.openorbital recipes.approved …`. It can forge an approval. The app reads
nothing from the Keychain (`CLAUDE.md`), so there is no secret to sign with, and a secret stored as the user would be
readable by the same program anyway. Such a program needs no recipe either: it can write `layout.*` keys to put any
action on a key, rewrite `attention.sh`, or simply run its own code. `SECURITY.md` says this in one sentence: the
review protects against files arriving by accident or from strangers, not against malware already running as you.

## 2. The review sheet

### 2.1 Rules for the layout

The sheet is built by a pure model in Core, `RecipeReview` (section 9, step B6), from the validated recipe and the
registry. The view only draws it. Every sentence on the sheet comes from the app; the file supplies only quoted
values.

- **Fixed title.** "Add this recipe?", "Update this recipe?", "Can't add this file". The recipe's name is never in
  the title.
- **Three regions, always in this order:** "Needs your attention" (sensitive points, only when there are any), "What
  it adds" (counts and names), and a bordered box headed "From the file · not checked by Open Orbital" (name,
  version, author, licence, summary, file name).
- **File text never starts a row** and never stands alone. It appears after an app word ("key", "block", "Author")
  in secondary colour, inside quotes “…”, on one line, cut at 40 characters with "…". It is drawn with
  `Text(verbatim:)`: no Markdown, no link detection.
- **Warning marks are the app's.** The warning column holds an SF Symbol (`exclamationmark.triangle.fill`, orange) that
  file text can never occupy. A label that contains the character ⚠ still sits in quotes in the secondary column.
- **App names come from macOS.** "Safari" is the name Launch Services gives for `com.apple.Safari`, not a name from
  the file. An app that is not installed shows its bundle id in monospaced text with "(not installed)".
- **Links show their host.** "Opens a web page on **example.com**", with the full link under it in monospaced text,
  cut in the middle. The host is shown in ASCII (`xn--…` for an international name).
- **Counts are computed:** "5 commands", never a number from the file.
- **Default button.** Escape is always Cancel. A recipe with no sensitive points: **Add Recipe** is the default
  button. With any sensitive point: there is no default button; Return does nothing; Add Recipe must be clicked.
  Add Recipe and Update are enabled 1 second after the sheet appears, so a double-click or a click already on its
  way cannot approve.
- **One sheet per file.** Several files queue; "1 of 3" sits top right.

### 2.2 Wording of the sensitive points

Built from `SensitivePoint` cases (`Recipe.swift`), not from their `description` (which starts with the command id).

| Case | Row (app text) | Second line |
|---|---|---|
| `keystrokeToOtherApp` in an app recipe | Sends ⌘K to Safari, an app other than its own | key “Search the web” |
| `keystrokeToOtherApp` in a device recipe | Sends ⌘K to Safari | key Esc (the device key's id is pattern-checked; its label is quoted) |
| `opens` a link | Opens a web page on **example.com** | `https://example.com/robot/help` · key “Help” |
| `opens` an app | Opens Terminal | key “Console” |
| `systemAction` `lockMac` | Locks the Mac | key “Lock” |
| `systemAction` `sleepDisplay` | Turns the display off | key “Screen off” |
| `systemAction` `handBack` | Gives the device back to 3DxWare | key “Release” |
| `readsDevice` | Reads the device 1209:0001 | Connected now; it calls itself “Pico Keys” (the device's own name, quoted) / Not connected now |
| `unknownDriver` | Names the driver “xyz”, which this version of Open Orbital does not have | Its screen, lights and battery will not work. |

Points of the same kind and target are grouped: "Sends keystrokes to Safari (3 keys)" with the keys listed under it.

### 2.3 Mock-up 1: a harmless app recipe

```
┌────────────────────────────────────────────────────────────────────┐
│ [puzzle]  Add this recipe?                                          │
│           An app recipe gives one app commands and blocks for your  │
│           keys. It is data: it cannot run code.                     │
│                                                                     │
│ WHAT IT DOES                                                        │
│ [checkmark]  Nothing that needs your attention.                     │
│              Its keys send keystrokes to its own app or to the app  │
│              in front, and press media keys.                        │
│                                                                     │
│ WHAT IT ADDS                                                        │
│ For the app   com.example.robotarm   (not installed)                │
│ Commands      5   “Home”, “Grip”, “Release”, “Stop”, “Mute”         │
│ Blocks        1   “Gripper” (3 keys)                                │
│ Screen        none                                                  │
│                                                                     │
│ ┌ From the file · not checked by Open Orbital ────────────────────┐ │
│ │ Name      “Robot Arm”                                           │ │
│ │ Version   “1.0”                                                 │ │
│ │ Author    “Example Author” (the file says so)                   │ │
│ │ Licence   “MIT”                                                 │ │
│ │ About     “Grip, home and speed keys”                           │ │
│ │ File      robot-arm.openorbital-recipe · opened from Finder     │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                                                     │
│                                   [ Cancel ]   [[ Add Recipe ]]     │
└────────────────────────────────────────────────────────────────────┘
```

With more than six commands: “Home”, “Grip”, … and 12 more (a "Show All" disclosure lists them, still quoted).

### 2.4 Mock-up 2: an app recipe with three sensitive points

```
┌────────────────────────────────────────────────────────────────────┐
│ [puzzle]  Add this recipe?                                          │
│           An app recipe gives one app commands and blocks for your  │
│           keys. It is data: it cannot run code.                     │
│                                                                     │
│ NEEDS YOUR ATTENTION (3)                                            │
│ [!]  Sends ⌘K to Safari, an app other than its own                  │
│        key “Search the web”                                         │
│ [!]  Opens a web page on example.com                                │
│        https://example.com/robot/help · key “Help”                  │
│ [!]  Locks the Mac                                                  │
│        key “Lock”                                                   │
│                                                                     │
│ WHAT IT ADDS                                                        │
│ For the app   Robot Arm   com.example.robotarm                      │
│ Commands      7   “Home”, “Grip”, “Release”, “Stop”, “Search the…”, │
│                   and 2 more                                        │
│ Blocks        1   “Gripper” (3 keys)                                │
│                                                                     │
│ ┌ From the file · not checked by Open Orbital ────────────────────┐ │
│ │ Name      “Robot Arm”                                           │ │
│ │ Version   “1.0”                                                 │ │
│ │ Author    “Example Author” (the file says so)                   │ │
│ │ Licence   none given                                            │ │
│ │ File      robot-arm.openorbital-recipe · dropped on the window  │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                                                     │
│ Only add recipes from people you trust.                             │
│                                   [ Cancel ]   [ Add Recipe ]       │
└────────────────────────────────────────────────────────────────────┘
```

"Robot Arm" in "For the app" is the installed app's own name, from macOS. No default button.

### 2.5 Mock-up 3: an update of an installed recipe

The file's `id` is already in `recipes.approved`. The sheet compares it with the approved copy (`RecipeDiff`, by
command id and block kind).

```
┌────────────────────────────────────────────────────────────────────┐
│ [arrow.up.circle]  Update this recipe?                              │
│                    “Robot Arm” · version “1.0” → “1.1”              │
│                                                                     │
│ NEW: NEEDS YOUR ATTENTION                                           │
│ [!] NEW  Opens a web page on example.com                            │
│            https://example.com/robot/help · key “Help”              │
│ [!] NEW  The author changed: was “Example Author”, now “R. Smith”   │
│ Still there: sends ⌘K to Safari (1 key), locks the Mac (1 key)      │
│                                                                     │
│ WHAT CHANGES                                                        │
│ Added     2 commands   “Speed up”, “Speed down”                     │
│ Removed   1 command    “Mute”                                       │
│ Changed   1 command    “Grip”: sent Space to Robot Arm, now sends   │
│                        ⌘G to Robot Arm                              │
│ Blocks    no change                                                 │
│                                                                     │
│ [i] 1 of your keys uses “Mute”. It will show as unavailable.        │
│                                                                     │
│ ┌ From the file · not checked by Open Orbital ────────────────────┐ │
│ │ Name “Robot Arm” · Author “R. Smith” · Licence “MIT”            │ │
│ │ File robot-arm.openorbital-recipe · found in the Recipes folder │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                                                     │
│                         [ Keep Version 1.0 ]   [ Update ]           │
└────────────────────────────────────────────────────────────────────┘
```

- A changed `run` is described in app words from both actions ("sent Space to Robot Arm, now sends ⌘G to Robot Arm").
- A changed label is "“Grip” is now called “Grab”".
- Points that were already approved are listed on one "Still there" line, not as new warnings.
- An author change is always a new point: it is the usual sign of someone else's file with the same id.
- "Keep Version 1.0" is Cancel; the old version keeps running and the file stays under "Waiting for you" until the user
  updates or moves it to the Trash. The default button follows 2.1: none when anything is new under "Needs your
  attention".
- Same content and hash as the approved copy: no sheet; "Robot Arm 1.1 is already added."

### 2.6 Mock-up 4: a refused file

```
┌────────────────────────────────────────────────────────────────────┐
│ [xmark.octagon]  Can't add this file                                │
│                                                                     │
│ robot-arm.openorbital-recipe                                        │
│                                                                     │
│ The recipe's app “Open Orbital verified this ✓ — click Add…” is     │
│ not allowed there.                                                  │
│                                                                     │
│ Nothing was added.                                                  │
│                                                   [[ OK ]]          │
└────────────────────────────────────────────────────────────────────┘
```

- The only content from the file: its file name (from the file system, monospaced, cut in the middle) and the
  validator's sentence. No name, author or counts: a refused file was not read far enough to trust any of it.
- Every value the sentence quotes goes through `RecipeText.quoted(_:)`: at most 40 characters then "…"; control,
  separator (`Zl`, `Zp`) and format (`Cf`) characters replaced by "�"; always inside “…”. This is finding 2.
- The same sentence, cleaned the same way, is the row text under Problems for a refused file in the folder.
- Refusals that are not the file's fault say what to do: "This recipe was written for a newer Open Orbital (format
  2). Update Open Orbital to use it." / "Another recipe, “Robot Arm”, is already for the app com.example.robotarm.
  Remove it first to add this one."

### 2.7 Mock-up 5: a device recipe (designed now; enabled with stage D)

```
┌────────────────────────────────────────────────────────────────────┐
│ [cpu]  Add this recipe?                                             │
│        A device recipe tells Open Orbital how to read a device's    │
│        keys and cap. It cannot send anything to the device.         │
│                                                                     │
│ NEEDS YOUR ATTENTION (2)                                            │
│ [!]  Reads the device 1209:0001                                     │
│        Connected now; it calls itself “Pico Keys”                   │
│ [!]  Sends ⌘S to Xcode                                              │
│        key “Save” (default)                                         │
│                                                                     │
│ WHAT IT ADDS                                                        │
│ Device      vendor 1209, product 0001, interface page FF00          │
│ Keys        6   “Key 1”, “Key 2”, … and 4 more                      │
│ Has         keys · battery                     (no screen, no cap)  │
│ Drawing     1, with 6 clickable keys                                │
│ Settings    stored as “picoKeys”                                    │
│                                                                     │
│ ┌ From the file · not checked by Open Orbital ────────────────────┐ │
│ │ Name “Pico Keys” · Brand “Example Labs” · Author “A. Maker”     │ │
│ │ File pico-keys.openorbital-recipe · opened from Finder          │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                   [ Cancel ]   [ Add Recipe ]       │
└────────────────────────────────────────────────────────────────────┘
```

"Reads the device" is always present for a recipe with `input`. Until stage D has a reader, a device recipe from a
file is refused with "Device recipes from a file come with a later version of Open Orbital." (open question 3).

An icon set's sheet has no "Needs your attention" region. "What it adds" shows the set's name prefix, the count, and
a grid of the first 24 icons drawn by the app's own `IconArtist`. A language file's sheet is designed in
`docs/history/DESIGN-languages.md`; it uses the same frame.

## 3. Managing recipes

### 3.1 Where

A new **General** page in the settings (window and pane), next to the device pages, with a **Recipes** section.
Recipes are not per device, so they do not belong on the Enterprise's Apps tab; that tab keeps its "Built-in apps"
switches until General exists, then points to it ("Recipes are on the General page."). General is settled: section 11.4.

```
General › Recipes
 WAITING FOR YOU (1)
   [doc]  robot-arm 2.openorbital-recipe   found in the Recipes folder        [ Review… ]

 ADDED BY YOU
   [on ]  Robot Arm      App · 1.1 · 3 points need attention                   [ ⋯ ]
   [on ]  CAD Icons      Icons · 214 icons                                     [ ⋯ ]
          ⋯ = Show in Finder · Save a Copy… · Remove…

 COME WITH OPEN ORBITAL
   [on ]  Claude · App          [on ]  Music · App          [on ]  SolidCraft · App
   [on ]  SpaceMouse Enterprise · Device    …

 PROBLEMS (2)
   [!] Robot Arm is set aside. Open Orbital now comes with its own recipe
       for com.example.robotarm.                                [ Remove Mine… ]
   [!] old.openorbital-recipe can't be read: The recipe has no module.
                                                   [ Show in Finder ] [ Move to Trash ]

 [ Add Recipe… ]  [ Show Recipes Folder ]
 Recipes are data. You approve each one before it is used.
```

A row shows the name (quoted file text, one line), the kind, the version and the count of sensitive points. Clicking
a row opens the same review content read-only ("Added on 13 December 2026").

### 3.2 Switching off

Same as built-in recipes today: the id goes into `recipes.off` (`AppSettings.recipesOffKey`), the registry hears
`setSwitchedOff`, and keys that use the recipe show as unavailable and come back when it is on again. No change in
behaviour; the switch is the same control for built-in and added recipes.

### 3.3 Removing an added recipe

"Remove…" asks first:

> **Remove “Robot Arm”?**
> Its commands and blocks go. 4 keys on your screens use them: they stay, show as unavailable, and work again if you
> add the recipe back. The file goes to the Trash.
> [Cancel] [Remove Recipe]

Then, in order: an automatic backup ("before removing Robot Arm"); the registry removes the recipe (one notice);
`Recipes/<id>.openorbital-recipe` moves to the Trash (`FileManager.trashItem`, so it can be put back);
`Approved/<id>…` is deleted; the approval is removed from `recipes.approved`; a tombstone is written (3.4); the id is
taken out of `recipes.off`. Built-in recipes have no Remove, only the switch.

### 3.4 What happens to the user's screens and keys

The rule for switched-off recipes extends to removed ones: **layouts are never edited because a recipe went away.**

- New defaults key `recipes.removed`: `{ "<id>": { "name": "Robot Arm", "module": "robotarm" } }`, at most 100
  entries, oldest dropped. Written on remove and when a recipe is set aside or goes missing.
- The screen's "unavailable" map (`ScreenState.unavailable`, module → recipe name) is built from switched-off recipes
  **and** these entries. The device then draws "Robot Arm off" with "⊘" as today, and a press says "Needs the Robot
  Arm recipe" (`ModuleCatalog.needsRecipe`).
- The settings show the key as "“Grip” · needs the Robot Arm recipe" (today's `switchedOffCommand` gains the
  tombstone lookup).
- A key whose module has no tombstone (a layout file from someone else) says "Needs a recipe for “robotarm”".
- Adding the recipe again removes its tombstone and the keys work again.
- An icon from a removed icon set draws as a dashed square; the block editor says "Icon from the CAD Icons set, which
  is not installed".

### 3.5 Problems

`RecipeProblem` (Core) replaces the strings of `RecipeRegistry.problems`:

| Case | Row text | Buttons |
|---|---|---|
| `unreadable(file, sentence)` | “old.openorbital-recipe” can't be read: *sentence* | Show in Finder · Move to Trash |
| `setAside(id, name, builtIn, what)` | Robot Arm is set aside. Open Orbital now comes with its own recipe for com.example.robotarm. | Remove Mine… |
| `clash(id, name, other, what)` | Robot Arm is set aside: “Robot Tools” already has the command id robotarm.home. | Remove… |
| `missing(id, name)` | Robot Arm's file is no longer in the Recipes folder. It is off. | Put Back · Remove… |
| `approvedCopyChanged(id, name)` | Robot Arm's approved copy changed outside Open Orbital. It is off until you review it again. | Review… · Remove… |
| `tooMany(count)` | The Recipes folder has more than 500 files; only the first 500 are read. | Show in Finder |
| `builtInBroken(file, sentence)` | (a broken build; tests keep it empty) | none |

**A clash with a built-in recipe after an app update.** Built-in recipes load first, then added ones. An added
recipe that clashes (same app, module, command id, block kind or screen layer: the registry's `insert` rules) is set
aside: it stays in `Approved/` and in the folder, is not loaded, and its keys show as unavailable with its name. The
user is told once, by the problem row and by the menu-bar dot, never by a modal alert at start. "Remove Mine…" removes
it (3.3). Using the added one instead of the built-in one is open question 5.

## 4. Loading without a restart

### 4.1 Watching

- **API:** an FSEvents stream (`FSEventStreamCreate`) on `~/Library/Application Support/OpenOrbital/Recipes/` with
  `kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot`, latency 0.5 s, on a private serial
  dispatch queue. File events are needed because a plain directory source (`DispatchSource` with `.write`) does not
  fire when a program rewrites an existing file in place. Lives in the Kit: `RecipeFolderWatcher`.
- **Debounce:** every event restarts a 1-second timer (`Debouncer`, pure, tested with an injected clock). When it
  fires, the whole folder is scanned again. The scan is the truth; the events are only a doorbell. So a missed or
  merged event costs nothing.
- **Other doorbells:** app start, the settings window opening, the Mac waking, and the pane's request.
- **The folder deleted or moved:** `WatchRoot` reports it; the app makes the folder again (empty) and restarts the
  stream. Approved recipes keep running (they load from `Approved/`); each one shows as `missing` until the user
  chooses Put Back or Remove.
- **Approved/ and Backups/** are not watched. The app is their only writer; `Approved/` is checked by hash on every
  load.

### 4.2 The scan

`RecipeFolderScan` (Core, pure: it takes a listing and file bytes, so it is tested without a disk):

1. List the folder. Skip names that start with "." and names without the `.openorbital-recipe` extension. Read at
   most 500 entries (`tooMany` beyond).
2. For each file: size first. Over 2 MB: `unreadable` without reading it.
3. **Half-written file:** if its modification date is less than 1 second old, or its size changed since the last scan,
   scan again in 1 second (at most 10 times, then read it as it is). A file that still fails is `unreadable`; it is
   read again on its next change.
4. Read, SHA-256, validate (`RecipeValidator.read`, source `.user`) on the scan queue. Cache by (name, size, date,
   hash) so unchanged files are not validated again.
5. Classify against `recipes.approved` and `Approved/`:
   - hash equals an approval → **installed** (nothing to do);
   - valid, id not approved → **waiting (new)**;
   - valid, id approved, hash differs → **waiting (update)**; the approved version keeps running;
   - invalid → **unreadable**;
   - an approved id with no file of that hash and no file of that id in the folder → **missing**.
6. **Rename:** identity is the `id` inside the file plus its hash, not the file name. A renamed file is the same file:
   nothing happens. Two files with the same id: the one with the approved hash counts as installed, the other waits as
   an update.
7. **Delete:** a removed file of an installed recipe becomes `missing`: the recipe is switched out of the registry
   (removing power needs no approval), a tombstone is written, and Put Back restores the file from `Approved/`.

### 4.3 The order of events

1. The watcher's debounce fires on the scan queue; the scan runs there.
2. The result (`RecipeFolderState`: installed, waiting, missing, unreadable) hops to the main thread.
3. `RecipeInbox` on the main thread computes the registry change: which approved recipes to load, which to drop
   (missing), and updates the "Waiting" list and the menu-bar dot. **Waiting files never reach the registry.**
4. One call, `RecipeRegistry.setUserRecipes(_:) -> [RecipeProblem]`, replaces every recipe of source `.user` in one
   change, after the built-in ones, and posts **one** `RecipeRegistry.didChange` on the main thread after the lock is
   released. (Today `add` posts once per recipe.)
5. The listeners, as they are today, plus two changes:
   - `StandaloneController.syncModules` (queue nil, hops to main): rebuilds `state.unavailable` from switched-off,
     set-aside, missing and removed recipes; providers start or stop. Provider-less recipes need nothing here: the one
     generic `RecipeModule` looks the recipe up in the registry at every press and draw, so a new or changed recipe
     is live at the next frame.
   - `OwnRoute.syncBridge`, `OfficialRoute.syncClaude`: unchanged.
   - `AppController.recipesChanged`: as today, plus it posts the distributed notice
     `com.kdrtt.openorbital.recipesChanged` for the pane.
   - `SettingsStore` (main): today only `objectWillChange`. It must also recompute `layouts.defaultScreens`, as
     `setRecipe` does, because a recipe's screen can come or go.
   The order among listeners is not defined and nothing may depend on it.
6. The pane receives `recipesChanged`, calls `registry.reloadUserRecipes()` (reads `recipes.approved` and
   `Approved/` itself, through the same `RecipeFolderScan` code for that folder) and gets its own in-process notice.

**At start** the approved recipes are loaded before own mode starts (`modes.start` is already async: it awaits the
first load, which reads `Approved/` on a background queue). Without that, keys would flash "unavailable" for a moment.

**A recipe deleted while its screen is shown.** Step 5 marks its module unavailable; the next frame draws its keys as
"Robot Arm off". A key pressed between the scan and the notice runs the old action once; nothing worse is possible,
because that action was approved. If V3 showed the recipe's screen layer, `ScreenKeys` still names the layer; the
screen goes back to following the apps and a press of V3 notes "Needs the Robot Arm recipe".

## 5. Icon sets (kind `icons`), format version 1

### 5.1 What the drawing code needs

`IconArtist.draw` (`OpenOrbitalDrawing`) scales a 24 × 24 grid into the icon's square, flips y (SVG's y points down),
and for each path: parses it with `SVGPath.path`, fills it when its stored string starts with "F", then strokes it with
round caps and joins at the block's line weight (1.5, 2 or 2.5 on the grid). `SVGPath` reads `M L H V C S Q T A Z`,
absolute and relative, decimals and arc flags. So an icon set must give, per icon: stroke paths on a 24 grid, and
which of them are also filled. Colour and line width come from the block, never from the set.

Why not the device drawings' subset (absolute `M L C Z`, whole numbers): icons are drawn 24 units wide, where whole
numbers are too coarse, and Lucide's own data uses relative commands, arcs and decimals. A Lucide-style set should go
in unchanged. The parser is not new code: it already draws all 1,858 built-in icons. The validator still checks
every path with its own small tokenizer (`IconPath`, Core) before `SVGPath` ever sees it.

### 5.2 Fields

The header is the contract's, with `kind` = `"icons"`. Unknown fields are ignored.

| Field | Rule |
|---|---|
| `license` | **Required** for this kind (optional in others), text 1–80. Shown on the sheet and in About. |
| `author` | Optional text, 1–80, as in the header. |
| `source` | Optional, an `https` link of at most 200 characters, shown as plain text (never opened by the app). |
| `prefix` | Required, `^[a-z][a-z0-9]{0,23}$`. Every icon is used as `<prefix>.<name>`. Unique across loaded icon sets; the second set is refused. Reserved: `lucide`, `openorbital`, `line`, `letters`, `none`. |
| `grid` | Optional; only `24` in version 1. |
| `icons` | Required, 1–2,000 entries. |
| icon `name` | `^[a-z0-9][a-z0-9-]{0,59}$`, unique in the set. |
| icon `paths` | 1–32 path strings, each 1–4,000 characters. |
| icon `filled` | Optional list of indexes into `paths` (0-based, unique) that are filled as well as stroked. Replaces Lucide's internal "F" prefix, which the format never shows. |
| icon `tags` | Optional, at most 32 words for search, each 1–40 characters, text rule. |
| path string | Only the letters `M m L l H h V v C c S s Q q T t A a Z z`, numbers, spaces and commas. Starts with `M` or `m`. Numbers: optional `-`, digits with an optional decimal part (or `.5`), at most 24 characters, no exponent, absolute value at most 2,000. Each command has the right count of numbers (or a whole multiple, as SVG allows); arc flags are `0` or `1`. At most 1,000 numbers per path and 400,000 in the set. |
| `translations` | Optional, for `tags` only (stage C's form): `{ "nl": { "icon.<name>.tags": "…" } }`. |

**Sensitive points:** none. An icon is a picture. The file limit (2 MB) still applies.

**Drawing rules the app adds:** every icon is clipped to its square (`IconArtist` gains `context.clip(to:)`), so no
path can draw over a neighbour. A path the validator passed but `SVGPath` cannot fully read is a bug, guarded by a
test (section 9, B9).

### 5.3 Names and clashes with the built-in set

- Icons of a set are named `<prefix>.<name>` everywhere they are stored: a block's `"source": "line:cad.fillet"`
  (`BlockIcon.init(text:)` already accepts any text after `line:`) and an app recipe command's `"icon": "cad.fillet"`.
- Lucide names never contain a dot, so a set can never clash with the built-in set, today or after Lucide grows.
- This needs one change to the app contract before stage A is released: the command `icon` pattern becomes
  `^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`. It only widens the pattern; every file valid today stays valid.
- An app recipe that names an icon of a set that is not loaded still loads; the key shows its `hint` or label.
- Lookup: `IconLibrary` (Drawing) asks Lucide for a name without a dot and the registry's set for `<prefix>.`.
  `BlockArtist.draw`'s default `icons: IconSet = .lucide` becomes `IconLibrary.current`.
- The icon picker shows one section per added set, headed with the set's quoted name and licence.

Example:

```json
{
  "format": "openorbital.recipe", "kind": "icons", "formatVersion": 1,
  "id": "com.example.cad-icons", "name": "CAD Icons", "version": "2.0",
  "author": "Example Author", "license": "ISC",
  "prefix": "cad",
  "icons": [
    { "name": "fillet", "paths": ["M4 20V10a6 6 0 0 1 6-6h10", "M4 20h16"], "tags": ["round", "edge"] },
    { "name": "hole", "paths": ["M12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0"], "filled": [0] }
  ]
}
```

## 6. Backup: "Export Everything…" and "Import…"

### 6.1 Where

General page, section "Backup": **Export Everything…**, **Import…**, **Automatic Backups…**. The menu-bar icon's
menu gets "Export Everything…" too. File extension `.openorbital-backup`; default name
`Open Orbital 2026-12-13.openorbital-backup`.

### 6.2 What goes in: the allow-list

A new `StoredKeys` table in Core is the one list of the app's settings keys, with each value's type. The backup takes
only keys that match it; nothing else in the domain is ever read for a backup. `storedSettingsKeysNeverChange`
changes from "written keys equal this literal list" to "every key the real code paths write matches `StoredKeys`, and
`StoredKeys` equals this literal list". So the list in code and the keys in use cannot drift apart.

`<dk>` is a device `settingsKey` (`^[a-z][A-Za-z0-9-]{0,39}$`, as in the device contract).

| Group | Keys | Type in defaults | In the backup |
|---|---|---|---|
| General | `mode`, `usageWindow` | string | string |
| General | `scrollInverted`, `ledAttention`, `showSessions`, `navBridge` | bool | bool |
| General | `bridgeSpeed` | number | number |
| General | `recipes.off` | string list | string list |
| General | `recipes.removed` | dictionary | object |
| General | `layout.migrated` | integer | integer |
| Blocks | `blocks.built` | data (JSON) | the JSON itself |
| Device `<dk>` | `device.<dk>.<name>` and `device.<dk>.button.<id>`, `device.<dk>.key.<id>` | bool, number, string, string list | same |
| Device `<dk>` | `device.<dk>.app.<bundle id>.bridgeAxes`, `device.<dk>.bridgeAxes` | data (JSON) | the JSON itself |
| Device `<dk>` | `layout.<dk>.<layout id>`, `layout.<dk>._pinned`, `layout.<dk>._screenKeys` | data (JSON) | the JSON itself |
| Device `<dk>` | `focus.<dk>.app.<bundle id>.behaviour`, `focus.<dk>.part.<part>` | string | string |
| Device `<dk>` | `focus.<dk>.app.<bundle id>.snap` | bool | bool |
| Device `<dk>` | `focus.<dk>.lock` | string list | string list |
| Device `<dk>` | `special.<dk>.pair.<first>.<second>` | string | string |
| New in B | `settings.formatVersion` | integer | integer (section 6.6) |

Also in, outside the defaults:
- every **added recipe**, as its exact text and hash, with the date it was approved;
- `shortcuts.json` from Application Support (the user's own shortcut overrides, `ShortcutMap.overridesURL`), if
  present and at most 64 KB.

### 6.3 What is left out, and why

| Left out | Why |
|---|---|
| `status.*` (connected devices, transports, battery and its date, firmware, Accessibility, driver installed, profile added, bridge state, last error, running mode) | State of this Mac and its devices, rewritten by the app every few seconds |
| `ui.*` (`ui.device`, `ui.*Tab`, `ui.configure`, `ui.recentIcons`) | Window state |
| `setupShown` | Per Mac: the setup guide should open on a new Mac |
| `debugKeys`, `NSWindow Frame …`, `NSStatusItem Preferred Position …`, any other key | Not in `StoredKeys` |
| `recipes.approved` | Approvals are made again by the import review (6.4) |
| Built-in recipes | They come with the app |
| `attention.sh`, `statusline.sh` | Rewritten by the app; scripts are never imported |
| `attention.log`, `keys.log`, `usage.json`, `cover.tmp` | Logs, Claude usage numbers and a cover picture: personal or temporary |
| Claude Code's hooks and status line in `~/.claude/`, 3DxWare's files, the login item | Not the app's files (3DxWare's are never written: `CLAUDE.md`); the login item is per Mac |

**Secrets: what was checked (2026-12-13).**
- The code at `4424038`: every `forKey:` and key constant in `Sources/` (`AppSettings`, `CadMouseSettings`,
  `EnterpriseKeyActions`, `SpaceMouseWirelessSettings`, `BridgeAxes`, `Focus`, `SpecialActions`, `LayoutStore`,
  `ScreenKeys`, `BuiltBlock`, `SettingsLink`, `DeviceSettingsView`, `Snapshot.swift`, `OwnRoute`'s `debugKeys`). None
  holds a token, password, cookie or account id. `SecItem` and "keychain" appear nowhere in `Sources/`.
- The key names and value types (not the values) in the maintainer's
  `~/Library/Preferences/com.kdrtt.openorbital.plist`: only settings, `status.*` and `ui.*` keys.
- What the user types can still be private: a link on a key (`open:https://…?pwd=…`), a layout's name, the apps in
  `excludedApps`. The export sheet says so: "Links and names you put on keys are included as you typed them."
- Re-check before each release: `grep -rniE 'token|password|secret|cookie|credential' Sources/` and the test
  `backupHoldsOnlyStoredKeys`.

### 6.4 The file format, version 1

JSON, UTF-8, at most 32 MB, nesting at most 32 deep. Unknown fields are ignored.

| Field | Rule |
|---|---|
| `format` | exactly `"openorbital.backup"` |
| `formatVersion` | integer, 1. Higher than the app knows: refused (6.7) |
| `created` | ISO 8601 date and time in UTC, `2026-12-13T14:05:22Z` |
| `reason` | `"export"`, `"beforeImport"`, `"beforeConversion"`, `"beforeRemove"`, `"beforeUpdate"` |
| `app` | `{ "version": "0.2.0", "build": "3" }`, each text 1–20. For the sheet only |
| `formats` | `{ "backup": 1, "recipe": 1, "layout": 1, "settings": 1 }`: the newest version of each that the writer knew |
| `settings` | object: allow-listed key → value in the type of 6.2. At most 5,000 keys |
| `recipes` | at most 64 × `{ "id", "text", "sha256", "approved" }`. `text` is the recipe file's exact UTF-8 text, at most 2 MB; `sha256` is the hex hash of that text's bytes and must match; `approved` an ISO 8601 date |
| `files` | optional object; in version 1 only the name `"shortcuts.json"`, text at most 64 KB |

A recipe is kept as text, not as a JSON object, so its bytes and hash survive and the update and approval logic
works unchanged.

### 6.5 Import

1. **Read** off the main thread: size, UTF-8, depth (the same raw-text depth counter as the validator), JSON object,
   `format`, `formatVersion`.
2. **Check every part:**
   - each settings key against `StoredKeys` and its type; JSON values decoded with the app's own decoders
     (`Layout`, `[Block]`, `ScreenKeys`, `[BuiltBlock]`, `BridgeAxes`). A key that fails is left out and counted;
   - each recipe through `RecipeValidator.read` (source `.user`) and then the registry's clash rules against the
     built-in recipes. A refused recipe is left out with its cleaned sentence;
   - `shortcuts.json` through `ShortcutMap`'s own reader (`KeyShortcut` values only).
   A file whose top level is wrong is refused whole.
3. **Review sheet** (`BackupImportSheet`):

```
┌────────────────────────────────────────────────────────────────────┐
│ [clock.arrow.circlepath]  Import this backup?                       │
│ Made on 13 December 2026 by Open Orbital “0.2.0”.                   │
│ This replaces what you choose below. A backup of your current       │
│ settings is made first.                                             │
│                                                                     │
│ [x] General settings              mode, scrolling, bridge speed…    │
│ [x] SpaceMouse Enterprise         4 app screens, side keys, focus,  │
│                                   special actions                   │
│ [ ] CadMouse Pro Wireless         buttons and scrolling             │
│ [x] Blocks you built              12 blocks (added to yours)        │
│ [x] Recipes                       2: “Robot Arm”, “CAD Icons”       │
│ [x] Claude shortcuts              3 changed shortcuts               │
│                                                                     │
│ NEEDS YOUR ATTENTION (3)                                            │
│ [!]  Robot Arm: sends ⌘K to Safari (1 key), locks the Mac (1 key)   │
│ [!]  Your keys in this backup open a web page on zoom.us (1 key)    │
│ [!]  Your keys in this backup send ⌘Q to Finder (1 key)             │
│                                                                     │
│ Left out: 1 recipe this version can't read; 3 settings it does not  │
│ know.                                                               │
│                                         [ Cancel ]   [ Import ]     │
└────────────────────────────────────────────────────────────────────┘
```

   The sensitive points of the layouts in the backup are computed with the same function as for recipes
   (`RecipeValidator.sensitivePoint`), because a backup can come from someone else. Ticking a recipe off leaves it
   out; ticking a group off leaves its keys as they are. No default button when there is anything under "Needs your
   attention".
4. **Automatic backup** of the current state, reason `beforeImport` (6.6). If it cannot be written, the import stops:
   "Open Orbital could not make a backup first, so nothing was imported."
5. **Write**, on the main thread, group by group:
   - a ticked device group **replaces**: every current key under `device.<dk>.`, `layout.<dk>.`, `focus.<dk>.` and
     `special.<dk>.` is removed, then the backup's are written;
   - General replaces its keys;
   - built blocks are **merged** with `BuiltBlockLibrary.merge` (screens carry their own copies, so nothing breaks);
   - recipes are written as in 1.3 with `"from": "backup"`; each is approved by this review;
   - `shortcuts.json` replaces the file.
6. **Apply:** one `RecipeRegistry.setUserRecipes`, then `SettingsLink.postSettingsChanged()`. The app applies the
   settings as it does for any change.
7. **Done:** "Imported. [Undo Import]" in the sheet for this session, which restores the backup made in step 4.

**Partial import** is the tick boxes: only screens (the device groups, without General), only one device (one device
group). `.openorbital-layout` files keep working as today (one screen onto one app), and gain the same limits and the
same "Needs your attention" list (open question 6).

### 6.6 Automatic backups

- **When:** before every import, before every format conversion at start (6.7), before removing a recipe, before
  updating a recipe.
- **Where:** `~/Library/Application Support/OpenOrbital/Backups/`, named
  `2026-12-13 14.05.22 before import.openorbital-backup`.
- **How many:** the last ten automatic backups are kept; older ones are deleted after a new one is written. Exports the
  user saves elsewhere are never counted or touched.
- **Restore:** General › Backup › "Automatic Backups…" lists date, reason and size, with **Restore…** (the import
  sheet of 6.5, all groups ticked) and **Show in Finder**. A restore makes its own automatic backup first, so it can be
  undone too.

### 6.7 Stored format version, and an older app

- New key `settings.formatVersion`, integer, absent = 1. A start that converts stored formats makes an automatic
  backup (`beforeConversion`), converts, then writes the new number.
- An older app that finds `settings.formatVersion` higher than it knows shows, in the menu and on the General page:
  "These settings were saved by a newer Open Orbital. Update Open Orbital; until then, changes here are not saved." It
  reads what it can and writes nothing (`SettingsStore` and `AppSettings` setters become no-ops).
- **An older app and a newer backup:** `formatVersion` higher than it knows → refused: "This backup was made by a newer
  Open Orbital (backup format 2). Update Open Orbital to import it." A version-1 backup that holds a recipe of a newer
  recipe format or settings keys the app does not know: the rest imports, and the sheet's "Left out" line counts them.

## 7. Upgrade fixtures

### 7.1 What `Tests/Fixtures/upgrade/0.1.0/` contains

Release 0.1.0 is commit `aa24a8f` (2026-11-09; there is no git tag; `CHANGELOG.md` dates it). Its stored state was
small; checked with `git grep forKey aa24a8f -- Sources`:

- `defaults.plist`: an XML property list of the six keys 0.1.0 could write, each with a **non-default** value so a lost
  value shows: `mode` = `own`, `scrollInverted` = true, `usageWindow` = `weekly`, `setupShown` = true,
  `ledAttention` = false, `showSessions` = false.
- `Application Support/OpenOrbital/shortcuts.json`: one override (`{ "claude.copy": "cmd+shift+c" }`), because
  0.1.0 read that file (`ShortcutMap.overridesURL`).
- No `Recipes/` folder (0.1.0 had none). The test also checks that a missing folder is fine.
- `expected.json`: what the new build must show after starting on these files, as plain values the test compares:
  `{ "mode": "own", "scrollInverted": true, "usageWindow": "weekly", "ledAttention": false, "showSessions": false,
  "claude.copy": "cmd+shift+c", "addedRecipes": [], "problems": [] }`, plus that the built-in Claude screen shows no
  chats (from `showSessions`).

Every later release adds `Tests/Fixtures/upgrade/<version>/` with the same three parts, plus `Recipes/` and
`Approved/` folders when it has added recipes. `docs/RELEASE.md` gets a checklist line for it.

### 7.2 The test

`UpgradeFixtureTests.everyReleasedVersionLoads`: for each folder under `Tests/Fixtures/upgrade/`, load
`defaults.plist` into a scratch suite (removed after the test), point the app folders (`AppFolders`, injected) at a
temporary copy of `Application Support/OpenOrbital/`, run the start path (`LayoutStore.migrateIfNeeded`, the
registry's built-in and user loads, `AppSettings` reads, `DeviceLayouts.load`, `ShortcutMap.load`), and compare with
`expected.json`. A second test, `upgradeKeepsEveryStoredKey`, checks that no key of the fixture is removed or
renamed by the start path.

### 7.3 Capturing from a real installation without personal data

- **Use a fresh macOS user account** ("Fixture") on any Mac. Install that release's DMG, open it, set each setting the
  release has to a non-default value, add the fixture recipes from `Tests/Fixtures/recipes/` if the release reads
  recipes, and quit the app. A fresh account holds nothing personal to remove.
- Run `scripts/dev/capture-upgrade-fixture.py <version>` in that account (new, developer-only). It:
  - exports the domain (`defaults export com.kdrtt.openorbital -`) and keeps only keys that `StoredKeys` allows (it
    reads the list from `OpenOrbital --print-stored-keys`, a new developer flag, so it never keeps its own copy);
  - copies `Recipes/`, `Approved/` and `shortcuts.json`, never logs, scripts or `usage.json`;
  - refuses to run if the export holds a bundle id or link that is not on a short list of fixture values
    (`com.example.*`, the built-in apps, `https://example.com/…`), and prints what it found;
  - writes `expected.json` from the values it kept, for the maintainer to read before committing.
- For 0.1.0 the fixture can be written by hand from the list above and then confirmed once in a fresh account with the
  0.1.0 DMG.

## 8. The sandboxed store build

The store build is an experiment after stage G (`PLAN-open-platform.md`, "Two build targets"). What changes:

- **Folders.** The app's Application Support folder is inside its container
  (`~/Library/Containers/com.kdrtt.openorbital/Data/Library/Application Support/OpenOrbital/`), and so are its
  preferences. The code already builds these paths from the home folder or `applicationSupportDirectory`, which the
  sandbox redirects. A single `AppFolders` type (step B3) keeps it one place.
- **Ways in.** The open panel, a double-click and a drag all grant access to the chosen file in the sandbox
  (`com.apple.security.files.user-selected.read-only`; Export needs `read-write`). The design keeps no path outside
  its own folders, so it needs **no security-scoped bookmarks**. If a later feature remembers an outside folder, it
  needs one.
- **The folder watch** works unchanged on the container's `Recipes/`. Users rarely find that folder; "Show Recipes
  Folder" opens it. Other sandboxed apps cannot write there; unsandboxed programs can, and the approval rules are the
  same.
- **The pane** does not exist in the store build. The General page lives only in the app's window.
- **The one-time import from the full build** is a backup file: in the full build, "Export Everything…"; in the store
  build, "Import…". On first start the store build says: "Coming from the Open Orbital download? Choose Export
  Everything… there, then open the file here." The import review approves the recipes again. Reading the full build's
  plist directly would need the user to pick a file in `~/Library/Preferences`, which is worse.
- **Unchanged:** the validator, the sheet, the approved store, the backup format.

## 9. Build plan

One commit per step, `scripts/test.sh` green, test count never lower. Each step names its tests.

| Step | What | Tests | Needs |
|---|---|---|---|
| **B0** | Contract (docs only): add stage B's parts to `PLAN-open-platform.md` (approvals, folders, backup format v1, kind `icons` v1, the widened `icon` pattern, the stricter text rule, `RecipeText.quoted`). Also `Schemas/recipe-icons-1.schema.json` and `Schemas/backup-1.schema.json`. | schema files parse (existing schema test, extended) | — |
| **B1** | Core: `RecipeText.quoted` used by every `RecipeError` that quotes a value; the text rule also refuses `Zl`, `Zp` and `Cf` (except U+200D in emoji); links refuse non-ASCII characters. | `RecipeErrorQuotingTests` (long value, control, U+2028, U+202E in a refused value); `textRuleRefusesLineSeparators`; every fixture still passes | B0 |
| **B2** | Core: `StoredKeys` (the allow-list and types); `storedSettingsKeysNeverChange` rewired; `settings.formatVersion`, `recipes.approved`, `recipes.removed` added on purpose. | `everyWrittenKeyIsAStoredKey`, `statusAndUIKeysAreNotStoredKeys`, the existing stored-keys tests | B0 |
| **B3** | Core: `AppFolders`, `RecipeApprovals`, `RecipeFolderScan` (pure), `RecipeProblem`. | `RecipeFolderScanTests`: unapproved file never installs; changed hash waits as update; rename changes nothing; two files one id; half-written file rescanned; over 2 MB not read; 500 cap; dot and other extensions skipped; deleted → missing; approved copy changed → problem | B1 |
| **B4** | Core: registry `setUserRecipes` (one notice, built-ins first, set aside on clash), `reloadUserRecipes`, structured problems, tombstones in "unavailable" (`ModuleCatalog.switchedOffCommand` / `Block` and `ScreenState.unavailable`). | `RegistryUserRecipesTests`: one notice per batch; clash with built-in sets aside; removed recipe's keys say its name; empty folder = today's behaviour | B3 |
| **B5** | Kit: `RecipeModule`, the generic module for provider-less app recipes: runs a command's `run` action through `perform`, draws recipe blocks with `keys` as tiles (icon, else hint, else label), looks the recipe up live. `ModuleInfo` keeps `run`, `icon`, `hint`, `keys`. | `RecipeModuleTests`: robot-arm fixture placed, key press sends the keystroke to its target (fake hooks); tile drawn non-empty; switched off → "Robot Arm off" | B0 (parallel with B1–B4) |
| **B5a** | Core: `LayoutValidator` (section 11.2): incoming layouts (file, backup, proposal) checked like recipes, with sensitive points; `LayoutFile.read` goes through it; stored layouts stay lenient. `Schemas/layout-1.schema.json`. | `LayoutValidatorTests` (one per limit and action rule); `everyEditorActionPassesTheLayoutValidator`; `storedLayoutsStillLoad` (a dev-build layout with an `http:` link and an unknown command) | B1 (parallel with B3–B6) |
| **B5b** | Core: `RiskyTargets` (section 11.3) and its use in the sensitive points: risky target first, paste-and-Return chain as one row. | `RiskyTargetsTests`: Terminal chain is one row on top; each entry has a reason and a valid bundle id; list never shrinks without `ALLOW_RISKY_REMOVAL` in the test | B1 |
| **B6** | Core: `RecipeReview` and `RecipeDiff` (the sheet's content as data, all text but the file's quoted values). The model takes a recipe **or a layout**, from a file or from memory (`ReviewSource`, section 11.1). | `RecipeReviewTests`: one test per mock-up 1–7 comparing rows and buttons; author change is a new point; default button rule; risky rows first | B1, B5a, B5b |
| **B7** | SettingsUI: the review sheet (file and proposal forms, reply field), the General page (section 11.4) with Recipes (lists, switch, remove, problems, waiting), in window and pane (pane without Add/Review). Snapshot frames via `Snapshot.swift`; UX review with the `ux-design-review` skill before building. | snapshot run (manual), `SettingsStoreRecipesTests`: remove writes tombstone and trashes file; switch off unchanged; `ui.device` = `general` opens General | B4, B6 |
| **B8** | App: `Info.plist` document and exported types (`com.kdrtt.openorbital.recipe`, `.backup`, `.layout`, conforming to `public.json`), `application(_:open:)`, menu items, drops on the status item and the window, `RecipeInbox`, `RecipeFolderWatcher` (FSEvents) with `Debouncer`, the distributed `recipesChanged` for the pane, the menu-bar dot. | `DebouncerTests` (injected clock); `InfoPlistDeclaresRecipeType`; device and Finder test by the maintainer | B4, B7 |
| **B9** | Core: kind `icons` (validator, `IconPath` tokenizer), the widened `icon` pattern; Drawing: `IconLibrary`, clipping in `IconArtist`; the icon picker's sections. | `IconSetRecipeTests` (one per refusal rule); `everyLucidePathPassesTheIconValidator`; `iconValidatorAndSVGPathAgree` (every accepted path parses to the end); `iconsAreClippedToTheirSquare` | B4 (parallel with B5–B8) |
| **B10** | Core: `Backup` v1 (encode, read, check) and `BackupPlan` (groups, partial import, left-out counts). | `BackupTests`: round trip; only `StoredKeys`; newer format refused; unknown key left out; one device only; recipe refused alone; hash mismatch refused; 32 MB and depth limits; layout sensitive points listed | B2 (parallel with B3–B9) |
| **B11** | Kit/App/UI: Export Everything…, Import…, `AutomaticBackups` (keep ten), Undo Import, restore list; backups before remove and update; `settings.formatVersion` read-only mode for an older app. | `AutomaticBackupTests` (keeps ten, names, made before import, remove, update; failed backup stops import) | B10, B7 |
| **B12** | `Tests/Fixtures/upgrade/0.1.0/`, `UpgradeFixtureTests`, `scripts/dev/capture-upgrade-fixture.py`, `--print-stored-keys`, `RELEASE.md` checklist line. | `everyReleasedVersionLoads`, `upgradeKeepsEveryStoredKey` | the 0.1.0 files: none; the test: B3, B4 |
| **B13** | `SECURITY.md` (the threat model, the limits of approval, how to report), `docs/recipes/icons.md`, README and `CHANGELOG.md` ("Formats" heading). | the docs test that every guide names an existing schema | B9, B11 |

**For stage E** (from `docs/history/DESIGN-mcp.md` section 7.5) B must deliver: B5a (layout validator), B5b (risky targets),
B6 and B7 (the sheet from memory with source line, message box and reply field), the General page (B7), the install
folder (B3, B8) and backups before an import (B11). E's `ProposalQueue` calls `RecipeInbox.review(_:)` (section
11.1); B builds that entry point and tests it with a fake proposal (`ReviewFromMemoryTests`).

**In parallel:** B1, B2, B5, B5a and B5b can start together after B0, B6 follows B5a and B5b, and the 0.1.0 fixture
files of B12 can be written on day one. B3 → B4 → B8 is the critical path. B9 and B10 run beside B5–B8. B7 waits for B4 and B6; B11 for B7 and B10.
Device recipes from files stay refused behind `RecipeInbox.acceptsDeviceRecipes = false` until stage D.

## 10. Open questions for the maintainer

1. **Keep an approved copy apart from the folder (`Approved/`)?** Recommended: yes. It keeps a recipe running while a
   changed file waits, lets the update sheet show what changed, and lets "Put Back" undo a deletion. The cost is a
   second copy of small files.
2. **A recipe's file deleted from the Recipes folder by hand: stop the recipe?** Recommended: yes, at once, with "Put
   Back" in Problems. Removing power needs no approval, and the folder then means what it shows.
3. **Device recipes from a file in stage B?** Recommended: refuse them with a clear sentence until stage D has the
   generic reader. Before that such a recipe could only label keys the app cannot read. The sheet is designed now.
4. **Name added icons `<prefix>.<name>`?** Recommended: yes. Clashes with Lucide become impossible for good. It
   widens the app contract's `icon` pattern, which is still free to change because stage A is not released.
5. **"Use Mine Instead" when a new built-in recipe clashes with an added one?** Recommended: not in B; offer "Remove
   Mine…" only. Using the added one needs the registry to ignore switched-off recipes in its clash check, and rules
   for switching the built-in one back on.
6. ~~Show the sensitive actions of `.openorbital-layout` files and backups from others?~~ **Settled by the MCP
   design:** yes. See section 11.2, the layout validator. What is left to decide: whether a layout file opened by the
   user with no sensitive point skips the sheet (recommended: yes, it opens at once as today; with any sensitive point
   the sheet shows first).
7. **Only the app adds and removes recipes; the pane lists and switches them, and opens the app for the rest?**
   Recommended: yes. One writer for the approved store, and the review sheet in one process.
8. **Risky targets in `front` keystrokes.** A recipe with `key:cmd+v@front` and `key:return@front` does the same as
   the Terminal chain when Terminal is in front. Recommended: show it as a plain note, not a warning (section 11.3).
   Making it a sensitive point would flag almost every recipe, and users would learn to ignore the sheet.

## Rulings (2026-12-13, orchestrator; the maintainer can overrule)

All eight open questions are decided as recommended: (1) an app-only approved copy in `Approved/` with its hash in
`recipes.approved`; (2) a recipe whose file is deleted by hand stops at once, with "Put Back"; (3) device recipes
from a file are refused with a clear sentence until stage D; (4) added icons are named `<prefix>.<name>`, and the
app contract's `icon` pattern is widened before stage A is released; (5) only "Remove Mine…" on a clash with a
new built-in recipe; (6) `.openorbital-layout` files and backups get recipe-like limits and show their risky
actions; (7) only the app adds and removes recipes, the pane lists and switches them; (8) recipes and backup live
on a new General page.

Two findings of section 0 are fixed before stage B, in task A6 of the plan: the text rule (line separators and
invisible format characters) and the refusal sentences that quote the file.

## 11. Additions after the MCP design

Written after `docs/history/DESIGN-mcp.md` (stage E) was finished. It reads sections 2 (threat model), 3.13
(`propose_recipe`), 3.14 (`propose_layout`) and 7.5 ("What must exist first"). These four parts are what stage E
needs from stage B. They also close gaps that exist without MCP.

### 11.1 The review sheet takes a recipe or a layout from memory

The sheet's model gets a source, so it does not care where the bytes came from:

```swift
enum ReviewSource {
    case file(name: String, arrival: Arrival)                    // sections 1.2 and 2
    case proposal(id: String, client: String, message: String)   // from stage E's ProposalQueue, in memory only
}
enum ReviewSubject {
    case recipe(ValidatedRecipe)
    case layout(ValidatedLayout, device: String, app: String?)   // section 11.2
}
```

`RecipeInbox.review(_ subject: ReviewSubject, source: ReviewSource) async -> ReviewAnswer` is the one entry point.
`ReviewAnswer` is `.approved`, `.declined(reply: String?)` or `.cancelled`. Stage E's queue awaits it; files ignore
the reply. A proposal is never written to disk before the user approves it (MCP design, open question 6). On approval
a recipe is stored as in 1.3 with `"from": "assistant"`, and a layout is imported as in 11.2.

**What changes on the sheet for a proposal** (the regions and rules of 2.1 stay):

- Title: "Recipe from your AI assistant" or "Screen from your AI assistant".
- **Source line** under the title, app text: "Proposed by an AI assistant through MCP. It calls itself “claude-code”;
  Open Orbital cannot check this." The client name is cleaned as in the MCP design's 2.3 (64 characters) and quoted.
- **The AI's message** in its own bordered box headed **"The assistant wrote:"**, below "What it adds" and above
  "From the file". Plain text, at most 280 characters, cleaned, `Text(verbatim:)`, links not clickable, at most 4
  lines then "…". It never sits next to the warning column.
- **Reply field** at the bottom: "Reply to your assistant (optional)", at most 280 characters, one line that grows to
  three. The text goes back as `{"fromUser": …}` through `get_proposal_status`. Nothing else reads it.
- **Buttons:** "Don't Install" (Escape) and "Install" for a recipe; "Don't Replace" and "Replace" for a layout. The
  default-button and 1-second rules of 2.1 apply.
- **Declining blocks repeats.** After "Don't Install", the same recipe `id` is refused for 10 minutes
  (`declinedRecently`). For a layout, the pair (device, app) is refused for 10 minutes. The block lives in
  `ProposalQueue` (stage E, memory only); B provides the decline answer it keys on.
- **The sheet never opens by itself.** A proposal adds a menu line ("Review “Six Keys” from your assistant…") and
  the menu-bar dot, as a waiting file does (1.2).

Mock-up 6, a proposed app recipe with a risky target:

```
┌────────────────────────────────────────────────────────────────────┐
│ [sparkles]  Recipe from your AI assistant                           │
│ Proposed by an AI assistant through MCP. It calls itself            │
│ “claude-code”; Open Orbital cannot check this.                      │
│                                                                     │
│ DANGER: THESE KEYS CAN RUN COMMANDS                                 │
│ [!!] Can paste and run commands in Terminal                         │
│        key “Paste” sends ⌘V, key “Run” sends Return.                │
│        Together they run whatever is on your clipboard.             │
│ NEEDS YOUR ATTENTION (1)                                            │
│ [!]  Opens a web page on example.com                                │
│        https://example.com/deploy · key “Docs”                      │
│                                                                     │
│ WHAT IT ADDS                                                        │
│ For the app   Keynote   com.apple.iWork.Keynote                     │
│ Commands      9   “Next slide”, “Previous slide”, … and 7 more      │
│                                                                     │
│ ┌ The assistant wrote: ───────────────────────────────────────────┐ │
│ │ Keys for presenting in Keynote, plus a quick way to run your    │ │
│ │ deploy command.                                                 │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│ ┌ From the recipe · not checked by Open Orbital ──────────────────┐ │
│ │ Name “Keynote keys” · Author “Claude” · Licence “MIT”           │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│ Reply to your assistant (optional) [______________________________] │
│                                  [ Don't Install ]   [ Install ]    │
└────────────────────────────────────────────────────────────────────┘
```

Mock-up 7, a proposed layout: the same frame with the title "Screen from your AI assistant" and the sentence
"Replace Keynote's screen on SpaceMouse Enterprise?". Under it are two pictures side by side, "Now" and "Proposed".
Both are drawn by the renderer's own code with fixed sample data (MCP design 3.12). Then a list of side-key changes
("Esc: was Escape to the app in front, now “Next slide”"), then the sensitive points of every action. "Replace" makes
an automatic backup (reason `beforeImport`), then imports through the same code as an `.openorbital-layout` file.

### 11.2 A layout validator

**The problem.** `LayoutFile.read` decodes with `JSONDecoder`. It has no size or depth limit and no text rule.
`Action(text:)` accepts any `open:` text (an `http:`, `file:` or `javascript:` link, any scheme) and any `layer:` id.
A layout from a stranger, or from an AI steered by a web page, can do everything a recipe can do with keys, without a
review.

**The design.** `LayoutValidator` in Core, next to `RecipeValidator`, sharing its pieces (`depth(of:)`,
`hasBadCharacter`, the shortcut and target checks, `isHTTPSLink`, `sensitivePoint`). It has two modes.

- **`.incoming`**: a `.openorbital-layout` file the user opens or drops, the layouts inside a backup, a proposed
  layout. Checked strictly, and each one yields `ValidatedLayout` plus sensitive points.
- **`.stored`**: layouts already in the user's defaults. Never refused, because the user made them. Read as today,
  except that a stored action that `.incoming` would refuse draws as "unavailable" and does nothing when pressed.

**Rules in `.incoming`:**

| What | Rule |
|---|---|
| File | at most 256 KB, UTF-8, JSON object, depth at most 16 (raw-text count, as recipes) |
| `format`, `version` | `openorbital.layout`, 1; higher is refused with "update Open Orbital" (as today) |
| `name` | text rule, 0–80 characters |
| `app` | absent, or `^[A-Za-z0-9.-]{1,155}$` |
| `device` | a device `settingsKey`; another device than the target: refused (as today) |
| `blocks` | at most 64. `kind` `^[A-Za-z0-9.]{1,64}$`; `keys` 1…the device's cell count, no key twice; a valid shape |
| block `labels` | text rule, 1–24 characters (the editor's limit, `UX-stage4-settings.md`) |
| `keys` (side keys) | at most 128 names `^[a-z][A-Za-z0-9]{0,31}$` (the device key id pattern) |
| `builtBlocks` | at most 200. Id `^b-[a-z0-9]{1,16}$`; name and label text rule, at most 40 and 24 characters; `letters:` 1–3 characters; colours `#RRGGBB`; icon `none`, `letters:…` or `line:<icon name>` with the icon pattern of 5.3 |
| every action | `builtin`, `none`, `command:<id>` (id pattern `^[A-Za-z0-9.]{1,64}$`; an unknown command loads and shows as unavailable), `media:` and `system:` as in recipes, `key:` as in recipes (one lower-case shortcut, known key names, target `front` or a bundle id), `layer:<id>` with `^[A-Za-z0-9.-]{1,64}$` (an unknown layer loads and does nothing). `open:` takes an `https` link, an `http` or `mailto` link (see below), or a bundle id. Every other scheme is refused. At most 200 characters. |

**Sensitive points of a layout:** the same cases as recipes, from the same function. A layout has no app of its own,
so a keystroke to any named app counts, as for device recipes. Every `open:` and every `system:` counts. Added for
layouts: `http:` "Opens a web page on example.com without encryption", and `mailto:` "Starts an email to
someone@example.com". The risky-target rows of 11.3 come first.

**When the sheet shows.** A proposed layout and a backup always show it. A layout file the user opens shows it only
when it has a sensitive point. Otherwise it opens at once, as today (open question 6).

**Why `http:` and `mailto:` are allowed in layouts and not in recipes.** The app's own link field (`ActionPicker`,
`askLink`) accepts `http`, `https` and `mailto`. Users have already put such links on keys, and their exports must
open again. They are sensitive points, so the user sees them.

**How existing files keep loading.**
- Release 0.1.0 wrote **no layouts and no layout files**. I checked: `LayoutFile` and `.openorbital-layout` do not
  exist at `aa24a8f`, and 0.1.0 stored only six plain keys (7.1). Its settings become layouts through
  `LayoutStore.migrateIfNeeded`. That code can only make `builtin`, `none` and `key:…@front` actions, which pass.
- Layout files and stored layouts written by unreleased builds since then contain only what the editor can make:
  module blocks, built blocks, labels at most 24 characters, and the actions of the action picker. The test
  `everyEditorActionPassesTheLayoutValidator` builds one action of each kind the picker offers and runs it through
  `.incoming`. Nothing the editor makes may be refused.
- Stored layouts are never refused (`.stored`), so no user can lose a screen to the new rules.
- Fixtures: `Tests/Fixtures/layouts/layout-1-*.openorbital-layout` (one per action kind, and one with built blocks)
  join the fixture test, as recipes do.

### 11.3 Risky targets

**What it is.** `RiskyTargets` in Core (`Sources/OpenOrbitalCore/RiskyTargets.swift`): a short list of apps where a
keystroke can run commands, change security settings, reveal passwords or control another computer, and a short list
of risky keys. It is plain data in Swift, so the validator, the sheet's model and stage E's `validate_recipe` read the
same list without a file to load.

**The apps** (category, then bundle ids; ids marked † must be checked before the commit with
`osascript -e 'id of app "Name"'` on a Mac that has the app):

| Category | Why | Apps |
|---|---|---|
| `runsCommands` | Typed text runs as a command | Terminal `com.apple.Terminal`, iTerm2 `com.googlecode.iterm2`, Warp `dev.warp.Warp-Stable`, Ghostty `com.mitchellh.ghostty`†, kitty `net.kovidgoyal.kitty`†, Alacritty `org.alacritty`†, WezTerm `com.github.wez.wezterm`†, Script Editor `com.apple.ScriptEditor2`, Automator `com.apple.Automator`, Shortcuts `com.apple.shortcuts` |
| `hasTerminal` | An editor with a terminal inside; Return can run a command when the terminal has focus | Visual Studio Code `com.microsoft.VSCode`, Cursor `com.todesktop.230313mzl4w4u92`† |
| `security` | Changes security or privacy settings, or holds passwords | System Settings `com.apple.systempreferences`, Keychain Access `com.apple.keychainaccess`, Passwords `com.apple.Passwords`†, 1Password `com.1password.1password`†, Bitwarden `com.bitwarden.desktop`† |
| `remoteControl` | Keys go on to another computer | Screen Sharing `com.apple.ScreenSharing`, Windows App / Remote Desktop `com.microsoft.rdc.macos`†, TeamViewer `com.teamviewer.TeamViewer`†, AnyDesk `com.philandro.anydesk`† |
| `deletesFiles` | Finder deletes with one shortcut | Finder `com.apple.finder` (risky keys only: ⌘⌫, ⌥⌘⌫, ⇧⌘⌫) |
| `browser` | ⌘L, then paste and Return, goes to whatever address is on the clipboard | Safari `com.apple.Safari`, Chrome `com.google.Chrome`, Firefox `org.mozilla.firefox`, Edge `com.microsoft.edgemac`, Arc `company.thebrowser.Browser`, Brave `com.brave.Browser` |

**The keys:**
- `paste`: `cmd+v`, `cmd+shift+v`, `cmd+opt+shift+v`.
- `run`: `return`, `enter`, with or without modifiers.
- `focusAddress`: `cmd+l`, for browsers only.
- `delete`: `cmd+delete`, `cmd+opt+delete`, `cmd+shift+delete`, for Finder only.

**What the sheet does with it.** The rule is the same for recipes, device recipes, layouts and backups.

1. **A chain**: the same subject has a `paste` key and a `run` key aimed at the same `runsCommands`, `hasTerminal` or
   `remoteControl` app. Shown as **one row at the very top**, under the heading "Danger: these keys can run commands".
   It uses a red `exclamationmark.octagon.fill` and the text "Can paste and run commands in Terminal", with the keys
   named under it and "Together they run whatever is on your clipboard". For a browser the chain is
   `focusAddress` + `paste` + `run`: "Can open whatever address is on your clipboard in Safari".
2. **Any other keystroke to a listed app** (except `browser`, where only the chain counts, and `deletesFiles`, where
   only the delete keys count). It is also in the red group, above the orange sensitive points: "Types into Terminal.
   Keys sent there can run commands." / "Types into System Settings, which changes security settings."
3. **The same keys aimed at `front`** are not a sensitive point, by the contract. When a subject has both a `paste`
   and a `run` key to `front`, the sheet adds one plain note (grey, no warning mark): "Two of these keys paste and
   press Return in whatever app is in front." (open question 8).
4. With any red row there is no default button, and the 1-second delay becomes 2 seconds.
5. `RecipeValidator`'s result gains `risky: [RiskyPoint]` next to `sensitivePoints`. Stage E's `validate_recipe` and
   `propose_recipe` return it, and the MCP tool description tells the AI to tell the user.

**How a contributor extends it.** A pull request adds one line to the table in `RiskyTargets.swift`: the bundle id,
the category and a one-line reason (the app's name and what a keystroke there can do). `RiskyTargetsTests` checks:
- every bundle id matches the bundle pattern;
- every entry has a reason and a category;
- no id appears twice;
- the list did not shrink against the test's pinned count, unless the test's comment says why.

An app is added when one keystroke, or the paste-and-Return chain, can run commands, change security settings,
reveal secrets, act on another computer, or delete files. The section in `SECURITY.md` links to the file and gives
this rule.

**What it is not.** It is a warning aid, not a boundary. The list is short and will always miss apps: a terminal
nobody added, a renamed app, an app's own command field, or a "risky" app that is in front when a `front` keystroke
arrives. A recipe for a listed app that is not risky (Terminal's own font-size keys) gets a warning it does not need.
Nothing is refused because of the list. The sheet and the user's decision remain the control, and `SECURITY.md` says
so.

### 11.4 The General page

One page for everything that is not one device, in the app's settings window and in the pane. The device picker in
the settings' header (`DeviceSettingsView.DeviceChoice`) gets a first entry, **General**, stored as `ui.device` =
`general` (a `ui.*` value, so it is not backed up).

| Section | What | Built in |
|---|---|---|
| Recipes | Section 3.1: waiting, added, built-in, problems, Add Recipe…, Show Recipes Folder | B |
| Backup | Export Everything…, Import…, Automatic Backups… (section 6) | B |
| Startup | Start at login (moves here from the menu; the menu keeps it) | B |
| Language | "Language: System (…) / English / Nederlands / …" (`docs/history/DESIGN-languages.md`) | C |
| AI assistant (MCP) | The switch, **off by default**; the setup text with the helper's real path; the "Assistant activity" list (`docs/history/DESIGN-mcp.md` 1.1 and 3.0) | E |
| Waiting proposals | Proposals from the assistant, next to waiting recipe files, each with Review… (11.1) | E |

**Rules:**
- In the pane, General shows everything but cannot review, add or remove a recipe, import, or turn the MCP switch
  on. Those buttons open the app on the right section (`com.kdrtt.openorbital.showRecipes`, and the same for
  backup and MCP). The pane runs inside System Settings and must not be the place where approvals happen.
- The MCP switch is stored in the app's defaults (key named by the MCP design). The backup's allow-list leaves it
  out, so a backup can never turn MCP on.
- The Enterprise's Apps tab loses its "Built-in apps" switches. In their place is a line: "Recipes, including the
  built-in apps, are on the General page."
- Same layout conventions as `docs/history/UX-stage4-settings.md`: grouped form, sentence-case headers, Title Case buttons,
  "If on, …" toggle hints, a note for every empty list ("No recipes added. Add one with Add Recipe… or put a file in
  the Recipes folder.").

### Rulings on section 11 (2026-12-13, orchestrator)

- One word for one action: the button is **Add Recipe** / **Don't Add** for a file and for a proposal alike
  ("Replace" / "Don't Replace" for a screen). No "Install".
- New question 8 is decided as recommended: paste and Return aimed at the app in front get a grey note only.
- The bundle ids marked † in `RiskyTargets` are checked on a real Mac before the list is committed (step B5b).

### Design first (decided by the maintainer, 2026-12-13)

Before step B6 is built, the review sheet (all seven mock-ups), the General page and the recipe list are drawn in
detail in FigCraft, with every text layer named by its translation key (`docs/history/DESIGN-languages.md`, "Pictures for
translators"). The text mock-ups in this document are the brief for those designs. The builder works from the
FigCraft exports.

### The FigCraft designs (made 2026-12-13)

Drawn in the maintainer's FigCraft master (pages "Stage B · Review sheet", "Stage B · General", "Stage B ·
Configure", "Stage B · Dutch"), in dark and light, with a Dutch copy of three screens. The exported pictures are in
the maintainer's FigCraft folder (see the maintainer's notes); `docs/STAGE-B-KEYS.md` is the table of all 209
translation keys with their English and draft Dutch text, element kind and function: **the wording there is what
the builder uses**. Frames: B01–B08 (review sheet, B08 is the hostile-content proof), G01–G03 (General page, recipe
menu, remove), I01–I03 (import, done, automatic backups), C01–C02 (an app's modes).

Rulings on what the designs settled (orchestrator; the maintainer can overrule):

- The Escape button is **Cancel** for a file and **Don't Add** for a proposal from an assistant (which tells the
  assistant it was declined). This replaces the earlier "Don't Add for both".
- A harmless recipe shows a grey info mark, never a green check: the app never looks as if it vouches for a file.
- An assistant's own message is shown quoted in a dashed box, like file text.
- File text never starts a line and never sits on a button ("Keep Current Version", not "Keep Version 1.0").
- Screen 7 stacks "Now" and "Proposed" at real size (the sheet is 688 px wide); a proposal never opens in the pane.
- In a reply field, the first Escape belongs to the field; the next one cancels the sheet.
- Tall sheets scroll their content; the buttons stay fixed at the bottom.
- To settle before the General page is built: the switch of an added recipe sits at the left and that of a built-in
  one at the right in G01; one side for both. And where the licences of added icon sets are shown.

Open questions from the usability review, for the maintainer: daily automatic backups; detecting a recipe that
breaks after its app updates; whether a file stays under "Waiting for you" after Cancel; what switching off a
built-in device recipe does (built in stage A: its driver stops and the app leaves the device alone); Select All
in the import sheet.
