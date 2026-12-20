# Recipes

A **recipe** is a small data file that tells Open Orbital something new. The file ends in
`.openorbital-recipe`. It is plain JSON text, one file per recipe.

With a recipe you can add your own app to Open Orbital: its commands and its ready-made blocks for the
keys and the screen of an input device. You do not build anything and you do not write code. You can
ask an AI assistant to write the file with you.

Open Orbital is an independent project. It is not affiliated with Anthropic, 3Dconnexion or Apple.

## The four kinds of recipe

Every recipe has a `kind`.

| Kind | What it describes | Schema | Guide | Does the app read it today? |
|---|---|---|---|---|
| `app` | An app: its commands and its blocks | `Schemas/recipe-app-1.schema.json`; version 2, for an app that speaks the motion stream: `Schemas/recipe-app-2.schema.json` | [app.md](app.md) | Yes. Built into the app, or added from a file after you approve it. |
| `device` | An input device and how to read it | `Schemas/recipe-device-1.schema.json` | [device.md](device.md) | Yes. Built into the app, or added from a file after you approve it. |
| `icons` | Extra icons for keys and blocks, used as `<prefix>.<name>` | `Schemas/recipe-icons-1.schema.json` | [icons.md](icons.md) | Yes. Added from a file after you approve it. |
| `language` | Translated texts: Open Orbital's own, or one recipe's | `Schemas/recipe-language-1.schema.json` | [language.md](language.md) | Yes. Built into the app, or added from a file after you approve it. |

## Other files

These files are not recipes, but the app checks them in the same strict way when they arrive.

| File | What it holds | Schema | Guide | Does the app read it today? |
|---|---|---|---|---|
| `.openorbital-layout` | One screen and the side keys of one device, for one app (a "screen file"); version 2: every screen of one app, its own and one per mode, in one file | `Schemas/layout-1.schema.json`; version 2: `Schemas/layout-2.schema.json` | [screen.md](screen.md) | Yes. Saved and opened from the Screen settings; a file from Finder or a drop shows the review sheet. |
| `.openorbital-backup` | Your settings, screens, built blocks and added recipes (Export Everything…) | `Schemas/backup-1.schema.json` | [backup.md](backup.md) | Yes. Export Everything…, Import…, automatic backups and Undo Import. The app writes it; you do not. |

Another guide, [mcp.md](mcp.md), is not a file format. It tells you how to start the helper that lets an AI
assistant read these formats, check a file and, when you allow it, propose a recipe for you to approve.

**Sending a recipe to the project.** A recipe, icon set, language file or screen file can be sent as a pull request. It
goes in [`Recipes/community/`](../../Recipes/community/README.md) once a person has read it
([the rules](../../CONTRIBUTING.md), [the reviewer's checklist](../REVIEWING-RECIPES.md)). Before you send it, check it:
`OpenOrbital --validate-recipe <file>` runs the same validator as the app and as the GitHub check, and holds a recipe
against the recipes that come with the app: one that would be set aside beside them (the same module, app, command id,
block kind, screen layer, settings key or device) is refused with the words the app's settings would show (code `set-aside`).

The exact rules for all of these are in `docs/history/PLAN-open-platform.md`: "Stage A contract" and "Stage B contract".

## Safety rules

A recipe may come from a stranger, so the rules are strict.

- **A recipe is data, never code.** It cannot run a script, a shell command or AppleScript. It cannot
  load code. It cannot read or write files. It cannot use the network.
- **A recipe can only choose from actions the app already has.** These are: one keystroke, a media
  key, opening an app or a link, a few system actions, and the commands of a part built into the app.
- **A keystroke is one shortcut, never typed text.**
- **Links are `https` only.** An app can also be opened by its bundle id.
- **The app checks every file in the same way**, however it arrives. A file that breaks a rule is
  refused with a sentence that says why. Unknown fields are ignored.
- **You approve every recipe.** The app shows what the recipe is and what it will do. The sensitive
  parts come first: keystrokes sent to another named app, links, and system actions. Keystrokes that can
  run commands, such as to a terminal, are shown in red above all the others. Nothing takes effect
  before you say yes. A file that only lands in the Recipes folder waits there and does nothing.
- **Text from a file is always quoted.** The sheet shows a name or a label from your file only inside
  quotes, after words of the app. A file cannot write a sentence on the sheet.

Anything that needs code, such as live data from an app, stays inside Open Orbital and is reviewed on
GitHub. A recipe can name such a part, but it cannot add one.

## Stable names

The names that files, settings and programs store are stable from the first public release and never change: device
names such as `spaceMouseEnterprise`, `spaceMouseWireless` and `cadMouseProWireless`; driver names (`tdx-enterprise`,
`tdx-cadmouse`, `tdx-receiver`); action forms (`media:playPause`, `system:lockMac`, `system:handBack`, …); the ids, modules
and command ids of the recipes that come with the app (`openorbital.claude`, `claude.newchat`, provider names `claude`,
`music`, `solidcraft`); the reserved block kinds `action` and `built`; the built-in icons' names (which have no prefix);
the stream's axes, tones and profiles; the refusal codes. Some of them carry a vendor's or an app's name: they stay all
the same, because renaming them would break what users have stored. The test `releasedIdentifiersNeverChange` lists the
identifiers and `refusalCodesNeverChange` the codes; a change to either is made only on purpose. The icon names are those
of `Resources/lucide-icons.json`.

## Where the schema is

Each kind and format version has a JSON Schema in the `Schemas/` folder of the repository (see the tables
above). An editor or a script can use it to check a file. The schema checks the shape of the file. The app
also checks rules a schema cannot express; each schema lists them in its top-level `description`, and the
guide of that kind explains them.

Each guide starts with a complete example. That example has the same content as a file in
`Tests/Fixtures/recipes/`, and a test checks that the app accepts it. So a guide cannot drift from what the app
accepts. The files are `app-1-robotarm` (and `app-2-robotarm` for format version 2), `device-1-sixkeys`, `icons-1-example`, `layout-1-example` (and `layout-2-example` for format version 2) and
`backup-1-small`. Fuller examples are `backup-1-example` and `layout-1-xcode`.
