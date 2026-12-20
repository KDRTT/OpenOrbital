# Upgrade fixture: Open Orbital 0.9.0

What an installation of release 0.9.0 (the first public release, a public beta, 2026-12-20) stores for its user. The test
`UpgradeFixtureTests.upgradeFrom090KeepsEverything` starts today's code on it, loads the added recipes from their
folders as the app does, and checks that every value reads back as `expected.json` says and that nothing is rewritten.

Written **by hand from the 0.9.0 code**, not captured in a fresh user account (the maintainer chose this on 2026-12-20).
The values are invented, with non-default settings so a lost value shows. The settings were produced by 0.9.0's own
writers (`AppSettings`, `LayoutStore`, `DevicePairs`, `BridgeAxes`, `StreamAxes`) on a scratch domain, then the plist
was read through, so every key is one `StoredKeys.swift` lists and has its type. Nothing real is in it: apps are
`com.example.*` (besides the built-in Claude and SolidCraft ids), the approved program is `/usr/local/bin/python3` with
a made-up code hash, the dates are made up.

| File | What it is |
|---|---|
| `defaults.plist` | The domain `com.kdrtt.openorbital`: the plain settings (mode own, weekly usage window, language `nl`, bridge speed 1.5, the port off), per-app caps (`device.<d>.app.<bundle>.capSpeed`, `.scrollInverted`) on the Enterprise and an added device, special-action pairs and their per-app overrides (Enterprise and the added six-key device), SolidCraft's per-app axis table, a stream axis table for an app, a stream approval and a background setting, a stored screen for an app's mode (`layout.<device>.<bundle>@<context>`), the pinned blocks and V-key choices, focus settings, `recipes.approved` for three recipes, and the remembered places `ui.appsPage` and `ui.appTab.<device>` (window state: kept, never a setting). |
| `Application Support/OpenOrbital/Recipes/` and `Approved/` | The same three recipes in both: an app recipe (`com.example.robotarm-recipe`), an icon set (`com.example.cad-icons`) and a device recipe (`com.example.sixkeys`). Their SHA-256 are in `recipes.approved`. |
| `expected.json` | What the new build must read from these files: the settings, the caps, the pairs, the axis tables, the approvals, the stored mode screen, the focus, the remembered places, the three added recipes, no problems, and no key added by the start. |

The recipe files are copies of `Tests/Fixtures/recipes/app-1-robotarm`, `icons-1-example` and `device-1-sixkeys`; this
folder keeps its own copies so a later change of those test files never changes what 0.9.0 stored.

For a later release capture the fixture in a fresh macOS user account with `scripts/dev/capture-upgrade-fixture.py`.
