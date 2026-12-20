# Writing an app recipe

An app recipe adds one macOS app to Open Orbital. It gives the app a name, some commands for keys, and
some ready-made blocks for the screen. Read [README.md](README.md) first for the safety rules.

The schema is `Schemas/recipe-app-1.schema.json`. An app that speaks the motion stream uses
[format version 2](#format-version-2-the-motion-stream), with `Schemas/recipe-app-2.schema.json`. The file ends in `.openorbital-recipe`.

## A complete small example

This recipe is for an imaginary app, `com.example.robotarm`. It has four keystroke commands, one media
command, and one block of 3 keys.

```json
{
  "format": "openorbital.recipe",
  "kind": "app",
  "formatVersion": 1,
  "id": "com.example.robotarm-recipe",
  "name": "Robot Arm",
  "version": "1.0",
  "author": "Example Author",
  "license": "MIT",
  "app": "com.example.robotarm",
  "module": "robotarm",
  "summary": "Grip, home and speed keys",
  "detail": "Example recipe: keys for a robot arm app",
  "commands": [
    { "id": "robotarm.home", "label": "Home", "symbol": "house", "hint": "Home", "run": "key:cmd+h@com.example.robotarm" },
    { "id": "robotarm.grip", "label": "Grip", "symbol": "hand.raised", "run": "key:space@com.example.robotarm" },
    { "id": "robotarm.release", "label": "Release", "symbol": "hand.raised.slash", "run": "key:shift+space@com.example.robotarm" },
    { "id": "robotarm.stop", "label": "Stop", "symbol": "stop", "icon": "stop", "run": "key:escape@com.example.robotarm" },
    { "id": "robotarm.mute", "label": "Mute", "symbol": "speaker.slash", "run": "media:mute" }
  ],
  "blocks": [
    {
      "kind": "robotarm.grip",
      "label": "Gripper",
      "symbol": "hand.raised",
      "sizes": [3],
      "keys": { "3": ["robotarm.grip", "robotarm.release", "robotarm.stop"] }
    }
  ]
}
```

The same file is `Tests/Fixtures/recipes/app-1-robotarm.openorbital-recipe`.

## A recipe that is only an app

Only `app` and `module` are required, besides the header. The smallest valid file is:

```json
{
  "format": "openorbital.recipe",
  "kind": "app",
  "formatVersion": 1,
  "id": "com.example.tiny-recipe",
  "name": "Tiny",
  "app": "com.example.tiny",
  "module": "tiny"
}
```

`summary` and `detail` are then empty text, and `commands` and `blocks` are empty lists. Users can
then give the app its own layout and add commands themselves.

## The general rules

- The file is UTF-8 JSON, at most 2 MB, nested at most 16 levels deep.
- No object may name a key twice, not even written another way (`"run"` and `"r\u0075n"`): such a file is refused
  (code `duplicate-key`, with the path of the second key, such as `commands[0].run`). Parsers disagree about which value
  counts, so the app, the GitHub check and your own tools could otherwise each read a different file.
- Numbers (`formatVersion`, a block's `sizes`) are written as JSON integers: `1`, never `1.0` or `1e0`.
- Text must not hold control characters, invisible format characters (such as U+00AD, U+200B, U+FEFF and
  the direction marks U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069) or line and paragraph separators
  (U+2028, U+2029): the Unicode categories Cc, Cf, Zl and Zp. U+200C and U+200D (zero width non-joiner and
  joiner) are allowed, because Persian and the Indic scripts need them. Text that is too long is refused. It is
  never cut. Lengths count Unicode code points.
- A refusal names a stable code and the field's path (such as `commands[3].label`) and quotes at most 40
  characters of your file, with unprintable characters replaced by U+FFFD.
- Fields the app does not know are ignored.
- Never rename a field or an id in a released recipe. Users store your command ids in their settings.

## The fields

### `format`

Exactly `"openorbital.recipe"`.

```json
"format": "openorbital.recipe"
```

### `kind`

For this guide, exactly `"app"`. The kinds are `app`, `device`, `icons` and `language`. A file of another kind
written as a kind is (lower-case letters, digits and hyphens, such as `macro`) is refused with "written for a newer Open
Orbital: update Open Orbital" (code `unknown-kind`), as a higher `formatVersion` is.

```json
"kind": "app"
```

### `formatVersion`

The number `1`, or `2` when the recipe uses a field of
[format version 2](#format-version-2-the-motion-stream). Write `1` when you can: older apps read it. A file with a higher number than the app knows is refused with "update Open Orbital".

```json
"formatVersion": 1
```

### `id`

The id of the recipe. Lower-case letters, digits, dots and hyphens. It starts with a letter or a digit
and has 1 to 64 characters (`^[a-z0-9][a-z0-9.-]{0,63}$`). Ids that start with `openorbital.` are for
the recipes built into the app: do not use them. If a recipe with this id is already installed, your
file is an update.

```json
"id": "com.example.robotarm-recipe"
```

### `name`

The name shown to the user. 1 to 80 characters.

```json
"name": "Robot Arm"
```

### `version`, `author`, `license`

Optional text, at most 80 characters each.

```json
"version": "1.0", "author": "Example Author", "license": "MIT"
```

### `app`

The bundle id of the macOS app. Letters, digits, dots and hyphens, 1 to 155 characters
(`^[A-Za-z0-9.-]{1,155}$`). To find it, run `osascript -e 'id of app "Name"'` in Terminal.

```json
"app": "com.example.robotarm"
```

### `module`

A short name for your module. It starts with a lower-case letter, then lower-case letters and digits,
at most 24 characters in all (`^[a-z][a-z0-9]{0,23}$`). **Every command id and every block kind must
start with the module name and a dot.** These names are taken: `action` and `built` (the screen's own blocks), and
`claude`, `music`, `solidcraft` and `openorbital` (the recipes that come with the app).

```json
"module": "robotarm"
```

### `summary` and `detail`

Two optional texts (empty by default), at most 120 characters each. `summary` says what the module gives the device, in a few
words. `detail` is one line under the app's name in the settings.

```json
"summary": "Grip, home and speed keys",
"detail": "Example recipe: keys for a robot arm app"
```

### `provider` (optional)

A `provider` names a part that is built into Open Orbital. It supplies live data, such as chats or the
song that plays now. A recipe cannot add a provider. There are three:

- `claude`
- `music`
- `solidcraft`

**A recipe without a provider is the normal case.** Write one only if your recipe is a variant of one of
these three apps. The provider runs only the `provider` commands and draws the blocks without `keys`.
Every command with another `run`, and every block with `keys`, works the same with or without a provider.
If the name is unknown, the recipe still loads, but its `provider` commands and its blocks without `keys`
do nothing.

A recipe you add that names one of the three gets a line on the review sheet: "It uses Open Orbital's
built-in … part." Its `provider` commands reach only what that part offers to other recipes: for `solidcraft`,
the standard views (`provider:view.top`, `view.front`, `view.right`, `view.bottom`, `view.back`, `view.left`,
`view.iso`, `view.fit`) and the rotation lock (`provider:rotationlock`); for `claude` and `music`, nothing.

```json
"provider": "music"
```

### `callsForUser` (optional)

`true` or `false`. It says that the app calls for the user's attention. It is allowed only together
with a `provider`.

```json
"provider": "claude", "callsForUser": true
```

### `replaces` (optional)

Open Orbital comes with recipes of its own for some apps: `openorbital.claude` (Claude), `openorbital.music` (Music) and
`openorbital.solidcraft` (SolidCraft). A recipe for one of those apps is normally **set aside**: the app's own recipe keeps
its place (code `set-aside`). To take its place instead, say so: `replaces` names the id of the recipe that comes with the
app, and `app` **must be that recipe's own app**. A recipe for another app can never replace one (code
`unknown-replacement`, with both apps in the sentence).

```json
"app": "com.apple.Music", "module": "mymusic", "replaces": "openorbital.music"
```

- While your recipe is switched on, the app's own recipe is set aside as if it were switched off. Switching yours off, or
  removing it, brings the app's own recipe back. The user's screens, keys and settings for the app are kept by the app's
  bundle id and simply go on.
- Your recipe brings its own `module` (never `claude`, `music`, `solidcraft` or `openorbital`), its own commands and
  blocks. The app's own recipe's commands and live blocks are not available while yours replaces it: keys that used them
  show as unavailable.
- It may not name a built-in `provider` (`claude`, `music`, `solidcraft`): those parts are code that belongs to the app's
  own recipe (code `replacement-uses-provider`).
- Your recipe may reuse the app's own recipe's `screen.layer` (for Music, `"layer": "music"`): the screen the user edited
  for the app's own recipe then stays theirs and carries on. Any other layer of another recipe still clashes.
- `team` (format version 2): leave it out, or give exactly the team of the app's own recipe. Another team is refused
  (code `replacement-team`): the team lets programs signed by it on the motion stream without asking the user, so a
  replacement can never bring a team of its own.
- `replaces` must name an app recipe that comes with this version of Open Orbital (code `unknown-replacement`).
  Only one recipe can replace a given recipe at a time: a second one is set aside (`clash`).
- The review sheet says it first, naming the app's own recipe by its own name, never one from your file: "Replaces Music,
  Open Orbital's own recipe for Music. Its keys and screen take the place of the built-in ones until you switch this off."
- An older Open Orbital ignores the field and sets the recipe aside, as before: nothing breaks.

`Tests/Fixtures/recipes/app-1-replaces-music.openorbital-recipe` is a complete example.

### `screen` (optional)

The module's own screen: `layer` is the id of the layer that is the screen, and `key` is the key that
shows it by default. `layer` has letters, digits, dots and hyphens, 1 to 64 characters. Only `V1`, `V2` and `V3` are allowed for `key`. Most recipes do not need it.

```json
"screen": { "layer": "robotarm", "key": "V3" }
```

### `commands`

Optional (empty by default). A list of at most 200 commands. A command is something a key can do. Each command has these fields.

| Field | Rule |
|---|---|
| `id` | Required. Letters, digits and dots, 1 to 64 characters. Starts with `<module>.` |
| `label` | Required. Text, 1 to 40 characters. |
| `symbol` | Required. An SF Symbol name for the settings: lower-case letters, digits and dots, 1 to 80 characters. |
| `icon` | Optional. The name of an icon built into the app (lower-case letters, digits and hyphens, 1 to 60 characters), or `<prefix>.<name>` for an icon of an icon set (see [icons.md](icons.md)). |
| `hint` | Optional. Very short text for the screen, 1 to 6 characters. |
| `run` | Required. What the key does. See the next section. |
| `appCommands` | Optional, format version 2. What your app itself calls this command, at most 8 names such as `sketch.line`. When your app says over the motion stream (`unavailable`) that none of them can start now, the key is drawn grey. It still works: only the look changes. |

```json
{ "id": "robotarm.stop", "label": "Stop", "symbol": "stop", "icon": "stop", "run": "key:escape@com.example.robotarm" }
```

### `blocks`

Optional (empty by default). A list of at most 50 blocks. A block is a ready-made part of the screen. It covers 1, 2, 3 or 6 of the
screen keys.

| Field | Rule |
|---|---|
| `kind` | Required. Letters, digits and dots, 1 to 64 characters. Starts with `<module>.` |
| `label` | Required. Text, 1 to 40 characters. |
| `symbol` | Required. An SF Symbol name, as for a command. |
| `sizes` | Required. A list with some of 1, 2, 3 and 6: how many keys the block can cover. |
| `keys` | Optional. For a size, the command ids that fill the keys, in reading order. |

`keys` is an object. Each name is a size (`"3"`). Each value is a list with exactly that many command
ids, taken from this recipe. Reading order is left to right, top row first. A size that is in `keys`
must also be in `sizes`, and once a block has `keys`, **every size in `sizes` must be in `keys`**.

A block without `keys` is drawn by the provider. It needs a `provider` in the recipe. Without a provider,
give every block `keys`.

```json
{ "kind": "robotarm.grip", "label": "Gripper", "symbol": "hand.raised", "sizes": [3],
  "keys": { "3": ["robotarm.grip", "robotarm.release", "robotarm.stop"] } }
```

### `translations`

Optional. Your recipe's texts in other languages, so one file can serve them. At most 40 languages. A language
code looks like `nl`, `pt-BR` or `zh-Hant` (`^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`). Each language is a map of
at most 1,000 text keys to text. These keys are allowed, each with the limit of the text it replaces:

| Key | Limit |
|---|---|
| `name` | 80 |
| `summary`, `detail` | 120 |
| `command.<id>.label` | 40 |
| `command.<id>.hint` | 6 |
| `block.<kind>.label` | 40 |
| `context.<id>.label` (format version 2) | 40 |

```json
"translations": { "nl": { "name": "Robotarm", "command.robotarm.home.label": "Thuis" } }
```

- Each key must name a text your recipe has: a `hint` key only for a command with a `hint`, `summary` only when
  the recipe has a `summary`. `<id>` is the whole command id, with the module. Any other key refuses the file.
- A translated text follows the same rules as the text it replaces (see "The general rules"). Never translate ids,
  actions or symbols: they have no key.
- The app shows these texts while Open Orbital itself is shown in that language, and only then. A text you leave
  out stays as the recipe writes it. `nl` also serves `nl-BE`.
- A separate language file for your recipe ([language.md](language.md)) wins over this field, text by text.
- The review sheet lists every language with its count of texts, and every text beside the one it replaces: in place for
  the language the user reads now, in a list to open for the others. After an update it lists what changed.

A complete example is `Tests/Fixtures/recipes/app-1-translations.openorbital-recipe`.

### How a command looks on the screen

A command on a screen key, alone or as one key of a block, is a tile with a picture and the `label` below it.
The picture is the `icon`. Without an `icon`, the `hint` takes its place. Without both, the tile shows the
`label` alone, in the middle. When the tile shows an icon, the `hint` is shown small in its top right corner.

The icon names are those of the icon picker in the block editor. A name without a dot (`stop`) is always an
icon built into the app. A name with a dot (`cad.fillet`) is the icon `fillet` of the icon set whose `prefix` is
`cad` (see [icons.md](icons.md)). The pattern is `^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`.

An `icon` that this version of Open Orbital does not have counts as no icon: the `hint` or the `label` is
shown, and the key works. The same happens when the icon set is not added, or is switched off or removed. Your
recipe still loads. If your recipe needs icons of a set, say so where you share it.

## `run`: what a key does

`run` is text, at most 200 characters. These are all the forms that are allowed.

| Form | Meaning | Example |
|---|---|---|
| `provider` | The provider runs the command. | `provider` |
| `provider:<verb>` | The provider runs one named job. | `provider:next` |
| `key:<shortcut>` | Sends one keystroke to the front app. | `key:cmd+k` |
| `key:<shortcut>@<target>` | Sends one keystroke to the app with this bundle id, or `front`. | `key:cmd+k@com.example.robotarm` |
| `media:<key>` | Presses a media key. The keys are `playPause`, `next`, `previous`, `volumeUp`, `volumeDown`, `mute`. | `media:playPause` |
| `open:<https link>` | Opens a link. Only `https`, printable ASCII without a backslash (write an international name as `xn--…`), and nothing before the host: no `user@`. | `open:https://example.com/help` |
| `open:<bundle id>` | Opens an app. | `open:com.example.robotarm` |
| `system:<action>` | A system action: `lockMac`, `sleepDisplay`, `handBack`. | `system:lockMac` |

The `provider` forms need a `provider` in the recipe.

**How to write a shortcut.** Write it in lower case: the app refuses capitals in the shortcut. Join the parts with `+`. Modifiers are `cmd`, `shift`,
`opt` (or `alt`) and `ctrl`. The last part is one key: a letter, a digit, one of ``= - ] [ ' ; \ , / . ` +``,
or one of `return`, `enter`, `tab`, `space`, `delete`, `escape`, `esc`, `left`, `right`, `up`, `down`.
Examples: `cmd+shift+c`, `return`, `cmd++` (the plus key). The plus key needs a modifier: `key:+` alone is
refused. The key names are for a US keyboard layout.

**What is refused.**

- `builtin`, `none` and `command:<id>`. These are for users' own layouts, not for recipes.
- `layer:<id>`. It is refused in format version 1.
- Typed text. A key sends one shortcut, never a sentence.
- Any link that is not `https`: `http:`, `file:`, `javascript:` and others.
- A link with user information before the host, such as `https://example.com@evil.example` (it goes to `evil.example`).
- Scripts, shell commands, AppleScript. There is no form for them.
- An unknown media key, an unknown system action, or a shortcut with a key name not listed above.

## Format version 2: the motion stream

An app can connect to Open Orbital on the same Mac and receive the movement of the SpaceMouse's cap and the keys the
user gives it. This is the **motion stream**. It only works for an app whose maker built it in. Its recipe has
`"formatVersion": 2` and may use these fields. Everything above stays the same.

How your app connects and what the messages are: [`docs/motion-stream.md`](../motion-stream.md). The stream runs in own
screen mode. While your app is not connected, a `stream` key says "Robot Arm is not connected", and a live block shows its
label and "–".

```json
{
  "format": "openorbital.recipe", "kind": "app", "formatVersion": 2,
  "id": "com.example.robotarm-stream", "name": "Robot Arm", "app": "com.example.robotarm", "module": "robotarm",
  "team": "ABCDE12345",
  "motion": { "axes": ["x", "y", "z", "rx", "ry", "rz"], "background": false },
  "contexts": [{ "id": "teach", "label": "Teach" }, { "id": "run", "label": "Run" }],
  "commands": [{ "id": "robotarm.grip", "label": "Grip", "symbol": "hand.raised", "run": "stream" }],
  "blocks": [{ "kind": "robotarm.status", "label": "Status", "symbol": "gauge.medium", "sizes": [1, 2], "live": true }]
}
```

A fuller file is `Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe`.

| Field | Rule |
|---|---|
| `motion` | Optional. The app receives the cap's movement while it is in front. `axes` (required): one or more of `x`, `y`, `z`, `rx`, `ry`, `rz`, none twice. `x` is right, `y` away from the user, `z` up; `rx`, `ry` and `rz` are turns about them (the user's frame; a device recipe's `pitch`, `roll` and `yaw` are `rx`, −`ry` and −`rz`: see [device.md](device.md#input-optional)). Ask only for what the app uses. `background` (optional, `false` by default): `true` asks to receive movement also while another app is in front. |
| `run: "stream"` | In a command. The key press goes to your app over the stream, when it goes down and when it goes up. No keystroke is sent. The recipe needs `motion`. |
| `live: true` | In a block. Your app fills the block with its own title, line, number and bar. A live block has no `keys`, and it needs no `provider`. With motion stream version 2 your app may also give it a tone (a colour from a fixed set, for the bar and the title) and an installed icon (`docs/motion-stream.md`, "Tone and icon"). |
| `team` | Optional, and recommended. Your Apple developer team id, as `codesign -dv YourApp.app` prints it after `TeamIdentifier=` (ten capital letters or digits). With it, only a program signed with your Developer ID certificate connects as your app without a question. Without it, every program that claims your bundle id, yours included, makes Open Orbital ask the user first; after a yes, updates signed by the same team are not asked about again. The review sheet shows the team. |
| `contexts` | Optional. Your app's modes, at most 32, each with an `id` and a `label` (1 to 40 characters). The `id` starts with a lower-case letter, then lower-case letters, digits, dots and hyphens, 40 characters at most. The user can make a screen for each mode, and your app says over the stream which mode it is in. To ship a screen for every mode, give one screen file of format version 2 ([screen.md](screen.md), "Version 2"). Ids are stored in users' settings: never change one. |

`contextFrom` is refused. Reading the mode of an app that does not speak the stream comes with a later version.

In a file with `"formatVersion": 1` these fields are unknown: they are ignored, and `run: "stream"` is refused.

## What the app will warn the user about

Before a recipe takes effect, the user sees a review sheet. These points go on top, because they act
outside Open Orbital:

- **A keystroke aimed at a named app other than the recipe's own `app`.** This means
  `key:…@<another bundle id>`. A keystroke to `front` (the app in front) or to your own bundle id is
  not a sensitive point. Name another app only when you must.
- **A link.** Every `open:` link.
- **A system action.** Every `system:` command.
- **Movement in the background** (format version 2). `"background": true` in `motion`. The user can change it: Settings › the device › Apps › your app › **Cap** › **Also in the background**. The same page has the app's axis table and its overall speed (the device's, Any Application's, until the user customises it for the app).
  Movement while your own app is in front is shown on the sheet too, without a warning.

Make your labels honest. If a command locks the Mac, call it "Lock the Mac".

## Rules the schema cannot express

The schemas (`Schemas/recipe-app-1.schema.json`, `-2`) check the shape of a file, every pattern and length above, the
taken module names, `callsForUser` without a `provider`, and that a block with `keys` has keys for each of its sizes.
The app also checks these, which a JSON Schema cannot say. A file the schema accepts can still be refused for one of them;
`OpenOrbital --validate-recipe` checks them all.

- No object names a key twice (`duplicate-key`): a schema only sees the parsed object.
- Numbers are written as integers: `1`, never `1.0` (a schema counts `1.0` as an integer).
- Every command id and block kind starts with `<module>.`.
- Command ids and block kinds are unique in the recipe.
- Every id in `keys` is a command of the same recipe.
- A block without `keys` needs a `provider` (format version 2: or `"live": true`), and so do the `provider` forms of `run`.
- A link in `open:` also reads as a URL with a host.
- The `id` does not start with `openorbital.` and is not a language file's id.
- `replaces` names an app recipe that comes with this version of Open Orbital for the same `app`, no other recipe in use
  replaces it, and a `team` is that recipe's own.
- A `translations` key names a text this recipe has.
- `run: "stream"` needs `motion`; a live block has no `keys`; context ids are unique (format version 2).
- Beside the recipes already loaded and those that come with the app: no other recipe has the same `id`, `module`,
  `app`, command id, block kind or screen layer. A recipe that clashes with one that comes with the app is set aside
  (`set-aside`); the check on GitHub refuses it.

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

`replaces` was added to both versions of app recipes the same way: an older Open Orbital ignores it and sets the recipe aside, as
before.

## Checklist

- [ ] `format` is `openorbital.recipe`, `kind` is `app`, `formatVersion` is `1` (or `2` with a field of format version 2).
- [ ] `id` is lower-case, at most 64 characters, and does not start with `openorbital.`.
- [ ] Only `app` and `module` are required; the rest is optional.
- [ ] `app` is the real bundle id of the app.
- [ ] `module` is short, and every command id and block kind starts with `<module>.`.
- [ ] There are at most 200 commands and 50 blocks. Labels are at most 40 characters, `hint` at most 6.
- [ ] Every `run` is one of the allowed forms, at most 200 characters, shortcuts in lower case. No typed text, no `http:` link.
- [ ] Every block has `sizes` from 1, 2, 3, 6. Every `keys` list has exactly as many ids as its size.
- [ ] No `provider`, unless you really use one of the three built-in ones.
- [ ] The file is valid against `Schemas/recipe-app-1.schema.json`.
- [ ] You read the review sheet and you understand every sensitive point on it.
