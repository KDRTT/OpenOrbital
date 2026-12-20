# Writing a language file

A language file translates Open Orbital's texts into one language: the app's own texts (menus, settings,
the device's screen, error sentences), or the texts of one app or device recipe (its name, its command
labels, its key names). Read [README.md](README.md) first for the safety rules.

A language file changes the texts you read and nothing else. It cannot run, load, link or name a file. The
review sheet shows the language, what the file translates, and every text beside the one it replaces. A file for
Open Orbital's own texts needs attention on the sheet, because it changes the words of menus and settings. It never
changes the words of sheets, warnings and confirmations: see "What shows when".

The schema is `Schemas/recipe-language-1.schema.json`. The file ends in `.openorbital-recipe`. The full
design, with the reasons, is `docs/history/DESIGN-languages.md`.

## A complete small example

This file is `Tests/Fixtures/recipes/language-1-nl-core.openorbital-recipe`. It translates ten of Open
Orbital's own texts into Dutch. Every text it does not have stays English.

```json
{
  "format": "openorbital.recipe",
  "kind": "language",
  "formatVersion": 1,
  "id": "lang.nl.core",
  "name": "Open Orbital in het Nederlands",
  "version": "1",
  "author": "Open Orbital",
  "license": "MIT",
  "language": "nl",
  "languageName": "Nederlands",
  "translates": "core",
  "plural": "one-other",
  "basedOn": "1.4.0",
  "texts": {
    "menu.quit": "Stop Open Orbital",
    "settings.tabs.device": "Apparaat",
    "settings.tabs.cap": "Kap",
    "settings.device.enterprise.reverseScroll": "Scrollrichting omkeren",
    "settings.device.shared.connectedVia": "Verbonden · {transport}",
    "settings.iconPicker.count": {
      "one": "{count} icoon",
      "other": "{count} iconen"
    },
    "device.lock.title": "Mac vergrendeld",
    "device.lock.hint": "Ontgrendel de Mac voor de SpaceMouse",
    "device.tile.recipeOff": "{recipe} uit",
    "error.recipe.read.tooBig": "Dit recept is {kb} KB; een recept mag hoogstens 2 MB zijn."
  },
  "checked": {
    "menu.quit": "ec0e22b0"
  }
}
```

- Every key names one place in the app: `<area>.<screen>.<element>`. The same English word in two places
  has two keys, so you can translate it differently in each.
- A missing key is fine: the app shows the English. A key this version does not know is dropped and listed
  on the review sheet. It is not an error (your file may be made for a newer version).
- `{transport}`, `{count}` and `{recipe}` are placeholders. The app fills them in. Keep each one, in any
  place in the sentence.

A second example translates the built-in Claude recipe:
`Tests/Fixtures/recipes/language-1-nl-claude.openorbital-recipe`.

## What shows when

You can translate every key, and test every one, without a build. But while your file is one a user *added*, the app
keeps its own words wherever the user approves something or is warned. Otherwise a stranger's file could rename
"Cancel" to "Add Recipe" on the next sheet.

| Texts | A file you added | The same file, shipped in the app |
|---|---|---|
| Menus, settings, the device's screen, a recipe's names and labels | your translation | your translation |
| The review sheet, the import sheet, backups, the recipes list and removing a recipe, confirmations, refusals, the setup guide, shared buttons such as Cancel and OK | the app's own language for yours (`nl` for `nl-BE`), else English | your translation |

The second row also holds the buttons that delete, reset, replace or import, the words about access, the driver and which
mode runs the device, the Lock key, and what the device says when a key could not do its work.
`Sources/OpenOrbitalCore/GuardedTexts.swift` lists every area and key. The sheet's
direction follows the same rule. The sheet says how many texts of a file are not used for this reason.

To see your translation of these screens, use the pictures (below): they draw every key of your file. Send the file to
the project; once it ships, all of it shows.

## The general rules

- The file is UTF-8 JSON, at most 2 MB, nested at most 16 levels deep.
- No object may name a key twice, not even written another way (`"run"` and `"r\u0075n"`): such a file is refused
  (code `duplicate-key`, with the path of the second key, such as `texts.menu.quit`). Parsers disagree about which value
  counts, so the app, the GitHub check and your own tools could otherwise each read a different file.
- Text must not hold control characters, invisible format characters or line and paragraph separators
  (the Unicode categories Cc, Cf, Zl and Zp), and so no direction marks or overrides: the app isolates the
  values it puts into a right-to-left text itself. U+200C and U+200D are allowed. Text that is too long is
  refused. It is never cut. Lengths count Unicode code points. [app.md](app.md) has the full text rule.
- No markup. A text is shown exactly as written: `<` before a letter or `/`, `**`, a backtick and `](` are
  refused.
- A text must have something to see. One of only spaces, no-break spaces, U+200C, U+200D or the blank Braille pattern
  U+2800 is refused.
- A refusal names a stable code and the field's path (such as `texts.menu.quit`) and quotes at most 40
  characters of your file.
- Fields the app does not know are ignored.

## The fields

### `format`, `kind`, `formatVersion`

Exactly `"openorbital.recipe"`, `"language"` and `1`.

### `language`

**Required.** The language tag: two or three lower-case letters, then optionally a script and a region
(`^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`): `nl`, `nl-BE`, `pt-BR`, `zh-Hant`. A file for `nl-BE` is
used before the one for `nl`; a text it lacks comes from `nl`, then English. A script is never dropped:
`zh-Hant` never falls back to `zh`.

### `translates`

**Required.** `core` for Open Orbital's own texts (not in English: those are the app's), or the id of one app or device recipe
(`openorbital.claude`). A file that translates a recipe that is not added yet waits, and works once the
recipe is added.

A recipe's translation shows only while Open Orbital itself is shown in that language (it has a `core`
file for it, or for its base language: `nl` serves `nl-BE`). A file that translates one recipe never adds a
language to the picker. It wins over the recipe's own `translations` field; texts it leaves out come from
that field, then from the recipe. A text longer than its field, or one the text rule refuses, is not shown:
the recipe's own text is. A recipe that is switched off shows its own texts. Only what you read changes:
ids, stored layouts and key assignments keep the recipe's own text.

### `id`

**Required.** Exactly `lang.<language>.<translates>`: `lang.nl.core`, `lang.nl.openorbital.claude`. The
app and every contributor name the same file the same way. A file you add with the id of a translation
that comes with the app is read first, text by text; remove it to go back.

### `name`

The name shown in the list of added recipes. Text, 1 to 80 characters.

### `languageName`

**Required.** The language's own name, as the language picker shows it: `Nederlands`, `Français`,
`Deutsch`. Text, 1 to 40 characters.

### `author`, `version`, `license`

Optional text, at most 80 characters each.

### `direction`

Optional. `ltr` (the default) or `rtl` for a language written right to left. The settings are mirrored;
the device's screen is not, in version 1.

### `plural`

Optional. The plural rules of the language. The default is `one-other`. It must be the family of your language: a Russian
file with `one-other` is refused. `pt` alone may use `french` or `one-other`. For a language the app does not know, any
family passes.

| Family | Forms a plural text gives | Languages |
|---|---|---|
| `one-other` | `one`, `other` | en, nl, de, sv, da, no, it, es, pt-PT, el |
| `french` | `one`, `many`, `other` | fr, pt-BR |
| `none` | `other` | ja, zh, ko, th, vi, id |
| `east-slavic` | `one`, `few`, `many`, `other` | ru, uk, be |
| `polish` | `one`, `few`, `many`, `other` | pl |
| `czech` | `one`, `few`, `many`, `other` | cs, sk |
| `arabic` | `zero`, `one`, `two`, `few`, `many`, `other` | ar |

A language whose rules are none of these needs a new family in the app. Ask for it in an issue.

### `basedOn`

Optional. The app version you translated from (`1.4.0`), at most 20 characters. Information only.

### `texts`

**Required.** 1 to 5,000 entries. Each key is a text of the app, each value its translation: text of 1 to
1,000 code points.

In a core file a key follows `^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9-]+){1,7}$` and is at most 120 characters.
A key with a colon is refused: `recipe:` belongs to the files that translate a recipe.

**Plural texts.** Where the English depends on a number ("1 icon", "3 icons"), the value is an object with
exactly the forms of your `plural` family:

```json
"settings.iconPicker.count": { "one": "{count} icoon", "other": "{count} iconen" }
```

Only a core file has plural texts. Where the English is one text, the translation is one text; where it is
plural, the translation is plural.

**A file that translates a recipe** writes that recipe's fields, each with the field's own length limit:

| Key | Recipe | Limit |
|---|---|---|
| `name` | app, device | 80 |
| `summary`, `detail` | app | 120 |
| `command.<id>.label` | app | 40 |
| `command.<id>.hint` | app | 6 |
| `block.<kind>.label` | app | 40 |
| `context.<id>.label` | app | 40 |
| `brand` | device | 40 |
| `key.<id>.label` | device | 24 |
| `key.<id>.does` | device | 120 |
| `drawing.<id>.key.<key>.name` | device | 40 |
| `drawing.<id>.key.<key>.text` | device | 12 |

Never ids, actions or symbols. Any other key is refused. The app keeps these texts apart from its own:
it looks them up as `recipe:<recipe id>:<key>` (`recipe:openorbital.claude:name`). No core key has a colon,
so a recipe's file can never change one of the app's texts or another recipe's.

### `checked`

Optional. For each key, the first 8 hex digits (lower case) of the SHA-256 of the English text you
translated (for a plural text, of its `other` form). When the English changes later, the app reports your text as outdated and still uses it. At
most 5,000 entries.

## Placeholders

A placeholder is `{name}`: a lower-case letter, then letters and digits, at most 24 characters. Write `{{`
for a `{` and `}}` for a `}`. Any other brace is refused. A text has at most 20 placeholders.

Your translation has the same placeholder names as the English, each at least once, in any order. In a
plural text every form has the names of the English `other`. A form that always means one number may leave out
`{count}` ("één icoon"): `one` of `one-other`, `polish` and `czech`, and `zero`, `one` and `two` of `arabic`. In Russian
`one` is also 21 and in French also 0, so there it needs `{count}`. The app checks this against its English table and against the recipe a file
translates, and refuses a file that differs:

> The translation of texts.settings.device.shared.connectedVia has {verbinding} where the English has {transport}.

Numbers and dates arrive in placeholders already written in your language. Never write a number format.

## How to test your file

1. Put it in `~/Library/Application Support/OpenOrbital/Recipes/`. The app shows the review sheet.
2. After you approve it, choose your language under General › Language, or put it first in macOS's list of
   preferred languages (a core file adds the language; a recipe's file follows it). Walk through the screens; the
   device's screen changes at once, without a restart.
3. `OpenOrbital --validate-recipe <file>` checks a file without adding it.
4. For a language that comes with the app, write `Languages/<tag>/glossary.md` first (one word per term; see
   `Languages/nl/glossary.md`). `scripts/dev/language-check.py <tag>` then compares the files with it.

### Pictures of the screens

With the source code, `scripts/dev/snapshot-all.py` draws most screens into `build/snapshots/<language>/`. It opens no
device and reads none of your settings.

- `--language en`: the English screens, to see where each text stands. `index.json` beside the pictures lists the
  keys on each picture, and the pictures of each key.
- `--language keys`: the same screens with each text's key in its place.
- `--language-file <file>`: the screens in your language, before you add the file, the sheets and warnings too.

A text on a key of the device has room for about 14 letters. A longer one is drawn smaller, then cut. `limit` in
`Languages/context/core.json` gives the room where it is known.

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

- [ ] `format` is `openorbital.recipe`, `kind` is `language`, `formatVersion` is `1`.
- [ ] `id` is `lang.<language>.<translates>`.
- [ ] `language` is a tag like `nl` or `pt-BR`; `languageName` is the language's own name.
- [ ] `plural` is your language's family; every plural text gives exactly its forms.
- [ ] Every placeholder of the English is in your text, with the same name.
- [ ] No markup, no direction marks, no line breaks.
- [ ] A file for a recipe writes only that recipe's fields, within their limits.
- [ ] The file is valid against `Schemas/recipe-language-1.schema.json`, and
      `OpenOrbital --validate-recipe <file>` says `ok`.
