# Upgrade fixture: Open Orbital 0.1.0

What an installation of release 0.1.0 (commit `aa24a8f`, 2026-11-09; no git tag) had stored for its user. The test
`UpgradeFixtureTests.upgradeFrom010KeepsEverything` starts today's code on it and checks that nothing is lost.

Written **by hand from the released code**, not captured from a Mac. Every value is invented; none comes from a real
installation.

| File | What it is |
|---|---|
| `defaults.plist` | The defaults domain `com.kdrtt.openorbital`, as XML. Exactly the six keys 0.1.0 could write, each with a value that is **not** its default, so a lost value shows. |
| `Application Support/OpenOrbital/shortcuts.json` | The one file under `~/Library/Application Support/OpenOrbital/` that 0.1.0 **read**: the user's overrides of Claude's shortcuts (`ShortcutMap.overridesURL`). One override. |
| `expected.json` | What the new build must show after starting on these files: the six settings, the shortcut, the keys the start may add (`layout.migrated`), no stored layouts, the Claude screen without chats, no added recipes, no problems. |

There is no `Recipes/` or `Approved/` folder: 0.1.0 had none, and the test checks that a missing folder is fine.

## How it was made

From `git show aa24a8f:<path>`:

- `Sources/OpenOrbitalKit/AppSettings.swift`: the only writer of the defaults. Its keys and types: `mode` (string,
  `official` | `own`, default `official`), `scrollInverted` (bool, default false), `usageWindow` (string, `fiveHour` |
  `weekly`, default `fiveHour`), `setupShown` (bool, default false), `ledAttention` (bool, default true), `showSessions`
  (bool, default true). `StandaloneController.invertKey` is the same `scrollInverted`.
- `git grep forKey aa24a8f -- Sources`: no other key is written. `OwnRoute` reads `debugKeys` (a developer switch
  set by hand); nothing writes it, so it is not in the fixture.
- `Sources/OpenOrbitalKit/KeyShortcut.swift`: `ShortcutMap.load(overridesAt:)` reads `shortcuts.json`, a JSON object of
  command id → shortcut text. The override here changes `claude.newchat` (a real 0.1.0 command, default `cmd+n`) to
  `cmd+shift+o`.

Not included, because 0.1.0 wrote them but never read them back as settings: `attention.sh`, `statusline.sh` (rewritten
by the app), `attention.log`, `keys.log`, `usage.json` (written by the status-line script), `cover.tmp` (a cover
picture) and `icon-experiment/` (only with `CSM_ICON_EXPERIMENT=1`). Claude Code's hooks and status line live in
`~/.claude/`, which is not the app's.

Values chosen: `mode` = `own`, `scrollInverted` = true, `usageWindow` = `weekly`, `setupShown` = true,
`ledAttention` = false, `showSessions` = false.

To confirm by hand once: install the 0.1.0 DMG in a fresh macOS user account, change each setting in the menu, quit,
and compare `defaults export com.kdrtt.openorbital -` with `defaults.plist` (key names and types; AppKit's own `NS…`
keys are not settings). For a later release, see `scripts/dev/capture-upgrade-fixture.py`.
