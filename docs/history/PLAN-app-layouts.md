History: a working document from the development, kept for reference; it may be out of date.

# Plan: layouts over apps, modules, focus modes

Status: **stage 4b (block editor and icon library) built** (2026-12-13, branch `stage4b-blocks`, on top of stage 4),
waiting for the maintainer's eyes on the device; **stage 4 (settings: Configure picker and layout builder) built** (2026-12-13, branch `stage4-settings`, on top
of stage 3b), waiting for the maintainer's review on the device; **stage 3b (special actions) built** (2026-12-13, branch `stage3b-special`, on top of stage 3), waiting for the
device test; **stage 3 (focus modes) built** (2026-12-13, branch `stage3-focus`), waiting for the device test; stage 2
done (2026-12-12). Read with `docs/history/PLAN-multi-device.md` (devices and
settings per device); this plan replaces its "per-app profiles" item.

## Goal

Open Orbital stops being "the Claude app for a SpaceMouse". It becomes generic software for input devices
(3Dconnexion today, other brands when one is added), where:

- Claude is one app among many that can have its own controls, shortcuts and screen.
- What a device shows and controls is **not tied to the one app in front**. A layout can mix parts of several
  apps (the music cover and Play/Pause while working in Claude).
- The user chooses how each device moves between apps: follow, lock, magnetic apps, layers over all apps.

## The model

### Modules

A module is what Open Orbital knows about one app. It offers **commands** (with stable ids), optional **live
data** (Claude: chats, usage, voice; Music: now playing; SolidCraft: the navigation bridge) and optional
**setup checks**. Claude, Music and SolidCraft become the first three modules. Everything app-specific lives
in its module, as the Claude rule in `CLAUDE.md` already asks.

An app without a module still works: its layout uses the generic actions (keystroke, mouse button, scroll,
media key, open an app or link) with a label and an icon per tile.

### Bindings with a target

A binding joins one control of a device (a display key and its tile, a side key, a button, a cap axis, the
wheel) to one action. Every binding has a **target**: a named app, or "the app in front". A keystroke for a
named app goes to that app even when another app is in front (own mode does this for Claude today).

### Layouts

A layout is a set of bindings for one device. It is a composition: its bindings may come from several
modules. Each app can have a default layout; "Any Application" is the fallback layout.

- **Pinned bindings** stay in place over every layout (a music strip on keys 10–12 in all apps).
- **Layers** cover a whole device whatever app is in front (the Music screen today). The V1–V3 keys switch
  them.

### Blocks: what a screen is built from

The screen of a layout is built from **blocks**. A module ships its blocks; the user drags them into place.

- A block always covers whole display keys on the 6 × 2 grid: 1, 2, 3 or 6 keys. It offers only the sizes it
  was made for (Now playing: 1, 2 or 3 keys; Recent chats: 3 or 6).
- A block draws itself and says what each of its keys does. The user can change a key's action inside the block.
  So a Music block works the same on any app's screen.
- A single command (New chat, a keystroke) is a block of one key.
- Dropping a block from the library on taken keys replaces what is there (named first, undo with ⌘Z). Dragging a
  block on the screen moves it; onto a block of the same size the two swap. Dragging it off the screen, or
  Delete, removes it. ⌥-drag copies. Everything also works without dragging (select keys, choose a block; arrow
  keys move it).
- A block can be pinned: it then keeps its keys in every app.
- Drawing rule (for the mockups and the renderer): a block has **one outline**, on the block's own shape.
  Where shapes are nested, corners are concentric: outer radius = inner radius + the distance between the
  two edges. Never two lines with unrelated radii around one corner.

Designs: `docs/mockups/app-layouts-settings.fig` (sheet: `app-layouts-settings.png`), screens 01–09.

### Building your own blocks

Next to the blocks a module ships, the user can build blocks: for an app without a module, or to restyle.

- A built block is data: size (1, 2 or 3 keys), an **icon** (line weight thin / regular / bold, size, colour),
  **text** (label, size, weight, place, colour), the **tile** (background, outline weight and colour, corners)
  and **behaviour** (what a press does and where it goes, the pressed look, when it shows as active).
- **Icons:** a built-in open-source line-icon set (about 1,600), searchable by name and by other words for the
  same thing, in categories. Because they are lines, the block's line weight and colour apply. Also: import
  an SVG, use letters, or use the app's own icon. No brand logos in the built-in set.
- The editor's preview is drawn by the same code as the device screen, so it shows what the device will show.
- Built blocks appear in the library next to the module's blocks and can be exported with a layout.
- Decided 2026-12-13: the icon set is **Lucide** (licence checked 2026-12-13: ISC, "Copyright (c) 2026 Lucide Icons
  and Contributors", plus MIT for the icons that come from Feather, "Copyright (c) 2013-present Cole Bemis"). Lucide's
  LICENSE file ships whole in the bundle and the About window shows it; no brand icons. Still to decide when building:
  how to draw it (SVG paths drawn with AppKit at 16-bit colour, legible at about 18 px on the 640 × 150 screen).

Designs: screens 11 (block editor) and 12 (icon library).

### Special actions: combinations that work in every app

A special action joins a way of pressing to one action. It is not bound to an app and comes before every
layout's own keys.

- One way of pressing: **hold a first key, then press a second** (hold Fit, press Lock). Recorded by doing it
  on the device. Pressing a key several times quickly was dropped (2026-12-03): it would slow every single
  press of that key.
- Actions: the Mac's and Open Orbital's own (lock the Mac, sleep the display, mute, show a layer, hand back to
  3DxWare), and any module command.
- **Neither key's own action runs** when the pair fires. The second key costs nothing: when it goes down the
  first is already held, so the pair is known at once. The first key cannot know at press time whether a
  second will follow, so a key that is the first of some pair does its own job **on release** instead of on
  press (a tap feels the same; a key that repeats or acts while held should not be a first key). If the
  second key came in between, the release does nothing.
- A pair that starts with Shift, Ctrl, Alt or Menu slows nothing: those keys do nothing by themselves. The
  settings mark each pair "No key slowed" or "<key> acts on release".
- Measured: the Enterprise sends one key at a time in report 28 (what own mode reads today), and one bit per
  key in report 3 (`docs/enterprise-keymap.json`). "Together" needs report 3.
- Locking the Mac is one-way: no special action works while the Mac is locked, and none can unlock it.
- The detector is a pure, tested type (key events with times in, at most one of: special action, the key's
  single action, nothing yet).

Design: screen 10 in `docs/mockups/app-layouts-settings.fig`.

### Focus: which layout is active

Not every app gets its own screen. An app that has a layout can trigger it when it becomes active
(magnetic); that is a setting per app. An app without a layout is ignored.

| App is | When it comes to the front |
|---|---|
| **Magnetic** | The device switches to its layout. |
| **On request** | The device does not switch by itself. Its layout is used when the user chooses it (lock, or picking it on the device or in the menu). |
| **Ignored** (no layout) | Nothing changes: the device keeps the layout it had. Switching to Finder does not blank the screen. |

On top of that:

- **Lock** pins the device to one app's layout whatever comes to the front (today's Lock key, generalised).
- **Attention snap**: a module can call for the user (a Claude chat is waiting). The device then jumps to
  that app's layout and goes back by itself after the user acted. A setting per app; off means only the
  mark and the LED ring, as today.
- **Layer**: a layer stays on top until the user leaves it.

Focus is **per device and per part of a device** (display keys, side keys, cap, buttons, wheel). The cap can
stay on SolidCraft while the display keys follow Claude and the CadMouse buttons follow the app in front.

## Decisions (2026-12-03)

- Built-in modules for apps that need live data; plain data layouts for all other apps (export and sharing
  later).
- 3DxWare mode stays as it is, for Claude only. It is not generalised: the direction is to replace 3DxWare.
- Stored names do not change: the `claude.*` command ids, `claude.set`, and today's settings keys. New keys
  get their own prefix. `releasedIdentifiersNeverChange` and `storedSettingsKeysNeverChange` guard this.
- Other brands: no driver work until a second vendor's device is on the desk. Until then, keep 3Dconnexion
  assumptions out of the shared types.
- 2026-12-13 (maintainer): the block builder's icon set is **Lucide** (ISC, plus MIT for the Feather-derived icons);
  its LICENSE file ships whole in the bundle and shows in the About window; no brand icons.
- 2026-12-13 (maintainer): a special action locks the Mac by **posting ⌃⌘Q** (a public CGEvent; needs Accessibility,
  which the app has), never the private `SACLockScreenImmediate`. Still to be tried on the device when stage 3b is
  built.
- 2026-12-13 (maintainer, decided by the agent on his behalf): release notes live in `CHANGELOG.md` in the repo root,
  newest first, the same text in each GitHub release (`docs/RELEASE.md`).
- 2026-12-13 (same): the first name in the message of commit `d07b0a1` stays while the repo is private; if it goes
  public, rewrite once, right before, with no other branches open.
- 2026-12-13 (same): offering an app's menu commands as keys ("Xcode's menu shortcuts") stays in the design as a
  stage-4 extra, see "To do".

## Stages

Each stage is shippable. One stage is several small tasks; a task is finished to its "done when" before the
next starts. Structural commits and behaviour commits are never mixed.

### Stage 1 — Modules, no behaviour change

Done (2026-12-12). `OwnModule` is the boundary; `SolidCraftModule`, `ClaudeModule` and `MusicModule` hold what
`StandaloneController` knew about those apps; `StandaloneController+BuiltIn` joins them. `StandaloneController.Hooks`
holds only the device's needs (send, scroll, hand-back, clock); Claude's are `ClaudeHooks`, owned by its module. The
session tests talk to the Claude module directly. The maintainer used own mode with Claude, Music and SolidCraft on
the device on 2026-12-12 and the branch was merged.

The device session found five things, all fixed with a test: the lock LED went off straight after SolidCraft's
rotation lock lit it; the Music screen lost its progress bar (`round` inside the Music tell block now fails) and
sometimes its cover (one try per track, and a race in the `osascript` runner); cap directions looked wrong because of
SolidCraft's Motion model and an old device-wide axis table. Cap axis tables are stored **per app** since then
(`device.<kind>.app.<bundle id>.bridgeAxes`, falling back to the device's), a first piece of stage 2's per-app
bindings.

Left for stage 2: `ScreenState`, `ScreenPage` and `ScreenRenderer` are still one flat state with Claude and Music
fields (tiles from bindings).

- A `Module` boundary in `OpenOrbitalKit`; the Claude sources, commands and screen parts move behind a Claude
  module, the Music page behind a Music module, the navigation bridge behind a SolidCraft module.
- `StandaloneController` is split into a device part (keys, cap, display writes, lock) and a screen part
  that asks modules for tiles.
- **Done when:** the app behaves exactly as before; all existing tests pass unchanged (only moved or
  renamed, none weakened); `StandaloneController` holds no Claude, Music or SolidCraft knowledge; the
  maintainer has used own mode with Claude, Music and SolidCraft for one session.

### Stage 2 — Bindings, layouts, pinned bindings, layers

Tasks (planned 2026-12-12). Each is finished to its "done when" before the next starts; structural tasks change
no behaviour. Decisions for this stage: a layout is a list of **blocks** on the 12 display keys plus bindings for the
side keys (the block model above, so stage 4 needs no second model); until stage 3 the V1 and V2 screens are
**layers** (the Claude screen and the Music screen show whatever app is in front, as today); layouts are stored as
versioned JSON, one settings key per layout, under the new prefix `layout.`.

1. **Types (structural, new code only).** In `OpenOrbitalCore`: `Action` (a module command by id, a keystroke, a
   media key, open an app or link, show a layer, nothing, the key's built-in job), `Target` (a named app by bundle
   id, or the app in front), `Block` (a block kind from a module, its keys, per-key action overrides), `Layout` (id,
   name, device, the app it is for or Any Application, blocks, side-key bindings, version), `Layer`, and a pure
   resolver: (layouts, pinned blocks, the layer shown, the app in front) → what each key of the device does and which
   block draws it. Codable with stable names.
   Done when: round-trip and resolver tests pass (a pinned block wins over the layout under it; a block's key override
   wins over the block's default; an app without a layout gets Any Application); nothing in the app uses the types yet.
2. **Built-in layouts (structural).** The Claude screen (chats on and off) and the Music screen expressed in those
   types, in their modules. Done when: an agreement test shows the resolver gives, key by key, exactly what
   `OwnLayout` and the Music key table give today.
3. **Draw and act from layouts (no behaviour change).** Modules draw their blocks and run their keys' actions from
   the resolved layout; `OwnLayout`'s fixed table goes. Done when: frames rendered for a fixed set of states (Claude
   with and without chats, recording, locked into an app, Music playing and paused, Mac locked) are pixel-identical
   to the frames before the change (fixtures recorded first, in their own commit); every key does what it did.
4. **Storage and migration.** Layouts are read from and written to the settings; on first start the settings of 0.1.0
   become layouts (the chats setting picks the Claude screen's variant; side-key assignments become the Any
   Application layout's side-key bindings); nothing stored is lost or renamed. Done when: migration tests run on a
   settings domain as 0.1.0 writes it; `storedSettingsKeysNeverChange` lists the new keys; the old keys are still
   read until a later release removes them.
   Done 2026-12-12: `LayoutStore` keeps one JSON value per layout under `layout.<device>.<id>` and `layout.migrated`;
   the side keys run from the layouts (front app's, else Any Application); Settings › Keys still edits the old keys
   and writes the Any Application layout with them; a stored layer replaces the built-in screen with its id; the
   chats setting still picks the built-in Claude screen's variant (the migration stores no Claude layout). Pinned
   blocks get their settings key in task 5, when the screen draws them.

5. **A layout edited by hand works (behaviour).** Done when: a Now playing block placed on the Claude screen by hand
   in the settings shows on the device and its keys play and pause; a device session confirms the screens look and
   work as before.

- Pure, tested types in `OpenOrbitalCore`: `Action`, `Target`, `Binding`, `Layout`, and a resolver that gives
  the active bindings for a device from (layouts, pinned, layer).
- Storage with stable key names, and a one-time migration: today's settings become the "Any Application"
  layout; the fixed Claude and Music screens become two built-in layouts made with the same types.
- `OwnLayout`'s fixed key table is gone; the renderer draws tiles from bindings.
- **Done when:** the Claude and Music screens are drawn from layouts and look the same; a layout edited by
  hand in the defaults (a music tile on the Claude screen) shows and works; migration tests cover a settings
  domain from version 0.1.0; stored-key tests list the new names.
   Done 2026-12-12, on the device: a Claude screen stored by hand (chats on 1–3, Now playing on 7–9 in its one-row
   form, Play/Pause and Next on 10–11) shows and works; pinned blocks (`layout.<device>._pinned`) replace the blocks
   they overlap, whole; display and side keys run every kind of action (command, keystroke to the front app or a
   named app, media key, open, show a layer). Found on the way: streamed Apple Music tracks often share no cover with
   scripting, or only seconds after they start; covers are retried every 3 s and, with the maintainer's consent,
   looked up by artist and title on Apple's iTunes Search service (README, Permissions); the Claude app's usage label
   now says "of 5-hour limit".

### Stage 3 — Focus modes

Tasks (planned 2026-12-13). Each is finished to its "done when" before the next starts; structural tasks change no
behaviour. Decisions for this stage:

- The V1 and V2 screens stay **layers**, and a layer stays until the user leaves it. So with the default settings the
  screen does not move when an app comes to the front, exactly as today. Pressing the key of the screen that is shown
  (V1 on the Claude screen) leaves the layer: the screen then follows the apps by the table above, starting from the
  screen it showed. V1 or V2 picks a layer again.
- The built-in screens are also their apps' layouts: the Claude screen is Claude's, the Music screen is Music's.
  Apps with a layout are magnetic by default; attention snap is off by default (the mark and the LED ring only).
- Layers cover the display keys only, as in stage 2 (the side keys follow the apps while a layer is shown).
- The cap has no stored layouts yet: every app has a cap behaviour (the module's, else the navigation bridge), so in
  "follow" the cap follows the app in front, as today.
- Order for each part: a part pinned to an app in the settings, then attention snap, then the layer (display), then
  the Lock, then a magnetic app in front, else what the part had.
- New settings keys under `focus.<device>.`; nothing existing is renamed.

1. **Types and stored settings (structural, new code only).** In `OpenOrbitalCore`: `FocusPart` (display, keys, cap,
   buttons, wheel), `FocusBehaviour` (magnetic, on request), `AppFocus` (behaviour, attention snap), `PartFocus`
   (follow, or stay on one app), `FocusSettings` with `load`/`save` under `focus.<device>.app.<bundle id>.behaviour`,
   `focus.<device>.app.<bundle id>.snap`, `focus.<device>.part.<part>` and `focus.<device>.lock` (the parts the Lock key
   pins). Done when: round-trip tests pass, defaults write nothing, `storedSettingsKeysNeverChange` lists the new keys;
   nothing in the app uses them yet.
2. **The focus resolver (structural, new code only).** A pure `FocusResolver`: (app in front, lock, attention, layer,
   per-app settings, per-part settings, which apps have a layout for which part, what each part had) → for each part
   a layer, an app's layout or Any Application, and what each part now has. Done when: a test for every row of the
   table and every "on top of that" rule passes, among them: Finder (ignored) does not blank the screen; the lock wins
   over the front app; attention snap jumps and returns after the user acted; a layer stays until left; the cap stays
   on SolidCraft while the display keys follow Claude.
3. **The controller asks the resolver (no behaviour change).** `StandaloneController` keeps a focus state and asks the
   resolver for the display, the side keys and the cap whenever the front app, the lock, the layer, the settings or
   an attention call change. Done when: all existing tests pass unchanged and new tests show that with default
   settings the screen, the side keys, the cap (Claude's tilt scroll, SolidCraft's bridge) and the Lock key do what
   they did.
4. **Following apps, Lock for any app, focus per part (behaviour).** Pressing the shown screen's key leaves the layer;
   magnetic and on-request apps switch (or don't) the screen and side keys; the Lock pins the parts in
   `focus.<device>.lock` to the locked app's layout; a part pinned in the settings stays on its app (the cap on
   SolidCraft's bridge while Claude is in front); the Lock key always releases a lock into an app first. Done when:
   controller tests cover each row of the table on the Enterprise; README says how to use it.
5. **Attention snap from the Claude module (behaviour).** With `focus.<device>.app.<Claude>.snap` on, a waiting chat
   makes the screen jump to the Claude screen; it returns by itself once no chat waits (the user opened it), or at
   once when the user presses V1 or V2. Off (the default): the mark and the LED ring only. Done when: controller tests
   cover jump, return and dismiss; README updated.

Built 2026-12-13, tasks 1–5, with `scripts/test.sh --release` green (207 tests before, 240 after); not yet on the device.
How it is wired: `FocusSettings` and `FocusResolver` in `OpenOrbitalCore/Focus.swift`; `StandaloneController.applyFocus`
runs the resolver for the display, the side keys and the cap; modules name their app (`appBundleID`) and Claude calls
for the user (`callsForUser`) while a chat waits. Not wired yet: the CadMouse's buttons and wheel (the parts exist in
the types and the resolver; the CadMouse controller still follows the app in front by its own rules), picking an
on-request app from the menu (the Lock does it), and a settings screen for focus (stage 4; until then `defaults write`,
see README). Known limit: while SolidCraft's bridge has the cap (also when the cap is pinned to SolidCraft), the Lock key
is SolidCraft's rotation lock, so the device can't be locked onto another app then; a lock into an app made before is
still released by the Lock key first.

- Per app: magnetic, on request, attention snap. Lock for any app. Focus per device and per part.
- A pure focus resolver (inputs: app in front, lock, attention, layer; output: layout per device part), with
  tests for every row of the table above.
- **Done when:** the table above holds on the device for at least Claude, SolidCraft, Music and one app
  without a module; hand-back and the locked-Mac rule still hold.

### Stage 3b — Special actions

- Own mode reads report 3; the pair detector with the rule above; the Mac and Open Orbital actions; storage
  under stable names.
- Decided 2026-12-13: the Mac is locked by posting ⌃⌘Q (public CGEvent, needs Accessibility, which the app has),
  never the private `SACLockScreenImmediate`. Still to be tried on the device when this stage is built.
- **Done when:** hold Shift + Lock and hold Fit + Lock lock the Mac and send no Lock or Fit command; Fit alone
  still fits the view, on release; keys that are not the first of a pair show no added delay in the key log.

Tasks (planned 2026-12-13). Each is finished to its "done when" before the next starts; structural tasks change no
behaviour. Decisions for this stage:

- Report 3 gives one bit per key for 22 keys (`docs/enterprise-keymap.json`); keys 11 and 12, Enter, Delete, Tab, Space
  and V1–V3 have no bit there and keep coming from report 28 only. A key with a bit is read from report 3 once a
  report 3 has arrived (before that, from report 28), so each key gives exactly one down and one up, and the up names
  the key (report 28 only says "0" on release).
- A **first key** must have a report-3 bit (its release must be known while another key is down) and must not be a key
  that acts while held (T/B, F/BK and R/L have a long press). A pair with another first key is ignored. Any key can be
  the second key.
- No timeout: a first key is held back until it is released or the second key arrives, however long that takes.
- The new actions are one more `Action` kind, `system:<name>`: `lockMac`, `sleepDisplay`, `handBack`. Mute and
  "show a layer" are the existing `media:mute` and `layer:<id>`; a module command is `command:<id>`.
- Pairs are stored per device under the new prefix `special.<device>.pair.<first>.<second>` (key names of
  `EnterpriseKeyID`), the value an `Action` text; `none` switches a default pair off. Defaults: Shift + Lock and
  Fit + Lock lock the Mac; the defaults write nothing.

1. **One down and one up per key (structural, new code only).** `EnterpriseKey` knows its report-3 bit; a pure
   `EnterpriseKeyTracker` turns report 28 and report 3 into key changes. Done when: a test checks the bits against
   `docs/enterprise-keymap.json`; tests show one down and one up per key whatever order the two reports come in,
   rolled report-28 keys, and two keys held together; nothing in the app uses it yet.
2. **Special actions and their storage (structural, new code only).** `SystemAction` as `Action.system`, `SpecialPair`
   and `SpecialActions` (load, save, defaults, the first-key rule) in `OpenOrbitalCore`. Done when: round-trip tests
   pass, the defaults write nothing, a default switched off is stored as `none`, `storedSettingsKeysNeverChange` and
   the action-text tests list the new names.
3. **The pair detector (structural, new code only).** A pure `PairDetector`: key changes with times in, out a list of
   decisions (pass the key's change now; pass a held-back first key's press and release, with how long it was held
   back; run a special action; swallow). Done when: tests cover a key of no pair (passes at once, zero delay), a first
   key alone (acts on release), both pairs, release in either order, the second key pressed twice, two first keys
   held, an unrelated key while a first key is held, and a reset (the Mac locked) dropping everything half done.
4. **Own mode reads report 3 (no behaviour change meant).** `TDxDirectDevice` passes report 3 on; the controller runs
   every report through the tracker, so a release names its key; the Lock key's own job runs from the controller.
   Done when: all existing tests pass; new tests show a key held while another is pressed and released stays shown
   pressed, and a release from report 3 ends a SolidCraft view key's press.
5. **Pairs fire (behaviour).** The detector sits in own mode's key path; the system actions run (⌃⌘Q posted on a
   background queue, the display put to sleep with `pmset displaysleepnow`, the hand-back); the key log says, per
   key, "at once" or how long it was held back. Done when: controller tests show Shift + Lock and Fit + Lock lock the
   Mac with no Lock or Fit command, Fit alone fits on release, the Lock key alone and every key of no pair act at
   once, and nothing fires while the Mac is locked; README says how to use and change the pairs.

Built 2026-12-13, tasks 1–5, with `scripts/test.sh --release` green (240 tests before, 271 after); not yet on the device.
How it is wired: `TDxDirectDevice.onButtons` passes report 3 on; `StandaloneController.handle` runs both reports through
`EnterpriseKeyTracker` (also while the Mac is locked, so no key stays "held"), then `PairDetector`, then the old key
path (`keyChanged`); the Lock key's own job is the controller's `onLockKey` (own mode calls the app's Lock only while
the device is seized, as before); `MacActions` posts ⌃⌘Q and runs `pmset displaysleepnow` on a background queue;
`SpecialActions.load` is read at start and on every settings change. To try on the device: whether report 3 arrives
while seized as it did in the measurement (if not, keys still work from report 28, but no pair fires and keys held
together roll over as before); that ⌃⌘Q locks the Mac; that the key log shows "at once" for keys of no pair. Not
built: a settings screen for the pairs (stage 4; until then `defaults write`, see README), pairs in 3DxWare mode and
on the other devices, recording a pair by doing it on the device.

### Stage 4 — Settings: Configure picker and layout builder

- `Configure: [Any Application ▾]` in the settings window and the pane; add an app; per app its focus
  behaviour; per device the bindings, by clicking a key on the drawing (as today) and choosing an action and
  a target; pinned bindings and layers.
- Reviewed with the `ux-design-review` method before building (state matrix per screen).
- **Done when:** a layout for an app without a module can be built, changed and removed without leaving the
  settings; both hosts (window, pane) show the same.

Reviewed 2026-12-13 before building: `docs/history/UX-stage4-settings.md` (state matrix per screen, 12 findings and what was
done with each, product decisions left for the maintainer). Decisions for this stage:

- Only the SpaceMouse Enterprise gets Apps, Screen, Keys and Special (the only device the layouts, focus and pairs
  run on). The Enterprise's tabs: Device · Apps · Screen · Keys · Special · Cap · Tools. Configure (`ui.configure`,
  stored next to the other `ui.` keys so window and pane agree) is the one app switcher, on Screen and Keys.
- An app's layout has the app's bundle id as its id (`layout.<device>.<bundle id>`). For a module app with a screen
  (Claude, Music) the screen edited is its layer (`layout.<device>.claude`, `.music`), as stage 3 decided ("the built-in
  screens are also their apps' layouts"); its side keys go into the app layout. Removing a built-in app's layout resets
  it to the built-in one.
- Adding an app stores an empty layout at once (so it is listed; it changes nothing on the device until it has a key).
  Removing an app's layout also removes its focus settings and any part kept on it.
- The settings know the modules from a pure catalogue in `OpenOrbitalCore` (commands with labels, live blocks with their
  sizes, the app); the pane can't link the Kit. An agreement test keeps it equal to the Kit's modules.
- A key's own label (`Block.labels`, optional) is drawn instead of the action's text; icons are stage 4b.
- Special actions are added with two pickers, not by pressing the keys (the pane can't read the device).

1. **Catalogue and built-in screens in Core (structural).** `ModuleCatalog` (Claude, Music, SolidCraft: app, commands,
   live blocks and sizes, layer key) and the built-in Claude and Music screens move to `OpenOrbitalCore`. Done when: the
   Kit builds its screens from them and all tests pass unchanged; an agreement test checks catalogue against
   `ClaudeCommands`, `MusicScreen`, the renderer's block kinds and `HelperConfiguration`.
2. **The editing model (structural, new code only).** A pure `DeviceLayouts` in Core: load and save a device's layouts
   and pinned blocks (and `Block.labels`, a key's own label, data only); the scope edited (Any Application or an app); set or clear a display key, place a live block of a
   size, pin and unpin, set or reset a side key, add, copy from Any Application and remove an app's layout; plus
   `ActionText` (what an action is called) and the special-action list (rows, defaults, the reason a pair can't be
   added). Done when: tests cover round trip, an app without a module built, changed and removed, pinned and layer edits,
   focus and pairs written under the existing keys, and — through `LayoutStore`, `LayoutResolver` and `FocusResolver` —
   that what the settings write is what own mode reads.
3. **Labels on keys (behaviour).** The renderer draws a key's own label (`Block.labels`). Done when: a test shows the label
   drawn instead of the action's text, and a layout without labels renders as before (fixtures unchanged).
4. **Apps and app behaviour (behaviour).** Apps tab (01): Any Application, apps with a layout (built-in and added),
   Add Application…, the layers V1–V3 read-only, which parts the Lock holds; an app's page (02): magnetic or on request,
   attention snap, LED pulse (Claude), parts kept on the app, Edit Screen… / Edit Keys…, Remove or Reset. Done when: it
   builds in both hosts and every control writes through the tested model.
5. **Screen and keys (behaviour).** Configure picker; the Screen tab (03, 06): the 6 × 2 grid drawn from the resolved
   layout with pinned keys, click a key → its panel: action menu (04), Goes to, label, keep on every screen, clear; the
   Keys tab (05): the drawing, the action menu with Goes to, the key in other apps, "Use the Any Application setting".
   Done when: an app without a module can be built, changed and removed without leaving the settings, in both hosts.
6. **Special actions (behaviour).** The Special tab (10): the pairs with on/off, Default, slowed notes, add with two
   pickers, remove, restore defaults. Done when: it builds in both hosts and writes through the tested model.

Built 2026-12-13, tasks 1–6, with `scripts/test.sh --release` green (271 tests before, 288 after); not yet reviewed on
the device. How it is wired: `ModuleCatalog` and `BuiltInScreens` (Core) tell the settings what the modules offer;
`DeviceLayouts` (Core) is the editing model, `SettingsStore.editLayouts`, `editFocus` and `editSpecial` save through it
and post the settings change the app already listens to; the views are `AppsView`, `LayoutEditorView`,
`SpecialActionsView` and `ActionPicker` in `OpenOrbitalSettingsUI`, shown by both hosts through `DeviceSettingsView`.
Tasks 4–6 went in as one behaviour commit (the Enterprise's new tabs tie them together). Pictures of every screen come
from `OpenOrbital --snapshot-settings` with `SNAP_SAMPLE=1` (and `SNAP_APP`, `SNAP_CONFIGURE`, `SNAP_SCREENKEY`,
`SNAP_WIDTH=620`, `SNAP_LIGHT=1`). Not built: Mouse button and Scroll actions (no such `Action` yet), "Add from the app's
menus" and importing a layout file (To do), recording a special action on the device, focus rows for the CadMouse.
Product decisions left for the maintainer: `docs/history/UX-stage4-settings.md`, last section.

### Stage 4b — Block editor and icon library

- The built-block data type and its drawing (in the renderer, tested with picture comparisons), the icon set
  bundled with its licence, the editor and the icon picker.
- **Done when:** a block built in the editor looks the same in the preview and on the device (maintainer's
  eyes), survives export and import, and the About window shows the icon set's licence.

Split into tasks 2026-12-13 (owner away; decisions taken by the agent are marked "decided" and are reversible):

1. **Lucide bundled.** Lucide **1.50.0** (decided: the Lucide release the FigCraft designs used, `@iconify-json/lucide`
   1.2.139 of 2026-10-03, so the app and the designs draw the same icons), fetched from the official sources (npm
   `lucide-static` for the drawing, tags and LICENSE; the GitHub release for categories and old names), each pinned
   by SHA-256, by `scripts/dev/make-lucide.py`. One JSON of path data (`Resources/lucide-icons.json`: name, path data on
   the 24 grid, search words, categories) and Lucide's LICENSE whole (`Resources/Lucide-LICENSE.txt`), copied into the
   app and the pane. No brand icons (the script drops a `brands` category and known logo names; 1.50.0 has none).
   The set is read by a new target `OpenOrbitalDrawing` (AppKit drawing shared by the app's renderer and the settings,
   which can't link the Kit). The app gets an About window (menu: About Open Orbital) with the notice and Lucide's
   licence. Done when: tests show every icon loads and parses, none is a brand, search finds an icon by name, tag and
   old name, and the licence shipped is Lucide's file, whole.
2. **Icon drawing.** SVG path data (M L H V C S Q T A Z) drawn with Core Graphics at the block's line weight (thin
   1.5, regular 2, bold 2.5 on the 24 grid) and colour. Done when: picture tests (pixels where a line must be, a
   circle's ring, fingerprints of icons at 18 and 24 px in the three weights) pass.
3. **Built-block data (new code only).** `BuiltBlock` in Core: size, icon, text, tile, behaviour (press action,
   pressed look, when active), Codable with stable names; a placed built block is a `Block` of kind `built` that
   carries its definition (so a layout, export or pinned copy is complete by itself); the library under the new key
   `blocks.built`. Done when: round-trip and tolerant-decoding tests pass and `storedSettingsKeysNeverChange` lists the
   new key (updated on purpose).
4. **Built blocks on the screen (behaviour).** The renderer draws kind `built` with `BlockArtist` (OpenOrbitalDrawing),
   the code the editor's preview uses; a press runs the block's action; "active when" (never, its app in front, music
   playing) reads the front app, now in `ScreenState`. Done when: picture tests of built blocks (1, 2, 3 keys; normal,
   pressed, active) pass, the existing screen fingerprints are unchanged, and the preview's pixels equal the device
   frame's for the same block.
5. **Editor, icon picker, library (behaviour).** Screen tab: the block library under the screen (module blocks, your
   blocks, any-app blocks; click to place on the chosen key, or drag onto a key), the chosen block's panel with its
   sizes; the block editor (11) and the icon picker (12) as pages in the Screen tab, in both hosts. Done when: a block
   can be built, placed, resized, edited and removed without leaving the settings, and the snapshot pictures match the
   designs' content.
6. **Export and import (behaviour).** A screen (its blocks, side keys and the built blocks it uses) is saved to and
   opened from a `.openorbital-layout` file (JSON). Done when: round-trip tests (export, import into another app, same
   screen and library) pass and both buttons work in both hosts.
7. **SolidCraft blocks (if time allows).** The FigCraft spec's blocks (views, fit, rotation lock, tools as keystrokes
   to SolidCraft, ⌘ for the catalog's Ctrl) in the SolidCraft module and the library. Not "Cap mode" (needs a module
   change).

Built 2026-12-13, tasks 1–7, `scripts/test.sh --release` green (288 tests before, 317 after); not yet seen on the device.
How it is wired:

- **Icons.** `scripts/dev/make-lucide.py` pins Lucide 1.50.0 (npm `lucide-static` and the GitHub tag, by SHA-256), checks
  the licence text (ISC + the Feather MIT section, the same file in both sources), drops brand icons (none in 1.50.0:
  Lucide removed them before 1.0) and writes `Resources/lucide-icons.json` (1,858 icons, 42 categories, path data on the
  24 grid with tags and old names; 520 KB, about 1 MB added to the download as the app and the pane each carry one) and
  `Resources/Lucide-LICENSE.txt`. `scripts/build.sh` copies both and `NOTICE` into the app and the pane. `IconSet`
  (OpenOrbitalDrawing) loads it once; `SVGPath` turns path data (all commands, arcs to centre form) into a `CGPath`;
  `IconArtist` strokes it with round caps at the line weight (thin 1.5, regular 2, bold 2.5 on the 24 grid).
- **Built blocks.** `BuiltBlock` (Core) stored grouped as icon / text / tile / behaviour; the library is `blocks.built`.
  A placed block is `Block(kind: "built", built: …)`: it carries its definition, so a layout, a pinned copy or an
  exported file is complete; a library change updates every copy (each keeps its own size). `Block.action(for:)` gives
  the block's action on every key, so a press needs no new code in the controller.
- **Drawing.** `BlockArtist` draws a built block (one outline, concentric corners; pressed: fill, outline or none;
  active: a 2 px outline in the text colour). `ScreenRenderer` calls it for kind `built` and for SolidCraft's keys; the
  editor's preview calls `BlockArtist.pixels` (same drawing, on the screen's background, cut to 5-6-5 bits). A test
  checks the preview's pixels equal the device frame's (without the screen's colour correction).
- **Active when**: never, the block's app (or its keystroke's target app) in front — `ScreenState.frontApp`, the app the
  device works with (locked or front) — or music playing.
- **Settings.** Screen tab: `BlockLibraryView` (library, click to place on the chosen key or drag onto a key; your blocks
  with Edit, Duplicate, Delete from Library; Save Screen to a File…, Open a Screen File…), the key panel shows a block's
  sizes (`DeviceLayouts.resizeBlock`) and Edit Block…; `BlockEditorView` (11) and `IconPickerView` (12) are pages of
  the Screen tab, in both hosts. Snapshots: `SNAP_BLOCKEDITOR=1`, `SNAP_ICONPICKER=1` (`SNAP_ICONSEARCH`), `SNAP_HEIGHT`,
  and the device `about` for the About window.
- **Files.** `LayoutFile` (Core): `{format: "openorbital.layout", version 1, name, app, device, blocks, keys,
  builtBlocks}`; reading refuses other formats, newer versions and other devices; importing replaces the scope's screen
  and side keys, leaves out blocks that don't fit, and merges built blocks into the library (an id taken by a different
  block gets a new id; opening the same file twice adds nothing).
- **SolidCraft.** `SolidCraftBlocks` (Core): 30 keys (8 views through the bridge, the rotation lock, 21 tools as
  keystrokes to SolidCraft with ⌘ for the catalog's Ctrl) and 5 blocks (Standard views 3/6, Model tools 3/6, Sketch
  tools 3/6, Edit 3, Visibility 3), drawn as built blocks in the module's green with the shortcut top right.
  `SolidCraftModule.run(command:)` and `blockKeyPressed` run them.

Decided by the agent (owner away, each reversible): Lucide 1.50.0 to match the designs; a new target
`OpenOrbitalDrawing` (the pane can't link the Kit, and Core has no AppKit); placed copies carry their definition;
deleting a block from the library leaves its copies on screens; click-to-place and drag-to-place both, but no dragging of
blocks already on the screen (move = remove and place again); the editor's sections stacked, not in two columns (the
grouped form); the background swatches are dark tints of the bright colours; pressed fill uses the icon colour (text turns
dark on a light fill); "All" in the icon picker starts with 56 common icons; Recent icons kept under `ui.recentIcons`.

Not built: importing an SVG, an app's own icon, SolidCraft's Home and Delete keys (no Home key in `KeyShortcut`; which
Mac key SolidCraft's Delete is was not checked), "hold for the opposite view" on the Standard views block, the Disabled
look (SolidCraft not running / no bridge client), SolidCraft's Cap mode and Status blocks, the last-view Active state.

### An app's own bar (2026-12-20) — built, not yet clicked through

The owner's request: "Screen, Keys, Special and Cap should be specific to the app they select. On the general screen,
that is for the general use, over all apps." Designed in FigCraft (page "Settings · Apps with their own bar", frames
A01–A19, D01, W01, W02, N01, Light and Dutch copies); built on branch `excavator-demo`.

**Structure as built** (`DevicePage.tabs`, `appParts`, `appBar`):

- A device with at least two parts that can differ per app (a screen, keys whose actions are in layouts, special
  actions, a cap) gets the device bar **Device | Apps | [its other tabs] | Tools**: the SpaceMouse Enterprise
  `Device | Apps | Tools`, an added device with keys and a cap `Device | Apps`. A bar with one segment is never shown.
- **Apps** is the list: "For every app" → **Any Application** first; "Apps with a layout" → the built-in modules' apps,
  the apps of added recipes, the apps added by hand (`DeviceLayouts.apps`), then the apps of app recipes that are
  switched off (badge "Recipe off"; their page says so and has "Show in General"; no Remove: their settings come back
  with the recipe); Add Application…; on a device with a screen, the layers V1–V3 and "The Lock key holds".
- An app's page: `‹ Apps`, the app's tile, a pop-up with its name (another app or Any Application, keeping the
  segment), what it is, its badges, and the app's bar **Overview | Screen | Keys | Special | Cap** (Any Application:
  without Overview; on a device without a screen Keys is called Buttons). Each segment starts with the source line
  (`SourceLine`): whose part it is, in a whole sentence, and the one button that changes it (Remove This Mode's
  Screen…, Reset All Keys…, Reset All…, Customise for X / Use Any Application's).
- **Overview**: "What X uses", one row per part (a row opens its segment), then, on the Enterprise, the app's former
  page: when it comes to the front, when a chat waits (Claude), parts kept on it, Reset/Remove.
- **Screen** and **Keys**: `Mode: [All modes ▾]` for an app whose recipe has `contexts` (the Configure pop-up's second
  level, unchanged: All modes, each mode with "own screen" or "uses X's screen", Add a Mode…). Claude's screen options
  (chats on keys, usage tile) moved to Claude's Screen; Edit Screen…/Edit Keys… are gone.
- **Special**: Any Application's pairs as before; an app's list shows Any Application's pairs (each switched for the app
  only) and the app's own (removable), "Add Special Action…" adds one for the app only.
- **Cap**: what the cap does in the app, from its recipe that is on (`CapRole`): SolidCraft's provider → the navigation
  bridge (Move SolidCraft's view, connection, older port, the axis table); a recipe with `motion` → "Also in the
  background" and its stream axis table; Claude's provider → tilting scrolls; anything else → one line, no controls.
  "Speed and direction" with the source line: the overall speed (bridge, stream) or the scroll direction (scroll).
  Any Application's Cap: the overall speed, the scroll direction (devices that scroll), and "Apps that use the cap"
  (each "Uses these" or "Own settings"; programs let in without a recipe are listed as "Uses these", no page).
- The **SpaceMouse Wireless** keeps `Device | Cap | Buttons`; Cap has `Configure: [Any Application ▾]` (W01, W02). The
  **CadMouse** is unchanged.
- Remembered place: `ui.appsPage` (Apps reopens on the page of the scope in `ui.configure`) and `ui.appTab.<settingsKey>`.
  A stored `ui.enterpriseTab` (or an added device's `ui.tab.…`) of Screen, Keys, Special, Cap (or Buttons) becomes Apps
  on that segment, on the page of `ui.configure`'s scope (`RememberedPlace.migrate`).

**Levels and fallback (run time).**

| Part | Stored | Fallback |
|---|---|---|
| Screen | unchanged (`layout.<device>.<layout>[@<context>]`) | mode → app → none: the device keeps what it showed (unchanged; Any Application's screen is shown at start and until an app with a screen comes to the front) |
| Keys | unchanged | per key: mode → app → Any Application → the recipe's default |
| Special | NEW `special.<device>.pair.<first>.<second>.app.<bundle>`, an added device's `device.<device>.pair.<held>.<pressed>.app.<bundle>` (Action text; `none` = Any Application's pair off there) | per pair: the app's → Any Application's (`special.<device>.pair.…`) → the recipe's. The app is the one the device works for (`activeApp`: locked into, else in front; a layer changes nothing). Read when a key goes down and no first key waits. |
| Cap | NEW `device.<device>.app.<bundle>.capSpeed`, `.scrollInverted` | per setting: the app's → the device's (Enterprise `bridgeSpeed`/`scrollInverted`, Wireless `device.spaceMouseWireless.bridgeSpeed`, added `device.<added>.bridgeSpeed`/`.scrollInverted`) → 1 / off. SolidCraft's bridge takes SolidCraft's; the stream takes each app's; tilt scrolling the scrolling app's (`capApp`). |

The specification proposed `special.<device>.app.<bundle>.pair.<first>.<second>`; the stored-key table can't hold it (an
app's id holds dots, and a placeholder may only be followed by text it can never hold, or end the key:
`everyPlaceholderStopsBeforeTheTextAfterIt`), so the app's id ends the key. Older versions read neither form as theirs.
Existing settings are the Any Application level: nothing is migrated and nothing is lost
(`AppBarTests.settingsFromBeforeTheAppBarReadTheSameEverywhere`, fixture `Tests/Fixtures/app-bar/before.plist`).

**Decisions taken for the owner (each can be undone):**

1. Any Application is the first entry of the Apps list, under "For every app" (not a top segment of its own).
2. The overall speed (the device's, or an app's own) also scales apps that receive the cap's movement over the motion
   stream, as one multiplier on top of their axis table, clamped to the stream's −4…4. Nothing changes at 1×; a user who
   set the Enterprise's speed to 2× for SolidCraft now also gets 2× in stream apps until they customise those.
3. Special actions per app: an app can switch one of Any Application's pairs off and add pairs of its own.
4. The SpaceMouse Wireless keeps its Cap tab with the app pop-up (no Apps tab); the CadMouse is unchanged.
5. Dutch keeps "Kap" for the cap.
6. (Builder's) The pairs follow the app the device works for (locked into, else in front), not the app that has the
   side keys: an app without keys of its own leaves the side keys with the previous app, but its pairs are its own.
7. (Builder's) Customise for X copies only the value that applies in X: the speed (SolidCraft, stream apps) or the
   scroll direction (Claude).
8. (Builder's) Which segments an app shows follows the device, not the app's recipe: every app can have a screen and
   keys of its own, so Screen and Keys are always there; Cap says "does nothing" for an app that doesn't use it.

### Stage 5 — Other brands

**Replaced 2026-12-13 by `docs/history/PLAN-open-platform.md`** (stage D there), once that plan is accepted.

Starts when a second vendor's device is available: a driver that describes what the device has (display,
keys, cap, buttons, wheel, LED, battery) and sends the same events as the existing ones.

## To do (noted, not yet in a stage)

- **Add from the app's menus** (decided 2026-12-13, stage-4 extra): for an app without a module, read its menu bar
  through Accessibility (AXMenuBar, off the main thread with a timeout) and offer each menu command as an action in
  the action menu. Store the **keyboard shortcut** (stable over updates and languages) as a keystroke action; the menu
  title is only a label. Commands without a shortcut are left out at first.

- **A full set of screen blocks for SolidCraft** (2026-12-03, maintainer): design them, then build them in the
  SolidCraft module. Today SolidCraft has no screen of its own, only the cap, the view keys and the rotation
  lock. Start from what SolidCraft's navigation bridge and commands offer (standard views, fit, isometric,
  rotation lock, and what else a block could show or do), draw the set in OpenPencil with the skill
  `openpencil-design`, in the sizes of the block model (1, 2, 3 or 6 keys).

- **A pie menu, Open Orbital's own alternative to the vendor's radial menu** (2026-12-03, maintainer). Rough
  first design: screen 13 in `docs/mockups/app-layouts-settings.fig`. Opens at the pointer with one button (the
  CadMouse's radial button, or a special action); choose by direction with the mouse or the cap; one pie per
  app, filled from the same actions as the layouts; a wedge can open a second pie.
  - Keep to the classic form (equal wedges, 4 or 8 items, sub-pies): it is prior art since the 1960s–80s and the
    marking-menu patents (US 5,689,667 family) have expired.
  - Do not build, without legal advice: a wedge that sets a value by angle (Wacom, US 7,941,765) or items
    sized or spaced by priority with gesture-opened sub-menus (Apple, US 9,733,796); both are listed as in
    force until 2030. No radial-menu patent of 3Dconnexion was found in a web search (2026-12-03), which is
    not proof. Own name and own look; a proper freedom-to-operate check before any commercial release.

## Rules that stay

All standing rules in `CLAUDE.md`: hand-back, device safety, never write 3DxWare's files, never block the
main thread on another app, stable identifiers, naming. A locked Mac still gets no input from any device.

## Verification for every task

`scripts/test.sh` green (the pre-commit hook runs it), `scripts/test.sh --release` before a stage is called
done, README and this plan updated in the same change, and the maintainer's hands on the device at the end
of each stage.
