# The backup file

A backup file holds your Open Orbital settings, the recipes you added and your changes to Claude's
shortcuts, in one file. It ends in `.openorbital-backup`. It is plain JSON text.

**This format is for the app to write.** You can open a backup in a text editor to see what is in it. You
should not write one by hand: the app checks a backup as strictly as a recipe, and a small mistake refuses the
whole file. If you want to share a screen or an app, use a [screen file](screen.md) or an
[app recipe](app.md) instead.

The schema is `Schemas/backup-1.schema.json`. Read [README.md](README.md) for the safety rules. A backup
is a file that can come from a stranger, so it follows them.

## A small example

```json
{
  "format": "openorbital.backup",
  "formatVersion": 1,
  "created": "2026-12-13T14:05:22Z",
  "reason": "export",
  "app": { "version": "0.2.0", "build": "3" },
  "formats": { "backup": 1, "recipe": 1, "layout": 1, "settings": 1 },
  "settings": {
    "scrollInverted": true,
    "bridgeSpeed": 1.5
  },
  "recipes": []
}
```

The same file is `Tests/Fixtures/recipes/backup-1-small.openorbital-backup`. A fuller one, with screens,
a built block, an app recipe and an icon set, is `backup-1-example.openorbital-backup`.

## What is in a backup

| Field | What |
|---|---|
| `format`, `formatVersion` | `"openorbital.backup"` and `1`. A newer number is refused: "This backup was made by a newer Open Orbital. Update Open Orbital to import it." |
| `created`, `reason` | When (UTC) and why: `export`, `beforeImport`, `beforeConversion`, `beforeRemove` or `beforeUpdate`. |
| `app` | The version and build of the app that wrote it. Shown to the user only. |
| `formats` | The newest version of the backup, recipe, layout and settings formats that the writer knew. |
| `settings` | Your settings: only keys from the app's own list of stored settings, at most 5,000. Screens, key assignments, built blocks, special actions, focus modes, the axes of each device. |
| `recipes` | The recipes you added (apps and icon sets), at most 64. Each is the recipe file's **exact text**, its SHA-256 hash and the date you approved it. |
| `files` | Optional. One name only: `shortcuts.json`, your changes to Claude's shortcuts (at most 64 KB). |

The file is at most 32 MB and nested at most 32 levels deep. No object may name a key twice (code `duplicate-key`). Unknown fields are
ignored.

## What is never in a backup

- **Your approvals** (`recipes.approved`). A backup carries recipes, not the permission to run them.
- The built-in recipes, and scripts, logs and files of other programs (Claude Code's files, 3DxWare's files).
- Window state and other interface settings, the setup guide's state, debug switches, and the list of the
  app's own automatic backups.
- The switch for the AI assistant helper. A backup can never turn it on.
- Any secret. Open Orbital reads nothing from the Keychain and keeps no account, so there is none to save.

What you typed is in it, as you typed it: a link on a key, a label, an app that you excluded. Look before you
send a backup to someone.

## What an import does

**Import…** reads the file off the main thread, checks it, and shows a sheet with one tick box per group in
the file. Nothing changes until you press **Import**. Before it writes anything, the app makes an automatic
backup of the current state. If that backup cannot be made, nothing is imported.

A file is refused whole when: it is too big or too deep, not UTF-8 or not JSON, names a key twice, comes from a
newer backup format, or holds a recipe that the recipe checks refuse, that has a hash that does not fit its
text, or that has an id other than the id inside the recipe. A part this version cannot use (a newer recipe, a
setting it does not know) is left out and counted on the sheet, and the rest imports.

| Group | On import |
|---|---|
| **General settings** | The settings the backup has replace yours. A setting the backup lacks stays as it is. The list of switched-off recipes is never changed by an import from a file. |
| **Each device** | The same, for that device's settings, screens, key assignments, focus modes and special actions. |
| **Blocks you built** | Merged into your library. A block can come in under a new id, and the sheet says which. |
| **Each recipe** | One tick each. A recipe is **not approved by the import**. It goes to the review sheet, one after another ("1 of 3"), and is added only when you press Add Recipe on its own sheet. |
| **Claude shortcuts** | The file `shortcuts.json` is replaced. |

An import never removes a setting because the backup does not have it. Every screen in a backup is checked
as a screen file would be, and the sheet shows the same sensitive points and red rows, because a backup can put
keystrokes, links and system actions on your keys. With any such point there is no default button.

## Undo and automatic backups

- **Undo Import** puts back only what that import wrote, from a record the app made at the time: the settings and the shortcuts file that import wrote, and nothing else.
  It works after a restart, as long as the record is there.
- The app makes an automatic backup before every import, before a stored format is converted, before you remove
  a recipe and before you update one. They are in `~/Library/Application Support/OpenOrbital/Backups/`, named
  like `2026-12-13 14.05.22 before import.openorbital-backup`, and the app keeps the ten newest.
- **Automatic Backups…** lists them, and **Restore…** opens one on the same import sheet. A restore also
  restores the list of switched-off recipes. It is the only way that list comes back from a file.
- Only backups that the app **recorded** are its own. A file you put in that folder is ignored: it is not listed,
  not counted, not deleted and not restorable. Backups that you saved with Export Everything… somewhere else are
  never touched.
- An older Open Orbital that finds settings saved by a newer one reads what it can and writes nothing, and says so.

## Versions

`formatVersion` says which version of the backup format a file is written in (and `formats` the version of each part). The rule for every
released version (maintainer's decision, 2026-12-20):

- **An optional field may be added within a released version** only if an older Open Orbital ignores it without harm:
  the file still loads there and does what it did, only without the new part.
- **Anything else gets a new version number**: a field that changes what a file does, a new required field, a rule that
  refuses files an older version accepted, a field whose meaning changes. An older Open Orbital refuses such a file with
  "update Open Orbital", and the newer one keeps reading the older version as it was.
- A field is never renamed, never removed from a released version, and never given a new meaning.

`tile.pulse` on a built block set the rule: it was added to screen files of both versions in December 2026, because an
older Open Orbital simply draws the tile without the pulse.

## Checklist for a reader

- [ ] `format` is `openorbital.backup` and `formatVersion` is `1`.
- [ ] Every recipe's `sha256` is the SHA-256 of its `text`, and its `id` is the id inside the text.
- [ ] You know that an import never approves a recipe, and never removes a setting.
- [ ] You looked at what you typed in it before you shared it.
