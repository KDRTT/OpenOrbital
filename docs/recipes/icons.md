# Writing an icon set

An icon set adds line icons to Open Orbital. Users pick them for the keys and blocks of their screens,
and app recipes can name them for their commands. Read [README.md](README.md) first for the safety rules.

An icon set changes nothing but pictures. It cannot run, load, link or name a file. It has no sensitive
points.

The schema is `Schemas/recipe-icons-1.schema.json`. The file ends in `.openorbital-recipe`.

## A complete small example

This set has the prefix `cad` and four icons. Users see them as `cad.fillet`, `cad.hole`, `cad.chamfer`
and `cad.extrude`.

```json
{
  "format": "openorbital.recipe",
  "kind": "icons",
  "formatVersion": 1,
  "id": "com.example.cad-icons",
  "name": "CAD Icons",
  "version": "2.0",
  "author": "Example Author",
  "license": "ISC",
  "source": "https://example.com/cad-icons",
  "prefix": "cad",
  "grid": 24,
  "icons": [
    { "name": "fillet", "paths": ["M4 20V10a6 6 0 0 1 6-6h10", "M4 20h16"], "tags": ["round", "edge"] },
    { "name": "hole", "paths": ["M12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0"], "filled": [0] },
    { "name": "chamfer", "paths": ["M4 20V9l5-5h11", "M4 20h16"], "tags": ["bevel", "edge"] },
    { "name": "extrude", "paths": ["M6 18h12", "M12 18V6", "m8 10 4-4 4 4"], "tags": ["pull", "solid"] }
  ],
  "translations": {
    "nl": { "icon.fillet.tags": ["afronding", "rand"], "icon.chamfer.tags": ["afschuining", "rand"] }
  }
}
```

The same file is `Tests/Fixtures/recipes/icons-1-example.openorbital-recipe`.

## How the icons are drawn

Each icon is drawn on a grid of 24 by 24 units, like the icons built into the app (Lucide). The point
0,0 is the top left corner. Y goes down.

- Every path is drawn as a line, with round ends and round corners.
- A path listed in `filled` is also filled.
- The colour and the line width come from the user's block, never from your file. The line is 1.5, 2
  or 2.5 units wide.
- Every icon is cut off at the edge of its square. Keep your lines at least 1.5 units inside the grid, so
  the thickest line is not cut.

## Names: `<prefix>.<name>`

Users and recipes name your icons with your prefix, a dot, and the icon's name: `cad.fillet`. That name is
stored in their settings. So:

- Never rename an icon or change the prefix in a later version. A stored name would then find nothing.
- Never change what an icon means. You may redraw it.
- A name without a dot is always an icon built into the app. Your set can never replace one. The built-in icons keep
  their names without a prefix (`hand`, `gauge`, `triangle-alert`): those names are stored in users' settings and in
  recipes, and they never change.

If your set is switched off or removed, a key that names one of its icons shows its short text or label
instead, and a block shows a dashed square. Nothing breaks.

An app that speaks the motion stream (version 2) can also name an icon in a live block's `show` (`"icon":"cad.fillet"`,
`docs/motion-stream.md`, "Tone and icon"). There an icon that is not installed simply is not drawn.

## The general rules

- The file is UTF-8 JSON, at most 2 MB, nested at most 16 levels deep.
- No object may name a key twice, not even written another way (`"run"` and `"r\u0075n"`): such a file is refused
  (code `duplicate-key`, with the path of the second key, such as `icons[3].paths`). Parsers disagree about which value
  counts, so the app, the GitHub check and your own tools could otherwise each read a different file.
- Numbers outside paths (`formatVersion`, `grid`, `filled`) are written as JSON integers: `1`, never `1.0`
  or `1e0`.
- Text must not hold control characters, invisible format characters or line and paragraph separators
  (the Unicode categories Cc, Cf, Zl and Zp). U+200C and U+200D are allowed. Text that is too long is
  refused. It is never cut. Lengths count Unicode code points. [app.md](app.md) has the full text rule.
- A refusal names a stable code and the field's path (such as `icons[3].paths[0]`) and quotes at most 40
  characters of your file.
- Fields the app does not know are ignored.

## The fields

### `format`, `kind`, `formatVersion`

Exactly `"openorbital.recipe"`, `"icons"` and `1`.

### `id`

The id of the recipe. Lower-case letters, digits, dots and hyphens, 1 to 64 characters
(`^[a-z0-9][a-z0-9.-]{0,63}$`). Ids that start with `openorbital.` are for the app's own recipes. If a
recipe with this id is already added, your file is an update.

### `name`

The name shown to the user. Text, 1 to 80 characters.

### `license`

**Required** for an icon set. Text, 1 to 80 characters. Write the licence of the icons, such as `MIT`,
`ISC` or `CC-BY-4.0`. The app shows it next to the set.

### `author`, `version`

Optional text, at most 80 characters each.

### `source`

Optional. An `https` link to where the icons come from, at most 200 characters. It must have a host and no
spaces. The app shows it as plain text and never opens it.

```json
"source": "https://example.com/cad-icons"
```

### `prefix`

**Required.** The set's short name. A lower-case letter, then lower-case letters and digits, 1 to 24
characters (`^[a-z][a-z0-9]{0,23}$`). No hyphen, no dot.

These are reserved: `lucide`, `openorbital`, `line`, `letters`, `none`. Two sets with the same prefix can't
be added together: the second one is set aside. Choose a prefix that says what the set is (`cad`, `robot`,
`studio`).

### `grid`

Optional. Only `24` in version 1.

### `icons`

**Required.** A list of 1 to 2,000 icons. Each icon has these fields.

| Field | Rule |
|---|---|
| `name` | Required. Lower-case letters, digits and hyphens. Starts with a letter or digit. 1 to 60 characters (`^[a-z0-9][a-z0-9-]{0,59}$`). Unique in the set. |
| `paths` | Required. 1 to 16 path texts, each 1 to 4,000 characters. See the next section. |
| `filled` | Optional. 1 to 16 numbers, each the place of a path in `paths`, counted from 0. No number twice. Those paths are filled as well as drawn. |
| `tags` | Optional. At most 32 words to find the icon by in the picker. Each is text, 1 to 40 characters. |

```json
{ "name": "hole", "paths": ["M12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0-6 0"], "filled": [0], "tags": ["drill"] }
```

### `translations`

Optional. Search words in other languages. At most 40 languages. Each language code is like `nl`, `pt-BR`
or `sr-Latn-RS` (`^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`). Each language holds at most 2,000 keys. A key
is `icon.<name>.tags`, where `<name>` is an icon of your set. Its value is a list of words with the same
limits as `tags`. The icon picker finds an icon by them while Open Orbital is shown in that language; they are never
shown.

```json
"translations": { "nl": { "icon.hole.tags": ["gat", "boring"] } }
```

## Path text

A path is the text of an SVG path's `d` attribute, in a strict form.

- **Characters.** Only the command letters `M m L l H h V v C c S s Q q T t A a Z z`, the digits, `.`, `-`,
  space and comma. No `+`, no `e` or `E` (no exponent), no tab and no line break.
- **Start.** A path starts with `M` or `m`. Spaces before it are allowed.
- **Numbers.** An optional `-`, then digits with an optional decimal part (`12`, `-3.5`), or a decimal
  part alone (`.5`). A number is read as long as it matches, so `4.039-9.69` and `.5.5` are two numbers
  each. A number has at most 24 characters. Its value is between -96 and 96: four times the grid, room for a
  curve's control points. The one exception is an arc's rotation (its 3rd value), an angle in degrees between
  -360 and 360.
- **Arc flags.** The 4th and 5th value of `A` and `a` are flags: one character, `0` or `1`. A flag may touch
  the next value: `a1 1 0 011 1` is fine.
- **Between values.** Spaces, and at most one comma. A comma stands only between two values, never next to a
  letter, at the start or at the end.
- **Values per letter.** `M m L l T t`: 2. `H h V v`: 1. `C c`: 6. `S s Q q`: 4. `A a`: 7. `Z z`: none. After
  a letter come one or more whole groups of its values. More pairs after `M` are lines, as in SVG. After `Z`
  comes another letter or the end.
- **Where the pen goes.** Every end point and every control point stays between -96 and 96 on both axes.
  Relative values add up: `m90 0l5 0l5 0` ends at 100 and is refused.
- **Size.** At most 300 values in one path (flags count), 1,200 in one icon (all its paths together), and
  400,000 in the whole set.
- **Sub-paths.** Each `M` or `m` starts a sub-path. At most 11 in one path and 27 in one icon. At most 3 sub-paths
  of an icon may draw only a point (`M1 1z`, `M12 16L12 16`). Draw a dot as Lucide does: `M12 12h.01`.

Every path built into the app follows these rules. So does every path of Lucide. Two Lucide icons (`virus`
and `virus-off`) have 20 paths: in a set, an icon has at most 16, so join some of their paths.

### Turning an SVG into paths by hand

1. Open the SVG file in a text editor. Check that its `viewBox` is `0 0 24 24`. If it is not, scale the icon
   to 24 by 24 in a drawing program first, and save it again.
2. Copy the `d` text of each `<path>` element. Each becomes one entry of `paths`, in the same order.
3. Change other shapes into paths:
   - `<line x1="4" y1="20" x2="20" y2="20"/>` becomes `M4 20L20 20`.
   - `<polyline points="8 10 12 6 16 10"/>` becomes `M8 10L12 6L16 10`. A `<polygon>` is the same with `Z`
     at the end.
   - `<rect x="3" y="3" width="18" height="18"/>` becomes `M3 3h18v18h-18Z`.
   - `<circle cx="12" cy="12" r="3"/>` becomes `M9 12a3 3 0 1 0 6 0a3 3 0 1 0-6 0`. An `<ellipse>` is the same
     with two radii.
4. Remove line breaks and tabs. Put a space in their place.
5. Write numbers like `1e-3` out in full (`0.001`). Remove a `+` before a number.
6. A shape with `fill` set to a colour, and not `none`, goes into `filled` by its place in `paths`.
7. Check the file (see the checklist).

### What is not supported

- `transform`, `<g>` groups, `<use>`, `<defs>`, `<symbol>`. Apply transforms in a drawing program first.
- Colours, gradients, opacity, line widths, dashes, masks and clip paths. The block decides the colour and the
  line width.
- Text (`<text>`), pictures (`<image>`), links, styles, scripts and fonts. An icon is only lines.
- A grid other than 24 by 24.

## Licence

Only send icons you may share. In the pull request you state:

> **Licence.** These icons are my own work, or they come from the source I name in `source` under the
> licence I name in `license`, and that licence lets them be shared and used in Open Orbital. I did not
> copy them from a company's logo, a product's icon or any material I may not share. The set holds no
> logo of a brand.

Write the same licence in `license` that the icons have. If the icons are your own work, you choose it. For
the repository, MIT is the simple choice.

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

- [ ] `format` is `openorbital.recipe`, `kind` is `icons`, `formatVersion` is `1`.
- [ ] `id` is lower-case, at most 64 characters, and does not start with `openorbital.`.
- [ ] `license` is filled in and true. `source` (if any) is an `https` link.
- [ ] `prefix` is short, lower-case, not reserved, and you will never change it.
- [ ] There are 1 to 2,000 icons. Each name is unique and you will never rename it.
- [ ] Each icon has 1 to 16 paths, with at most 1,200 values and 27 sub-paths in all.
- [ ] Every point stays between -96 and 96, also after relative moves add up. Each path starts with `M` or `m` and uses only the allowed characters.
- [ ] No exponents, no `+`, no tabs or line breaks in a path. Numbers stay between -96 and 96 (an arc's rotation: -360 to 360).
- [ ] Lines stay at least 1.5 units inside the 24 grid.
- [ ] `filled` names only paths that exist, each once.
- [ ] The file is valid against `Schemas/recipe-icons-1.schema.json`, and
      `OpenOrbital --validate-recipe <file>` says `ok`.
- [ ] No brand logos.
