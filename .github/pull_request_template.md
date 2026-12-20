## What this changes and why

<!-- Short and plain. One change per pull request. -->

## Kind of change

- [ ] An **app** recipe (`Recipes/community/apps/`, format version 1 or 2)
- [ ] A **device** recipe (`Recipes/community/devices/`)
- [ ] An **icon set** (`Recipes/community/icons/`)
- [ ] A **language** file (`Recipes/community/languages/`)
- [ ] A **screen file** (`Recipes/community/layouts/`)
- [ ] Code or tests
- [ ] Documentation

A recipe pull request changes **one file in one of those folders and nothing else**.

## For every change

- [ ] I read [CONTRIBUTING.md](../CONTRIBUTING.md) and the [code of conduct](../CODE_OF_CONDUCT.md).
- [ ] The file or change has no path from my computer, no secret and no personal data.
- [ ] I send this under the licence in the file (MIT unless I say otherwise) and I have the right to do so.

## If this is a recipe or screen file

- [ ] `OpenOrbital --validate-recipe <file>` says `ok`. I pasted its output below. (It checks screen files too.)
- [ ] I explained every sensitive point it listed (keystrokes to another app, links, system actions).
- [ ] The file is named after its id as in [Recipes/community/README.md](../Recipes/community/README.md), and the id does not start with `openorbital.`.
- [ ] The file has my `author` and a `license` (MIT, or the licence of the free work it is built on, named below).
- [ ] **Device recipe:** the key map and the report layout are my own measurements on my own device. They do not come from any vendor's confidential material.
- [ ] **Drawing or icons:** my own work. I did not trace a vendor's picture, photo or product image, and I did not copy a brand's logo.
- [ ] **App recipe:** the labels and icon names are mine or free to use. I use no logo and suggest no endorsement. For format version 2, the `team` is the app maker's real team id.
- [ ] **Language file:** my own translation, read by me, not pasted machine output.
- [ ] I tried it myself (say what, with which device and app version, below), or I say that I could not.

## If this is code

- [ ] `scripts/test.sh` is green, and the commit has no fewer tests than before.
- [ ] I did not rename a stored identifier (command id, block kind, setting name).
- [ ] If it touches **a device, stored data or a file format**, I say so here so that a second person reviews it: ...
- [ ] I did not add private API, a file outside the app's own folders, or a 3Dconnexion header outside `Sources/TDxNavlib/`.
- [ ] I did not copy code from another project without checking its licence.

## What I tested

<!-- Device, macOS version, app version; or "not tested on a device". -->

## Validator output (recipes and screen files)

```text

```
