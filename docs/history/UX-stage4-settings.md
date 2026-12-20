History: a working document from the development, kept for reference; it may be out of date.

# UX review: stage 4 settings (Configure picker and layout builder)

Method: the `ux-design-review` skill, light mode, run before building (2026-12-13). Reviewer: a fresh-context
agent given only the frames, the plan, `CLAUDE.md`, today's settings code and the six user tasks below; the builder
then checked each finding against the model and the running app's facts and wrote the decisions. Reviewed:
FigCraft renders `png/settings/` in the maintainer's FigCraft folder (outside this repo): 01 Apps, 02 App behaviour, 03 Screen keys mixed apps,
04 Choose an action, 05 Side keys per app, 06 New app empty, 10 Special actions — all dark, about 700 pt wide.
Not visible in any frame: light mode, the pane's 620 pt, errors, 3DxWare mode, device absent, long names.

## Tasks walked

1. Give Xcode (no module) its own screen: add Xcode, put Build (⌘B) and Run (⌘R) on two display keys.
2. Stop Claude pulling the device to itself: "only when I choose it"; attention snap on and off.
3. Put Music's Play/Pause on key 11 in every app (pinned), then take it off again.
4. Change Esc in Claude only; later go back to the Any Application setting.
5. Remove Xcode's layout.
6. Add Hold Ctrl then Esc → Mute; turn the default Fit + Lock off.

## State matrix

Same on every screen:

| State | What it shows (as built) |
|---|---|
| Loading | Nothing is slow: settings are local. App names and icons come from Launch Services (fast, main thread is fine: no other app is asked). |
| 3DxWare mode | Banner on Apps, Keys, Screen and Special: "3DxWare runs the keys right now. These settings are saved and work in Own Screen mode." Controls stay enabled (you can prepare). |
| App not running | Today's banner "Open Orbital is not running. Changes take effect when it starts." with Launch. |
| Device absent | Header says "Not connected"; everything stays editable (layouts are data). |
| Light / dark | System colours and materials only; selection is accent colour plus a thicker outline (not colour only). |
| Pane (620) vs window (≥ 680) | One shared view; the screen grid and the side-key drawing have fixed minimum widths that fit 620; the Configure row is one line (picker left, nothing on the right: the device is chosen in the header above). |

Per screen:

| Screen | Empty | One / many | Error | App not installed | Long names |
|---|---|---|---|---|---|
| 01 Apps | Built-in apps (Claude, Music, SolidCraft) are always listed, so the list is never empty; under them "Add Application…". | Rows scroll inside the form. | Add: a non-app or an app without bundle id: the panel only offers `.app`; an app already listed is selected instead of added twice. | Row shows the bundle id's last part and "Not installed"; it stays so it can be removed. | Name truncates (tail), badges never wrap. |
| 02 App behaviour | n/a | Module apps and plain apps show the same rows; "Blink and pulse" only for Claude. | Remove asks first (alert with Cancel). | Title from the stored id, subtitle "Not installed". | Title truncates. |
| 03 Screen | Empty keys drawn dashed with "+"; caption "Empty keys do nothing and show nothing." | Pinned keys show a pin. | A key covered by a bigger block says which block, and that choosing an action replaces the whole block. | Command of a missing app: label "(not installed)". | Tile labels 2 lines then "…"; label field limited to 24 characters. |
| 04 Action menu | n/a | Module groups, "Any app" kinds, Nothing, default. | n/a | n/a | Menu items truncate. |
| 05 Keys | A key with nothing set says "From Any Application: …". | — | V1–V3, Lock and the display keys are drawn dim; clicking one explains why it is reserved. | — | — |
| 06 New app | "New · nothing set yet" + "Start with: a copy of Any Application". | The card goes away once the layout has a key. | — | — | Header truncates. |
| 10 Special | When every pair is off/removed: "No special actions are on." | Rows; defaults marked "Default". | A pair that can't work is refused inline with the reason; a pair already listed is refused ("Shift then Lock is already in the list."). | n/a | — |

## Findings and what was done

| # | Finding (sev) | Decision in the build |
|---|---|---|
| 1 | 10 promises recording a pair on the device ("Heard: Fit held, then Lock"); not built, and the pane can't read the device (4). | Two pickers: **First key (hold)** lists only keys that can start a pair; **Second key (press)** lists every other key. Note: "Shift, Ctrl, Alt and Menu are best: they do nothing by themselves, so no key is slowed." Recording stays a later, app-only extra. |
| 2 | V1 layer editable in 01 ("Layers over all apps") and 02 ("Show Claude on a screen key"); V3 offers a choice that does nothing at runtime (3). | Apps owns layers and shows them read-only: V1 Claude, V2 Music, V3 "Not used yet". 02 has no layer control; it says "Also shown with V1 over every app" for Claude and Music. |
| 3 | 02's "Edit keys and screen" looks like a pop-up but navigates; 03's Configure repeats the app choice; no way back (3). | Configure is the one app switcher, on Keys and Screen. 02 has two plain buttons, **Edit Screen…** and **Edit Keys…**, that switch tab with Configure set. 02 has "‹ Apps". |
| 4 | 01's note "Apps not in this list are ignored" contradicts "Any Application: used when the app in front has no layout" (3). | Copy follows the focus resolver: Any Application "Used until an app with a layout comes to the front, and for side keys an app leaves unset." Footer: "Other apps change nothing: the device keeps what it showed." |
| 5 | Pinned "Keep on every screen" sits in one app's panel but is global; per-app exception has no UI (3). | The model has one pinned set per device (a pin replaces what is under it in every app). Toggle copy: "Keep on every screen — if on, key 11 shows this in every app, over what an app's screen has there." Turning it off moves the block back into the layout being edited. A per-app exception is a product decision (below), not built. |
| 6 | Remove has no confirmation; "Remove" is ambiguous for a built-in app (3). | Alert with Cancel. Plain app: "Remove Xcode's layout? Xcode then changes nothing on the device. Its keys, screen and focus settings are deleted." / **Remove Layout**. Built-in app: "Reset Claude's keys and screen?" / **Reset** — the built-in screen comes back. |
| 7 | Toggle hints state the ON effect as a fact (2). | Every toggle hint starts "If on, …". 10's notes appear only for rows that are on. |
| 8 | Reserved keys in 05 look clickable and give no answer (2). | Drawn dim; panel: "Reserved: V1–V3 switch screens, Lock holds the device on an app, the display keys are set on the Screen tab." |
| 9 | 04 "Media and volume" vs "Music › Play / Pause" (2). | Group named **Media keys (any player)**; Music's items live under Music and always go to Music. |
| 10 | 10 title wraps next to the device picker; two Add entry points (2). | No device picker on 10 (pairs exist for the Enterprise only; it is a tab of that device). The form opens from "Add Special Action…" and closes on Cancel or Add; Add is disabled until the pair is valid. |
| 11 | Default pairs look like user rows; no delete (2). | Defaults marked "Default" and only switched on/off; own pairs get a remove button. "Restore Defaults" when anything differs. |
| 12 | 03's icon chip and 06's "menu shortcuts" / "layout file" promise unbuilt features (2). | Label only (icons are stage 4b); 06 offers only "A copy of Any Application". Menu shortcuts and import stay in "To do". |

Also from the matrix: 02's "Which parts follow Claude" toggles mean a per-app, per-part value the model does not have
(pm-rule 27). The build maps them onto the model's per-part setting: "Keep the cap on Claude — if on, the cap stays
on Claude whatever app is in front" (`focus.<device>.part.cap`), and shows which app holds a part now. 02's "Blink the
tile and pulse the ring" is the existing LED setting; it moves there from Device (one control per value).

## Product decisions for the owner

1. Pinned keys: one set per device (as built), or an exception per app ("not in Xcode")?
2. Should attention snap also be offered for apps on request? (Built: yes, independent, as the resolver does.)
3. Is V3 hidden until it has a screen, or shown "Not used yet" (built)?
4. "Preview on the device" from the settings window (app only, not the pane) — wanted?
5. The CadMouse's buttons and wheel are not wired to focus yet; its rows are left out of 02 until they are.
