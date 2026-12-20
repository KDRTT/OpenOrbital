# Contributing

Thank you for helping. Bug reports, ideas, recipes and code are all welcome.

Open Orbital is an independent project. It is not affiliated with, endorsed by or sponsored by Anthropic,
3Dconnexion or Apple. Please read [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) before you take part.
To report a security problem, do not open an issue: read [SECURITY.md](SECURITY.md).

## Three ways to contribute, easiest first

| Way | What you do | Build needed? | Status |
|---|---|---|---|
| **A recipe** | Send one file that tells the app about an app, a device or a set of icons; or a screen file | No | Works. The app reads these files, shows a review sheet and asks for approval. |
| **A translation** | Translate the app's text into a language, as one file | No | Works. A language file is a recipe of the kind `language`. |
| **Code** | Change the app | Yes (Swift 6.3, macOS 13+) | Works. |

Not sure where to start? Open an issue with one of the templates (app, device, icons, language, screen file) and say what you
want to do. Nobody will mind if you ask first.

**Questions and bugs** go to [GitHub Issues](https://github.com/KDRTT/OpenOrbital/issues); Discussions are not used.
Community: [Discord](https://discord.gg/8VnjCmJ9xg).

## Contributing a recipe

A **recipe** is one plain-text file (JSON) that ends in `.openorbital-recipe`. It is data, never code.
Read [docs/recipes/README.md](docs/recipes/README.md) first. Then use the guide for your kind:
[app](docs/recipes/app.md) (format version 1; version 2 is for an app that speaks the motion stream),
[device](docs/recipes/device.md), [icon set](docs/recipes/icons.md), [language](docs/recipes/language.md) or
[screen file](docs/recipes/screen.md). You can write the file with an AI assistant (see [docs/recipes/mcp.md](docs/recipes/mcp.md)). You are still the author, and you must be able
to say that every statement below is true.

### Translations

A translation is a recipe of the kind `language`: one file per language and per thing translated, with no build.
[docs/recipes/language.md](docs/recipes/language.md) shows how, and `OpenOrbital --validate-recipe` checks it. For the
app's own texts the id is `lang.<language>.core`; for one recipe's texts it is `lang.<language>.<recipe id>`. Put the file
in `Recipes/community/languages/`. When a translation is complete and read by a person who speaks the language, the
maintainer moves it into `Resources/Languages/` so that it ships with the app.

### Where the file goes

| Folder | What lives there |
|---|---|
| `Resources/Recipes/`, `Resources/Languages/` | The recipes and translations that ship **inside the app** (ids start with `openorbital.`, or `lang.<tag>.core` and the translations of the built-in recipes). Only the maintainer changes these. Do not send a pull request here for a new recipe. |
| `Recipes/community/apps/` | App recipes (format version 1 or 2) |
| `Recipes/community/devices/` | Device recipes |
| `Recipes/community/icons/` | Icon sets |
| `Recipes/community/languages/` | Language files (a translation of Open Orbital, or of one recipe) |
| `Recipes/community/layouts/` | Screen files (`.openorbital-layout`) |

The folders, the file names, the licence and what "reviewed" means are in
[Recipes/community/README.md](Recipes/community/README.md). In short: the file is named after its recipe id
(`<id>.openorbital-recipe`; a language file after its id without `lang.`), the id does not start with `openorbital.`,
the file has an `author` and a `license` (`MIT` unless it is built on someone else's free work), and one pull request adds
or changes one file and nothing else.

A recipe in `Recipes/community/` is **not** part of the app. A user downloads the file and adds it to
Open Orbital, and the app shows what the recipe will do and asks for approval first.

### Check the file before you send it

Build the app once, then check your file with the app's own validator. This is the same code the app uses
for a recipe from a stranger:

```bash
swift build --product OpenOrbital
.build/debug/OpenOrbital --validate-recipe Recipes/community/apps/my-recipe.openorbital-recipe
```

It checks recipes of every kind and screen files (`.openorbital-layout`; it checks a screen file for the device the file names).
It prints one line per file and exits with 0 (all ok), 1 (a file is refused) or 2 (a usage error or a file
that cannot be read). For a valid file it also lists the **sensitive points**: keystrokes sent to another
named app, links, and system actions. For a refused file it prints the error code, the field path and a
sentence that says why. The command reads only the files you give it. It opens no device and shows no window.

A GitHub check (`.github/workflows/recipes.yml`, with `scripts/ci/validate-changed-recipes.sh`) runs the same command on
every changed file in `Recipes/community/` and `Resources/Languages/` in your pull request. It also checks the folder, the
file name, the `author` and the `license`. It runs the **base branch's** checker, with read-only permission and no
secrets, and only reads your files as data. It never runs or builds anything from your pull request. The check says only
that the file is **valid**. It does not say that the file is **good**. A person does that.

### What a reviewer looks at

The full checklist, per kind of file, is [docs/REVIEWING-RECIPES.md](docs/REVIEWING-RECIPES.md). The main points:

- The validator says `ok`.
- Every sensitive point. A keystroke sent to Terminal, a link to a site, a system action: each needs a clear
  reason in the pull request. Keys that could paste and run commands, or change security settings, are
  refused unless there is an excellent reason.
- The commands do what their labels say, for the app version you name.
- Labels are short and honest. No marketing text, no hidden meaning, no text meant to trick the user or an
  AI assistant that reads it.
- The ids follow the rules (own module prefix, no clash with a built-in recipe).
- For a device: the statements below, the ids, and that the interface is not a keyboard, keypad or mouse.
- For a drawing or an icon set: that it is yours (see below).
- For a language file: that a person who reads the language has looked at it.
- A recipe pull request touches one file and nothing else.

### What a recipe can never do

A recipe is **data, never code**. It cannot run a script, a shell command or AppleScript. It cannot load
code, read or write a file, or use the network. It can only choose from actions the app already has: one
keystroke (never typed text), a media key, opening an app or an `https` link, a few system actions, and the
commands of a part built into the app. A device recipe only describes how to **read** a device. It can never
send anything to it.

### What gets a recipe refused

- A file the validator refuses.
- Anything that needs code. Live data from an app, writing to a device (a screen, lights), pointer devices:
  these are code contributions, reviewed like any code.
- A device recipe for a keyboard, keypad, mouse, pen, touch surface or security key, or for any Apple device.
- Keys that together run commands in a terminal or another risky app, without a very good reason.
- Text or names that suggest the recipe comes from, or is endorsed by, a company that has not said so.
- Vendor material (see the statements).
- A recipe that is a copy of someone else's work without their permission.

### Your statements

In the pull request template you tick these boxes. Each one is a promise. Do not tick one that is not true.

1. **Licence.** I send this recipe under the licence in its `license` field, which is `MIT` (the repository's
   licence, [LICENSE](LICENSE)) unless my file is built on someone else's free work and says so, and I have the right
   to do so. The `author` field is the name or handle I want to be known by; it becomes public.
2. **For a device recipe: my own measurements.** The key map and the report layout come from my own
   measurements on my own device. I did not take them from any vendor's confidential material: not a header
   marked "confidential", not driver files, not a private specification, not code from another project
   that I may not copy.
3. **For a drawing or an icon set: my own work.** It is my own work. I did not trace it from a vendor's picture,
   photo or product image, and I did not copy a brand's logo. I may use the repository's own illustrations or
   free icons as a start, and I say so and name their licence.
4. **For an app recipe: no copied material.** The labels and icon names are mine or are free to use. I name the
   app only to say what the recipe is for. I do not use logos.
5. **I checked it.** `OpenOrbital --validate-recipe` says `ok`, and I tried the recipe on my own Mac if I could.
   I say in the pull request what I tested, and with which device and app version.
6. **For a language file: my own translation.** I read it myself. I did not paste machine output that nobody read.
7. **No personal data.** The file holds no path from my computer, no name other than the author line I
   chose, and no secret.

## Contributing code

### Build and test

```bash
scripts/install-git-hooks.sh     # once per clone: installs the commit gate
scripts/test.sh                  # the tests (Swift Testing). Must be green.
scripts/test.sh --release        # the same in the release configuration (before a release)
swift build --product OpenOrbital   # a debug build, without starting the app
```

You need Swift 6.3 / Xcode 26.4 or later, and macOS 13 or later. `scripts/toolchain.sh` falls back to the Command Line Tools when the
Xcode licence is not accepted.

**Without the 3Dconnexion driver.** The app links 3Dconnexion's framework, which only the driver installs. On a Mac
without the driver the build **fails**, on purpose: that is the safe default, so a release can never be built without
the real bridge by accident. If you have no driver, ask for the stub bridge yourself, with one command:

```bash
OPENORBITAL_NO_NAVLIB=1 scripts/test.sh
```

The variable must be exactly `1` (any other value is a real build). The commit hook runs `scripts/test.sh` in your
shell's environment, so it inherits `OPENORBITAL_NO_NAVLIB=1` when you export it there (`export OPENORBITAL_NO_NAVLIB=1`). 3DxWare mode does not work in a stub build, and
`scripts/build.sh` refuses to make an app from one unless you set `ALLOW_STUB=1`. After you install or remove the
driver, or change the variable, delete `.build` before you build again.

### Building without the maintainer's certificate

`scripts/build.sh` signs with the first Apple Development certificate in your keychain and falls back to ad-hoc signing. To
choose, set `SIGN_IDENTITY=-` (ad-hoc: it needs no certificate at all). Without the 3Dconnexion driver add the stub switches:

```bash
OPENORBITAL_NO_NAVLIB=1 ALLOW_STUB=1 SIGN_IDENTITY=- scripts/build.sh    # builds build/OpenOrbital.app
```

Such a build runs on your own Mac, but it is not a release: it is not notarised (macOS asks before it opens it), an ad-hoc
signature changes with every build (so Accessibility must be allowed again each time), and the stub bridge cannot open a
3DxWare session, so **3DxWare mode does not work**. Own screen mode, the settings, recipes, languages and the helper for AI
assistants do not need the driver. Only the maintainer's signed, notarised DMG (`scripts/make-dmg.sh`) is a release.

**Debugging.** `CSM_DEBUG=1 scripts/run.sh` writes device diagnostics to the terminal and lets `OpenOrbital --set-context`
reach the running app. The other developer switches (`CSM_FAKE_USAGE`, `CSM_FAKE_SESSIONS`, `CSM_HOLD_ALWAYS`,
`CSM_ICON_EXPERIMENT`) exist in debug builds only (`swift build`, `scripts/run.sh`), not in a release build.

`scripts/run.sh` builds and runs the app, and `scripts/install.sh` installs it. Both start the app, which
quits and restarts the 3Dconnexion helper while own mode runs. Read them first.

### The commit gate

A commit that touches `Sources/`, `Tests/`, `scripts/` or `Package.swift` runs `scripts/test.sh`. The commit is
refused when a test fails, or when it has **fewer** `@Test` cases than the last commit. If you remove tests on
purpose, say why in the message and commit with `ALLOW_FEWER_TESTS=1`. Do not skip the hook.

### The rules that matter most

The full list is in [CLAUDE.md](CLAUDE.md). Read it. These are the rules most often broken:

- **Stable identifiers.** Command ids, block kinds, the action set id and stored setting names are saved in
  users' files. Never rename one. Add a new one. The test `releasedIdentifiersNeverChange` guards the ids.
- **One validator for every way in.** A recipe, a layout or a backup passes the same checks, whether it comes
  from a file, from a folder, from the MCP server or from the app's own bundle. Do not add a second reader.
- **Device safety.** Never claim USB interface 1. Never reset a device. Seize a device only while own mode runs,
  and release it on every exit path. Try a new write command on a spare device first. The hand-back of the
  3Dconnexion helper must always work.
- **No private API.** If a feature needs one, or a file outside the app's own folders, or another process, say
  so in the pull request. The plan keeps a table of such parts (`docs/history/PLAN-open-platform.md`, "Two build targets").
- **Two build targets.** One codebase is built two ways: the full build and a possible sandboxed store build.
  Parts the store build cannot have stay behind a switch. Do not make other code depend on them.
- **Only `Sources/TDxNavlib/` includes 3Dconnexion headers.** Never bundle 3Dconnexion frameworks, never copy their
  files, and never use the Client API's `ConnexionClientCmdExport.h`.
- **Never copy code** from other SpaceMouse-display projects, space-elevator or PySpaceMouse. Protocol facts are re-implemented from our own observation of the device.
- **Never block the main thread on another app.** Accessibility and AppleScript calls run on a background queue
  with a timeout.
- **No AI features on GitHub** (Copilot review, AI scanning, autofix). No secrets, no tokens, no personal paths.

### Independent review

A change that touches **a device, stored data or a file format** gets a second, independent review before it is
merged. The reviewer is not the author. The reviewer reads the code and does not take the author's word for it.
Say in the pull request which of the three your change touches.

### Testing on the real device

Tests cannot replace a device. The maintainer tests every release on a real SpaceMouse Enterprise before it is
published. If your change affects what a device does, say which device you tried, with which macOS version, and
whether the 3DxWare driver was installed.

### Pull requests

Keep a change small and focused. Explain **why** in the description. Add or change tests. Do not commit personal
paths, secrets or build output. Add a line to `CHANGELOG.md` only if the maintainer asks you to.

## Licence of contributions

This project is licensed under the [MIT License](LICENSE). By sending a pull request you agree that your
contribution is licensed under the same terms.

## Hardware

Development and testing so far used a SpaceMouse Enterprise, a SpaceMouse Wireless (through its USB Universal
Receiver) and a CadMouse Pro Wireless (Bluetooth) on macOS, with and without the 3DxWare driver. If you test
with another device, say which one in your pull request or issue.
