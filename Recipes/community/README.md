# Reviewed community recipes

Files that other people made and the maintainer read before merging them. One file, one recipe. This folder is **not** part
of the app: nothing here loads by itself. A user downloads a file and adds it, and the app shows what it does and asks
for approval first ([docs/recipes/README.md](../../docs/recipes/README.md)). The recipes that ship inside the app are
in `Resources/Recipes/` and `Resources/Languages/`; only the maintainer changes those.

Open Orbital is an independent project. It is not affiliated with Anthropic, 3Dconnexion or Apple.

## What "reviewed" means, and what it does not

A file is here because (1) the app's own validator accepted it, (2) a person read it, with the checklist in
[docs/REVIEWING-RECIPES.md](../../docs/REVIEWING-RECIPES.md), and (3) the contributor made the statements below. It does **not**
mean the maintainer tried it on every device or every version of the other app, and there is no signature: the review
sheet in the app stays the trust step. If a recipe turns out to be wrong, it is changed or removed by a new pull request.

## Folders and names

| Folder | Kind | File name |
|---|---|---|
| `apps/` | `app` (format version 1, or 2 for an app that uses the motion stream) | `<id>.openorbital-recipe` |
| `devices/` | `device` | `<id>.openorbital-recipe` |
| `icons/` | `icons` | `<id>.openorbital-recipe` |
| `languages/` | `language` | the id without `lang.`, for example `fr.core.openorbital-recipe` for the id `lang.fr.core` |
| `layouts/` | a screen file (`.openorbital-layout`) | `<short-name>.openorbital-layout` |

- Use only lower-case letters, digits, dots and hyphens in a file name. The check refuses anything else.
- The file name is the recipe's `id`. The id never starts with `openorbital.` (the app refuses that from anyone but the
  maintainer), and it names something you control: a reverse domain you own, or `<your-handle>.<thing>`.
- One pull request adds or changes one recipe. Do not rename a file or change an id later: users' settings refer to them.
- Only these files are allowed here (and this README). Pictures, scripts and notes go nowhere in this folder.
- A translation of the app's own texts is a file in `languages/` (the maintainer moves an approved one into
  `Resources/Languages/` when it ships). A translation that only belongs to your own recipe is better placed inside it,
  in `translations` ([language.md](../../docs/recipes/language.md)).

## Licence and author

Every recipe file has `"author"` (the name or handle you want to be known by; it becomes public) and `"license"`. The
licence is `MIT` unless your file is built on someone else's free work. Then use that work's licence, and only one of
`ISC`, `CC0-1.0`, `Apache-2.0`, `BSD-2-Clause` or `BSD-3-Clause`, and name the source in the pull request. The check
refuses another value. A screen file has no such fields: the pull request template carries the statement.
By opening the pull request you send the file under that licence ([LICENSE](../../LICENSE)).

## The contributor's statements

You tick these in the pull request. Each is a promise. The same list is in [CONTRIBUTING.md](../../CONTRIBUTING.md).

1. **I have the right to send it**, under the licence in the file.
2. **Device recipe: my own measurements.** The key map and the report layout come from my own measurements on my own
   device, with tools I may use. Not from a header marked "confidential", a driver file, a private specification, a
   manual under a licence that forbids it, or code I may not copy.
3. **Drawings and icons: my own work.** I did not trace a vendor's picture, photo or product image, and I did not copy
   a brand's logo. If I started from this repository's illustrations or from free icons, I say which, and the licence fits.
4. **App recipe: no copied material.** The labels and icon names are mine or free to use. I name the other app only to
   say what the recipe is for. No logo, and nothing that suggests the recipe comes from, or is approved by, the company.
5. **Language file: my own translation**, or one I may share under the licence in the file. I did not paste a
   machine translation I did not read.
6. **No personal data.** No path from my computer, no name other than the author line, no secret, no address that is private.
7. **I checked it.** `OpenOrbital --validate-recipe` says `ok`, and I tried it on my own Mac, or I say that I could not.

## What a pull request must not do

Touch anything outside this folder in the same pull request (a recipe for a built-in app, a change to the validator,
an edit of another person's recipe). Those are separate changes with their own review.
