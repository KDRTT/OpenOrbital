History: a working document from the development, kept for reference; it may be out of date.

# Stage B: how it is built

Status: **prepared 2026-12-13; waves 0 and 1 start when the menu-bar menu is committed** (the maintainer's decision:
before the device test of stage A is finished). The design is `docs/history/DESIGN-stage-B.md` (its section 9 lists the
steps B0–B13 with their tests); this file says in which order and by whom. Starts when stage A has passed the
maintainer's device test. Branch: `stageB-recipes`, from `stageA-registry`.

Already done in stage A (task A6): step **B1** (refusals quote at most 40 characters; the stricter text rule).

## Waves

One builder commits per worktree. Steps in one wave touch different files and run side by side in their own
worktrees, each branched from the wave's start and merged by the orchestrator when its tests are green. Every
wave ends with an independent review of anything that touches stored data, files on disk or a device.

| Wave | Steps | What | Needs a design? |
|---|---|---|---|
| 0 | B0 | The contract in the plan: approvals, folders, backup v1, kind `icons` v1, the widened `icon` pattern; the icon and layout schemas | no |
| 1 | B2 · B5 · B5a · B5b · B12 (fixture files) | The list of stored keys · the generic recipe module, so an added app's commands run · the layout validator · risky targets · the 0.1.0 upgrade fixtures | no |
| 2 | B3 → B4 · B9 · B10 | Folders, approvals and the folder scan, then the registry for added recipes · icon sets · the backup format | no |
| 3 | B6 | The review sheet's content as data (recipe or layout, file or proposal) | no (it is the data the design shows) |
| 4 | B7 · B8 · B11 | The review sheet and the General page · files arriving (double-click, drop, folder watch) · Export Everything, Import, automatic backups | **yes: the FigCraft designs** |
| 5 | B13, rest of B12 | `SECURITY.md`, the icons guide, the upgrade test | no |

Waves 0 to 3 need no screen and can be built before the designs exist. Wave 4 waits for them.

Also in stage B, from the device test of stage A: **contexts** (a screen per mode of an app), the model and the
settings only, with a developer command to set the context by hand (`docs/DESIGN-motion-stream.md`, "the app's
mode chooses the screen"). It joins wave 2 (model) and wave 4 (the Configure picker's second level).

## The FigCraft designs (before wave 4)

Made in a session started after 2026-12-13 (the FigCraft server's folder setting), with the skills `figcraft` and
`figcraft-design`, saved in the maintainer's FigCraft folder for Open Orbital. The brief is
`docs/history/DESIGN-stage-B.md`: sections 2 (the review sheet: rules, wording, mock-ups 1–5), 3 (managing recipes),
6.1 and 6.5–6.6 (backup and import), 11.1 (the proposal form, mock-ups 6–7), 11.3 (risky rows) and 11.4 (the
General page).

Screens to draw, each in light and dark, with every text layer named by its translation key
(`docs/history/DESIGN-languages.md`, "Pictures for translators"), and exported once more with Dutch text to check fit:

1. Review sheet: a harmless app recipe.
2. Review sheet: three sensitive points, one of them a risky row (paste and Return in Terminal).
3. Review sheet: an update of an installed recipe.
4. Review sheet: a refused file.
5. Review sheet: a device recipe (shown from stage D).
6. Review sheet: a proposal from an AI assistant, with its message box and the reply field.
7. Review sheet: a proposed screen, "Now" and "Proposed" side by side.
8. The General page: Recipes (built-in and added, switch, remove, a problem, one waiting for review), Backup,
   Start at Login; with the places for Language (stage C) and the MCP switch (stage E) shown empty.
9. The Import sheet: what a backup replaces, the groups for a partial import, the list of automatic backups.
10. The Configure picker with an app's modes as a second level.

The designs follow the existing token and component kit (`open-orbital.figcraft`, pages Tokens and Components) and
macOS's own sheet and form conventions. A UX review with the skill `ux-design-review` before the builder starts.

## Rules for every builder in stage B

Those of stage A (see `docs/history/PLAN-open-platform.md`): one validator for every way in; nothing of the user's
inside the app bundle; stored names never change and new ones are added on purpose; two build targets; no
private API; files added to commits by name; the hand-back and device-safety rules of `CLAUDE.md`.

## Boundary set by the maintainer (2026-12-13), lifted 2026-12-16

The boundary of 2026-12-13 (build to the end of stage C and stop) was lifted by the maintainer on 2026-12-16: stages
D, E, F and G are built, as far as they can be without the maintainer. Their state is in the status table in
`docs/history/PLAN-open-platform.md` ("Stages"). The store experiment still waits for a new instruction.
