History: a working document from the development, kept for reference; it may be out of date.

# Plan: Open Orbital as an open platform

Status: **accepted 2026-12-13**, from the maintainer's architecture sketch of that day; **stages A to F built, stage G
prepared** (2026-12-16; nothing tried by a person on the device yet; the boundary "stop after stage C" was lifted on 2026-12-16). It follows `docs/history/PLAN-app-layouts.md` (stages 1–4b) and replaces that plan's stage 5
("other brands"). The six decisions were taken as recommended: see [Decisions](#decisions-2026-12-13).

## Product description (revised)

**Open Orbital is an open macOS app that puts any input device to work in any app.** A device can have keys, a
screen, a cap, a wheel or lights. For each device and each app, the user chooses what the keys do and what the
screen shows.

Everything the app knows about a device, an app, a language or an icon set comes from a **recipe**: a plain
data file in a published format. The app ships with recipes for three 3Dconnexion devices and for Claude,
Music and SolidCraft. They are ordinary recipes: remove them all and the app still runs.

A user adds a device, an app, a screen or a translation by adding a recipe. No build, no code, no restart.
An AI assistant can write the recipe with the user, through the app's MCP server. The user approves every
recipe before it takes effect.

A recipe is **data, never code**. That one rule is what makes it safe to accept files from strangers.

## The architecture, in the sketch's terms

```
Open Orbital
├─ General            core settings · languages (English, Dutch, … from translation files)
├─ Devices            grouped by brand
│   └─ one device
│       ├─ Properties   brand · what it has (screen / keys / cap / wheel / lights) → which settings show
│       ├─ Definition   key map · screen grid · drawing with clickable keys · its own translations
│       └─ Apps
│           └─ one app  keys · screens (blocks, icons) · commands
└─ MCP server         lets an AI read the recipes' formats, watch a device, and propose recipes
```

Four kinds of recipe, one file each (`.openorbital-recipe`, JSON):

| Kind | Describes | Example |
|---|---|---|
| **Device** | Brand, what the device has, how its input reports are read, the key names, the screen grid, the drawing | SpaceMouse Enterprise |
| **App** | The app's id and name, its commands, its ready-made blocks and default screens, its own icons | Claude, SolidCraft, a robot-arm demo |
| **Language** | Translated text for the core, or for one device or app recipe | Dutch |
| **Icon set** | Extra icons for keys and blocks | A CAD icon set |

A device's settings follow **what it has**, not its model. A device with a screen gets the Screen tab; one
without a cap gets no Cap tab. Today each model has its own hand-written settings view.

## How far the app is from this

| Part of the sketch | Today (branch `stage4b-blocks`) | Distance |
|---|---|---|
| Keys and screens per app, per device | Built: layouts per app, blocks, block editor, 1,858 icons, pinned keys, focus modes | **Close.** This is the half that exists. |
| Users add their own apps | Built for keys and screens (any app in the Configure picker; `.openorbital-layout` files) | Close. Missing: a file that also carries the app's commands. |
| Import "within a recipe" | `LayoutFile.read` checks format, version, device and block shapes | Partly. No size limits, no review step, one kind of file. |
| Core settings | A Device tab and the menu-bar menu | Small. There is no General page. |
| Devices as data | `DeviceKind` is a Swift enum with three models. Key names, report parsing and the drawing are Swift code. `docs/enterprise-keymap.json` already holds the measured key map as data. | **Far.** |
| Settings from what a device has | One settings view per model | Far. |
| Apps as optional | `ModuleCatalog` lists Claude, Music and SolidCraft in code; V1 and V2 are tied to Claude and Music; Claude's hooks and status line are in the app's menu | **Far.** The `OwnModule` protocol is a good seam. |
| Languages | English text in the code. No translated string anywhere. | Far, but mechanical. |
| MCP | Nothing | Not started. |
| Backup, export, import of everything | Settings are in macOS user defaults. One screen can be saved to a file. | Not started. |
| Load without restart | Not applicable yet | Comes with the registry. |
| Device drawings by contributors | Generated Swift from a developer script | Far. The drawing model (`LineArtDrawing`) is reusable. |

In short: what the user does with a device and an app is nearly there. What makes it a platform — the
registry, the recipes, the checks, MCP and languages — is not started. No stage built so far has to be undone.

## Security: how the app accepts files from strangers

### What a recipe can never do

A recipe cannot run a script, a shell command or AppleScript. It cannot load code. It cannot read or write a
file, or use the network. It can only choose from the **actions the app already has** (a keystroke, a media
key, open an app or link, an app's command, show a screen, lock the Mac), and describe **how to read** a
device.

Anything that needs code stays in the core and goes through code review on GitHub: live data (Claude's chats,
Music's cover), writing to a device (a screen's USB protocol, lights), and pointer devices.

### The checks, in order

Every recipe passes the same gate, whatever way it arrives (a file, the MCP server, a backup, the app's own
bundle). There is one validator, in `OpenOrbitalCore`, with tests.

1. **Size and shape.** At most 2 MB, JSON only, limited nesting depth. Parsed off the main thread.
2. **Format.** `format`, `kind` and `formatVersion` must be known. A newer version is refused with "update
   Open Orbital". Unknown fields are ignored.
3. **Every value.** Ids match `[a-z0-9.-]{1,64}`. Text has a length limit; control and direction-override
   characters are refused. Numbers have ranges. Lists have maximum lengths.
4. **Actions.** Parsed by the same code as the user's own layouts. Links are `https` only. A keystroke is one shortcut, never typed text.
5. **Pictures.** An icon or drawing is an SVG subset (paths and basic shapes; no script, no link, no embedded
   image, no style sheet), parsed by the app's own parser, never by a web view. The app keeps only the parsed
   geometry.
6. **Device rules.** See below.
7. **Review by the user.** A sheet shows what the recipe is, who wrote it, and what it will do, with the
   sensitive parts on top: it reads a device, it sends keystrokes to an app other than its own, it opens
   links, it uses a system action. Nothing takes effect before the user approves.

A recipe whose id is already installed is an update: the sheet shows what changes. Ids starting with
`openorbital.` are reserved for the recipes the app ships.

### Device rules

- A device recipe names an exact vendor id and product id. No wildcards.
- A recipe never reads a keyboard, keypad or mouse interface (that would make a key logger). Such devices need
  a core driver. The CadMouse stays one. The same holds for a pointer, a pen or touch surface and a security
  key, and for every Apple device (ruling from `docs/history/DESIGN-mcp.md`, 2026-12-13).
- A recipe only describes **reading**: which report, which byte and bit is which key, which bytes are an axis.
  It cannot send anything to the device. Screens and lights need a core driver; a recipe names the driver
  (`display: { driver: "tdx-enterprise" }`).
- The existing device rules stay: never claim USB interface 1, never reset a device, take a device exclusively
  only while own mode runs, and always hand back.
- Reading for learning ("Add a Device…", an assistant's `watch_device`) only while the user's session runs, one interface,
  shared, never seized and never written, one session at a time for the whole app (`docs/history/DESIGN-mcp.md` 7.3; built
  2026-12-16).

### The MCP server

- **Off by default.** A switch on the General page.
- **No network port.** A small helper in the app bundle speaks MCP over standard input and output and reaches
  the running app through a socket file only the user can open. A web page cannot reach it.
- **The AI proposes, the user approves.** A recipe from the AI goes to the same review sheet as a file.
  No tool installs, presses a key, runs an action or changes a setting directly.
- **Watching a device** (to map its keys) works only on a device the user picked in the app, only while the
  app shows a "learning" window, and never on a keyboard or mouse interface.
- Text from recipes is returned to the AI marked as data.

Tools (first set): `list_devices`, `describe_device`, `list_apps`, `get_recipe_format` (schema and guide per
kind), `validate_recipe`, `watch_device` (raw report changes while the user presses a key),
`preview_screen` (a picture of a screen), `propose_recipe`, `get_proposal_status`.

The guides the server returns are the same files as `docs/recipes/` in the repo: how to write a device
recipe, an app recipe, a screen with icons, custom commands, a drawing with clickable keys, a translation.

## Not breaking users and contributors

- Each kind has a `formatVersion`. The app reads every released version and converts it on load.
- A field in a released format is never renamed or given a new meaning. This extends the stable-identifiers
  rule in `CLAUDE.md`.
- `Tests/Fixtures/recipes/` holds real recipes of every released version. A test loads them all. A change
  that breaks an old file fails the commit gate.
- **Backup**: "Export Everything…" writes one file with all settings, layouts and added recipes.
  "Import…" restores it through the same validator. The app makes a backup by itself before every import and
  every format conversion, and keeps the last ten.
- `CHANGELOG.md` gets a "Formats" heading per release.

## Updating the app keeps everything (rule, 2026-12-13)

Replacing the app in `/Applications` with a newer one must never lose a setting, a screen or an added recipe.

- **Nothing of the user's is stored inside the app.** The app bundle holds only what ships with it (the built-in
  recipes, icons, pictures), and an update replaces all of that on purpose.
- **Where the user's things are**, all outside the bundle and keyed to the bundle id `com.kdrtt.openorbital`:
  settings, layouts, built blocks and `recipes.off` in `~/Library/Preferences/com.kdrtt.openorbital.plist`;
  added recipes, backups and work files in `~/Library/Application Support/OpenOrbital/`.
- **The bundle id never changes.** It is what macOS files the settings under.
- A built-in recipe that a newer app no longer ships, or ships changed: the user's layouts that name its commands
  stay stored and show as unavailable, as for a switched-off recipe. An added recipe with the same id as a new
  built-in one is kept aside, not deleted, and the user is told.
- A newer app that changes a stored format converts it on first start, after making a backup (see above). An
  older app started after a newer one refuses to write formats it does not know.
- **Test (stage B):** start the new build on a settings file and a recipes folder saved by each released
  version (`Tests/Fixtures/upgrade/<version>/`); everything must load and be shown.
- **Store build:** a sandboxed app has its own container, so it does not see these two places. It needs a
  one-time import from the full build's files, which the user must allow. Part of that experiment.

## Stages

Each stage ends with the tests green and the maintainer's hands on the device. Before stage A: test and merge
`stage3-focus` … `stage4b-blocks`.

**Status, 2026-12-16** (checked against the code on `stageB-recipes`; "tried" means tried by a person on a real device):

| Stage | Built | Tried by a person | What waits |
|---|---|---|---|
| A — Registry | Yes, with tests | No | The device check of the maintainer |
| B — Recipes from outside, backup | Yes, with tests | No (not on a device, not in a real Finder) | The list in "Stage B: what is built and what waits" |
| C — Languages | Yes: English and Dutch, the lookup, the gates | No | A language change on the device, the pictures against the screens |
| D — Device recipes | Yes: the reader driven by recipes, one settings page for every device, the drawing in the recipe, "Add a Device…" with its learning session | No | The Enterprise and the SpaceMouse Wireless from their recipes on the real devices; "Add a Device…" with a second brand |
| E — MCP server | Yes, with tests: the helper, the socket, the switch, previews, proposals through the sheet. Not built: watching a device, reading an app's menus | No | An assistant, start to finish, on a device the app has never seen |
| F — Motion stream, robot-arm demo | Yes, with tests: the stream and its socket, format version 2, live blocks, modes from the app, `Demos/RobotArm` | No | The check on the device (F9); SolidCraft's move to the socket; `contextFrom` |
| G — Going public | Prepared: `CONTRIBUTING.md`, `SECURITY.md`, issue and pull request templates for every kind, `Recipes/community/` with its rules, the check (`recipes.yml` and `scripts/ci/`), `docs/RELEASE.md`, `docs/GOING-PUBLIC.md` | The workflows have never run on GitHub | Everything in the maintainer's list at the top of `docs/GOING-PUBLIC.md` |

### A — Registry, no behaviour change

Devices and apps move from Swift enums to a registry filled from recipes in the app bundle.

- Write the recipe formats (device, app) and the validator with its limits. Schemas in `Schemas/`.
- Describe the three devices and Claude, Music and SolidCraft as recipes. `DeviceKind` and `ModuleCatalog`
  read from the registry. The live parts stay as core providers that a recipe names.
- V1–V3 show whatever screen the user assigns, not Claude and Music by rule.
- Each built-in recipe can be switched off. Tests: the app starts and runs with no recipes at all, and with
  each one missing.
- Stored settings keys and command ids do not change (`releasedIdentifiersNeverChange`).

### B — Recipes from outside, backup

- App recipes and icon sets from a file: review sheet, install folder
  (`~/Library/Application Support/OpenOrbital/Recipes/`), update, remove.
- The folder is watched: a new or changed recipe loads without a restart.
- "Export Everything…", "Import…", automatic backups. `.openorbital-layout` files keep working.
- Fixture tests for every format. `SECURITY.md` with the threat model above.
- The exact rules: [Stage B contract](#stage-b-contract-added-recipes-icon-sets-layout-files-backup).

### C — Languages

- All text in the app goes through one lookup with English as fallback. Translation files are recipes of
  kind `language` (key → text), so a language can be added without a build.
- A test checks that a translation has the same placeholders as the English text.
- Ship English and Dutch. Device and app recipes can carry their own translations.
- **State, 2026-12-16: built.** What is built, what was decided on the way and what is open:
  [DESIGN-languages.md](DESIGN-languages.md), "What is built". For a person to check: a language change on the real device,
  and the pictures against the screens.

### D — Device recipes

- A reader for input reports that is driven by a device recipe (keys by report, byte and bit; axes by bytes).
  Proof: the Enterprise's keys and cap and the SpaceMouse Wireless run from their recipes, with the same
  events as today's code. The Enterprise's screen and lights stay a core driver.
- Settings tabs come from what the device has. The per-model views become one.
- The drawing with clickable keys becomes part of the device recipe (SVG subset; each key's shape carries the
  key's name).
- A "Add a Device…" window with a learning mode: press a key, name it.
- This is where a second brand comes in (the old stage 5). A device with its own screen protocol also needs a
  core driver, as a code contribution.

### E — MCP server

The helper, the socket, the tools above, the guides. Tested with a recipe written start to finish by an AI
for a device the app has never seen.

### F — Motion stream and the robot-arm demo

- SolidCraft's navigation bridge becomes a documented, general stream: an app connects on this Mac and
  receives the cap's six axes and chosen keys. An app recipe says that its app uses it.
- A small robot-arm demo app and its recipe show a device mapped to something that is not a desktop app.
- Review the bridge's listener (`127.0.0.1:8765`) against the MCP rules before it becomes a public interface.

### G — Going public

`CONTRIBUTING.md` for recipes (a recipe is a pull request with one file; CI runs the validator on it), the
contributor's statement for drawings (own work) and device facts (own measurements), issue templates, the
public-repo checklist from the build playbook. No GitHub AI features, as now.

- **State, 2026-12-16: prepared, not done.** Written: the contributor documents and the statements, issue and pull request
  templates for the kinds app (formats 1 and 2), device, icons, language and screen file, `Recipes/community/` with its rules
  (decision 5: "a list of reviewed recipes in the repo"; reviewed means a person read it, not a signature),
  `docs/REVIEWING-RECIPES.md`, the CI check (`.github/workflows/recipes.yml`, `scripts/ci/validate-changed-recipes.sh`, which
  runs `OpenOrbital --validate-recipe` on every changed file), and the first release's steps (`docs/RELEASE.md`). `--validate-recipe`
  now checks screen files too. **Made public by the maintainer only**: `docs/GOING-PUBLIC.md` lists what he must decide and do.

## Two build targets (decided 2026-12-13)

One repository and one codebase, built two ways. No fork.

- **Full build**: notarised, from GitHub. Everything.
- **Store build**: sandboxed, for the Mac App Store. An experiment once the end product exists (after stage G).
  It leaves out what the sandbox forbids.

Until then, every stage keeps the seam clean. These parts stay behind a switch that a build can turn off, and
nothing else may depend on them:

| Part | Why the store build may not have it |
|---|---|
| 3DxWare mode (loading 3Dconnexion's framework) | Not allowed in the sandbox |
| Quitting and restarting `3DconnexionHelper` | Likely blocked; without it, own mode is only safe where the vendor driver is not installed |
| Claude's chats, hooks and status line (files in the home folder) | Needs folder access granted by the user |
| The System Settings pane | Not allowed in the store |
| The Navlib bridge as a stub (`OPENORBITAL_NO_NAVLIB=1`) | The store build and CI have no 3DxWare driver |
| The MCP helper, started by other apps | A helper in a sandboxed app must be sandboxed too; unknown whether review allows it |
| The undocumented call that tells which device sent an event (`InputProbe`) | Private API |

Open question for the experiment: does exclusive USB and HID access to a device work under the sandbox's USB
entitlement? If not, there is no store build. Test: a sandboxed build that opens the SpaceMouse and draws one screen.

Rule for builders: no new use of a private API, of a file outside the app's own folders, or of another
process, without naming it in this table.

## Bridge listener: weaknesses found 2026-12-13 (task A6, before stage A is done)

Found while preparing stage F (`docs/DESIGN-motion-stream.md`, section Security). They exist in the released app.
The listener is SolidCraft's navigation bridge on `127.0.0.1:8765`.

| Weakness | Fix in A6 |
|---|---|
| Any program of any user account on the Mac can connect and read the cap's movement and the view keys | Accept only connections from the same user; one client at a time unless it is SolidCraft |
| While any program is connected, Lock toggles SolidCraft's rotation lock in every app, and the cap stops reaching other modules | Count a client only when SolidCraft is the app it belongs to |
| A client that connects and never reads makes the app's memory grow without limit | Bounded send queue; drop the client when it is full |
| A web page can see that the port is open, and an open socket from a browser counts as a client | Close a connection that does not behave as a bridge client |

Also in A6, found by the stage B design (`docs/history/DESIGN-stage-B.md`, section 0):

| Weakness in the validator | Fix in A6 |
|---|---|
| The text rule lets line and paragraph separators (U+2028, U+2029) and invisible format characters through, so a label could fake a second row on the review sheet | The text rule refuses the categories control, format, line separator and paragraph separator, except U+200C and U+200D (needed to write Persian and Indic languages). Contract and schemas updated |
| Refusal sentences repeat the file's own text without a limit, possibly with control or direction characters | A refusal quotes at most 40 characters, cleaned by the text rule, and also carries a code and a field path |

Not fixable in A6 (needs the socket of stage F): a program that poses as Open Orbital on the port while the
app is not serving.

**Built in A6 (2026-12-13).** Without a change to the port, the protocol or any message:

| Weakness | What A6 does | Tested by |
|---|---|---|
| Any user can connect | A connection is accepted only when the kernel's TCP table says its socket belongs to this user (public `sysctl` `net.inet.tcp.pcblist64`, `xsocket64.so_uid`; `LoopbackPeer.swift`). Not found or another user: closed before anything is read or sent | `NavBridgeServerTests.onlyTheSameUser` |
| One client unless SolidCraft | **Open**: TCP gives the user, not the process. Telling SolidCraft from another program of the same user needs the peer's pid (`libproc`, whose header calls itself private, or a port-table subprocess: both ruled out) or stage E/F's socket (`LOCAL_PEERTOKEN`). In its place: at most 4 connections, and a connection counts only after its hello | `aFullListenerClosesTheOldestSilentConnection` |
| Lock and cap taken in every app | The bridge gets the cap, the view keys and the Lock key only while SolidCraft has the cap (in front, locked into, or the cap kept on it), for the Enterprise and the Wireless. With SolidCraft in front nothing changed | `BridgeOnlyForSolidCraftTests` |
| Memory grows for a client that doesn't read | At most 64 kB not taken by the network stack per client; past it the client is dropped (SolidCraft reconnects within a second) | `aClientThatNeverReadsIsDroppedAndOneThatReadsIsNot` |
| A browser socket counts as a client | A connection is a client only once its first line is a JSON object with `"t":"hello"` (SolidCraft and the robot-arm demo send one at once); only then does it get the server's hello. A first byte other than `{`, a line that is not a JSON object, a line over 4,096 bytes or 5 s without a hello close it | `whatIsNotABridgeClientIsClosed`, `aSilentConnectionIsClosedAfterTheHelloTimeout`, `BridgeClientReaderTests` |
| A flood of connections stalls the app (A6 review, final check) | Connections not yet through the user check are counted apart: at most 2, a newcomer beyond that is closed, and they never push anyone out. The check runs off the main thread (nothing is read or sent until it answers) and matches only an established connection; answers and completions are keyed on a serial that is never reused, so a late answer can't reach a newer connection. A connection that passed the check may, when the four checked places are full, take the place of the oldest one without a hello, or else the oldest client, so open sockets can't keep SolidCraft out. Log lines are limited to one a second per kind on a monotonic clock, `onChange` to four a second with the last state always delivered. When the TCP table grew between its two reads, it is read once more with more room | `aFullListenerClosesTheOldestSilentConnection`, `aFullListenerOfClientsClosesTheOldestClient`, `userLookupsRunAsideAndAreLimited`, `anotherUsersFloodPushesNobodyOut`, `anotherUsersFloodCantPushOutAConnectionStillBeingChecked`, `lateAnswersReachOnlyTheirOwnConnection`, `aHelloFloodIsThrottled`, `theTableIsReadAgainWhenItGrew` |
| The Lock LED after leaving SolidCraft (A6 review) | The rotation lock is remembered while another app has the cap, but the LED and `isLocked` show only the lock that applies to the cap's app; a view key held when the cap leaves sends nothing | `BridgeOnlyForSolidCraftTests` |
| A second listener on the port while serving (design: "not tested") | Tested: no socket can bind the port while the app serves, on 127.0.0.1 or every address, with or without `SO_REUSEADDR`/`SO_REUSEPORT` | `noSecondListenerWhileServing` |

**Differences SolidCraft itself can see** (none with today's SolidCraft, which sends only its hello and reads every
line): a later line that is not a JSON object or is over 4,096 bytes now drops the connection; a connection with
64 kB not taken by the network stack is dropped (SolidCraft reconnects within a second).

**Known limits, left for stage F's socket.** A program running as the same user can connect as a client: it receives
the cap and view lines while SolidCraft has the cap, makes the bridge count a client, and can push SolidCraft out by
opening four connections (SolidCraft reconnects every second and can always get back in, pushing out the oldest in
turn). Another user account on the same Mac cannot connect, but can delay SolidCraft's connection by keeping the two
user checks busy (a newcomer is closed while two run) or by growing the TCP table so each check takes longer.

Still open, for stage F's socket: which app is connected (pid, bundle id, code signature); a web page can still see
that the port is open (fingerprint), though it now gets nothing and is closed at once; posing as Open Orbital while
the app is not serving. Store build: whether the sandbox lets the app read `net.inet.tcp.pcblist64` is unknown; if
not, the same-user check refuses every connection and the bridge must wait for stage F's socket there.

**Decided by the maintainer, 2026-12-13:** the cap moves SolidCraft's view only while SolidCraft has the cap (in
front, locked into, or "Keep the cap on SolidCraft"), as built in A6. Not as before, when a connected SolidCraft
received the cap with any app in front.

## Decisions (2026-12-13)

All six decided by the maintainer as recommended. On 6 he added: the app is open source, so someone who needs a
new screen protocol can make a local build; core-only writing blocks nobody who can develop.

1. **One JSON file per recipe**, pictures inside as SVG text (recommended), or a zip with separate files?
   One file needs no unpacking, which removes a whole class of attacks, and an AI writes it in one go.
2. **Live data for other people's apps.** Recommended: none until stage F; then an app can push values to
   its blocks over the motion stream's connection. Until then a recipe's blocks are an icon, a label and an
   action.
3. **MCP: the AI only proposes** (recommended), with no setting to let it install directly.
4. **3DxWare mode.** It serves Claude only, through 3Dconnexion's Navlib. Recommended: keep it as it is, as
   a feature of the Claude provider, and leave it out of the recipe model.
5. **No signing and no recipe store at first** (recommended): the review sheet is the trust step. A list of
   reviewed recipes in the repo comes with stage G.
6. **Writing to a device stays core code** (recommended), so a recipe can never send a command to hardware.

## Stage A contract: the recipe file, version 1

Every builder of stage A works to this. Change it here first, never only in code.

**File.** One JSON object, UTF-8, at most 2 MB, nesting at most 16 deep. Extension `.openorbital-recipe`.
Built-in recipes live in `Resources/Recipes/` and are copied into the app's and the pane's bundle.

**Header (every kind).**

| Field | Rule |
|---|---|
| `format` | exactly `"openorbital.recipe"` |
| `kind` | `"app"`, `"device"` (stage A); `"icons"` (stage B, see the stage B contract); `"language"` (stage C) |
| `formatVersion` | integer; 1, and for kind `app` also 2 (see the [stage F contract](#stage-f-contract-app-recipe-format-version-2)). Higher than the app knows for that kind: refused with "update Open Orbital" |
| `id` | `^[a-z0-9][a-z0-9.-]{0,63}$`. `openorbital.` is reserved for built-in recipes |
| `name` | text, 1–80 characters |
| `version`, `author`, `license` | optional text, at most 80 characters |

**Text rule.** No character of the Unicode general categories control (Cc), format (Cf), line separator (Zl) or
paragraph separator (Zp), except U+200C and U+200D (zero width non-joiner and joiner, needed to write Persian and the
Indic languages). The direction marks and overrides (U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) are format
characters, so they stay refused; so are U+00AD, U+200B, U+FEFF, U+2028 and U+2029 (A6, 2026-12-13). Over the length
limit: refused, not cut. Every length counts Unicode code points.

Known limits of version 1 (A6 review, 2026-12-13): U+200B, U+200E, U+200F, U+00AD, U+061C and the emoji tag
characters (U+E0020–U+E007F) are refused, because they are invisible and can fake or hide text on the review sheet. So
some Thai, Khmer, Burmese and Japanese line-break hints (U+200B), some labels that mix right-to-left and left-to-right
text (U+200E, U+200F, U+061C), soft hyphens and the three flag emoji built from tag characters (England, Scotland,
Wales) cannot be written. To be revisited with the first right-to-left or Thai translation (stage C).

**Kind `app`.**

| Field | Rule |
|---|---|
| `app` | the app's bundle id, `^[A-Za-z0-9.-]{1,155}$` |
| `module` | short id, `^[a-z][a-z0-9]{0,23}$`; every command id and block kind starts with `<module>.`. Reserved (changed 2026-12-13, stage B review): `action` and `built` (the block kinds that belong to no recipe) for every recipe; for an added recipe also `openorbital`, `claude`, `music` and `solidcraft` (`RecipeValidator.reservedUserModules`). A built-in recipe may use its own provider's name |
| `summary`, `detail` | text, at most 120 characters |
| `provider` | optional; the name of a core provider (`claude`, `music`, `solidcraft`) for live data and `provider` commands. Unknown name: the recipe loads, provider parts do nothing |
| `callsForUser` | optional boolean, only with a provider |
| `screen` | optional `{ "layer": id, "key": "V1" }`: the layer id of the module's screen and the key that shows it by default |
| `commands` | at most 200: `{ "id", "label" (≤ 40), "symbol" (SF Symbol, `^[a-z0-9.]{1,80}$`), "icon"? (a built-in icon name, or `<prefix>.<name>` of an icon set: `^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`; widened 2026-12-13 for stage B, was `^[a-z0-9-]{1,60}$`), "hint"? (≤ 6), "run" }` |
| `run` | `"provider"` or `"provider:<verb>"` (the provider runs it), or an action in the layouts' stored form (`key:cmd+k@front`, `media:playPause`, `open:https://…`). Never `builtin`, `none` or `command:` |
| `blocks` | at most 50: `{ "kind", "label", "symbol", "sizes" (from 1, 2, 3, 6), "keys"? }`. `keys` maps a size to that many command ids of this recipe, in reading order. A block without `keys` is drawn by the provider and needs one |

Ids and kinds are unique within a recipe and across loaded recipes; the second one is refused. Command ids and
block kinds use `^[A-Za-z0-9.]{1,64}$` (released ids contain capitals).

**What the validator reports.** Either a recipe, with a list of **sensitive points** for stage B's review sheet, or one
error with a sentence for the user. The kinds of sensitive point (`SensitivePoint` in `Recipe.swift`, as built
2026-12-13, with their severity): `keystrokeToOtherApp`, `opens` (an app by bundle id), `opensLink` (with its host and
whether it is encrypted), `startsEmail` (layouts only), `systemAction`, `readsDevice`, `unknownDriver`,
`usesBuiltInPart` (an added recipe names a built-in provider) and `takesIconPrefix` (an icon set takes a prefix that
stored blocks or loaded recipes already use) are **ordinary** (orange); `typesIntoRiskyApp` and `canPasteAndRun` are
**risky** (red, first); `pasteAndRunInFront` is a **note** (grey). `open:` accepts an `https` link or a bundle id, nothing else.
The error also carries a stable **code** (`bad-value`, `duplicate`, …; never renamed) and the **field path**
(`commands[3].run`) as separate values, so a caller can show them without the sentence. A sentence quotes at most
40 characters of the file's own text, cleaned by the text rule (each refused character replaced by U+FFFD) and in
quotes; a name the file chose that appears in a path (a `keys` size, a translation key) is cut and cleaned the same way
(A6, 2026-12-13).

**Rulings (2026-12-13, after the first review of the contract).**

- Required in kind `app`: `app` and `module`. `summary` and `detail` default to empty text, `commands` and
  `blocks` to empty lists, so a recipe can be only an app's name.
- `run` is at most 200 characters. A `layer:` action is refused in version 1. `system:` is allowed and is a
  sensitive point. The verb of `provider:<verb>` matches `^[A-Za-z0-9.]{1,64}$`.
- In `key:<shortcut>@<target>` the shortcut is written in lower case and uses only key names `KeyShortcut`
  knows; anything else is refused. The target is `front` or a bundle id.
- A keystroke to `front` is **not** a sensitive point. One to a named app other than the recipe's `app` is.
- `open:` takes an `https` link or a bundle id. A recipe cannot declare its own link scheme in version 1.
- A block's `label` and `symbol` follow the command's rules. `screen.layer` matches `^[A-Za-z0-9.-]{1,64}$`;
  `screen.key` is `V1`, `V2` or `V3`.
- `callsForUser` without a `provider` is refused. `keys` may name only commands of the same recipe.

**Rulings after A1 (2026-12-13).**

- Text length counts Unicode code points. Labels are 1–40 characters; a `hint`, when present, 1–6.
- `provider` matches `^[a-z][a-z0-9]{0,23}$`. A `provider` command in a recipe without a provider is refused.
- A block with `keys` has an entry for every size in `sizes`.
- Every `open:` is a sensitive point, an app as well as a link.
- Across recipes, these are unique and the second recipe is refused: `id`, `module`, a command id, a block kind,
  a `screen.layer`, and the `app` bundle id (one recipe per app in version 1).
- Built-in recipes load in file-name order. A broken one is listed as a problem and never stops the app.

**Registry.** `RecipeRegistry` in `OpenOrbitalCore` holds the loaded recipes. `ModuleCatalog` and (task A2)
`DeviceKind`'s data read from it. Recipes can be switched off by id (stored setting `recipes.off`). The app must
start and run with an empty registry.

**Kind `device`.** Specified in `docs/history/DESIGN-device-recipe.md`: the "Kind `device`, format version 1" table, how the
validator enforces the device rules, the driver table (`tdx-enterprise`, `tdx-cadmouse`, `tdx-receiver`, in
`OpenOrbitalCore/DeviceDrivers.swift`) and the tab rule, with both of its "Rulings" sections, which win over the text
above them. Required besides the header: `brand`, `settingsKey`, `match`. A device recipe can never send anything to a
device; screens, lights, pointers and wheels exist only through a core driver, which runs only while a switched-on
device recipe names it. `input` is validated and stored; stage D reads it. `translations` are shown since stage C. Schema:
`Schemas/recipe-device-1.schema.json`; guide: `docs/recipes/device.md`.

### Stage A tasks

| Task | What | Status |
|---|---|---|
| A1 | Validator, registry, the three app recipes; `ModuleCatalog` reads the registry | built 2026-12-13 |
| A2 | Device recipe format; the three devices as recipes; `DeviceKind` data from the registry | built 2026-12-13 |
| A3 | V1–V3 show the screen the user assigns; no module named in the core | built 2026-12-13 |
| A4 | Switch recipes off; the app runs with none; tests for each one missing | built 2026-12-13 |
| A5 | `Schemas/` (JSON Schema) and `docs/recipes/` guides | in progress |
| A6 | Hardening: the bridge listener (same user, hello first, limits, bounded sending, the cap and the Lock key only while SolidCraft has the cap) and the validator (text rule, refusals with code and path, integers as written); the A2 review fixes | built 2026-12-13 |

## Stage B contract: added recipes, icon sets, layout files, backup

Every builder of stage B works to this. Change it here first, never only in code. It writes down what
`docs/history/DESIGN-stage-B.md` decided (with its two "Rulings" sections and section 11) and the model part of contexts from
`docs/DESIGN-motion-stream.md` ("Addition: the app's mode chooses the screen"). Where the design was open, this contract
takes the stricter reading and marks it **(to confirm)**; the maintainer decides those points.

The stage A contract stays in force: header, text rule, refusals with code and path, `open:` rules. Two lines of it
changed for stage B (2026-12-13): the header's `kind` row and the app kind's command `icon` pattern.

### Folders and files

`<AS>` is `~/Library/Application Support/OpenOrbital/` (the store build: the same path inside its container). One type,
`AppFolders` (Core), builds every path below; tests inject it.

| Path | Writer | Holds |
|---|---|---|
| `<AS>/Recipes/` | the user, other programs, the app | The **Recipes folder**. Recipe files of any name with the extension `.openorbital-recipe`. Watched. Nothing here is trusted by being here. |
| `<AS>/Approved/` | the app only | The **approved store**: one file per approved recipe, named `<id>.openorbital-recipe`, holding the exact bytes the user approved. Added recipes load only from here. Not watched. |
| `<AS>/Backups/` | the app only | Automatic backups, `.openorbital-backup` files. Not watched. |
| `<AS>/shortcuts.json` | the app (and the user) | Unchanged from today (`ShortcutMap.overridesURL`). Goes into a backup. |

**Rules for the Recipes folder.**

- Read only the folder itself, never a subfolder. Skip a name that starts with `.` and a name without the extension
  `.openorbital-recipe`. Read at most 500 entries; beyond that, the problem `tooMany`.
- A file over 2 MB is `unreadable` without being read.
- A file whose modification date is less than 1 second old, or whose size changed since the last scan, is scanned again
  1 second later, at most 10 times; then it is read as it is.
- A file's identity is the `id` inside it plus the SHA-256 of its bytes, never its file name. A renamed file changes
  nothing.
- A file there is in one of five states:

| State | When |
|---|---|
| installed | its hash equals `recipes.approved[<its id>].sha256` |
| waiting (new) | it passes the validator and its id is not in `recipes.approved` |
| waiting (update) | it passes the validator, its id is in `recipes.approved`, and its hash differs |
| unreadable | it fails the validator, or is over 2 MB |
| missing | (an approved id) no file in the folder has that id |

- A **waiting** file is never loaded, drawn or run. Its text is shown only on the review sheet and as one line in the
  "Waiting" list (file name, and the quoted `name` once read). The app never opens a sheet by itself for a file found in
  the folder.
- Two files with one id: the one with the approved hash is installed, the other waits as an update.

**Rules for the approved store.**

- Writing: the app writes `Approved/.<id>.part`, then renames it to `Approved/<id>.openorbital-recipe`. A file whose
  name starts with `.` is never loaded.
- The app writes the same bytes to `Recipes/<id>.openorbital-recipe` when no file in the folder has them. A waiting file
  the user approves is renamed to that name.
- The pane reads `recipes.approved` and `Approved/` to list recipes. It never writes them. Only the app adds, updates and
  removes a recipe.

**Files the app receives.** Exported types in `Info.plist`, each conforming to `public.json`:

| Extension | Type id | Read by |
|---|---|---|
| `.openorbital-recipe` | `com.kdrtt.openorbital.recipe` | `RecipeValidator` (source `.user`), then the review sheet |
| `.openorbital-layout` | `com.kdrtt.openorbital.layout` | `LayoutValidator` in mode `.incoming` (below) |
| `.openorbital-backup` | `com.kdrtt.openorbital.backup` | the backup reader (below), then the import sheet |

Kinds a file may carry in stage B: `app` and `icons`. A device recipe from a file is refused with the sentence "Device
recipes from a file come with a later version of Open Orbital." (`RecipeInbox.acceptsDeviceRecipes = false`) until
stage D. Kind `language` stays refused as an unknown kind until stage C.

**Notices between the app and the pane** (distributed notifications; the names are stable):
`com.kdrtt.openorbital.recipesChanged` (the app changed added recipes; the pane reloads them) and
`com.kdrtt.openorbital.showRecipes` (the pane asks the app to open General › Recipes).

### Approval

**The hash.** SHA-256 of the file's exact bytes, written as 64 lower-case hex characters (`^[0-9a-f]{64}$`).

**Approving** (the user clicks Add Recipe or Update on the review sheet), in this order: write `Approved/<id>…` as
above; write `recipes.approved[<id>]`; write the copy in the Recipes folder; load the recipe into the registry (one
change, one notice).

**What makes an added recipe load.** All of these:

1. its id is a key of `recipes.approved`;
2. `Approved/<id>.openorbital-recipe` exists and its SHA-256 equals `recipes.approved[<id>].sha256`;
3. those bytes pass `RecipeValidator.read` with source `.user` again (the validator of the running app);
4. its kind is `app` or `icons`;
5. its id is not in `recipes.off`;
6. it is not `missing` (the Recipes folder holds a file with its id);
7. it does not clash with a loaded recipe (stage A's uniqueness rules; for icon sets, also the `prefix`). Built-in
   recipes load first, then added ones in file-name order of `Approved/`. A clashing added recipe is **set aside**: it
   stays in `Approved/` and in the folder, is not loaded, and is listed as a problem.

Failing 2 or 3 gives the problem `approvedCopyChanged`; the recipe is off until the user reviews it again.

**An update** is a file that passes the validator, whose id is in `recipes.approved` and whose hash differs from the
approved one. It waits for review; the approved version keeps running. Approving it replaces the approved copy and the
approval (an automatic backup, reason `beforeUpdate`, is made first). Declining ("Keep Current Version"; changed 2026-12-13, no file text on a button) changes nothing; the
file keeps waiting until the user updates or moves it to the Trash. A file with the approved hash is not an update: "…
is already added", no sheet. A file with an approved id but another `kind` than the approved recipe is refused
**(to confirm)**.

**Removing** an added recipe, in this order: an automatic backup (reason `beforeRemove`); the registry drops it (one
notice); its file in the Recipes folder goes to the Trash; `Approved/<id>…` is deleted; its `recipes.approved` entry is
deleted; a `recipes.removed` entry is written; its id leaves `recipes.off`. Built-in recipes cannot be removed, only
switched off.

**A recipe's file deleted from the Recipes folder by hand** (state `missing`): the recipe leaves the registry at once (no
approval is needed to take power away), a `recipes.removed` entry is written, and the problem `missing` offers Put Back
(copies the file back from `Approved/`) and Remove.

**What approval protects against, and what not** (for `SECURITY.md`): a writer that can only put files in the folder
cannot make a recipe load. A program running unsandboxed as the user can forge an approval; the review protects
against files arriving by accident or from strangers, not against malware already running as you.

### Problems

`RecipeProblem` (Core) replaces the strings of `RecipeRegistry.problems`. The cases are stable names:

| Case | Meaning |
|---|---|
| `unreadable(file, sentence)` | a file in the Recipes folder fails the validator or is over 2 MB |
| `setAside(id, name, builtIn, what)` | an added recipe clashes with a built-in one |
| `clash(id, name, other, what)` | an added recipe clashes with another added one |
| `missing(id, name)` | an approved recipe has no file in the Recipes folder |
| `approvedCopyChanged(id, name)` | `Approved/<id>…` is gone, has another hash, or fails the validator |
| `tooMany(count)` | the Recipes folder has more than 500 entries |
| `builtInBroken(file, sentence)` | a built-in recipe fails (a broken build; tests keep it empty) |

A problem's text quotes file text only through `RecipeText.quote` (at most 40 characters, cleaned).

### The review sheet's rules that the data must support

- Every sentence on the sheet is the app's. File text appears only as quoted values after an app word, cut at 40
  characters, drawn as plain text.
- **Default button.** Escape is always Cancel. With no sensitive point and no risky row, the confirm button is the
  default. With any sensitive point there is no default button. The confirm button is enabled 1 second after the sheet
  appears, 2 seconds when there is a risky row.
- Buttons (as built, 2026-12-13): **Add Recipe** / **Cancel** for a new recipe or an icon set, **Update** / **Keep
  Current Version** for an update, **Replace** / **Cancel** for a screen file, **Import** / **Cancel** for a backup.
  Escape is **Cancel** for a file. A proposal from the AI assistant (stage E) has **Don't Add** (a recipe) or **Don't
  Replace** (a screen) as its Escape button, which tells the assistant it was declined. No "Install". File text never
  sits on a button.
- In an update, a sensitive point already approved is listed on one "Still there" line; a new one is a new row. An
  `author` that changed is always a new row.

### Risky targets

`RiskyTargets` (Core, `Sources/OpenOrbitalCore/RiskyTargets.swift`) is a short list in Swift: bundle ids, each with a
category and a one-line reason, and four groups of keys. The list lives in that file and in the design (section 11.3),
not in this contract.

| Category | Keystrokes to such an app that make a red row |
|---|---|
| `runsCommands`, `hasTerminal`, `remoteControl` | the chain `paste` + `run` (one row for the chain); any other keystroke |
| `security` | any keystroke |
| `browser` | only the chain `focusAddress` + `paste` + `run` |
| `deletesFiles` | only the `delete` keys |

Key groups: `paste` (`cmd+v`, `cmd+shift+v`, `cmd+opt+shift+v`), `run` (`return`, `enter`, with or without
modifiers), `focusAddress` (`cmd+l`, browsers only), `delete` (`cmd+delete`, `cmd+opt+delete`, `cmd+shift+delete`,
Finder only).

What it changes, the same for app recipes, device recipes, layouts and backups:

1. A **chain** (the keys of one recipe, layout or backup aimed at the same listed app) is one red row at the very top,
   under "Danger: these keys can run commands".
2. Every other keystroke the table counts is a red row too, above the orange sensitive points.
3. The same keys aimed at `front` are not a sensitive point. When a subject has a `paste` and a `run` key to `front`,
   the sheet adds one grey note, no warning mark.
4. With any red row there is no default button, and the delay is 2 seconds.
5. The validator's result carries `risky: [RiskyPoint]` next to `sensitivePoints`.

Nothing is ever refused because of the list. A pull request may add an entry (bundle id, category, reason). The test
`RiskyTargetsTests` refuses an entry without a reason or category, a bundle id that fails the bundle pattern, a bundle id
twice, and a list shorter than its pinned count.

### Kind `icons`, format version 1

The header is the stage A contract's, with `kind` = `"icons"`. File limits as for every recipe: UTF-8 JSON, at most
2 MB, nesting at most 16 deep. Unknown fields are ignored. Schema: `Schemas/recipe-icons-1.schema.json`.

| Field | Rule |
|---|---|
| `license` | **Required** for this kind; text, 1–80 characters |
| `author`, `version` | optional text, at most 80 characters (header) |
| `source` | optional; an `https` link as the contract's `open:` rule reads it (`https://`, a host, no whitespace), at most 200 characters. Shown as plain text, never opened |
| `prefix` | **required**, `^[a-z][a-z0-9]{0,23}$`. Not `lucide`, `openorbital`, `line`, `letters` or `none`. Unique across loaded icon sets; the second set is refused (set aside, problem `clash` or `setAside`) |
| `grid` | optional integer; only `24` in version 1 |
| `icons` | **required**, 1–2,000 icons |
| icon `name` | **required**, `^[a-z0-9][a-z0-9-]{0,59}$`, unique in the set |
| icon `paths` | **required**, 1–16 path strings (changed 2026-12-13 from 32), each 1–4,000 characters, each following the path grammar below. All the paths of one icon together: at most 1,200 values, at most 27 sub-paths, and at most 3 sub-paths that draw only a point |
| icon `filled` | optional, 1–16 integers, each an index into `paths` (0-based), no index twice. Those paths are filled as well as stroked |
| icon `tags` | optional, at most 32 words for search, each text 1–40 characters |
| `translations` | optional, at most 40 languages, each `^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`, each a map of at most 2,000 keys. A key is `icon.<name>.tags` and names an icon of the set. Its value has the type and limits of `tags`: a list of at most 32 words of 1–40 characters **(to confirm)**. Since stage C the icon picker searches them |

Required besides the header: `license`, `prefix`, `icons`.

**Path grammar** (`IconPath`, Core: the validator's own tokenizer; `SVGPath` never sees a path it refused):

- Characters: only the command letters `M m L l H h V v C c S s Q q T t A a Z z`, the digits, `.`, `-`, space (U+0020)
  and comma. No `+`, no exponent, no tab or line break.
- A path starts with `M` or `m` (spaces before it are allowed).
- A **number** is `-?([0-9]+(\.[0-9]+)?|\.[0-9]+)`, read as long as it matches. So `4.039-9.69` and `.5.5` are two
  numbers each. At most 24 characters; absolute value at most **96** (four grids; changed 2026-12-13 from 2,000),
  except an arc's rotation (its 3rd value), an angle in degrees: at most **360**.
- A **flag** (the 4th and 5th value of an arc) is one character, `0` or `1`; it may be followed directly by the next
  value (`a1 1 0 011 1`).
- Between two values: any number of spaces and at most one comma. A comma stands only between two values.
- Values per command: `M m L l T t` 2, `H h V v` 1, `C c` 6, `S s Q q` 4, `A a` 7, `Z z` 0. After a letter come one or
  more whole groups of that count (more pairs after `M` are lines, as SVG says). After `Z` or `z` the next thing is a
  letter or the end.
- At most **300** values per path (flags count; changed 2026-12-13 from 1,000), at most **11 sub-paths** (`M` or `m`)
  in a path, and 400,000 values in the set. Per icon: at most 1,200 values, 27 sub-paths, 3 point-only sub-paths (see
  `icon paths` above).
- The pen stays inside −96…96 on both axes: every end point and control point (also the one `S` and `T` mirror), with
  relative commands added up (`IconPath`).

Every Lucide path the app ships passes this grammar (checked 2026-12-13 over all 7,625 paths). The limits above sit a
third or more above Lucide's largest (a value of 51, an arc rotation of 135, 8 sub-paths in a path, 20 in an icon,
193 values in an icon, 2 point-only sub-paths in an icon). The test `everyLucidePathPassesTheIconValidator` keeps it so.

**Drawing budget (2026-12-13, icon review).** A set's icon is stroked once into a picture, then copied. While the
device screen is redrawn, a redraw makes at most **3 new set-icon pictures** (`IconArtist.picturesPerFrame`); the rest
wait for the next redraw, and the screen asks for another redraw until it is complete. A set cannot make a frame
slow.

**Names.** An icon of a set is used as `<prefix>.<name>` everywhere it is stored: a built block's
`"source": "line:cad.fillet"` and an app recipe command's `"icon": "cad.fillet"`. Built-in (Lucide) names never contain
a dot, so a set can never clash with the built-in icons. A name without a dot is a built-in icon; a name with a dot is
looked up in the loaded set with that prefix.

**What a set changes:** nothing but pictures. **Sensitive points:** none, except `takesIconPrefix` when the prefix is already in use by a removed set, a stored block
or a loaded recipe. The review sheet shows the prefix, the count
and the first 24 icons drawn by `IconArtist`. Every icon is clipped to its square when drawn. Colour and line width come
from the block, never from the set. An app recipe or a block that names an icon of a set that is not loaded still loads:
a key shows its `hint` or label, a built block a dashed square.

### The widened `icon` pattern of kind `app`

The app kind's command `icon` was `^[a-z0-9-]{1,60}$`. Since 2026-12-13 it is `^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`:
a built-in icon name, or `<prefix>.<name>` of an icon set. It only widens the pattern; every file valid before stays
valid. Changed in the stage A contract's `commands` row and in `Schemas/recipe-app-1.schema.json`. The validator follows
with step B9; until then it still refuses a name with a dot.

### Layout files, checked on the way in

A layout reaches the app as a `.openorbital-layout` file, inside a backup, or (stage E) as a proposal. `LayoutValidator`
(Core, next to `RecipeValidator`, sharing its depth count, text rule, shortcut and target checks, link check and
`sensitivePoint`) reads it in one of two modes:

- **`.incoming`** (a file, a backup, a proposal): every rule below; the first broken rule refuses the layout with a
  sentence, a code and a field path, as recipes are refused.
- **`.stored`** (layouts already in the user's settings): **never refused**, read as today. An action in it that
  `.incoming` would refuse draws as unavailable and does nothing when pressed. No user loses a screen to these rules.

Schema: `Schemas/layout-1.schema.json`.

**Format version 2 (2026-12-20, from the review of the Moon Excavator's screen).** One file holds every screen of one app
for one device: `app` (required), `name`, `device`, `screens` (1 to 33, each with an optional `context`, its `blocks` and its
side `keys`; at most one without `context`, no `context` twice) and `builtBlocks` once for the file. Each screen is checked
by the rules below with the screen in the path (`screens[2].blocks[0].keys`); one review sheet names each screen and
whether it replaces one of the user's; adding is all or nothing. Version 1 files are read as before. Also since then, in
both versions: `tile.pulse` on a built block, at most 2 on a screen. Schema `Schemas/layout-2.schema.json`, guide
`docs/recipes/screen.md`, "Version 2". Format versions now: recipe 1 (app also 2), layout 1 and 2, backup 1, motion
stream 1 and 2 (stream 2 also adds `show`'s `tone` and `icon`, `docs/motion-stream.md`).

**The file.**

| Field | Rule |
|---|---|
| file | at most 256 KB, UTF-8, one JSON object, nesting at most 16 deep (raw-text count, as recipes). Unknown fields are ignored. An integer is written as a JSON integer (no fraction, no exponent), as in recipes |
| `format` | exactly `"openorbital.layout"` |
| `version` | integer, 1. Higher: refused with "update Open Orbital". (The field is `version`, not `formatVersion`: it is in released files' shape and never renamed) |
| `name` | optional text, 0–80 characters (default empty) |
| `app` | optional; a bundle id `^[A-Za-z0-9.-]{1,155}$`. Absent: Any Application |
| `context` | optional; `^[a-z][a-z0-9.-]{0,39}$`. Only together with `app` (see Contexts) |
| `device` | **required**; a device `settingsKey`, `^[a-z][A-Za-z0-9-]{0,39}$`. Another device than the one the file is opened onto: refused (as today) |
| `blocks` | optional, at most 64 blocks (default none) |
| `keys` | optional; the side keys: at most 128 names `^[a-z][A-Za-z0-9]{0,31}$` (the device key id pattern), each → an action |
| `builtBlocks` | optional, at most 200 built blocks |

**A block** (in `blocks`).

| Field | Rule |
|---|---|
| `kind` | **required**, `^[A-Za-z0-9.]{1,64}$`: `action`, `built`, or a module's block kind. An unknown kind loads and shows as unavailable |
| `keys` | **required**, integers from 1 to 12 (as built: the Enterprise's 12 screen keys; the validator does not yet read the count from the device), no key twice, in a shape a block may have (`Block.hasValidShape`). A key is covered by at most one block of the whole layout (ruled 2026-12-13) |
| `actions` | optional; a map from a key number written as text (`"3"`) → an action. Each number is one of the block's `keys` |
| `labels` | optional; a map from a key number written as text → text, 1–24 characters. Each number is one of the block's `keys` |
| `built` | a built block. Required when `kind` is `built`, refused with any other kind. A built block covers 1 to 3 keys (as built; a six-key shape is for module blocks) |

**A built block** (in `builtBlocks`, and a block's `built`). Every field may be left out (the decoder's default is
used); a field that is present must pass.

| Field | Rule |
|---|---|
| `id` | `^b-[a-z0-9]{1,16}$` |
| `name` | text, 1–40 characters |
| `app` | optional; a bundle id |
| `size` | integer 1, 2 or 3 |
| `icon.source` | `none`, `letters:<text of 1–3 characters>`, or `line:<icon>` with `<icon>` matching `^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$` |
| `icon.weight` | `thin`, `regular` or `bold` |
| `icon.size` | number 12–44; a number outside it is refused (the stored ones are still clamped) |
| `icon.colour`, `text.colour`, `tile.background`, `tile.outlineColour` | `^#[0-9A-Fa-f]{6}$` |
| `text.label` | text, 0–24 characters |
| `text.size` | `small`, `medium` or `large` |
| `text.bold` | boolean |
| `text.place` | `below`, `beside` or `textOnly` |
| `tile.outline` | integer 0–3, refused outside it |
| `tile.corners` | number 0–16, refused outside it |
| `behaviour.action` | an action (below) |
| `behaviour.pressed` | `fill`, `outline` or `none` |
| `behaviour.active` | `never`, `appInFront` or `musicPlaying` |

**Every action** in a layout (a block's `actions`, a side key, a built block's `behaviour.action`) is at most 200
characters, follows the text rule, and is one of:

| Form | Rule |
|---|---|
| `builtin`, `none` | as written |
| `command:<id>` | `<id>` matches `^[A-Za-z0-9.]{1,64}$`. An unknown command loads and shows as unavailable |
| `key:<shortcut>` or `key:<shortcut>@<target>` | as in recipes: one shortcut in lower case with key names `KeyShortcut` knows; target `front` or a bundle id |
| `media:<key>` | `playPause`, `next`, `previous`, `volumeUp`, `volumeDown`, `mute` |
| `system:<action>` | `lockMac`, `sleepDisplay`, `handBack` |
| `layer:<id>` | `<id>` matches `^[A-Za-z0-9.-]{1,64}$`. An unknown layer loads and does nothing |
| `open:<thing>` | `<thing>` is one of: an `https://` link; an `http://` link; a `mailto:` address; a bundle id `^[A-Za-z0-9.-]{1,155}$`. A link (as built, 2026-12-13): the scheme in lower case, then only printable ASCII (U+0021–U+007E), no whitespace, no backslash; an `http` or `https` link is `scheme://` and a host, with no user information (`https://example.com@evil.example` is refused); a `mailto:` link holds exactly one address and none of `?`, `&`, `,`, `;`, `/`. Every other scheme (`file:`, `javascript:`, an app's own scheme) is refused. The same link check is used for recipes, which take only `https` |

**Sensitive points of a layout**, from the same function as recipes. A layout has no app of its own, so:

| Case | Row |
|---|---|
| a keystroke to a named app (any, not `front`) | Sends ⌘K to Safari |
| `open:https://…` | Opens a web page on **host** |
| `open:http://…` | Opens a web page on **host** without encryption |
| `open:mailto:…` | Starts an email to **address** |
| `open:<bundle id>` | Opens **app** |
| `system:<action>` | Locks the Mac / Turns the display off / Gives the device back to 3DxWare |

Risky rows (above) come first. **When the sheet shows (as built, 2026-12-13):** a proposed layout and a backup always;
a layout file that arrives from Finder, a drop or the menu-bar icon always ("Use this screen?", with Replace / Cancel).
The contract said a layout with no point would open at once; the app shows the sheet for every arriving file. Since
stage C the button **Open a Screen File…** in the Screen settings goes to the same sheet (it used to open a checked
file at once); the file replaces the app or mode being configured, and the sheet names it.

`http` and `mailto` are allowed in layouts, not in recipes, because the app's own link field accepts them and users'
exports must open again. A recipe still takes only `https` and bundle ids.

### Contexts (the model; stage B)

An app can have named **contexts** (its modes: SolidCraft's ribbon tabs, an open sketch). A layout belongs to an app,
or to one context of an app.

| Item | Rule |
|---|---|
| context id | `^[a-z][a-z0-9.-]{0,39}$` |
| a layout's `context` | optional field of a stored layout, a layout file and a layout in a backup. Only with `app`: Any Application and layers have no context **(to confirm)** |
| stored name | `layout.<device>.<the app's layout id>@<context>`, where the app's layout id is what it is today (the bundle id, or the recipe's `screen.layer` for a recipe's screen). The `@` keeps it apart from every other layout id, so no `layer:` action and no V1–V3 key can name it. The stored layout has **no `id` field**: the stored name carries it (`LayoutStore`) |
| current context | a list of context ids, most specific first, at most 8 (the stream's `{"t":"context","ids":[…]}` shape). Runtime only: never stored, never backed up. In stage B it is set only by a developer command (developer builds; not a setting) |

**Which screen is shown**, for the app in front:

1. A layer shown with V1–V3 or `layer:` wins, as today.
2. Else the layout of the first context in the current list that has a layout for this app.
3. Else the app's own layout; else Any Application's, as today.

Side keys follow the same order. A side key the chosen layout leaves empty takes the app's own layout's action, then Any
Application's **(to confirm: the design says only "in the same way")**. Pinned keys work as today.

The app recipe's `contexts` field (a list of `{ "id", "label" }`, at most 32) and `contextFrom` belong to **app format
version 2** (`contextFrom` not yet): see the [stage F contract](#stage-f-contract-app-recipe-format-version-2). A layout's
`context` is checked only against the pattern, so a screen for a mode no recipe names stays valid.

### The backup file, format version 1

One JSON object, UTF-8, at most 32 MB, nesting at most 32 deep (raw-text count). Extension `.openorbital-backup`;
default name `Open Orbital <YYYY-MM-DD>.openorbital-backup`. Unknown fields are ignored. A field the table calls an
integer is written as a JSON integer. Schema: `Schemas/backup-1.schema.json`.

| Field | Rule |
|---|---|
| `format` | exactly `"openorbital.backup"` |
| `formatVersion` | integer, 1. Higher: the whole file is refused: "This backup was made by a newer Open Orbital (backup format N). Update Open Orbital to import it." |
| `created` | date and time in UTC, `^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$` (`2026-12-13T14:05:22Z`) |
| `reason` | `export`, `beforeImport`, `beforeConversion`, `beforeRemove` or `beforeUpdate` |
| `app` | `{ "version", "build" }`, each text 1–20 characters. Shown on the sheet only |
| `formats` | `{ "backup", "recipe", "layout", "settings" }`, each an integer ≥ 1: the newest version of each that the writer knew |
| `settings` | object: allow-listed key → value, at most 5,000 keys (below) |
| `recipes` | list of at most 64 added recipes: `{ "id", "text", "sha256", "approved" }` |
| recipe `id` | `^[a-z0-9][a-z0-9.-]{0,63}$`; equals the `id` inside `text` **(to confirm)**; no id twice in the list (otherwise the whole file is refused, **to confirm**) |
| recipe `text` | the recipe file's exact text, at most 2 MB as UTF-8 bytes. Kept as text so its bytes and hash survive |
| recipe `sha256` | `^[0-9a-f]{64}$`, the SHA-256 of `text` as UTF-8 bytes. A mismatch refuses the whole file **(to confirm: the design says only "must match")** |
| recipe `approved` | when it was approved, in the form of `created` |
| `files` | optional object. Version 1 knows one name, `"shortcuts.json"`: its text, at most 64 KB as UTF-8 bytes. Another name is left out and counted |

Required: every field but `files`. A top level that breaks these rules refuses the whole file. **No object may name a
key twice** (`duplicate-key`; two parsers could disagree about the value), and a byte order mark or anything after the
JSON value refuses the file (as built, 2026-12-13).

**The allow-list.** `StoredKeys` (Core, step B2) is the one list of the app's settings keys and their types. A backup
holds only keys that match it; nothing else in the defaults domain is read for a backup. `<dk>` is a device
`settingsKey`, `^[a-z][A-Za-z0-9-]{0,39}$`. Settings of an unknown 3Dconnexion device (`3dconnexion-<4 hex>`,
which starts with a digit) do not match it and stay out of a backup **(to confirm)**.

| Group | Keys | In the defaults | In the backup |
|---|---|---|---|
| General | `mode`, `usageWindow` | string | string |
| General | `scrollInverted`, `ledAttention`, `showSessions`, `navBridge` | bool | boolean |
| General | `bridgeSpeed` | number | number |
| General | `navBridgePort` (stage F) | bool | boolean |
| General | `recipes.off` | string list | list of strings |
| General | `recipes.removed` | dictionary | object (as stored, the date as in `created`) |
| General | `layout.migrated` | integer | integer |
| Blocks | `blocks.built` | data (JSON) | the JSON itself: a list of built blocks |
| Device `<dk>` | `device.<dk>.<name>`, `device.<dk>.button.<id>`, `device.<dk>.key.<id>` | bool, number, string, string list | the same |
| Device `<dk>` | `device.<dk>.bridgeAxes`, `device.<dk>.app.<bundle id>.bridgeAxes`, `device.<dk>.app.<bundle id>.streamAxes` (stage F) | data (JSON) | the JSON itself: an object |
| Device `<dk>` | `layout.<dk>.<layout id>` | data (JSON) | the JSON itself: a stored layout (an object) |
| Device `<dk>` | `layout.<dk>._pinned` | data (JSON) | the JSON itself: a list of blocks |
| Device `<dk>` | `layout.<dk>._screenKeys` | data (JSON) | the JSON itself: an object `V1`–`V3` → text |
| Device `<dk>` | `focus.<dk>.app.<bundle id>.behaviour`, `focus.<dk>.part.<part>` | string | string |
| Device `<dk>` | `focus.<dk>.app.<bundle id>.snap` | bool | boolean |
| Device `<dk>` | `focus.<dk>.lock` | string list | list of strings |
| Device `<dk>` | `special.<dk>.pair.<first>.<second>` | string | string |
| Added device `<dk>` (stage D) | `device.<dk>.bridgeSpeed`, `device.<dk>.scrollInverted`, `device.<dk>.pair.<first>.<second>` | number, bool, string | number, boolean, string |
| (none) | `settings.formatVersion` | integer | integer; written for information, **never imported** **(to confirm)** |

**What never goes in:** `backups.own`; `status.*`; `ui.*`; `setupShown`; `debugKeys`; AppKit's keys (`NSWindow Frame …`,
`NSStatusItem …`); any key not in `StoredKeys`; `recipes.approved` (the import review approves again); built-in recipes;
`attention.sh`, `statusline.sh` and every other script; `attention.log`, `keys.log`, `usage.json`, `cover.tmp`; Claude
Code's files in `~/.claude/`; 3DxWare's files; the login item; the MCP switch (stage E), so a backup can never turn MCP
on; and for the same reason `stream.approved` and `stream.app.<bundle id>.background` (stage F). The app reads nothing from the Keychain, so no secret can be in a backup. What the user typed (a link on a key, a
layout's name, `excludedApps`) is included as typed; the export sheet says so.

**Reading an import**, off the main thread: size, UTF-8, depth (the raw-text counter), JSON object, `format`,
`formatVersion`, then every part:

- each settings key against `StoredKeys` and its type; JSON values decoded with the app's own decoders, layouts in
  `LayoutValidator` mode `.incoming` (a stored layout's `id` follows the stored name, its `device` equals `<dk>`, its
  `layer` is a boolean). A key that fails is left out and counted;
- each recipe through `RecipeValidator.read` (source `.user`, so `openorbital.` ids are refused) and the clash rules
  against the built-in recipes. **A recipe the validator refuses refuses the whole backup** (changed 2026-12-13, B10
  review: a backup with a refused recipe is not one the app should half-read), as do a hash that does not fit its text,
  an id that differs from the id inside, and a repeated id. Only a recipe that is newer than this app (a newer format
  or an unknown kind) is left out and counted, and a device recipe is left out until stage D;
- `shortcuts.json` through `ShortcutMap`'s reader (`KeyShortcut` values only);
- a recipe of a newer recipe format, or a settings key the app does not know, is left out and counted; the rest
  imports. When `formats.settings` is higher than the app's own settings format, every settings key is left out and
  counted; recipes and files still import.

**Sensitive points of a backup**: those of each recipe, and those of every action in its settings (layouts, pinned
blocks, built blocks, special actions, and the Claude shortcuts), from the same function. The import sheet always shows; with any sensitive point it has no default button.

**Partial import: the groups.** The sheet lists one tick box per group present in the file:

| Group | Keys | On import |
|---|---|---|
| General settings | the General rows above | the backup's keys replace the current ones; **a key the backup lacks stays**. `recipes.off` is never changed by an import from a file |
| One per device `<dk>` | every key under `device.<dk>.`, `layout.<dk>.`, `focus.<dk>.`, `special.<dk>.` | the same: the backup's keys replace, **nothing is removed because the backup lacks it** (changed 2026-12-13, B11 review: no path removes a setting) |
| Blocks you built | `blocks.built` | **merged** with `BuiltBlockLibrary.merge` |
| Recipes | each recipe, one tick each | **an import never approves.** Each ticked recipe goes to the review sheet, one after another ("1 of 3"); only Add Recipe on its own sheet approves it (`"from": "backup"`) |
| Claude shortcuts | `files["shortcuts.json"]` | replaces the file |

"Only screens" is the device groups without General; "only one device" is one device group. Before writing, the app
makes an automatic backup (reason `beforeImport`) and, next to it, an **undo record** of what the import will write; if
it cannot, nothing is imported ("Open Orbital could not make a backup first, so nothing was imported."). The settings
are written in one step, then one settings-changed notice, then the recipes go to the sheet. **"Undo Import" puts back
only what that import wrote**, from its undo record (`<backup name>.openorbital-undo`, format `openorbital.undo`: for
each key the import wrote, its raw value before and after, and the shortcuts file before and after), also after a
restart (changed 2026-12-13, B11 review; it was "restores that backup, for the session"). **Restore…** of one of the app's
own automatic backups is an import of that file that also restores `recipes.off`; it removes nothing either.

**Automatic backups.**

- When: before every import (a restore included), before every format conversion at start, before removing a recipe,
  before updating a recipe. Reasons `beforeImport`, `beforeConversion`, `beforeRemove`, `beforeUpdate`.
- Where: `<AS>/Backups/`, named `<YYYY-MM-DD HH.MM.SS> before <import|conversion|remove|update>.openorbital-backup` in
  the Mac's local time (`2026-12-13 14.05.22 before import.openorbital-backup`) **(to confirm: the design shows only the
  import name and no time zone)**.
- **Only backups the app recorded are its own** (`backups.own`, below): a file in `Backups/` is listed, counted, pruned,
  offered for restore or used for undo only when it is entered there and its bytes still have the recorded hash. Every
  other file in the folder is ignored and never touched. The ten kept are the ten highest sequence numbers (never a
  date, so a clock put back cannot make the newest file the first to go); the file just written is never pruned. Older
  recorded ones are deleted after a new one is written. Exports the user saved elsewhere are never counted or touched.

**An older app and a newer state.** An app that finds `settings.formatVersion` higher than it knows reads what it can,
writes nothing (every settings setter is a no-op), and says so in the menu and on the General page. An app that reads a
backup with a higher `formatVersion` refuses it whole (sentence above).

### Stored settings added in stage B

Added on purpose to the stored keys (`storedSettingsKeysNeverChange` and `StoredKeys`). Names never change.

| Key | Type in the defaults | Meaning |
|---|---|---|
| `settings.formatVersion` | integer ≥ 1; absent means 1 | The format of the stored settings. Written only by a start that converts stored formats, after an automatic backup (`beforeConversion`). Higher than the app knows: the app writes nothing |
| `recipes.approved` | dictionary: recipe id → `{ "sha256": string, "date": date, "from": string }` | The approvals. `sha256`: 64 lower-case hex characters, the hash of `Approved/<id>…`. `date`: when the user approved. `from`: `file`, `folder`, `backup` or `assistant`. Written only by the app. Never in a backup |
| `recipes.removed` | dictionary: recipe id → `{ "name": string, "kind": string, "module"?: string, "prefix"?: string, "date": date }` | Tombstones, so a key or an icon can say which recipe it needs. `name` (1–80 characters), `kind` (`app` or `icons`), `module` (kind `app`), `prefix` (kind `icons`), `date` (when it was written). At most 100 entries; the oldest by `date` goes first. Written on remove, when a recipe is set aside, and when its file goes missing; deleted when the recipe is added again. In a backup. (`kind`, `prefix` and `date` are **to confirm**: the design shows only `name` and `module`, but an icon set has no module, and "oldest" needs a date) |
| `backups.own` | dictionary: backup file name → `{ "sha256": string, "reason": string, "sequence": integer, "written": date, "undo"?: string }` | The app's record of its own automatic backups (added 2026-12-13, B11 review). `sha256`: the hash of the backup file; `undo`: the hash of its undo record. At most 64 entries. Written only by the app. Never in a backup |
| `layout.<dk>.<app layout id>@<context>` | data (JSON), a stored layout with `context` | A context's layout (see Contexts). Same type as the other layout keys |

Not stored settings: `ui.device` = `general` (window state, a `ui.*` key, never backed up); the current context
(runtime only); the MCP switch (named by stage E, never backed up).

### Stage B tasks

Status as of 2026-12-13, from the code on branch `stageB-recipes` (916 tests in the app's suite and 84 in the MCP suite,
green). **"Built" means the code and its tests exist. Nothing in stage B has been tried by a person on the real device or
in a real Finder**; rows that draw a window or take a file from the Mac say "not checked on a device".

| Task | What | Status |
|---|---|---|
| B0 | This contract; `Schemas/recipe-icons-1`, `layout-1`, `backup-1`; the widened `icon` pattern; example files (now in `Tests/Fixtures/recipes/`) | built 2026-12-13 |
| B1 | Refusals quote at most 40 cleaned characters; the stricter text rule | built 2026-12-13 in A6; links refusing non-ASCII characters built with B5a |
| B2 | `StoredKeys` (allow-list and types); `settings.formatVersion`, `recipes.approved`, `recipes.removed` added on purpose | built 2026-12-13 (merged); `backups.own` added with B11 |
| B3 | `AppFolders`, `RecipeApprovals`, `RecipeFolderScan` (pure), `RecipeProblem` | built 2026-12-13, reviewed (merged) |
| B4 | Registry: `setUserRecipes` (one notice, built-ins first, set aside on clash), `reloadUserRecipes`, problems, tombstones in "unavailable" | built 2026-12-13, reviewed (merged) |
| B5 | `RecipeModule`: the generic module that runs and draws a provider-less app recipe | built 2026-12-13, reviewed (merged); SolidCraft's keys and blocks run from its recipe |
| B5a | `LayoutValidator` (`.incoming`, `.stored`); `LayoutFile.read` goes through it | built 2026-12-13, reviewed (merged) |
| B5b | `RiskyTargets` and its rows among the sensitive points | built 2026-12-13, reviewed (merged) |
| B6 | `RecipeReview`, `RecipeDiff`, `RecipeInbox`: the sheet's content as data, for a recipe, an icon set or a layout, from a file or from memory | built 2026-12-13, reviewed (merged); golden tests for the frames B01–B08 |
| B7 | The review sheet and the General page (window and pane) | built 2026-12-13, reviewed; not checked on a device. The sheet, Recipes (lists, switch, remove, problems, waiting) and Backup are on the General page; the pane lists and switches only. The Language and AI-assistant sections are placeholders |
| B8 | `Info.plist` types, opening and dropping files, `RecipeInbox`, the folder watcher, notices to the pane | built 2026-12-13, reviewed; not checked in a real Finder: double-click, drop on the window and on the menu-bar icon, Add Recipe…, the FSEvents watcher, the dot on the icon, the notices |
| B9 | Kind `icons` (validator, `IconPath`), the widened `icon` pattern in the validator, `IconLibrary`, clipping, the picker's sections | built 2026-12-13, reviewed (merged); `docs/recipes/icons.md` written |
| B10 | `Backup` v1 (write, read, check) and `BackupPlan` (groups, partial import, left-out counts) | built 2026-12-13, reviewed (merged) |
| B11 | Export Everything…, Import…, automatic backups, Undo Import, the older-app read-only mode | built 2026-12-13, reviewed; the screens (import sheet, backups list) not checked on a device |
| B12 | Upgrade fixtures `Tests/Fixtures/upgrade/0.1.0/`, `UpgradeFixtureTests`, the capture script | built 2026-12-13; the fixture is a hand-made 0.1.0 settings file, not captured from a real installation (`scripts/dev/capture-upgrade-fixture.py` does that) |
| B13 | `SECURITY.md`, the guides (`icons.md`, `screen.md`, `backup.md`, the index), README and `CHANGELOG.md`, and the test that keeps the guides true | built 2026-12-13 (wave 5) |
| (contexts) | The context model and its settings, a developer command to set the context; with B5 and the Configure picker's second level | the model, the stored layouts, the screen choice and `OpenOrbital --set-context` built 2026-12-13, reviewed (a developer preview); the picker's second level built 2026-12-13 (five SolidCraft modes named; no first mode for an app without modes; the submenu and the "Add a Mode…" sheet not yet seen by a person) |

### Rulings on the stage B contract (2026-12-13, orchestrator; the maintainer can overrule)

All seventeen points marked "to confirm" are decided as the contract's writer recommended:

1. An icon's translated tags follow the limits of `tags`, at most 2,000 keys a language.
2. No key twice across a whole layout. 3. A block's `actions` and `labels` name only that block's keys.
4. `built` is required with kind `built` and refused with any other.
5. Out-of-range built-block numbers are refused on the way in (the stored ones are still clamped).
6. Links are printable ASCII with a lower-case scheme, **in layouts and in recipes**; the editor's link field
   lower-cases the scheme and refuses what the rule refuses.
7. A file with an approved id but another kind is refused.
8. Contexts: only a layout with `app` may have a `context`; it is stored as `layout.<dk>.<app layout id>@<context>`;
   a side key the context leaves empty falls back to the app's own layout, then to Any Application.
9. `recipes.removed` entries carry `kind`, `prefix` (icon sets) and `date`.
10. In a backup, an entry whose `id` differs from the id in its text, a repeated id, or a hash mismatch refuses the
    whole file.
11. A backup `files` entry other than `shortcuts.json` is left out and counted.
12. A backup with a newer settings format: every setting is left out and counted; recipes and files still import.
13. `settings.formatVersion` is in a backup for information and never imported.
14. Sensitive points of a backup also come from pinned blocks, built blocks and special actions.
15. Automatic backups are named `<YYYY-MM-DD HH.MM.SS> before <import|conversion|remove|update>.openorbital-backup`.
16. The device key in a backup also allows `3dconnexion-[0-9a-f]{4}`.
17. The ASCII rule for links (point 6) is built in step B5a.

**The editor must not be able to make what the validator refuses.** The built-block name gets its length limit in
the editor, the link field the link rule, and pasted text the text rule. Step B5a builds this with
`everyEditorActionPassesTheLayoutValidator`.

Known and left for stage D: block shapes are fixed to the Enterprise's 6 × 2 grid.

## Stage F contract: app recipe, format version 2

Written 2026-12-16, before the code. An app recipe that uses the motion stream (`docs/DESIGN-motion-stream.md`) has
`"formatVersion": 2`. Version 2 is version 1 with the fields below and nothing else changed; every rule of version 1 holds.

- **Only kind `app` has a version 2.** A device recipe, icon set or language file with `formatVersion` 2 is refused as
  before ("newer Open Orbital").
- **Version 1 files load exactly as before.** In a version 1 file `motion`, `contexts`, `contextFrom` and `live` are unknown
  fields, so they are ignored, and `run: "stream"` is refused (`bad-run`). An older app refuses a version 2 file with
  "update Open Orbital".
- A recipe that uses nothing of version 2 should say 1, so older apps can read it.

| Field | Rule |
|---|---|
| `motion` | optional object `{ "axes", "background"? }`: the app receives the cap's movement over the stream. `axes`: at least one of `x`, `y`, `z`, `rx`, `ry`, `rz`, none twice. `background`: optional boolean, default false; the default of the per-app switch "Also in the background" |
| a command's `run` | also exactly `"stream"`: the key goes to the recipe's own app over the stream (down and up), never as a keystroke. Needs `motion` (else `needs-motion`) |
| a command's `appCommands` | optional list of at most 8 of the app's own names for this command (`[A-Za-z0-9._:/-]{1,64}`, none twice). The key is drawn grey while the app says over the stream (or SolidCraft over its bridge) that none of them can start. It never changes what the key does, so it is no sensitive point |
| a block's `live` | optional boolean, default false. `true`: the app fills the block with `show` messages. A live block has no `keys` (else `bad-block-keys`) and needs no provider |
| `contexts` | optional list of at most 32 `{ "id", "label" }`: the app's modes, in the order the settings show them. `id`: the context pattern `^[a-z][a-z0-9.-]{0,39}$`, unique in the list. `label`: text, 1–40 |
| `team` | optional: the Apple developer team id of the app's signature, ten capital letters or digits (else `bad-value`). With it only that team's Developer ID program is the app on the stream without a question (security review, 2026-12-16) |
| `contextFrom` | **refused** (`unknown-field`). Reading an app's mode through Accessibility comes later, with "Add from the app's menus" |

**Rulings (2026-12-16, builder; the maintainer can overrule).**

- `contextFrom` is refused and not ignored, although unknown fields normally are: it will ask for something sensitive, and
  a file that has it today would change meaning under an approval the user already gave.
- `live` and `contexts` do not need `motion`: an app that only shows a status must not have to ask for the cap.
- A context's label can be translated as the field `context.<id>.label` (limit 40).
- A context's label from an added recipe is a stranger's text wherever a mode is named: quoted file text on the review
  sheet, in quotes in the settings (`AppModes.shownLabel`).
- The recipe's own contexts come first in the Configure picker. SolidCraft's five names moved from `AppModes` to its built-in
  recipe (version 2) on 2026-12-16: stored screens hold the ids, which did not change, and a language file that still has the
  old core keys stays valid.

**The review sheet.**

| What | Where | Sensitive |
|---|---|---|
| `motion` | under "What it adds": "Receives the cap's movement while Robot Arm is in front" | no |
| `motion` with `background: true` | its own row: "Receives the cap's movement also while another app is in front" | **yes**, ordinary (orange): `receivesMotionInBackground` |
| `run: "stream"` | with the other commands: "key press to its own app" | no |
| `live` blocks | under "Blocks": the app fills them with its own texts and numbers | no |
| `contexts` | under "Modes": their labels | no |
| an update that adds, changes or drops `motion`, or changes `contexts` | under "What changes" | only a new background |

**New refusal codes**: `needs-motion`, `unknown-field`. **New stored setting**: `device.<dk>.app.<bundle id>.streamAxes`, data
(JSON), the app's axis table (`StreamAxes`): which cap axis drives each stream axis, which way, how fast (0.25–4). In a
backup, like `bridgeAxes`.

**Schema**: `Schemas/recipe-app-2.schema.json`. **Fixture**: `Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe`.

## Rules that stay

All standing rules in `CLAUDE.md`. Added by this plan, once accepted: recipes are data, never code; one
validator for every way in; released formats never break.

**Version policy for released formats (maintainer's decision, 2026-12-20).** An optional field may be added within a
released format version (recipes of every kind, screen files, backups, the motion stream) only if an older Open Orbital
ignores it without harm. Anything that changes behaviour, adds a required field, or refuses files an older version
accepted gets a new version number; a field is never renamed, removed or given a new meaning. `tile.pulse` (screen
files, December 2026) is the case that set the rule; `replaces` (app recipes) followed it. Each guide in `docs/recipes/`
has the rule in its "Versions" section.

**Stable names (maintainer's decision, 2026-12-20).** The public identifiers stay as they are, vendor and app names
included (`spaceMouseEnterprise`, `tdx-*`, `system:handBack`, `claude.*`, provider `solidcraft`, `shortcuts.json` in a
backup); the test `releasedIdentifiersNeverChange` lists the identifiers. The built-in icons keep their names without a prefix.
Both sets of axis names stay (`pitch`/`roll`/`yaw` in device recipes, `rx`/`ry`/`rz` in the stream and app recipes).
A community recipe may replace a built-in app recipe, only with `replaces` (docs/recipes/app.md).

## Built beside stage B on 2026-12-13 (all merged into `stageB-recipes`, each after an independent review)

- **Stage D foundation**: `InputReportReader`, `HIDDescriptor`, `DeviceInterfaceCheck` (pure, no device opened);
  both Apple vendor ids refused; the Enterprise recipe's key order corrected. Next: the probe with descriptors,
  then the switch-over (`docs/history/DESIGN-device-recipe.md`, "Stage D foundation"). *Built 2026-12-16: "Stage D, part 1"
  there; nothing tried on a device yet.*
- **Stage E, part 1**: the helper `openorbital-mcp` (both protocol eras; `get_status`, `get_recipe_format`,
  `validate_recipe` for recipes and layouts with Core's sensitive points, `search_icons`; resources and prompts).
  The eleven tools that need the app answer `noAppLink`. One reason for an unreachable app, no AppKit.
- **Stage E, last steps** (*built 2026-12-16, branch `stageE/watch-menus`; not tried with a real assistant, device or app*):
  E6 `watch_device` and `stop_watching` on "Add a Device…"'s `LearningSession` (the assistant asks; the user picks and
  allows in a window of its own); E7 `read_app_menus` (consent per request, the exact list shown before it is sent,
  filtered by structure); E8 the guides (`docs/recipes/mcp.md`, `screen.md`, `device.md`) and `SECURITY.md`. Waiting: E9's
  checks by a person (`docs/history/DESIGN-mcp.md`, "E9: for a person"), the conformance package, the acceptance test.
- **Stage G, documents**: `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `.github/`, `docs/GOING-PUBLIC.md`,
  `OpenOrbital --validate-recipe`, `--version`. The Navlib bridge is a stub only with `OPENORBITAL_NO_NAVLIB=1`;
  `scripts/build.sh` refuses a stub.
- **Tests**: the bridge listener's tests no longer depend on timing.
- **To do, found in review**: `RecipeFiles.builtInFolder` in Core finds the bundle through `Bundle.main`, which an
  environment variable can move (the MCP helper was hardened against this; the app is not yet).
- Contexts (a screen per mode): the model is in progress (wave 2).

## Stage B: what is built and what waits

*Written 2026-12-13, at the end of wave 5, from the code on branch `stageB-recipes`.*

**Built.** A user can add an app recipe or an icon set from a file; see it on a review sheet that quotes every word
of the file; approve it; see it run, update it, switch it off and remove it, with the folder watched and no restart. A
screen file and a backup are checked like a recipe when they come in, and a backup can be exported, imported (by
group) and undone. Automatic backups are made before an import, a removal and an update. A recipe's screen can follow
an app's mode, as a developer preview. The documents say the same: `SECURITY.md`, the guides in `docs/recipes/` (kept
true by a test), `README.md` and `CHANGELOG.md`.

**Nothing in stage B has been tried on the real device or in a real Finder.** The 1,000 tests (916 and 84) run the
validators, the sheet's model, the files and the settings without a screen and without a device.

**What waits for a person** (the device and screen checks the builders listed):

- The review sheet, the General page, the import sheet, the backups list and the dark and light looks, in a window and
  in the System Settings pane, against the FigCraft designs.
- Files arriving in a real Finder: a double-click, Open With, a drop on the settings window and on the menu-bar icon,
  Add Recipe…, a file saved into the Recipes folder by a browser, a synced folder; the watcher and the dot on the icon.
- An icon set drawn on the Enterprise's display: one set with many icons, to see that the three-pictures-a-redraw budget
  fills the screen in without a flicker; the clipping of a picture at the edge of its key.
- An app recipe on the device: keys, blocks, and the screen that names an app that is not running.
- Export Everything…, an import of each group, Undo Import after a restart, and the list of automatic backups, on a
  Mac with real settings.
- The upgrade: a settings file captured from a real 0.1.0 installation (`scripts/dev/capture-upgrade-fixture.py`) in
  place of the hand-made fixture.
- The one gap found in wave 5, **Open a Screen File…** opening a checked file without the sheet, is closed in stage C:
  the button shows the sheet for every file. Still to check by a person: the sheet opening from the settings window.

**What waits for stage C (languages).**

- *Done in stage C:* the texts' lookup. The sheets and the General page take every sentence from one table
  (`docs/STAGE-B-KEYS.md`, generated into `StageBText`), through the lookup with English as its fallback.
- The designer's pass over the pending keys in `scripts/dev/stage-b-keys-pending.json`: keys the stage B screens need
  that the table of the designs does not have yet, with proposed English. They go into the table in one pass.
- The open questions of the usability review: daily automatic backups, detecting a recipe that breaks after its app
  updates, whether a file stays under "Waiting for you" after Cancel, Select All in the import sheet.

**What stays for later stages.**

- Stage D: *built 2026-12-16* (see the status table in "Stages"): a device recipe from a file, the generic reader, one
  settings view from what a device has, the drawing with clickable keys, "Add a Device…".
- Stage E: *built 2026-12-16*: the helper's link to the running app, the switch (off by default), proposals to the same
  sheet. Not built: watching a device (`watch_device`), reading an app's menus.
- Stage F: *built 2026-12-16* (`docs/DESIGN-motion-stream.md`, sections 6 and 7): the stream, its socket, app format version 2
  with `contexts`. Waiting: the check on the device (F9), SolidCraft's move to the socket, `contextFrom`.
- Stage G: *prepared 2026-12-16* (see "G — Going public"): the list of reviewed recipes is `Recipes/community/`, the CI runs the
  validator on a recipe pull request. Waiting for the maintainer.
- Open from wave reviews: the built-in recipes' folder found through `Bundle.main` (an environment variable can move it
  in a development run); block shapes fixed to the Enterprise's 6 × 2 grid.
- The maintainer's boundary of 2026-12-13 ("no work on stages D, E, F and G without a new instruction") was lifted on 2026-12-16.
