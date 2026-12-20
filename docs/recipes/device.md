# Writing a device recipe

A device recipe tells Open Orbital about one input device: its ids, its keys, its cap, and a drawing of
it. Read [README.md](README.md) first for the safety rules. The schema is
`Schemas/recipe-device-1.schema.json`. The file ends in `.openorbital-recipe`.

## What a device recipe can and cannot do (version 1)

A device recipe **describes** a device and **how its reports are read**. That is all.

- **It can never send anything to a device.** The format has no field for it. Fields the app does not
  know are ignored and never read.
- **A screen, lights, a pointer or a wheel need a driver built into the app.** A recipe can name a driver
  and say that the device has these things. It cannot add the code that drives them. A driver is a code
  contribution, reviewed on GitHub.
- **A keyboard, keypad or mouse can never be read by a recipe.** That would make a key logger. The app
  refuses such a recipe.
- **The app reads the device as the `input` part says**, once the user has approved the recipe. It only
  listens, and shares the device with macOS and other programs. Before it opens anything it checks every part
  of the connected device. One keyboard, keypad, mouse, pointer, wheel, pen, touch surface or security key
  refuses the whole device, and so does Apple as its maker.

Open Orbital is an independent project. It is not affiliated with 3Dconnexion, Anthropic or Apple.

## A complete small example

An imaginary device: six keys and a cap, no screen, no driver. Vendor id `0x1209`, product id `0x0001`,
recipe id `com.example.sixkeys`, `settingsKey` `exampleSixKeys`.

```json
{
  "format": "openorbital.recipe",
  "kind": "device",
  "formatVersion": 1,
  "id": "com.example.sixkeys",
  "name": "Six Keys",
  "version": "1.0",
  "author": "Example Author",
  "license": "MIT",
  "brand": "Example",
  "settingsKey": "exampleSixKeys",
  "match": { "vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00" },
  "has": {
    "cap": { "axes": ["x", "y", "z", "pitch", "roll", "yaw"] }
  },
  "keys": [
    { "id": "key1", "label": "Key 1", "default": "key:escape@front", "does": "Sends Escape to the app in front.", "canHold": true },
    { "id": "key2", "label": "Key 2", "does": "Does nothing yet." },
    { "id": "key3", "label": "Key 3", "does": "Does nothing yet." },
    { "id": "key4", "label": "Key 4", "does": "Does nothing yet." },
    { "id": "key5", "label": "Key 5", "does": "Does nothing yet." },
    { "id": "key6", "label": "Key 6", "does": "Does nothing yet." }
  ],
  "pairs": [
    { "first": "key1", "second": "key2", "run": "media:mute" }
  ],
  "input": {
    "reports": [
      {
        "id": 1,
        "minLength": 13,
        "axes": [
          { "axis": "x", "byte": 1, "size": 2, "signed": true, "order": "little", "full": 350 },
          { "axis": "y", "byte": 3, "size": 2, "signed": true, "order": "little", "full": 350 },
          { "axis": "z", "byte": 5, "size": 2, "signed": true, "order": "little", "full": 350 },
          { "axis": "pitch", "byte": 7, "size": 2, "signed": true, "order": "little", "full": 350 },
          { "axis": "roll", "byte": 9, "size": 2, "signed": true, "order": "little", "full": 350 },
          { "axis": "yaw", "byte": 11, "size": 2, "signed": true, "order": "little", "full": 350 }
        ]
      },
      {
        "id": 2,
        "minLength": 2,
        "bits": [
          { "key": "key1", "byte": 1, "bit": 0 },
          { "key": "key2", "byte": 1, "bit": 1 },
          { "key": "key3", "byte": 1, "bit": 2 },
          { "key": "key4", "byte": 1, "bit": 3 },
          { "key": "key5", "byte": 1, "bit": 4 },
          { "key": "key6", "byte": 1, "bit": 5 }
        ]
      }
    ]
  },
  "drawings": [
    {
      "id": "top",
      "width": 300,
      "height": 240,
      "outline": { "rect": [10, 10, 280, 220], "radius": 24 },
      "details": [
        { "ellipse": [100, 25, 100, 100], "style": "accent" },
        { "ellipse": [115, 40, 70, 70], "style": "line" }
      ],
      "keys": [
        { "key": "key1", "rect": [30, 150, 70, 30], "radius": 6, "text": "1" },
        { "key": "key2", "rect": [115, 150, 70, 30], "radius": 6, "text": "2" },
        { "key": "key3", "rect": [200, 150, 70, 30], "radius": 6, "text": "3" },
        { "key": "key4", "rect": [30, 190, 70, 30], "radius": 6, "text": "4" },
        { "key": "key5", "rect": [115, 190, 70, 30], "radius": 6, "text": "5" },
        { "key": "key6", "rect": [200, 190, 70, 30], "radius": 6, "text": "6", "name": "Key six" }
      ]
    }
  ],
  "translations": {
    "nl": { "name": "Zes toetsen", "key.key1.does": "Stuurt Escape naar de app vooraan." }
  }
}
```

The same file is `Tests/Fixtures/recipes/device-1-sixkeys.openorbital-recipe`.

## The general rules

- The file is UTF-8 JSON, at most 2 MB, nested at most 16 levels deep.
- No object may name a key twice, not even written another way (`"run"` and `"r\u0075n"`): such a file is refused
  (code `duplicate-key`, with the path of the second key, such as `keys[0].default`). Parsers disagree about which value
  counts, so the app, the GitHub check and your own tools could otherwise each read a different file.
- Numbers are whole numbers, written as JSON integers (`10`, never `10.0` or `1e1`) unless a rule says otherwise.
- Text must not hold control characters, invisible format characters (such as U+00AD, U+200B, U+FEFF and
  the direction marks U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069) or line and paragraph separators
  (U+2028, U+2029): the Unicode categories Cc, Cf, Zl and Zp. U+200C and U+200D (zero width non-joiner and
  joiner) are allowed, because Persian and the Indic scripts need them. Text that is too long is refused. It is
  never cut. Lengths count Unicode code points.
- A refusal names a stable code and the field's path (such as `commands[3].label`) and quotes at most 40
  characters of your file, with unprintable characters replaced by U+FFFD.
- Unknown fields are ignored.
- Never rename a field, a key id or a `settingsKey` in a released recipe. Users' settings use them.

## The header

The header is the same for every kind.

| Field | Rule |
|---|---|
| `format` | Exactly `"openorbital.recipe"`. |
| `kind` | Exactly `"device"` here. |
| `formatVersion` | The number `1`. A higher number than the app knows is refused with "update Open Orbital". |
| `id` | The recipe's id: `^[a-z0-9][a-z0-9.-]{0,63}$`. Do not start it with `openorbital.`: that is for built-in recipes. |
| `name` | The device's name, 1 to 80 characters. |
| `version`, `author`, `license` | Optional text, at most 80 characters each. |

## The fields

### `brand`

Text, 1 to 40 characters. The settings group devices by it.

```json
"brand": "Example"
```

### `settingsKey`

The stable name under which the app stores this device's settings, layouts and special actions.
`^[a-z][A-Za-z0-9-]{0,39}$`: a lower-case letter, then letters, digits and hyphens. It never changes
once released. It must be unique among loaded recipes. `other` is reserved, and so are
`spaceMouseEnterprise`, `cadMouseProWireless` and `spaceMouseWireless`, which only the built-in recipes
may use.

```json
"settingsKey": "exampleSixKeys"
```

### `match`

The exact ids of the device. Each value is a string with `0x` and 4 **capital** hex digits
(`^0x[0-9A-F]{4}$`). One value each: no list, no range, no wildcard. `vendorId` and `productId` are
required and may not be `0x0000` or `0xFFFF`. `usagePage` and `usage` are optional and have the same form. A
`usage` needs its `usagePage`, and `usagePage` `0x0001` (generic desktop) needs a `usage`.

```json
"match": { "vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00" }
```

A recipe with `input` must give `usagePage`: without it the match takes every interface of the device, a
keyboard or mouse interface included. Only a recipe that names a driver built into the app may leave it out,
because that driver reads the device itself.

If two loaded recipes have the same vendor and product id, both must give `usagePage`, and they must
differ in `usagePage` or `usage`. Otherwise the second one is refused. A device that a driver built into the app
opens is stricter: there they must differ in `usagePage`.

The app refuses these pairs, because they are keyboards, keypads, mice, pens and touch surfaces:
`usagePage` `0x0001` with `usage` `0x0001`, `0x0002`, `0x0006` or `0x0007`, and `usagePage` `0x0007`
(keyboard) or `0x000D` (digitizer) with any `usage`.

It also refuses these pages with any `usage`, because they are security keys, phone keypads, keyboards that type
characters, Braille displays and card readers (code `reads-protected-device`): `0xF1D0` (FIDO), `0x000B` (telephony),
`0x0010` (Unicode), `0x0041` (Braille) and `0x008E` (magnetic stripe).

### `driver` (optional)

The name of a driver built into the app: `tdx-enterprise`, `tdx-cadmouse` or `tdx-receiver`. **A recipe
without a driver is the normal case.** For a known driver, `match` must be an id that the driver itself
accepts. An unknown name loads, but everything that needs a driver counts as absent, and the review sheet
says so. A recipe cannot add a driver.

```json
"driver": "tdx-receiver"
```

### `has` (optional)

What the device has. Every part is optional. The device has keys when `keys` is not empty.

| Part | Rule |
|---|---|
| `cap` | `{ "axes": [...] }`: 1 to 6 different names from `x`, `y`, `z`, `pitch`, `roll`, `yaw`. |
| `screen` | See below. Needs a driver that provides a screen of exactly this width and height. |
| `lights` | 1 to 8 light ids (`^[a-z][A-Za-z0-9]{0,23}$`). Each needs a driver that provides that light. |
| `wheel`, `pointer` | `true` needs a driver that provides it. A recipe with either one has no `input`. With a known driver that provides a pointer or a wheel (`tdx-cadmouse`), both must be `true` and there is no `input`. |
| `battery` | `true` needs a driver that provides it, or a `battery` part in `input`. |

```json
"has": { "cap": { "axes": ["x", "y", "z", "pitch", "roll", "yaw"] }, "battery": true }
```

**`has.screen`** is `{ "width", "height", "cell", "groups" }`.

- `width` and `height` are 1 to 2048.
- `cell` is `{ "width", "height", "gapX", "gapY" }`: the size is 1 to 2048, the gaps are 0 to 256.
- `groups` has 1 to 8 groups. A group is `{ "x", "y", "rows" }`: `x` and `y` are 0 or more, and `rows` has
  1 to 4 rows of 1 to 6 cell numbers.
- Cell numbers run 1 to n without gaps (n at most 64), and each is used once. Every cell lies inside the
  screen, and no two cells overlap.

```json
"screen": { "width": 128, "height": 32, "cell": { "width": 40, "height": 28, "gapX": 4, "gapY": 0 },
            "groups": [{ "x": 2, "y": 2, "rows": [[1, 2, 3]] }] }
```

### `keys` (optional)

At most 128 keys, in the order the settings list them. A key has these fields.

| Field | Rule |
|---|---|
| `id` | Required. `^[a-z][A-Za-z0-9]{0,31}$`. Unique. No dots. Users' settings store it. |
| `label` | Required. The text printed on the key, 1 to 24 characters. |
| `job` | `key` (the default), `screenKey`, `showScreen` or `lock`. |
| `cell` | Required with `screenKey`, not allowed otherwise. A cell number of `has.screen`. Each cell has at most one key. |
| `shows` | Required with `showScreen`, not allowed otherwise. `V1`, `V2` or `V3`. Unique. |
| `assignable` | `true` or `false`. The default is `true` for job `key`. `true` with any other job is refused. |
| `default` | Job `key` only. At most 200 characters. The key's default action (see below). |
| `does` | Job `key` only. 1 to 120 characters: what the key does when nothing is assigned. |
| `canHold` | `true` or `false` (default `false`). The key may be the first key of a pair. It must then be in a `bits` list of `input`, because the device has to report its release while another key is down. |
| `modifier` | Job `key` only. `true` when the key does nothing alone. |

**`default`** is an action in the stored form. These are allowed: `builtin` (the default), `none`,
`command:<id>`, and everything that `run` allows in an app recipe: `key:<shortcut>[@<target>]`,
`media:<key>`, `open:<https link or bundle id>` and `system:<action>`. See [app.md](app.md) for the exact
rules, including how to write a shortcut (lower case only). Not allowed: `layer:`, `provider` forms, `http:`
links. The command in `command:<id>` does not have to exist when the recipe loads.

```json
{ "id": "key1", "label": "Key 1", "default": "key:escape@front", "does": "Sends Escape to the app in front.", "canHold": true }
```

### `pairs` (optional)

At most 16 default special actions. A pair means: press `second` while `first` is held.
`{ "first", "second", "run" }`. `first` and `second` are key ids and differ. `first` has `canHold`.
`run` follows the `default` rules, but `builtin`, `none` and `command:` are refused.

```json
{ "first": "key1", "second": "key2", "run": "media:mute" }
```

### `input` (optional)

How to read the device. `{ "reports": [...] }` with 1 to 16 reports. Without it the app
never opens the device. A recipe that has `has.pointer` or `has.wheel` has no `input`.

A **report** is `{ "id", "minLength"?, "axes"?, "bits"?, "code"?, "battery"? }` with at least one of the
four parts.

- `id`: 0 to 255. Use 0 when the device sends no report id; then it is the recipe's only report. Ids are unique.
- `minLength`: 1 to 64 (default 1). A shorter report is ignored. It must hold the `code` byte and the `battery`
  byte of its report.
- Bytes are counted with the report id as byte 0, so every `byte` below is 1 to 63.

**`axes`**: 1 to 6 items `{ "axis", "byte", "size", "signed", "order"?, "full", "invert"? }`.

- `axis`: one of the six names. Each axis in `has.cap` appears exactly once across all reports.
- `byte`: 1 to 63. `size`: 1, 2 or 4 bytes; the value must end by byte 63. `signed`: `true` or `false`.
- `order`: `little` (the default) or `big`.
- `full`: 1 to 999999999. The raw value at full push; it must fit `size` and `signed` (at most 127 for one
  signed byte, 32767 for two). The reader scales it to plus or minus 350.
- `invert`: optional, `true` to turn the direction round.

**Axis names and directions.** A device recipe names the cap's axes `x`, `y`, `z`, `pitch`, `roll` and `yaw`, in the
**device's frame**, as a SpaceMouse reports them: `x` to the right, `y` towards the user, `z` down, and `pitch`, `roll`
and `yaw` the turns about `x`, `y` and `z` by the right-hand rule. Use `invert` so that your device's values follow this
frame. The motion stream and app recipes (`motion.axes`) use other names, `x`, `y`, `z`, `rx`, `ry`, `rz`, in the
**user's frame** (`y` away from the user, `z` up). Both frames are right-handed and share `x`, so Open Orbital turns one
into the other like this, before the user's own axis table for an app is applied:

| Device recipe (`has.cap`, `input`): the device's frame | Motion stream and app recipe (`motion.axes`): the user's frame |
|---|---|
| `x`: pushed right | `x` = `x` |
| `y`: pulled towards the user | `y` = −`y` (pushed away) |
| `z`: pushed down | `z` = −`z` (lifted) |
| `pitch`: turned about `x` | `rx` = `pitch` |
| `roll`: turned about `y` | `ry` = −`roll` |
| `yaw`: turned about `z` | `rz` = −`yaw` |

Both sets of names stay: files of both kinds use them, and renaming either would break them.

**`bits`**: 1 to 256 items `{ "key", "byte", "bit" }`. A set bit means pressed. `byte` is 1 to 63 and
`bit` is 0 to 7. In one report, each byte-and-bit pair and each key appears at most once.

**`code`**: for devices that send one key code at a time: `{ "byte", "release"?, "codes" }`.
`release` is 0 to 255 (default 0). `codes` has 1 to 256 items `{ "key", "code" }`, with `code` 0 to 255 and
different from `release`. Codes and keys are unique. `byte` is 1 to 63. The report holds one key at a time: a
new code releases the key before, the release value or an unknown code holds none, and the same code twice is a
release, then a new press. A key that has both a bit and a code is read from its bit once a bits report that
carries its bit has arrived.

**`battery`**: `{ "byte", "max"? }`. `byte` is 1 to 63. `max` is 1 to 255 (default 100). Percent is the value times 100 divided
by `max`. Larger values are ignored.

```json
{ "id": 2, "minLength": 2, "bits": [{ "key": "key1", "byte": 1, "bit": 0 }] }
```

The reader also ignores a report that is too short for one of its axes, and reads missing bytes at the end
of a bits report as 0. Several keys pressed (or let go) in one bits report are reported in the order of the
`bits` list, releases first: list the first key of a pair before its second key.

### `drawings` (optional)

At most 4 drawings. See "Drawings" below.

### `translations` (optional)

At most 40 languages. A language code looks like `nl`, `fra`, `pt-BR` or `zh-Hant` (a script, then a region, are optional) (`^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`).
Each language is a map of at most 1,000 text keys to text. These keys are allowed:

- `name`, `brand`
- `key.<id>.label`, `key.<id>.does`
- `drawing.<id>.key.<key>.name`, `drawing.<id>.key.<key>.text`

Each key must name a field that exists, and the translated text keeps that field's length limit. The app shows
a translated text while Open Orbital itself is shown in that language. A separate language file for the recipe
([language.md](language.md)) wins over it, text by text. The review sheet lists the languages and their texts.

```json
"translations": { "nl": { "name": "Zes toetsen" } }
```

## How to find the values

**Vendor id and product id.** Connect the device. Open System Information (hold Option, click the Apple
menu, choose System Information). Choose USB (or Bluetooth) in the left list and click your device. Read
"Vendor ID" and "Product ID". Write them with `0x` and four capital hex digits: `0x1209`, not `1209`. Letters
must be capitals: `0x00AB`, not `0x00ab`.

**Which report, byte and bit is a key.** You watch the reports while you press each key. Compare the bytes
before and after the press: the byte and bit that change belong to the key. The app has a learning
window for this (Settings, General, "Add a Device…"): you press a key and name it, and the app makes the recipe, which then
goes through the same review sheet as a file. It only listens to the device. An AI assistant can do it with you through
`watch_device` ([mcp.md](mcp.md), "Watching a device"): it asks, you pick the device and click Allow in Open Orbital, then you
press one key at a time and it sees which report, byte and bit change, for 10 minutes unless you give it more. It never sees
a keyboard or a mouse. You can also find the values with your own listen-only tools, and write them down per key. Measure
only your own device.

Count bytes with the report id as byte 0. If the device sends no report id, use report id 0.

**Never an Apple device.** A recipe naming vendor `0x05AC` (USB) or `0x004C` (Apple's Bluetooth id) is refused.

**Never read a keyboard, keypad or mouse interface.** If your device also shows up as one of these, the
recipe cannot read that part. It needs a driver built into the app.

## Drawings

A drawing lets the settings show your device with clickable keys. It is made of shapes, not of an SVG
file. A picture file is not allowed.

A drawing is `{ "id", "width", "height", "outline", "details"?, "keys"? }`.

- `id`: `^[a-z][a-z0-9-]{0,23}$`.
- `width`, `height`: 1 to 4096.
- `outline`: one shape, the outline of the device.
- `details`: at most 400 shapes, each with a `style`: `line`, `fine` or `accent`.
- `keys`: at most 128 items. Each is a shape and a `key` (a key id of the recipe, at most once in a
  drawing). It can also have `name` (1 to 40 characters; the default is the key's label), `text` (1 to
  12 characters), `textSize` (4 to 32, default 8), `textRotation` (-180 to 180, default 0) and
  `drawn` (`false` to make the key clickable but not drawn; default `true`).

**A shape** has exactly one of these forms.

| Form | Meaning |
|---|---|
| `"rect": [x, y, w, h]` | A rectangle. Optional `"radius"`: 0 to 100, for round corners (only a rect has one). |
| `"ellipse": [x, y, w, h]` | An ellipse in that box. |
| `"path": "..."` | A path, at most 8,000 characters. |

All numbers are whole numbers between -4096 and 8192. A recipe has at most 40,000 drawing numbers in all.

**Path rules.** Use only absolute commands: `M` (move), `L` (line), `C` (curve with two control points)
and `Z` (close). Use whole numbers, spaces and commas. The path starts with `M`. Each command has the right
count of numbers: `M` and `L` take 2, `C` takes 6, `Z` takes none. A path has at most 2,000 numbers.
Relative commands (lower case), arcs, scripts, links and pictures are not allowed.

```json
"outline": { "path": "M 10 10 L 90 10 L 90 90 L 10 90 Z" }
```

The drawing in the example is a rounded body, a circle for the cap, and six key shapes:

```json
{
  "id": "top", "width": 300, "height": 240,
  "outline": { "rect": [10, 10, 280, 220], "radius": 24 },
  "details": [
    { "ellipse": [100, 25, 100, 100], "style": "accent" },
    { "ellipse": [115, 40, 70, 70], "style": "line" }
  ],
  "keys": [
    { "key": "key1", "rect": [30, 150, 70, 30], "radius": 6, "text": "1" }
  ]
}
```

## What the app will warn the user about

Before a recipe takes effect, the user sees a review sheet. These points go on top:

- **A keystroke aimed at a named app** other than the recipe's own. For a device recipe, a key's `default`
  or a pair's `run` of the form `key:...@<bundle id>`. A keystroke to `front` (the app in front) is not a
  sensitive point.
- **A link.** Every `open:` link.
- **A system action.** Every `system:` action.
- **It reads a device.** The recipe names the exact vendor and product id of a device the app will read.
- **A driver that is missing.** If `driver` is unknown, the sheet says that screen, lights and other driver
  parts will not work.

Be honest in `label` and `does`. If a pair locks the Mac, say so in the key's `does`.

## Rules the schema cannot express

The schema checks the shape, the patterns and lengths, the refused usage pages and pairs, and that a recipe with `input`
names a `usagePage` unless it names a driver built into the app. The app also checks these, which a JSON Schema cannot
say; `OpenOrbital --validate-recipe` checks them all.

- No object names a key twice (`duplicate-key`), and numbers are written as integers (`10`, never `10.0`).
- Never an Apple vendor id (`0x05AC`, `0x004C`).
- `settingsKey` is unique across loaded recipes, and not one of the reserved names.
- Two recipes with the same vendor and product id both give `usagePage` and differ.
- A known driver accepts the `match` ids. A screen, a light, a wheel, a pointer or a battery has a driver
  that provides it.
- Cell numbers run 1 to n without gaps, each is used once, and the cells fit inside the screen without
  overlap. Each cell has at most one key. `shows` values are unique.
- A key with `canHold` is in a `bits` list. A pair's `first` has `canHold`, and `first` and `second` differ.
  The same pair appears once. Drawing ids are unique.
- Every key named in `input`, `pairs` or `drawings` is a key of the recipe.
- Report ids are unique. Each axis of `has.cap` appears exactly once, and no other axis appears.
- In a report, no byte-and-bit pair or key repeats in `bits`. In `code`, codes and keys are unique and no
  code equals `release`.
- A path starts with `M`, has the right count of numbers per command, and stays inside the number limits.
- A translation key names a field that exists.
- The recipe `id` does not start with `openorbital.`.
- Beside the device recipes that come with the app: no other has the same `settingsKey` or the same device (vendor,
  product and interface). Such a recipe is set aside (`set-aside`); the check on GitHub refuses it.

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

- [ ] `format` is `openorbital.recipe`, `kind` is `device`, `formatVersion` is `1`.
- [ ] `id` does not start with `openorbital.`. `settingsKey` is new and will never change.
- [ ] `match` has exact ids in the form `0x` and 4 capital hex digits. No wildcard.
- [ ] The device is not a keyboard, keypad or mouse. No `usagePage` `0x0007`.
- [ ] Any screen, lights, wheel or pointer is backed by a driver that is built into the app.
- [ ] Key ids are unique, start with a lower-case letter, and have no dots.
- [ ] A `screenKey` has a `cell`. A `showScreen` has `shows`. Other jobs have neither.
- [ ] Every `canHold` key is in a `bits` list. Every pair starts with a `canHold` key.
- [ ] Each cap axis appears exactly once in `input`.
- [ ] Every `default` and `run` is an allowed form, with shortcuts in lower case and `https` links only.
- [ ] Paths use only absolute `M`, `L`, `C` and `Z`, and whole numbers.
- [ ] Every key in `input`, `pairs` and `drawings` exists in `keys`.
- [ ] The file is valid against `Schemas/recipe-device-1.schema.json`.
- [ ] You read the review sheet and you understand every sensitive point on it.
