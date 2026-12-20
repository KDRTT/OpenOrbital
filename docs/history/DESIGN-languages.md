History: a working document from the development, kept for reference; it may be out of date.

# Design: languages (stage C)

Status: **built, 2026-12-16** (steps 1–8, 10 and most of 11; see "What is built" at the end); written as a proposal on
2026-12-13, so the text below speaks of what was then to come. It works to
`docs/history/PLAN-open-platform.md` (stage C, the contract, "Two build targets", "Updating the app keeps everything") and
`docs/history/DESIGN-device-recipe.md` (its `translations` field).

What the maintainer asked for: English and Dutch first; anyone adds a language by adding a file, without a build; each
device and app recipe can carry its own translations; a translation file is data and passes the same validator as every
recipe; a contributor sends a translation to GitHub as one file. Since the first brief also: every text reaches its
translator with context (picture, function, element, placeholders, length).

Counts and line numbers come from `scripts/dev/strings-inventory.py` run on this worktree (HEAD `f90da49` plus the
stage-A edits in progress that day). The sources are moving, so line numbers drift. Run the script again for current
numbers. Its full output for this document was a scratch file and is not kept in the repo.

## 1. Inventory summary

### How the inventory was made

`scripts/dev/strings-inventory.py` lexes every Swift file in `Sources/` (strings, raw strings, multi-line strings,
interpolation with nested strings, comments) and gives each literal a verdict. It skips what a user never sees: ids and
settings keys, SF Symbol names, log lines (`print`, `NSLog`, `log?`, `report`), comparisons and `case "…":` patterns,
the validators' JSON field names, subscripts, paths, URLs, bundle ids, keystroke texts (`cmd+shift+z`), path data, regexes
and format strings without words. `--include-skipped` lists every skipped literal with its reason, so the rules can be
checked. It is a heuristic, not a compiler; known misses are below.

For each visible literal it gives the file, line, target, kind, the call it sits in, the argument label, the enclosing
type and member (the view and the part of the screen), a button's action, interpolation, joining with `+`, a plural
hint and whether it is drawn on the device. What it cannot tell is `unknown`.

### Headline numbers

| | Count |
|---|---|
| Literals in `Sources/` | 2,987 |
| **User-visible literals** | **830** (686 different texts) in 44 files |
| With interpolation `\(…)` | 172 |
| Joined to other pieces with `+` | 10 (plus 61 error fragments, see below) |
| Choosing a word by count (plural sites) | 23 flagged, about 20 real |
| Nested inside another text's interpolation (`"is"`/`"are"`, `"own screen"`) | 15 |
| Drawn on the device's 640×150 screen | 68 (56 different) |
| Texts in the built-in recipes (`Resources/Recipes/`, not Swift) | 180 |

**Per target** (visible literals):

| Target | Count | Of which |
|---|---|---|
| `OpenOrbitalSettingsUI` | 489 | SwiftUI calls 302, our own row views 59, computed labels 95, alerts 6, open panels 7, accessibility 7, enum raw values 9, unknown 4 |
| `OpenOrbitalCore` | 187 | errors 104 (recipe and layout validation), computed labels 83 (action names, key labels, device names, axis names) |
| `OpenOrbitalKit` | 100 | drawn on the device 68, setup checks 10, errors 9, other labels 13 |
| `OpenOrbital` (app) | 52 | menu bar menu 15, window titles 3, General page and setup guide 17, install messages 12, other 5 |
| `OpenOrbitalProviders` | 2 | default screen names ("Claude", "Music") |
| `OpenOrbitalPane` | 0 | the pane only hosts `DeviceSettingsView`; its text is all in `OpenOrbitalSettingsUI` |

**Per kind:** computed label 198 · `Text` 142 · error 113 · device 68 · `Button` 44 · `Label` 32 · `LabeledContent` 32
· `Picker` 24 · `CheckRow` 20 · `Toggle` 17 · `Section` header 16 · `FormNote` 16 · `NSMenuItem` (via `add`) 15 ·
message 12 · `SliderRow` 12 · setup check 10 · enum raw value 9 · accessibility 7 · open panel 7 · `Banner` 7 · alert 6 ·
field placeholder 6 · `.help` 6 · `SwatchRow` 4 · window title 3 · unknown 4.

**Not in Swift, also to translate:** the built-in recipes' 180 texts: Enterprise 82 (31 key labels and `does`
sentences, drawing key names), SolidCraft 59 (30 command labels, 21 one-letter `hint`s, 5 blocks), Claude 14, CadMouse
11, Music 10, Wireless 4. App recipe `hint` is at most 6 characters and command labels at most 40; a translation keeps
the field's limit.

**Known gaps of the script** (check by hand when converting): a literal after a `guard … else { x = a == b ? "…" }` is
missed (`StandaloneController.swift:531`, "No app in front"); a text that is an enum raw value and a stored setting at
once is reported as `enum-raw-value` only for the first case of a list line; `Layouts.swift` `problems` is skipped on
purpose (only tests read it). Texts built in Objective-C (`TDxDirect`, `TDxNavlib`) are not scanned; they reach the user
only through `lastError` ("Own mode could not start: …") and stay English (open question 5).

### Joined pieces and fragments (must be rewritten, not translated)

- **Joined with `+`** (10): `ActionText.describe` (`"Keystroke " + symbols + " to " + app`, `"Open " + …`, `"Media key: "
  + …`, `"Show screen " + id`, `off.recipe + " › " + off.label + " (needs the " + off.recipe + " recipe)"` at
  `ActionText.swift:94-106`), `ScreenRenderer.swift:225` (`recipe + " off"`), `SetupChecks.swift:54-55` (a sentence plus
  an optional " (Only needed for the 3DxWare mode.)"), `AppsView.swift:90` (`summary + " · changed"`),
  `IconPickerView.swift:205` ("Also found as: " + list), `LayoutEditorView.swift:254` (" (Any Application)").
- **Error fragments** (61): `RecipeError.badDevice(field, reason)`, `.badBlockKeys(kind:reason:)`, `.alreadyLoaded(what)`,
  `.tooMany(field, max:)` carry English half-sentences ("another key is under cell \(cell)", "the module \(m)") that
  `Recipe.swift:192-226` puts into a whole sentence. 40 `badDevice` calls in `RecipeValidator+Device.swift` alone.
- **Nested choices** (15): `"\(count == 1 ? "is" : "are")"`, `"Mode now: \(own ? "own screen" : "3DxWare (official
  screen)")"`.

### Plurals

All English-only tricks: `"\(n) key\(n == 1 ? "" : "s")"` (`BlockEditorView.swift:31`, `LayoutEditorView.swift:107`,
`:118`), `"\(results.count) icon\(…)"` (`IconPickerView.swift:105`), `"\(left) block\(…) of the file did not fit"`
(`SettingsStore.swift:337`), `"Key"/"Keys" … "does"/"do"` (`LayoutEditorView.swift:164`), `"Clear Key"/"Clear Keys"`
(`:168`), `"is"/"are"`, `"it does its"/"they do their"` (`SpecialActionsView.swift:71`), `"\(size) keys"`
(`ActionPicker.swift:111, 116`), `"\(n) byte\(…)"` (`RecipeValidator+Device.swift:310`), and counts in error sentences
("at most \(max) characters", "more than \(max) levels"). About 20 sites; a third can be reworded to avoid the count
("Keys: 3", "Size: 3 keys" in a picker whose items are numbers).

### Text drawn on the device

The screen is 640×150, in cells of 100×68 (`ScreenLayout.swift`). The renderer draws with the system font and only some
places fit the text (`TitleFitter.singleLine` shrinks and ends with "…"); the others draw at a fixed size and overflow.
Measured with `NSFont.systemFont` (macOS 26) for English and a plausible Dutch and French text:

| Where (file:line) | Font, room | English | Dutch | Fits? |
|---|---|---|---|---|
| Lock screen title, `ScreenRenderer.swift:194` | 34 pt semibold, 376 px | "Mac locked" 175 | "Mac vergrendeld" 257 | yes |
| Lock screen hint, `:196` | 17 pt, 376 px, **no fitting** | "Unlock the Mac to use the SpaceMouse" 302 | "Ontgrendel de Mac om de SpaceMouse te gebruiken" **400** | **no** (French 369: just) |
| Key tile label, `tile()` `:301-310` | 15 pt semibold, 100 px, centred, **no fitting** | "Stop voice" 75, "Previous" 62 | "Stop spraak" 86, "Volgende" 67 | yes |
| Recipe-off tile, `:225` | same | "SolidCraft off" 96 | "SolidCraft uit" 94 | yes; French "SolidCraft désactivé" **145: no** |
| Music, nothing playing, `:395` (6-key block) | 16 pt semibold, 154 px, **no fitting** | "Music is not running" **152** | "Muziek is niet geopend" **174** | **no** (English is 2 px from the edge) |
| Music hint, `:397` | 13 pt, 154 px | "Press Play to start" 110 | "Druk op Afspelen om te starten" **189** | **no** |
| Chat marker, `:501` | 12 pt, about 71 px | "needs you" 58 | "wacht op jou" **72** | **no** (just) |
| Status, notes, usage captions `:347-355, 523-534` | `TitleFitter.singleLine`, shrinks to 11-12 pt then "…" | | | cut, never overflow |

Rule for version 1: every device text goes through `TitleFitter` (single line: shrink, then "…"); the English source
table gives each device key its font, size and width in pixels; a test measures every shipped language against it
(build step 10). Notes that the controller sets (`StandaloneController.swift:207-545`, "Not sent (Accessibility access
missing)") already pass through the fitter.

### The ten hardest cases

| # | Where | Why it is hard | What to do |
|---|---|---|---|
| 1 | `ActionText.swift:85-106` `describe` | Sentences joined from pieces, app and recipe names in the middle, "›" separators | One template per case with named placeholders: `action.describe.keystrokeToApp` = "Keystroke {keys} to {app}", `action.describe.commandNeedsRecipe` = "{recipe} › {command} (needs the {recipe} recipe)" |
| 2 | `RecipeError` in `Recipe.swift:192-226` and the 61 fragments in `RecipeValidator.swift`, `RecipeValidator+Device.swift`, `RecipeRegistry.swift:108-130` | Half-sentences built in one file, finished in another; tests compare the English | Errors carry a key and named values (`.badDevice(field, .cellTaken(cell: 3))`), `description` looks the sentence up. English output unchanged, so `RecipeTests` stay green |
| 3 | `SpecialActionsView.swift:71` | A list joined with ", " plus two plural choices in one sentence | Two keys by count (`…firstKeysNote` one/other), the list from `ListFormatter` in the chosen language |
| 4 | `LayoutEditorView.swift:164, 168` | "Key"/"Keys" + names + "does"/"do"; "Clear Key 3"/"Clear Keys 3 and 4" | Plural entries with `{keys}`; `keyList` uses `ListFormatter` |
| 5 | `LayoutEditorView.swift:118` | A nested optional chain, a count and an English plural suffix in one `Text` | Compute the name first, then one plural entry "Part of {block} ({count} keys). …" |
| 6 | `DeviceSettingsView.swift:48-56, 150-156` | Tab enums whose raw value is both the stored setting (`ui.cadMouseTab` = "Device") and the shown title (`Text($0.rawValue)`); `DeviceRecipe.swift:232-239` computes the same names from `has` | Keep raw values as stored ids, add `title` through the lookup. The stored value must not change (`releasedIdentifiersNeverChange` spirit) |
| 7 | `DeviceSettingsView.swift:164-165` `keyHint(what:)` | "Pick a \(what)", "Click a \(what) on the drawing…", `what` = "key" or "button": article and case agree with the noun in Dutch (een toets / een knop), German (eine Taste / einen Knopf) | Two keys per device kind, no noun passed in |
| 8 | `ScreenRenderer.swift:314-316, 525-526` | "Claude \(plan) weekly", "\(plan) plan · usage": a plan name read from Claude ("Pro", "Max") placed by English word order, on a tile that cuts | Placeholders `{plan}`; device width rules; plan names stay untranslated (they are Claude's) |
| 9 | `SetupChecks.swift:54-55, 61, 85-89` | A sentence with an appended optional sentence; "Last numbers \(describe(age)) ago" where `describe` returns "moments", "5 min", "2 h" | Two keys instead of the append; `RelativeDateTimeFormatter` with the chosen locale for the age |
| 10 | `DeviceLayouts.swift:162`, `ProviderScreens.swift:31, 47` | Names given to layouts ("Any Application", "Claude", "Music") that are **stored** with the layout (`Layout.name` is `Codable`) | Show a name from the scope at display time; never store translated text. Check every `Layout(name:)` and `BuiltBlock` default name ("New block", `BuiltBlock.swift:150`) for the same |

Runners-up: `SettingsStore.swift:337` (English plural suffix); `Views.swift:152` (nested "own screen"); `AppsView.swift:90`
(" · changed" appended); `CadMouseSettings.swift` shortcut names like "Back (⌘[)" (text plus symbols); the Enterprise
key labels printed on the hardware ("Esc", "T/B", "F/BK"), which must **not** be translated.

## 2. The mechanism

### What has to work

A language file dropped in `~/Library/Application Support/OpenOrbital/` works without a build and without a restart; in
four places: SwiftUI (settings window and pane), AppKit menus and windows, the System Settings pane (which runs inside
System Settings' process, so `Bundle.main` is not ours), and the device renderer (draws strings into a bitmap). The file
passes the recipe validator. The app runs with no language file at all.

### Option A: Apple's String Catalog / `.lproj` bundles, loaded from outside

How it would work: the repo keeps `Localizable.xcstrings`; for outside languages the user installs a folder
`Extra.bundle/fr.lproj/Localizable.strings` (+ `.stringsdict` for plurals); the app opens it with `Bundle(path:)` and
passes it to every lookup (`String(localized:bundle:)`, `Text(_:bundle:)`).

| Concern | Verdict |
|---|---|
| Build | `.xcstrings` is compiled by Xcode's `xcstringstool`; this repo builds with SwiftPM and a hand-made bundle (`scripts/build.sh`, Command Line Tools fallback in `scripts/toolchain.sh`). It is in Xcode (found on this Mac); I believe the Command Line Tools lack it: check with `DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun --find xcstringstool`. `.strings` files need no compiling |
| Outside files | Possible, but every call must pass the extra bundle; SwiftUI's `Text("literal")` looks in `Bundle.main` only. In the pane `Bundle.main` is System Settings, so the pane already needs `bundle:` everywhere |
| Fallback per string | A miss in the extra bundle returns the key, not English, unless every call also passes the English default. So we write our own wrapper anyway |
| Placeholders | `%@`, `%d`, `%1$@`: positional, not named. A wrong specifier in a stranger's file (`%@` where the code passes an `Int`) crashes `String(format:)`. Safe only if we parse and check every specifier ourselves |
| Plurals | `.stringsdict` (XML plist, CLDR categories, handled by Foundation): **the strongest point of option A**, all languages for free |
| Validator | `.strings`/`.stringsdict` are not recipes: a second format and a second parser to secure, against the plan's "one validator for every way in" |
| Choosing the language | Foundation picks from `AppleLanguages` and the bundle's localizations; a language the app does not list in `CFBundleLocalizations` is not chosen for `Bundle.main`. A choice in the app means our own matching anyway |
| Without restart | Bundles cache their tables; switching `AppleLanguages` needs a restart |
| Device renderer | Fine (strings) |
| Store build | Works (bundles in the container) |
| Translator tools | Xcode, XLIFF export, many services read `.xcstrings`/`.strings`: an advantage, but a converter gives the same |

### Option B: our own table, read from recipe files

`Strings` in `OpenOrbitalCore`: tables `key → text` from recipes of kind `language`, looked up by our own function with
English as fallback. Every call site passes the English text:

```swift
Toggle(tr("settings.enterprise.cap.reverseScroll", "Reverse scroll direction"), isOn: …)
Text(tr("settings.device.connectedVia", "Connected · {transport}", ["transport": transport]))
Text(trPlural("settings.iconPicker.count", count: results.count, one: "{count} icon", other: "{count} icons"))
```

| Concern | Verdict |
|---|---|
| Build | Nothing new: JSON files, Swift code. Works with the CLT |
| Outside files | Yes: the registry reads `~/Library/Application Support/OpenOrbital/Recipes/` (stage B's folder) and the bundle's `Resources/Languages/` |
| Fallback per string | Built in: a missing key, a missing file, a refused file all give the English text from the call site. The app runs with no language file at all, as the plan requires of every recipe |
| Placeholders | Named `{name}`, replaced by plain text substitution. No format string ever comes from a file, so a bad file cannot crash the app. The validator checks the names against English |
| Plurals | Our code: CLDR rule families, chosen by the file (below). More work than option A; small and testable |
| Validator | The same validator, one more kind |
| Choosing, live switching | Ours: follows macOS or the General page; `Strings` is an `ObservableObject`, a change redraws |
| SwiftUI | `Text(String)`, `Button(String)`, `Toggle(String, …)`, `Picker(String, …)`, `Section(String)`, `LabeledContent(String, …)` all exist and show the text verbatim (no Markdown, no second lookup) |
| AppKit menus | The menu is rebuilt on every open (`AppController.menuNeedsUpdate`); window titles are set again on a change |
| Pane | Reads the same files; does not depend on `Bundle.main` |
| Device renderer | Strings, as now |
| Store build | Works if the language file is inside the container (see below) |
| Translator tools | Need a converter for XLIFF or `.xcstrings` users (optional, later) |

### Per area

| Area | Option A | Option B |
|---|---|---|
| SwiftUI settings (app window) | `Text(key, bundle:)` everywhere, own fallback | `tr()` returns `String`; verbatim initialisers |
| SwiftUI in the System Settings pane | Same, plus `Bundle.main` is wrong in that process | Same as the app; tables found through `Bundle(for:)` and Application Support |
| AppKit menu (`AppController.swift:280-316`) | `NSLocalizedString(…, bundle:)` | `tr()`; menu rebuilt on open already |
| Device renderer | Works | Works; width table and test |
| Errors in Core (`RecipeError`) | Core has no bundle of its own in tests | Pure Swift, works in `swift test` |
| Outside languages without build | Possible, second format | Native |

### Placeholders

- Syntax `{name}`, name `^[a-z][A-Za-z0-9]{0,23}$`. `{{` and `}}` write a brace.
- The code passes values as text. Numbers are formatted by the caller with the chosen locale (`NumberFormatter`,
  `RelativeDateTimeFormatter`, `ListFormatter`), never by the file.
- The validator refuses a translation whose set of names differs from the English text's (missing or extra). A name may
  appear more than once and in any order.
- Product and app names (Claude, SolidCraft, 3DxWare, SpaceMouse) are part of the text when fixed, and placeholders when
  they come from data.

### Plurals

An English text with a count is a plural entry: `{ "one": "…", "other": "…" }`. Each language file names its rule
family; the app knows the families as code (CLDR rules, cardinal):

| Family | Categories | Languages |
|---|---|---|
| `one-other` (default) | one (n = 1), other | en, nl, de, sv, da, no, it, es, pt-PT, el, … |
| `french` | one (n = 0 or 1), many (CLDR 42: 1,000,000s), other | fr, pt-BR |
| `none` | other | ja, zh, ko, th, vi, id |
| `east-slavic` | one, few, many, other | ru, uk, be |
| `polish` | one, few, many, other | pl |
| `czech` | one, few, many (decimals), other | cs, sk |
| `arabic` | zero, one, two, few, many, other | ar |

Version 1 covers all seven (about 80 lines plus a table test against CLDR's examples). A language whose rules are none
of these needs a new family in code: one build, once, for everyone who uses that language. Dutch and English need only
`one-other`. Polish needs `polish`; Arabic needs `arabic` and right-to-left; Japanese needs `none` and a font check on the
device (the system font has Japanese glyphs through cascading; widths differ, so the device width test applies).

### Text direction

- The file says `direction: "rtl"`. The app sets `.environment(\.layoutDirection, .rightToLeft)` on its hosting views and
  `userInterfaceLayoutDirection` on the menu. SwiftUI mirrors the forms.
- Values put into placeholders are wrapped by the app in FSI … PDI (U+2068, U+2069), so an English app name inside Arabic
  text stays in order. Files may not contain those characters (the contract's text rule); only the app inserts them.
- The device screen is not mirrored in version 1: text lines are drawn left-aligned, though each line's own order is
  right (Core Text). Stated as a limit in the guide.
- Version 1 ships no right-to-left language; the rules exist so a contributor can add one.

### Fallback

Per string: chosen language's added file → chosen language's built-in file → the language without its region
(`nl-BE` → `nl`) → English from the call site. A refused file is not used at all and shows as a problem on the General
page, like any refused recipe.

### Choosing the language

- Default: **follow macOS**: the first of `Locale.preferredLanguages` that has a core table, else English.
- The General page gets "Language: System (Nederlands) / English / Nederlands / …", from the installed core tables, each
  shown by its own `languageName`. Stored as `general.language` in `com.kdrtt.openorbital`, so the pane follows.
- Text macOS draws itself (open panels, "Cancel" in system sheets, the relative dates if not given a locale) follows the
  system. When the user picks a language different from macOS, the app also offers "Use this language for macOS dialogs
  too", which sets the app's `AppleLanguages` and needs a restart. Optional, after the first release.

### Changing language without a restart

`Strings.shared` publishes a revision. The root views (`DeviceSettingsView`, the General and Setup views, `AboutView`)
observe it and rebuild. The menu is rebuilt on its next open. Window titles listen to a notification. The device redraws
every frame. The pane gets the change through the shared defaults' change notification it already uses
(`settingsChanged`).

### The store build

The sandboxed build sees only its container's Application Support. Built-in languages in the bundle work as is. A file
added from outside comes in through "Add Language…" (an open panel grants access; the app copies the file into its
container), which is stage B's recipe install. Language files need no new entitlement and touch nothing on the table of
"Two build targets".

### Recommendation

**Option B: our own lookup in `OpenOrbitalCore`, English at the call site, translations as recipes of kind `language`.**
It is the only option where an outside file goes through the one validator, cannot crash the app with a format string,
falls back per string, switches without a restart and works the same in the pane. Its cost: the plural rules in our
code, a converter if a translator wants XLIFF, and noisier call sites.

Estimated cost: `Strings` with plurals and tests about 400 lines; kind `language` in the validator and registry about
300 lines; converting about 830 call sites in 44 files (about 760 keys after sharing); the English source table and
its context file generated by a script; the Dutch tables (about 760 core texts plus 180 recipe texts); a Language picker
on the General page. In commits: about 18, of which the conversion commits can run in parallel (section 5).

## 3. Kind `language`, format version 1

The header and the text rule are as in the contract, with `kind` = `"language"`. Unknown fields are ignored.

| Field | Rule |
|---|---|
| `id` | `^lang\.[a-z]{2,3}(-([A-Z]{2}\|[A-Z][a-z]{3}))?\.(core\|[a-z0-9][a-z0-9.-]{0,40})$`: `lang.<language>.<translates>`, for example `lang.nl.core`, `lang.nl.openorbital.claude`. Fixed by the two fields below, so a contributor and the app name the same file the same way |
| `language` | `^[a-z]{2,3}(-([A-Z]{2}\|[A-Z][a-z]{3}))?$`: `nl`, `nl-BE`, `zh-Hant`. Same rule as the device recipe's `translations` keys, widened by the script subtag (see open question 2) |
| `languageName` | text, 1–40 characters: the language's own name, shown in the picker ("Nederlands") |
| `translates` | `"core"`, or the id of one device or app recipe (`^[a-z0-9][a-z0-9.-]{0,63}$`) |
| `direction` | optional, `"ltr"` (default) or `"rtl"` |
| `plural` | optional, one of `one-other` (default), `french`, `none`, `east-slavic`, `polish`, `czech`, `arabic` |
| `basedOn` | optional text, at most 20 characters: the app version the translator worked from ("1.4.0"). Information only |
| `texts` | object, 1–5,000 entries. Key `^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9-]+){1,7}$`, at most 120 characters. Value: text of 1–1,000 code points, or a plural object (below). For a recipe, a text keeps the limit of the field it translates (a command label 40, a `hint` 6) |
| plural object | exactly the categories of `plural`, each a text as above; only for keys whose English is a plural entry |
| `checked` | optional object, key → `^[0-9a-f]{8}$`: the first 8 hex digits of SHA-256 of the English text the translator saw. Used to report "outdated"; never a reason to refuse |

**Limits.** File 2 MB and depth 16 (contract). At most 5,000 texts; a core table has about 760 today.

**What a file may translate.**
- `translates: "core"`: the keys of the English source table that ships in the app (`Resources/Languages/en.core.openorbital-recipe`).
- `translates: "<recipe id>"`: that recipe's translatable fields. App recipe: `name`, `summary`, `detail`,
  `command.<id>.label`, `command.<id>.hint`, `block.<kind>.label`, `context.<id>.label` (format version 2). Device recipe: the keys of the device design's
  `translations` (`name`, `brand`, `key.<id>.label`, `key.<id>.does`, `drawing.<id>.key.<key>.name`,
  `drawing.<id>.key.<key>.text`). Never ids, actions or symbols.

**Key names.** `<area>.<screen>.<element>[.<detail>]`, lower camelCase segments:

| Area | Screen examples | Key examples |
|---|---|---|
| `menu` | the menu bar menu | `menu.mode.useOwnScreen`, `menu.cadMouse.styleNative`, `menu.quit` |
| `window` | window titles | `window.settings.title`, `window.setup.title` |
| `general` | General page | `general.startAtLogin.toggle`, `general.hooks.section` |
| `setup` | setup guide and checks | `setup.driver.title`, `setup.driver.missing`, `setup.usage.working` |
| `settings.<page>` | device pages, by tab | `settings.enterprise.cap.reverseScroll.toggle`, `settings.cadMouse.scrolling.smoothness.slider`, `settings.tabs.device` |
| `settings.layout`, `settings.blocks`, `settings.icons`, `settings.special` | the editors | `settings.layout.displayKey.partOfBlock`, `settings.special.firstKeysNote` |
| `action` | action names (`ActionText`) | `action.describe.keystrokeToApp`, `action.media.playPause` |
| `device.screen` | drawn on the device | `device.screen.macLocked.title`, `device.screen.music.notRunning`, `device.tile.recipeOff` |
| `error.recipe`, `error.layout`, `error.mode` | errors | `error.recipe.tooBig`, `error.recipe.device.cellTaken` |
| `common` | shared, see the rule | `common.button.cancel`, `common.button.done`, `common.state.on` |

The key names the screen and the element, so "Cap" as a tab (`settings.tabs.cap`) and "Cap" as a section header
(`settings.enterprise.cap.section`) are two keys and can be translated differently.

**One key for several places** only in `common.`, and only when all of these hold: the text is a whole element by itself
(a button, a state word), it has one meaning everywhere (Cancel, OK, Done, Add, Remove, On, Off), and no screen needs a
different word. Never for a word that is a noun in one place and a verb in another ("Open", "Copy", "Lock", "Back"), and
never across element kinds. Tab names shared by the three devices are one key each (`settings.tabs.device`): same element,
same meaning.

**Keys stay stable when the English changes.** A key is never reused for another meaning. Rewording that keeps the
meaning and the placeholders keeps the key; translations then show as "outdated" through `checked` and are still used.
A change of meaning or of placeholders is a new key; the old key is removed, and old translations of it are reported as
extra and dropped. This extends `releasedIdentifiersNeverChange`: a test keeps a list of released keys, and a key may
leave it only together with a new one (on purpose, like ids).

**Missing and extra keys.** Missing: allowed; English shows; the General page and the review sheet say "612 of 760
texts translated". Extra (a key the app does not know, for example a file made for a newer app): not an error; dropped
and listed in the review sheet. A file whose `translates` names a recipe that is not loaded is stored and checked when
that recipe loads.

**The validator's checks**, after the header and text rule:
1. `id` equals `lang.<language>.<translates>`; `language`, `translates`, `direction`, `plural` as in the table.
2. Every key matches the key rule; every value is text or, for a plural English entry, a plural object with exactly the
   family's categories; a plain English entry takes a plain text.
3. **Same placeholders as English**: the set of `{name}`s equals the English text's (for a plural entry, each category's
   set equals the English `other`'s, except that `one` may leave out `{count}`). A single unmatched `{` or `}` is refused.
4. **Text rule** of the contract (no control characters, no U+200E, U+200F, U+202A–U+202E, U+2066–U+2069).
5. **No markup**: refused are `<` followed by a letter or `/`, `](`, `**` and a backtick. The app shows text verbatim
   anyway (`Text(String)` never reads Markdown); the rule keeps files honest about that.
6. Length: 1–1,000 code points; for a recipe field, that field's limit.
7. Refused as a whole on the first failure, with the key in the sentence: "The translation of
   settings.device.connectedVia has {name} where the English has {transport}."
8. No sensitive points: a language file cannot act. The review sheet still shows it (language, what it translates, how
   many texts, which keys are extra).

**Added and built-in files.** An added file with the id of a built-in one is used first, per key, then the built-in one,
then English. The user can remove the added file to go back.

### Example: Dutch, a small core file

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
    "settings.enterprise.cap.reverseScroll.toggle": "Scrollrichting omkeren",
    "settings.device.connectedVia": "Verbonden · {transport}",
    "settings.iconPicker.count": { "one": "{count} icoon", "other": "{count} iconen" },
    "device.screen.macLocked.title": "Mac vergrendeld",
    "device.screen.macLocked.hint": "Ontgrendel de Mac voor de SpaceMouse",
    "device.tile.recipeOff": "{recipe} uit",
    "error.recipe.tooBig": "Dit recept is {kb} KB; een recept mag hoogstens 2 MB zijn."
  },
  "checked": { "menu.quit": "ec0e22b0" }
}
```

### `translations` inside recipes, and language files

**Rule: the language file.** Every translation the app ships, of the core and of its built-in recipes, is a language file
(`lang.nl.core`, `lang.nl.openorbital.claude`, …). Reasons: the user cannot change a built-in recipe, so a translation of
one must be a separate file anyway; a translator touches only language files; one kind, one review, one way to install.

The device recipe's `translations` field (already validated in stage A) stays as an author's convenience for third-party
recipes: a recipe author can ship English and their own language in one file. It is read as a built-in table of lower
priority (language file → recipe's own `translations` → the recipe's English). App recipes get the same optional field
with the keys listed above, so both kinds behave alike. Built-in recipes never use the field. If the maintainer prefers
one mechanism only, drop the field before device format 1 is released (open question 1).

## 4. Contributor workflow: French, no build

1. **Get the source.** From the repo (or the app bundle, `Contents/Resources/Languages/`): the English source table
   `Resources/Languages/en.core.openorbital-recipe`, its context `Languages/context/core.json`, the context of the
   built-in recipes, and the screenshots (section 6). A release also attaches them as `translation-kit.zip`.
2. **Start a file.** Copy the English table to `fr.core.openorbital-recipe`; set `id` `lang.fr.core`, `language` `fr`,
   `languageName` "Français", `plural` `french`; translate the texts. Or ask Claude with the kit (the
   contextual-translation method), or through the MCP server in stage E (`get_recipe_format language`, `validate_recipe`).
3. **See what is missing.** `OpenOrbital --translation-status fr.core.openorbital-recipe` (a new command of the
   released app: the same validator, no build) prints missing, extra, outdated (by `checked`) and refused keys, and every
   device text over its width. `scripts/dev/translation-status.py` gives the same list without the app (missing, extra,
   placeholders; not widths).
4. **Test it.** Put the file in `~/Library/Application Support/OpenOrbital/Recipes/`. The app sees it (stage B's watched
   folder), shows the review sheet, and after approval French appears under General → Language. Pick it and walk the
   screens; the device updates at once. `--snapshot-settings` with `SNAP_LANGUAGE=fr` makes the same pictures as the
   English kit.
5. **Send it.** A pull request with one file, `Recipes/community/languages/fr.core.openorbital-recipe` (and one per built-in
   recipe if translated), or the file attached to the "Language" issue template. *(Ruling 2026-12-16, stage G, reversible:
   a contributor's file goes in the reviewed community folder, never straight into `Resources/Languages/`; the maintainer
   moves a finished, read translation there when it ships. The CI check covers both folders.)* CI runs the validator on it (stage G);
   the maintainer reads it before merging, as for any recipe.

## 5. Build plan

Each step is one commit with `scripts/test.sh` green. English output never changes during conversion, so existing tests
that compare English text (`RecipeTests`, `KeyLabelTests`, `SetupTests`, `ScreenFixtureTests`) keep passing unchanged.

| # | Step | Target |
|---|---|---|
| 1 | `Strings` in `OpenOrbitalCore`: `tr`, `trPlural`, placeholder substitution, plural families, language resolution, fallback chain, revision publishing. No call sites. Tests: substitution, braces, every family against CLDR examples, fallback order | Core |
| 2 | Kind `language` in `RecipeValidator` and `RecipeRegistry`; `Schemas/recipe-language-1.schema.json`; fixtures `Tests/Fixtures/recipes/language-1-*.openorbital-recipe`; `docs/recipes/language.md`. Tests: each check of section 3 has a refusing fixture | Core |
| 3 | `scripts/dev/strings-inventory.py` (this one) in the repo, run by `scripts/test.sh` with `--fail-on-visible --allow Languages/not-converted.json`. The allow list starts with today's 830 literals; a new literal outside `tr` fails the commit gate. A ratchet: the list may only shrink | scripts |
| 4 | `scripts/dev/strings-export.py`: reads every `tr`/`trPlural` call and writes `Resources/Languages/en.core.openorbital-recipe` (key → English) and adds missing entries to `Languages/context/core.json` with what the inventory knows (element, view, file, button action) and `unknown` for the rest. `scripts/test.sh` runs it with `--check`: fails when the committed table differs from the code, or when one key has two English texts | scripts |
| 5a | Convert Core labels: `ActionText`, `EnterpriseKeyActions`, `SpecialActions`, `BridgeAxes`, `DeviceKind`, `CadMouseSettings`, `SpaceMouseWirelessSettings`, `DeviceRecipe` tab names (about 85) | Core |
| 5b | Convert Core errors: `RecipeError` and `LayoutFile` errors carry keys and values; fragments become keyed reasons (about 105) | Core |
| 5c | Convert Kit: `ScreenRenderer`, `StandaloneController` notes, modules, `SetupChecks`, `ModeController`, routes (about 100); device texts through `TitleFitter` | Kit |
| 5d | Convert settings, devices: `DeviceSettingsView` (split tab raw values from titles), `EnterpriseSettingsView`, `CadMouseSettingsView`, `WirelessSettingsView`, `BridgeSettingsSection`, `SettingsComponents`, `SettingsStore` (about 150) | SettingsUI |
| 5e | Convert settings, apps and keys: `AppsView`, `LayoutEditorView`, `ActionPicker`, `SpecialActionsView` (about 170) | SettingsUI |
| 5f | Convert settings, blocks: `BlockEditorView`, `BlockLibraryView`, `IconPickerView`, `LineArt`, `AboutView` (about 165) | SettingsUI |
| 5g | Convert the app: `AppController` menu and window titles, `Views` (General, setup guide) (about 52) | App |
| 6 | Recipe texts: `ModuleCatalog` and the device registry return translated labels; optional `translations` in app recipes | Core |
| 7 | Allow list empty except texts never translated (key labels as printed, product names), each with `doNotTranslate` in the context file. `--fail-on-visible` is strict from here | scripts |
| 8 | General page: Language picker, `general.language`, live switch, pane follows, root views observe `Strings` | App, SettingsUI |
| 9 | Dutch: `lang.nl.core` and the six `lang.nl.openorbital.*` files | Resources |
| 10 | Tests over all shipped languages: every file validates; every core key in the code exists in English (step 4's check); every translation has English's placeholders (validator); every device key fits its width at its font (AppKit measurement in a Kit test); every key has context with a `function`, every placeholder a meaning; every built-in recipe's translatable field has context | Tests |
| 11 | Snapshot coverage for translators (section 6) | App, scripts |

**How the call sites are converted.** A helper `scripts/dev/strings-convert.py FILE` proposes a key from the inventory
(area from the target, screen from the view and member, element from the kind) and rewrites the simple shapes
(`Text("…")`, `Button("…")`, `Toggle("…", …)`, `Section("…")`, `LabeledContent("…", …)`, `add(menu, "…")`): about 560
of the 830. The agent or maintainer reviews every proposed key name. Interpolated, joined, plural and error texts
(about 270) are converted by hand, file by file, because each needs a rewrite. Order: Core before the UI (labels the UI
shows come from Core), errors with their tests, the device last of Kit because of widths.

**In parallel.** Steps 1 and 3 can be built at once; 2 and 4 after 1. Then 5a–5g touch disjoint files and can run in
separate worktrees; their only shared file is the generated English table, which is regenerated after each merge
instead of merged by hand. Dutch translation of an area can start as soon as that area's commit lands. Step 8 needs
only step 1.

## 6. Context for translators

Every text reaches its translator (a person or Claude) with: a picture of the screen it is on, its function, the kind of
element, where else it appears, what each placeholder means, and its length limit.

### Where the context lives

Next to the English text, but not in what the app loads:

- `Resources/Languages/en.core.openorbital-recipe`: key → English. Ships in the app (the validator needs it). About
  60 KB.
- `Languages/context/core.json` (repo only, never copied into a bundle), one entry per key:

```json
{
  "device.screen.music.notRunning": {
    "element": "device.drawn",
    "screen": "Device screen › Music (6-key block), Music not open",
    "function": "Says that the Music app is not open, so the tile shows nothing to play.",
    "source": "Sources/OpenOrbitalKit/ScreenRenderer.swift (nowPlaying)",
    "alsoAt": ["device.screen.musicRow.notRunning"],
    "placeholders": {},
    "limit": { "font": "system 16 semibold", "widthPx": 154 },
    "doNotTranslate": false,
    "keepTerms": ["Music"],
    "screenshots": ["device/music-not-running.png"]
  },
  "settings.device.connectedVia": {
    "element": "swiftui.text",
    "screen": "Settings › device card",
    "function": "Under the device's name: it is connected, and how.",
    "source": "Sources/OpenOrbitalSettingsUI/DeviceSettingsView.swift (header)",
    "placeholders": { "transport": "\"USB\" or \"Bluetooth\", not translated" },
    "limit": { "chars": 40 },
    "screenshots": ["settings/enterprise-device.png"]
  }
}
```

  Fields: `element` (the inventory's kind), `screen`, `function`, `source`, `buttonAction` (for buttons), `alsoAt`,
  `placeholders` (name → meaning and example), `limit` (`chars`, or `font` and `widthPx` for the device), `doNotTranslate`,
  `keepTerms` (words to keep as is: 3DxWare, SpaceMouse, Claude, Own Screen?), `screenshots`.
- Recipes: `Languages/context/<recipe id>.json` with the same fields, for each translatable field of a built-in recipe.
- Texts that are never translated (key labels printed on the hardware, product names) are not keys; they are listed
  in `Languages/context/not-translated.json` with `doNotTranslate: true` and the reason, and that list is the inventory's
  allow list from step 7.

**Staying in step with the code.** `strings-export.py --check` (in `scripts/test.sh`) fails when a key in the code has no
context entry, when an entry's `function` is empty or `unknown`, when a placeholder of the English text has no meaning,
when a device key has no `widthPx`, or when the context names a key the code no longer has. The export fills `element`,
`source`, `buttonAction` and `screen` from the inventory, so a builder writes only `function` and the placeholder
meanings by hand.

### What the inventory script gives

Per literal: `file`, `line`, `target`, `kind` (element), `call` (the SwiftUI or AppKit call), `argLabel`, `view` (the
enclosing type, for example `DeviceSettingsView`), `member` (the property or function, which names the part of the screen:
`enterpriseCap`, `newPairSection`), `buttonAction` (the closure or `action:` of a button, for example `recording.toggle()`),
`interpolation`, `joined`, `pluralHint`, `nested`, `device`. What it cannot tell is `unknown`: today 4 kinds, 4 views,
56 members (mostly literals in static tables) and 11 button actions (buttons whose action is a function value).

### Key names carry screen and element

See section 3. A builder never shares a key outside `common.`; `strings-export.py --check` refuses one key with two
English texts, and the context review catches one English text used under one key on two screens with different
functions.

### Screenshots of every screen

**What exists.** `OpenOrbital --snapshot-settings FILE.png cadMouse|enterprise|wireless|about TAB [KEY] [own|official]`
(`Sources/OpenOrbital/Snapshot.swift`) draws `DeviceSettingsView` or `AboutView` into a PNG with throw-away settings, at
`SNAP_WIDTH` × `SNAP_HEIGHT`, dark or `SNAP_LIGHT`. Options: `SNAP_SAMPLE` (sample apps, keys, pairs), `SNAP_CONFIGURE`,
`SNAP_APP`, `SNAP_SCREENKEY`, `SNAP_BLOCKEDITOR`, `SNAP_ICONPICKER`, `SNAP_ICONSEARCH`, the selected key. The device screen
has `ScreenFixtureTests` with ten states; `FIXTURE_DUMP=1 scripts/test.sh` writes their PNGs.

**What it needs to cover every screen in every state:**

1. **`SNAP_LANGUAGE=<code>`**: draw in that language (and `keys`: a pseudo-language that shows each key instead of the
   text, to find a text on a picture).
2. **`SNAP_RECORD_KEYS=FILE`**: `Strings` writes every key looked up while drawing. This maps keys to pictures exactly,
   which fills `screenshots` and `alsoAt` in the context without anyone matching texts by eye.
3. **Status values**: `SNAP_STATUS='{"status.appRunning":false,"status.lastError":"…","status.cadMouseBattery":12}'`
   written into the snapshot suite, for banners (app not running, `Snapshot`'s app is never running today, so the
   "not running" banner is always on), connection, battery, 3DxWare installed or not, errors, bridge connected.
4. **The other windows**: `--snapshot-window general|setup` for `Views.swift` (General page, setup guide with each check
   passed or failed through `SNAP_STATUS`).
5. **Transient states**: hover (`SNAP_HOVER=<key id>` for `keyHint`), the new-pair section, the file message after export
   or import (`SNAP_FILEMESSAGE`), the confirmation dialogs (`AppsView.swift:190`) and the link alert
   (`ActionPicker.swift:178`), drawn as their own SwiftUI views or listed as text when they are system alerts.
6. **The menu bar menu**: an `NSMenu` cannot be drawn by `cacheDisplay`; `--snapshot-menu FILE` draws its items into a
   plain list picture, or the kit gives a text list with each item's state (checked, disabled).
7. **The device**: `--snapshot-screen FILE STATE` using `ScreenFixtureTests`' states moved into the Kit (so the app can
   draw them), plus states not covered today: SolidCraft not connected, recipe off, "Screen follows the apps", every
   `state.note`.
8. **A manifest**: `Languages/snapshots.json` lists every state (arguments, environment, status values; about 60 for the
   settings, 15 for the device). `scripts/dev/snapshot-all.sh LANG` runs them all into `build/snapshots/<lang>/` and, with
   `SNAP_RECORD_KEYS`, writes the key → pictures map. A test checks that every key in the English table appears in at
   least one recorded picture or is marked `"screenshots": "none"` with a reason (texts only seen in rare errors).

Without (3)–(7), today's command covers the three devices' tabs in own and 3DxWare mode, the editors and About: roughly
half of the keys. Recipe errors are shown through their context entries and a sample sentence, not a picture.

## 7. Open questions for the maintainer

1. **Keep `translations` inside device and app recipes?** Recommended: keep it as an author's convenience at lower
   priority, with the language file as the rule. Alternative: drop it from the device format before version 1 is
   released, and have only language files.
2. **Language tags with a script** (`zh-Hant`, `sr-Latn`)? Recommended: allow `xx-Xxxx` now, in language files and in the
   device recipe's `translations` keys, before device format 1 is released; later is a format change.
3. **Plural families in version 1**: all seven, or only `one-other` and `none`? Recommended: all seven; about 80 lines
   and a table test, and Polish, Russian or Arabic contributors then need no build.
4. **Picking a language different from macOS**: also set the app's `AppleLanguages` so system dialogs follow (needs a
   restart)? Recommended: not in the first release; follow macOS by default and translate our own text only.
5. **Errors from Objective-C and macOS** (`TDxDirect`'s "screen endpoint not available", `error.localizedDescription`)
   stay in their language inside our sentence ("Own mode could not start: {reason}")? Recommended: yes; translate the
   frame, keep the technical reason.
6. **Who reviews a Dutch or contributed translation before it ships?** Recommended: the maintainer reads Dutch; for
   other languages a second speaker or a Claude review with the context pack, recorded in the pull request, before merge.

## Rulings (2026-12-13, orchestrator; the maintainer can overrule)

1. The `translations` field inside device and app recipes stays, as a convenience for a recipe's author (the
   maintainer's sketch has languages per device). A separate language file wins over it where both translate a text.
2. Language tags may carry a script: `^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$` (`nl`, `pt-BR`, `zh-Hant`), in
   language files and in a recipe's `translations`.
3. All seven plural families are in version 1.
4. The app follows macOS's language by default; a choice on the General page changes Open Orbital's own text only.
5. A technical reason from macOS inside an error sentence stays as it is; the sentence around it is translated.
6. Review before a translation ships: the maintainer for Dutch; for other languages a second speaker, or a Claude
   review with the context pack (skill `contextual-translation`), recorded in the pull request.

7. (2026-12-16, Dutch) The suite compares English texts, and a Mac that prefers Dutch showed Dutch as soon as
   `nl.core` shipped. `scripts/test.sh` sets `OPENORBITAL_LANGUAGE=en`, which `Strings.preferredLanguages` gives instead of macOS's
   list. Nothing else sets it.
8. (2026-12-16, Dutch) Every shipped language has `Languages/<tag>/glossary.md`; `scripts/dev/language-check.py <tag>`
   checks the files against it. `checked` is the hash of the English text; for a plural text, of its `other` form.

## Found by the translation trial (2026-12-13)

The skill `contextual-translation` was tried on the Apps tab (42 texts, English to Dutch). Three findings are
work for stage C, not for a translator:

- 28 of the 42 texts are passed to SwiftUI as plain `String` values, so they would stay English after
  translation. The conversion step must cover them (the inventory script lists them).
- `AppsView.swift:138` decides by whether a text starts with "New". Logic must never read a shown text.
  The gate check of stage C looks for comparisons on shown texts.
- "Add Application…" is also the name of 3DxWare's own menu item, and 3DxWare ships no Dutch: where the app
  names another product's menu item, that name stays as the other product shows it.

Words the maintainer decides for Dutch before the first translation ships: "Cap" (kap or dop), "Any
Application" (Apple's "Alle apps" clashes with the layers header), "Fallback".

## Pictures for translators (decided by the maintainer, 2026-12-13)

- **Screenshots of the running app are the standard feed for translation.** They are made by the extended
  `--snapshot-settings` command of section 6, which also records which keys were drawn on each screen.
- **New screens are designed in FigCraft first, in detail, from stage B on** (the review sheet, the General
  page, the recipe list, the learning window). Every text layer is named with its translation key. The export
  then gives a translator the picture and the place of every text, and the same design is exported in Dutch to
  check that the words fit before the screen is built.
- FigCraft designs are also the picture for states the app cannot easily be put in (an error, a low battery, a
  device that is not connected).
- Existing screens are not redrawn for translation.
- Open: a comparison of translating from real screenshots against the FigCraft designs, on the 42 texts of the
  first trial, once the test build is free.

The designs live outside the repository, in the maintainer's FigCraft folder (see the maintainer's notes); the
skills are `figcraft`, `figcraft-design` and `contextual-translation`.

## What is built, and what was decided while building (2026-12-16)

**`translations` inside app recipes.** One reader (`RecipeValidator.readTranslations`) serves app and device recipes: a key
must name a text the recipe has, and the text passes the rules of the text it replaces (the text rule and its length).
The markup rule of language files does not apply: the recipe's own texts do not have it either. `RecipeTexts` tries a
language file first, then this field, then the recipe's own text, for each text.

*Review sheet.* Every language of the field is listed with its count. For the language Open Orbital is shown in, each text
is quoted beside the one it replaces, however many there are; for the others the first few are quoted. An update lists new
and changed texts in the same way and counts the removed ones.

**Icon sets.** The icon picker also searches the set's `translations` for the language shown. They are never drawn.

**The device.** A language change makes the keys' texts again, drops the note on the screen (it was written in the old
language) and writes one frame. Claude's keys had English labels in the code; the controller now keeps the recipe's shown
labels in the screen's state. Every text goes through `TitleFitter`. A system action has a short name on a key
(`device.tile.handBack`), because its name in the settings is wider than a key. `limit` in the context is the width at
the smallest size the fitter uses: a longer text would be cut.

**Counts.** A stage B text with a `{count}` is a plural entry. Its singular is in `scripts/dev/stage-b-plurals.json`; the
designer's table and the pending keys hold the other form. A test refuses a counted noun without a singular.

**Not translated in version 1: what 3DxWare mode publishes to 3DxWare** (the command names and descriptions in
`ClaudeCommands`). 3DxWare shows them in its own settings beside the user's key assignments, has no Dutch itself, and a
change of language while a session is open cannot be checked without the device. Reversible: the ids do not change.

**Pictures (section 6).** Built:

| Part | How |
|---|---|
| 1. Language | `SNAP_LANGUAGE=<tag>`, `en` without it (never the Mac's); `keys` shows each key in its text's place; `SNAP_LANGUAGE_FILE` reads a file that is not added yet |
| 2. Keys per picture | Always on: `index.json` beside the pictures (`SnapshotIndex`), picture → keys and key → pictures. It holds every key *looked up* while the screen was drawn, so also one in a closed menu or below the visible part |
| 3. Status values | `SNAP_STATUS`, only `status.…` keys; `status.appRunning` is yes without it |
| 4. Other windows | The General page, About, the review sheets, the import sheet and the list of backups. **Not the setup guide**: it reads the Mac's real state |
| 5. Transient states | Not built (hover, messages after an export, system alerts) |
| 6. The menu | Not built |
| 7. The device | `--snapshot-screen DIR` draws `ScreenSamples`; a test checks that they show every text of the renderer |
| 8. The list | `Languages/snapshots.json`, `scripts/dev/snapshot-all.py [--language TAG]` |

`snapshot-all.py` builds without the driver bridge and runs each command in a sandbox that refuses devices, other
programs, the network and the user's settings, with a throw-away home folder. First run, 2026-12-16: 101 pictures, 640 of
1,423 texts on at least one. The rest are mostly error sentences (about 260), the menu, the setup guide and messages.
`--write-context` puts the pictures' names into `screenshots`; nobody has run it on the committed context yet, and the test
"every key is on a picture or says why not" waits for that.

**Open.** `--translation-status` (section 4, step 3) is not built; `strings-export.py --coverage` lists missing keys. Most
context entries still have no `function`.

**Rulings after the security review (2026-12-16, orchestrator).**

1. The words and the direction of every place where the user approves or is warned come only from languages shipped in
   the app, or the English (`GuardedTexts`, by key, at install). A volunteer translates and tests all keys; the guarded
   ones show once the file ships, and in the pictures before that (`SNAP_LANGUAGE_FILE` draws a file as if it shipped).
2. An added core file for any `en` tag is refused. This includes `en-GB`: a Mac set to British English would take it
   at once. British English can ship in the app.
3. A core language file is a sensitive point (`changesAppTexts`), so its sheet has no default button.
4. Every text of a language file, and of a recipe's own `translations`, can be read whole on the sheet beside what it
   replaces. Long lists are closed until opened.
5. One id check for every kind (`RecipeValidator.isRecipeID`). Another kind may not use an id of the form
   `lang.<tag>.<id>`, in any case: the approved copies are files on a disk that ignores case.
6. A label of only spaces in an existing recipe still loads; its key shows the command's id. A translation like that is
   refused.
7. The plural family must fit the language where the app knows it.
8. (Second review.) Guarded too: buttons that delete, reset, replace or import, access and driver choices, the Lock and
   hand-back names, and the device's notes. Left to an added file: plain labels, the editors, and the names of actions
   and keystrokes one can choose (`action.describe`, `action.preset`).
9. A language file for a built-in recipe is a point that needs attention (`changesBuiltInTexts`); one for an added recipe
   is not. A file in a kind of English (`en-GB`) for one recipe is refused, because it would never show.
