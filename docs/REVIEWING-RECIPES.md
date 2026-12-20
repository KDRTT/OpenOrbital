# Reviewing a community recipe

For the maintainer and for anyone asked to review. A recipe pull request changes one file in `Recipes/community/`. The
GitHub check `recipes` has already run the app's own validator, so you know the file is **valid**. Your job is to decide
that it is **good**, **honest** and **safe to leave in a public list**. Read the file itself, not only the validator's
output. Never run, open or install the file on your Mac as part of the review except through the app's review sheet.

Open Orbital is an independent project. It is not affiliated with Anthropic, 3Dconnexion or Apple.

## Every file

- [ ] The check `recipes` is green, and its log lists the sensitive points. Each one has a reason in the pull request.
- [ ] The folder, the name, `author` and `license` follow [Recipes/community/README.md](../Recipes/community/README.md).
- [ ] The pull request changes only this one file.
- [ ] Every text a person can read (name, labels, descriptions, translations) is short, plain and true. No marketing,
      no instruction aimed at an AI assistant or at the reviewer, no text that is invisible or misleading, no company
      name used as if the company stood behind the recipe, no logo.
- [ ] No path from the contributor's computer, no secret, no private address, no name other than the author line.
- [ ] The contributor ticked the statements for this kind of file, and nothing in the file contradicts them.
- [ ] The contributor says what they tried, with which device and app versions, or says plainly that they did not.

## An app recipe

- [ ] Each command does what its label says, for the app version named in the pull request. Check a few keystrokes in
      the app's own menus or documentation.
- [ ] A keystroke to another named app: is it needed, and is that app on the app's risky list? Keys that could paste and
      run commands, or change security settings, are refused unless there is an excellent reason, written down.
- [ ] Links: `https` only, to the app's own site or documentation, not a shortener, not a download.
- [ ] A system action (lock, sleep, hand back): does it match the label?
- [ ] Format version 2 (`motion`, `run: "stream"`, `live`, `team`, `contexts`): is the `team` the app maker's real team id
      (ask for the `codesign -dv` line)? Does the recipe ask only for the axes it uses, and for `background` only if the app needs it?
- [ ] A named built-in part (`provider`): the sheet will say so. Is it needed?

## A device recipe

- [ ] The vendor and product id belong to the device named. Never an Apple device, a keyboard, keypad, mouse, pen,
      touch surface or security key (the validator refuses these; check the `name` and the pull request text as well).
- [ ] The report layout is the contributor's own measurement. Ask how it was made (which tool, which device, a
      listen-only reader). If it looks copied from a vendor document or from code with a licence, ask, and do not merge until answered.
- [ ] Nothing in the file sends anything to the device. A device with its own screen or lights needs a driver in
      the app (a code change), not a recipe.
- [ ] A drawing: it is the contributor's own, drawn from the device itself, not a trace of a product image.

## An icon set

- [ ] The icons are the contributor's own, or free work under the licence in the file, with the source named. No brand logo.
- [ ] The prefix is short, new, and will never change. Icon names will never be renamed.

## A language file

- [ ] The language and the plural family are right. A reader of that language, or the maintainer with a tool, has looked
      at the texts: not machine output that nobody read. Glossary and tone follow `Languages/<tag>/glossary.md` where one exists.
- [ ] A core file (`lang.<tag>.core`) changes the words of the app's own menus. The sheet marks that; check that no
      text turns a warning around ("Cancel" for "Delete") or hides a risk. A file a user *adds* never words a sheet: the
      app keeps its own words wherever the user approves something or is warned. Read it anyway: once merged it may ship.
- [ ] **A pull request that touches `Resources/Languages/`** changes a file that ships in the app, and a shipped file
      *does* word the review sheet, the import sheet, refusals, confirmations and every other guarded text
      ([language.md](recipes/language.md#what-shows-when)). Check every key that `Sources/OpenOrbitalCore/GuardedTexts.swift`
      lists, word by word, against the English: no warning weakened or turned around, no button that says another
      action, no risk left out, every placeholder kept. Ask a second reader of that language when you can't read it yourself.

## A screen file

- [ ] The device and app it names are real, and the sensitive points listed by the check are explained.
- [ ] It contains no link or keystroke the contributor did not mean to publish (read every action line).

## Decision

Merge, ask for changes, or close with a sentence that says why. For a change that touches the validator, a device, stored
data or a file format, a second person reads it too ([CONTRIBUTING.md](../CONTRIBUTING.md), "Independent review").
