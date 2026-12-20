# Writing a screen file

A screen file holds one screen of a device and its side keys, for one app. You can save one from the
settings, share it, or write it by hand. It ends in `.openorbital-layout`. It is plain JSON text. It is
**not** a recipe: it adds no new app and no new command. It only says which blocks stand on which keys and
what the keys do. Read [README.md](README.md) first for the safety rules.

The schema is `Schemas/layout-1.schema.json`. This guide is about the SpaceMouse Enterprise, the only device
with a screen today. An app with modes can put all its screens in one file: that is format version 2
([below](#version-2-every-screen-of-one-app-in-one-file), `Schemas/layout-2.schema.json`).

## A complete small example

This screen is for the imaginary app `com.example.robotarm`, in its mode `teach`. It has a link, a block you
build yourself, a block from a recipe, a media key, a system action and three side keys.

```json
{
  "format": "openorbital.layout",
  "version": 1,
  "name": "Robot Arm",
  "app": "com.example.robotarm",
  "context": "teach",
  "device": "spaceMouseEnterprise",
  "blocks": [
    { "kind": "action", "keys": [1], "actions": { "1": "open:https://example.com/robot/help" }, "labels": { "1": "Help" } },
    {
      "kind": "built",
      "keys": [2, 3],
      "built": {
        "id": "b-k3m9qr2a",
        "name": "Speed",
        "app": "com.example.robotarm",
        "size": 2,
        "icon": { "source": "line:cad.extrude", "weight": "regular", "size": 24, "colour": "#4C9BF5" },
        "text": { "label": "Speed up", "size": "medium", "bold": true, "place": "below", "colour": "#FFFFFF" },
        "tile": { "background": "#12233F", "outline": 0, "outlineColour": "#4C9BF5", "corners": 8 },
        "behaviour": { "action": "key:cmd+up@com.example.robotarm", "pressed": "fill", "active": "appInFront" }
      }
    },
    { "kind": "robotarm.grip", "keys": [4, 5, 6] },
    { "kind": "action", "keys": [7], "actions": { "7": "media:mute" } },
    { "kind": "action", "keys": [8], "actions": { "8": "system:lockMac" }, "labels": { "8": "Lock" } }
  ],
  "keys": {
    "esc": "key:escape@com.example.robotarm",
    "fit": "command:robotarm.home",
    "menu": "open:mailto:someone@example.com"
  },
  "builtBlocks": [
    {
      "id": "b-k3m9qr2a",
      "name": "Speed",
      "app": "com.example.robotarm",
      "size": 2,
      "icon": { "source": "line:cad.extrude", "weight": "regular", "size": 24, "colour": "#4C9BF5" },
      "text": { "label": "Speed up", "size": "medium", "bold": true, "place": "below", "colour": "#FFFFFF" },
      "tile": { "background": "#12233F", "outline": 0, "outlineColour": "#4C9BF5", "corners": 8 },
      "behaviour": { "action": "key:cmd+up@com.example.robotarm", "pressed": "fill", "active": "appInFront" }
    }
  ]
}
```

The same file is `Tests/Fixtures/recipes/layout-1-example.openorbital-layout`. A second example, saved by the
app itself, is `layout-1-xcode.openorbital-layout`.

Two things in the example may be new to you. The block `robotarm.grip` comes from a recipe: if no loaded recipe
has it, the block still loads and shows as "unavailable". The icon `cad.extrude` comes from an icon set: if the
set is not added, the block shows a dashed square. Neither refuses the file.

## What a screen file is, and is not

- It is data, never code. The only things a key can do are the action forms listed below.
- It can name commands, blocks and screens of recipes, but it cannot add them. A name that no loaded recipe
  has is not an error: that key shows as unavailable and does nothing.
- It is for one device. A file for another device is refused.
- A file that you open in the app is checked as strictly as a recipe. Screens already stored in your own
  settings are never refused: a key whose action breaks these rules shows as unavailable and does nothing.

## The general rules

- The file is UTF-8 JSON, at most **256 KB**, nested at most 16 levels deep.
- No object may name a key twice, not even written another way (`"run"` and `"r\u0075n"`): such a file is refused
  (code `duplicate-key`, with the path of the second key, such as `keys.esc`). Parsers disagree about which value
  counts, so the app, the GitHub check and your own tools could otherwise each read a different file.
- Numbers that are whole are written as JSON integers: `1`, never `1.0` or `1e0`.
- Text must not hold control characters, invisible format characters or line and paragraph separators
  (the Unicode categories Cc, Cf, Zl and Zp). U+200C and U+200D are allowed. Text that is too long is
  refused, never cut. Lengths count Unicode code points. The exact list is in [app.md](app.md).
- A refusal names a stable code and the field's path (such as `blocks[2].keys`) and quotes at most 40
  characters of your file.
- Fields the app does not know are ignored.
- Never rename a field in a released file.

## The fields

### `format`

Exactly `"openorbital.layout"`.

### `version`

The number `1`. This field is called `version`, not `formatVersion`, because files from the first versions
already used that name. A higher number than the app knows is refused with "update Open Orbital".

### `name`

Optional text, at most 80 characters. What the screen was made for. It is shown to the user as your text, in
quotes. It does not change what the file does.

### `app`

Optional. The bundle id of the app this screen is for: letters, digits, dots and hyphens, 1 to 155
characters (`^[A-Za-z0-9.-]{1,155}$`). Without `app`, the screen is for **Any Application**: it shows when no
app has a screen of its own.

### `context`

Optional. A mode of the app (for example a ribbon tab or an open sketch), as a short id:
`^[a-z][a-z0-9.-]{0,39}$`. It is allowed **only together with `app`**. The screen shows while the app is in that mode:
an app says its mode over the motion stream (`{"t":"context","ids":[…]}`, see [app.md](app.md) and
`docs/motion-stream.md`), using the ids its recipe lists under `contexts`; SolidCraft says it over its own connection.
An id the app never says is kept and never shown. To ship the screens of every mode at once, use version 2.

### `device`

**Required.** The settings key of the device: `^[a-z][A-Za-z0-9-]{0,39}$`. For the SpaceMouse Enterprise it
is `spaceMouseEnterprise`. A file for another device than the one it is opened onto is refused.

### `blocks`

Optional, at most 64. The blocks on the screen's 12 keys. The keys are numbered like this on the device:

```
 1  2  3     4  5  6
 7  8  9    10 11 12
```

| Field | Rule |
|---|---|
| `kind` | Required. Letters, digits and dots, 1 to 64 characters. `action` (one key that runs its own action), `built` (a block you built), or the kind of a recipe's block, such as `robotarm.grip`. An unknown kind loads and shows as unavailable. |
| `keys` | Required. The key numbers the block covers, whole numbers from 1 to 12: the screen keys of the SpaceMouse Enterprise, the only device with a screen in this version (the range follows the device; a device with more keys comes with a new format version). A block is 1, 2 or 3 neighbours in one row of one group (such as `[2, 3]` or `[4, 5, 6]`), or a whole group of six (`[1, 2, 3, 7, 8, 9]` or `[4, 5, 6, 10, 11, 12]`). **No key may be used twice in the file**, not even by two blocks. |
| `actions` | Optional. An object from a key number written as text (`"3"`) to an action. Each number must be one of this block's `keys`. |
| `labels` | Optional. An object from a key number written as text to a label of 1 to 24 characters. Each number must be one of this block's `keys`. |
| `built` | A built block (below). **Required when `kind` is `built`, and refused with any other kind.** A built block covers 1 to 3 keys. |

```json
{ "kind": "action", "keys": [8], "actions": { "8": "system:lockMac" }, "labels": { "8": "Lock" } }
```

### `keys`

Optional, at most 128. The side keys. Each name is a key id of the device (`^[a-z][A-Za-z0-9]{0,31}$`) and each
value is an action. On the Enterprise the keys you can assign are `esc`, `enter`, `tab`, `shift`, `ctrl`, `alt`,
`space`, `menu`, `delete`, `roll`, `topBottom`, `frontBack`, `rightLeft`, `iso` and `fit`. The app checks the
name only against the pattern: a name that no key of the device has is never used.

```json
"keys": { "esc": "key:escape@com.example.robotarm", "fit": "command:robotarm.home" }
```

### `builtBlocks`

Optional, at most 200. The blocks you built, so that the file carries them. A block of kind `built` has its
own copy in `built`; this list is the library that goes into your block library. Every field may be left out
(the app's default is used), but a field that is there must pass its rule. An id may not be used twice in the
list.

| Field | Rule |
|---|---|
| `id` | `^b-[a-z0-9]{1,16}$` |
| `name` | Text, 1 to 40 characters. |
| `app` | Optional bundle id. |
| `size` | The whole number 1, 2 or 3: the keys it covers. |
| `icon.source` | `none`, `letters:<1 to 3 characters>`, or `line:<icon>`. `<icon>` is a built-in icon name, or `<prefix>.<name>` of an icon set (`^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`; see [icons.md](icons.md)). |
| `icon.weight` | `thin`, `regular` or `bold`. |
| `icon.size` | A number from 12 to 44. A number outside it is refused, not changed. |
| `icon.colour`, `text.colour`, `tile.background`, `tile.outlineColour` | A colour as `#` and six hexadecimal digits: `#4C9BF5`. |
| `text.label` | Text, at most 24 characters. |
| `text.size` | `small`, `medium` or `large`. |
| `text.bold` | `true` or `false`. |
| `text.place` | `below`, `beside` or `textOnly`. |
| `tile.outline` | A whole number from 0 to 3. |
| `tile.corners` | A number from 0 to 16. |
| `tile.pulse` | `true` or `false` (the default). The tile breathes slowly between its background and a brighter one, mixed toward the icon colour, about once every 1.6 seconds. **At most 2 blocks of one screen** may have it. In the settings more can be switched on: only the first two of a screen (in its order) pulse, the block editor says so, and a saved file keeps the pulse of those two only. With the Mac's Reduce motion on the brighter colour stays, steady. An Open Orbital from before 2026-12-20 ignores it. Use it for the one key the user should press next. |
| `behaviour.action` | An action (below). |
| `behaviour.pressed` | `fill`, `outline` or `none`: how the tile looks while pressed. |
| `behaviour.active` | `never`, `appInFront` or `musicPlaying`: when the tile looks active. |

## The actions allowed

Every action is text, at most 200 characters, under the text rule. These are all the forms.

| Form | Meaning | Example |
|---|---|---|
| `builtin` | The key's own job. | `builtin` |
| `none` | Nothing. | `none` |
| `command:<id>` | A command of a recipe. `<id>` is letters, digits and dots, 1 to 64 characters. An unknown command shows as unavailable. | `command:robotarm.home` |
| `key:<shortcut>` | One keystroke to the app in front. | `key:cmd+k` |
| `key:<shortcut>@<target>` | One keystroke to the app with this bundle id, or `front`. | `key:cmd+up@com.example.robotarm` |
| `media:<key>` | A media key: `playPause`, `next`, `previous`, `volumeUp`, `volumeDown`, `mute`. | `media:mute` |
| `system:<action>` | `lockMac`, `sleepDisplay` or `handBack` (give the device back to 3DxWare). | `system:lockMac` |
| `layer:<id>` | Shows another screen. `<id>` is letters, digits, dots and hyphens, 1 to 64 characters. An unknown screen does nothing. | `layer:robotarm` |
| `open:<thing>` | Opens one of: an `https` link, an `http` link, a `mailto:` address, or an app by its bundle id. | `open:https://example.com/help` |

**Shortcuts** are written as in [app.md](app.md): lower case, joined with `+`, modifiers `cmd`, `shift`, `opt`
(or `alt`) and `ctrl`, then one key. A key sends one shortcut, never typed text.

**Links** are printable ASCII only: write an international name as `xn--…`. The scheme is in lower case. An
`http` or `https` link needs a host and must not hold user information (`https://example.com@other.example` is
refused) or a backslash. A `mailto:` link holds exactly one address and none of `? & , ; /`. Every other
scheme (`file:`, `javascript:`, an app's own scheme) is refused.

Screens may use `http` and `mailto`, which recipes may not, because the settings have always taken them and
saved screens must open again.

## What the app warns about

When a screen file arrives from Finder (a double-click) or is dropped on the settings window or the menu-bar
icon, the review sheet ("Use this screen?") shows what it will do, with these points on top. Your text appears
on the sheet only as a quoted value after the app's own words. The button **Open a Screen File…** in the Screen
settings shows the same sheet; the file then replaces the screen you were configuring (an app, or one mode of an
app), and the sheet names it.

- **A keystroke to a named app.** Any `key:…@<bundle id>`. A screen has no app of its own to compare with, so
  every named app counts. A keystroke to `front` is not a point, with one exception below.
- **A link.** `open:https://…` ("Opens a web page on …"), `open:http://…` (the same, "without encryption"),
  `open:mailto:…` ("Starts an email to …").
- **An app opened.** `open:<bundle id>`.
- **A system action.** `system:lockMac`, `system:sleepDisplay`, `system:handBack`.
- **Risky rows, in red, above all the others.** A keystroke to a terminal, a security app or a remote-control
  app, a delete shortcut to Finder, or the keys that paste and press Return in one such app together (one row
  for the whole chain). If your screen is for such an app (`app`), keys sent to `front` count too. The list of
  apps is short and incomplete. It is a warning aid, not a wall.
- **A grey note.** Keys that paste and press Return in whatever app is in front.

With any point on the sheet there is no default button. The button **Replace** works only 1 second after the
sheet appears (2 seconds when a red row is there). Escape cancels. Replace puts this screen and these side
keys in the place of the app's (or Any Application's) screen and side keys.

## What is refused

The first broken rule refuses the whole file, with a sentence, a code and the path of the field.

- A file over 256 KB, not UTF-8, nested too deep, or not a JSON object.
- Another `format`, a missing `version`, or a `version` newer than the app.
- A missing `device`, or another device than the one the file is opened onto.
- A `context` without an `app`.
- More than 64 blocks, 128 side keys or 200 built blocks.
- A block with a key outside 1 to 12, a shape no block may have, or a key that another block already uses.
- A key number in `actions` or `labels` that is not one of the block's `keys`.
- A `built` block on a kind other than `built`, or a block of kind `built` without one.
- A number outside its range (`icon.size`, `tile.outline`, `tile.corners`), a colour that is not `#RRGGBB`.
- A built block id used twice.
- More than 2 blocks on one screen whose `tile.pulse` is `true` (code `too-many`, path such as `blocks[5].built.tile.pulse`).
- An action that is not one of the forms above: typed text, a script, a shell command, a link with another
  scheme, a shortcut with a capital letter or an unknown key name.
- Text with a refused character, or text that is too long.

## Rules the schema cannot express

`Schemas/layout-1.schema.json` and `layout-2.schema.json` check the shape, the patterns and lengths, the forms of an
action and the key numbers 1 to 12. The app also checks these; `OpenOrbital --validate-recipe` checks them all.

- No object names a key twice (`duplicate-key`), and whole numbers are written as integers (`1`, never `1.0`).
- The `device` is the one the file is opened onto.
- A block's `keys` are a shape a block may have, and no key is used by two blocks.
- A key number in `actions` or `labels` is one of the block's `keys`.
- Built block ids are unique, and at most 2 blocks on one screen pulse.
- A link reads as a URL with a host.

## Version 2: every screen of one app in one file

An app with modes (a recipe's `contexts`, see [app.md](app.md)) has a screen of its own and one for each mode. Version 2
puts them all in one file, so the user opens one file and approves one review sheet. A version 1 file stays valid and is
read exactly as before; an Open Orbital from before version 2 refuses a version 2 file with "update Open Orbital".

```json
{
  "format": "openorbital.layout",
  "version": 2,
  "name": "Robot Arm",
  "app": "com.example.robotarm",
  "device": "spaceMouseEnterprise",
  "screens": [
    {
      "blocks": [
        { "kind": "robotarm.status", "keys": [1, 2, 3] },
        { "kind": "action", "keys": [4], "actions": { "4": "command:robotarm.home" }, "labels": { "4": "Home" } }
      ],
      "keys": { "esc": "key:escape@com.example.robotarm" }
    },
    {
      "context": "teach",
      "blocks": [
        { "kind": "robotarm.status", "keys": [1, 2, 3] },
        { "kind": "built", "keys": [4, 5], "built": { "id": "b-grip", "name": "Grip", "size": 2,
          "icon": { "source": "line:hand", "colour": "#FFD60A" }, "text": { "label": "Grip", "place": "beside" },
          "tile": { "background": "#2B2B2B", "pulse": true }, "behaviour": { "action": "command:robotarm.grip" } } }
      ]
    }
  ],
  "builtBlocks": []
}
```

A complete example, with three screens and the library, is `Tests/Fixtures/recipes/layout-2-example.openorbital-layout`.

| Field | Rule |
|---|---|
| `format` | `"openorbital.layout"`, as in version 1. |
| `version` | The number `2`. |
| `name` | Optional, as in version 1: what the file was made for. |
| `app` | **Required.** The bundle id of the app every screen is for. |
| `device` | **Required**, as in version 1. |
| `screens` | **Required**, 1 to 33 screens (the app's own and one for each of up to 32 modes). Each is an object with `context` (optional), `blocks` and `keys`, under exactly the rules of version 1's fields of those names. **At most one screen has no `context`**: that is the app's own screen. **No `context` twice.** |
| `builtBlocks` | Optional, at most 200 for the whole file, under version 1's rules: the library is listed **once**, at the top, never per screen. A block of kind `built` still carries its own copy in `built`. |

In version 2, blocks and side keys stand only inside `screens`; `blocks`, `keys` and `context` at the top are ignored.

**What it does.** Approving the sheet replaces, all together, the app's own screen (the screen without `context`) and the
screen of each mode the file names, with their side keys; screens of other modes, and of other apps, stay as they are. The
built blocks join the library once. It is all or nothing: nothing changes when the user cancels. A version 2 file always
goes to the app and modes it names, also when it is opened with "Open a Screen File…" while another screen is being
configured.

**The review sheet** ("Use these screens?") asks "Use these screens for … on …?" and has one part per screen, headed by its
mode's label (from the app's recipe, else the id): "The Teach screen: replaces yours", or "…: new" when the user has none for
it yet. Each part has the rows of the version 1 sheet for every display key and side key the screen changes: its label, what
it did and what it does now, and a line when one of your own links goes. Then come that screen's points of
[What the app warns about](#what-the-app-warns-about). The points are worked out for the **whole file at once**, as for one
file: keys on different screens that together paste and press Return in a terminal are one red row, as they would be on one
screen. The red rows come first and say on which screens their keys sit; grey notes come after the parts; the blocks the file
adds to your library come last, with the points of those that no screen uses. There are no pictures: the parts list every key
that changes. `validate_recipe` reports the same points, each once, with the screens it sits on.

**Refusals** are version 1's, with the screen in the path: `screens[2].blocks[0].keys`, `screens[1].keys.esc`,
`screens[3].context` (a second screen without `context`: code `missing`; a `context` used twice: code `duplicate`),
`screens` (more than 33: code `too-many`; an empty list: code `missing`, path `screens[0]`), `app` (missing: code `missing`).

**Saving one.** In the Screen settings, while an app with screens for its modes is chosen, **Save All Its Screens…** writes
its own screen and every mode's screen to one version 2 file: at most 33 screens (its own and the first 32 modes by id; the
settings can hold more modes than a recipe lists, and the message names the modes left out). **Save Screen to a File…** still
writes the one screen shown, in version 1. Both keep `tile.pulse` only on the tiles that pulse on the device (the first two of
a screen), so a saved file always opens again.

## With an AI assistant

An assistant registered with Open Orbital's helper (`docs/recipes/mcp.md`) can do the work of this page with you: it
reads this format (`get_recipe_format` kind `layout`, `formatVersion` 2 for a file with every screen of an app), looks at your current screen for an app (`get_layout`), reads the
app's real shortcuts once you send them (`read_app_menus`), finds icons (`search_icons`), shows you a picture of each draft
(`preview_screen`), checks the file (`validate_recipe`) and proposes it (`propose_layout`). The proposal is a line in Open
Orbital's menu; the same review sheet as a file shows every key that changes, and nothing changes before you click
Replace. Of a link on your keys the assistant sees only the site; the rest stays in the app and is kept by a `keep-…`
marker.

## Versions

`formatVersion` (`version` in a screen file) says which version of this format a file is written in. The rule for every
released version (maintainer's decision, 2026-12-20):

- **An optional field may be added within a released version** only if an older Open Orbital ignores it without harm:
  the file still loads there and does what it did, only without the new part.
- **Anything else gets a new version number**: a field that changes what a file does, a new required field, a rule that
  refuses files an older version accepted, a field whose meaning changes. An older Open Orbital refuses such a file with
  "update Open Orbital", and the newer one keeps reading the older version as it was.
- A field is never renamed, never removed from a released version, and never given a new meaning.

`tile.pulse` on a built block set the rule: it was added to screen files of both versions in December 2026, because an
older Open Orbital simply draws the tile without the pulse.

## Checklist

- [ ] `format` is `openorbital.layout`, `version` is `1`, and `device` is `spaceMouseEnterprise`.
- [ ] The file is at most 256 KB.
- [ ] `context` is only there together with `app`.
- [ ] Every key number is from 1 to 12, and no key is used by two blocks.
- [ ] Every block has a shape a block may have: 1 to 3 neighbours in a row, or a whole group of six.
- [ ] Every number in `actions` and `labels` is one of the block's `keys`. Labels are at most 24 characters.
- [ ] A block of kind `built` has `built`, and no other block has.
- [ ] Every action is one of the allowed forms, at most 200 characters, with shortcuts in lower case.
- [ ] Links are `https`, `http` or `mailto`, in ASCII, with a host and without user information.
- [ ] You named the real bundle id of every app you send keys to, and you know why each one is there.
- [ ] You read the review sheet once, as a user would.
- [ ] At most 2 blocks of a screen have `tile.pulse`.
- [ ] Version 2: `app` is there, at most one screen has no `context`, no `context` twice, and `builtBlocks` is at the top.
- [ ] The file is valid against `Schemas/layout-1.schema.json` (version 2: `Schemas/layout-2.schema.json`).
