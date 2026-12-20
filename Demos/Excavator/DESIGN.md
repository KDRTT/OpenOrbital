# Moon Excavator: the window's design

Drawn in FigCraft (file `excavator-demo.figcraft` in the maintainer's design folder, made by a re-runnable build
script there). The pictures in `design/` are 2x exports of its frames. This file is the spec: sizes are in points at
1x, colours are the token values. Build it in AppKit or SwiftUI over a SceneKit view.

| Picture | Frame |
|---|---|
| `design/01-window-two-devices.png` | Window · two devices |
| `design/02-window-one-device-keyboard.png` | Window · one device + keyboard |
| `design/03-window-not-connected.png` | Window · Not connected |
| `design/04-window-stopped.png` | Window · Stopped |
| `design/05-window-cargo-loaded.png` | Window · Cargo loaded |
| `design/06-device-empty.png` | Device · Empty (640 × 150) |
| `design/07-device-carrying.png` | Device · Carrying (640 × 150) |
| `design/08-window-movement-only.png` | Window · Movement only |
| `design/09-window-toast.png` | Window · Toast |
| `design/10-window-labels-hidden.png` | Window · Labels hidden |

The control scheme behind the panels is `CONTROLS.md` (version 2, 2026-12-20): one cap moves the grapple, the other
drives and turns the cab. The pictures `design/built-*.jpg` are the app's own renders, to compare: `built-two-devices`,
`built-one-device`, `built-cab` (`-snapshot`), `built-in-reach` and `built-finish` (`-play … -scale 2`).
`design/app-icon.png` is the app icon (drawn in code by `AppIcon.swift`, `-make-icon`) at 1024 (shown at 384), 256, 128, 64,
32 and 16 px on light and dark, with 32 and 16 also magnified 4×.

**After the three reviews (2026-12-20)** the window changed; the section "Since the reviews" below is the spec where it
differs from the older text further down, and the frames 01–10 were rebuilt to match the app.

## Since the reviews (2026-12-20)

- **Window:** smallest content size 1160 × 700 (set on the window): there no card overlaps another and no text is cut,
  in every state. Captions are at least 12 pt everywhere (key caps 12 medium, gesture captions 12 medium, source chip 12
  medium). Every button, the view switch, the cargo card and the sticks have VoiceOver labels.
- **In the cab view** the cards use `hud/card-cab` (#0E0F12 at 98.5 %) instead of `hud/card` (92 %), so the boom never
  shows through their text.
- **Connection card:** the text column is at most 300 wide. Under the status line, one line per hand, 12 regular,
  `text/tertiary`: "Arm: SpaceMouse Enterprise", "Drive: SpaceMouse Wireless" ("keyboard" for a hand without a device).
  Under them, with two devices, a small Button "Swap devices" (12 semibold, line 16, padding 10 × 2). The status may wrap
  to two lines. New states: **Movement only** "Movement only · add the demo's recipe in Open Orbital for keys and the
  screen" (connected, but the server granted movement only); **closed** "Open Orbital closed the connection (too many
  messages)" (waiting 10 s).
- **View switch:** under it, 6 pt below, the camera hint, 12 regular, `text/tertiary`, centred: "Drag: orbit · Scroll:
  zoom · R: reset" outside, "Drag: look around" in the cab; shown until the camera in use has been moved once; not at the
  finish.
- **Task card:** "Load 3 pods onto the pad" (15 semibold, line 20, `text/primary`); under it, right-aligned, gap 8:
  "1 / 3 loaded" (12 medium, line 16, `text/secondary`) and the three pips (24 × 8, gap 4).
- **Guidance strip** (under the top row, 8 pt below it, 62 high, centred, items top-aligned, gap 6):
  - the **hint line**: a capsule, card fill, hairline, padding 14 × 4, 13 medium, line 20, `text/primary`: "Drive near a
    pod and lower the grapple onto it" · "In reach: press Grip (space)" · "Carry it over the pad" · "Over the pad: press
    Release (⇧ space)"; none while stopped or after the task.
  - the **toast**: a capsule, `accent/fill`, padding 14 × 4, 13 semibold, `accent/on`: "Gripped", "Nothing in reach",
    "Dropped beside the pad", "Loaded 2 / 3"; 1.5 s, one at a time.
- **Hand panels** (320 wide, padding 16, gap 12):
  - Header: title, then the source chip, then the **labels switch** (24 × 22 capsule, `hud/control`, a 12 pt icon,
    `text/secondary`; T toggles too; it hides the rows of both panels and is remembered).
  - **Stick row**, centred, gap 6: a 62-wide column for the **limit word** (12 semibold, `accent/fill`, up to two lines:
    Full reach, Too close, Boom limit, Ground, Site edge, Lander in the way, Rock in the way, Rotation limit); the stick
    (88); on the Arm two **slim bars** (8 × 72 capsule filled from the middle, up for positive, its word under it, 12
    medium `text/tertiary`: "Lift", "Tilt"; 26 wide each); a 62-wide column for the **Holding** mark on the Arm (a
    capsule, `accent/fill`, 12 semibold `accent/on`, padding 7 × 2) while a pod is held.
  - **Both sticks show the cap from above:** pushing either cap away moves its dot up. Drive: dot = steer (x) and drive
    (y), the arc = the cab's turn. Arm: dot = push/pull only (never sideways), the arc = the grapple's rotation; lift/press
    and tilt are the two bars.
  - Rows (unless the labels are hidden): gesture caption 76 wide; the texts name their object once: Drive "Drive forward
    / back", "Steer left / right", "Turn cab left / right", "Not used"; Arm "Grapple out / in", "Grapple up / down",
    "Tilt grapple in / out", "Rotate grapple left / right", "Not used".
- **Command bar:** one row only (Grip, Release, Home, Stop), the same height in every state; Swap devices moved to the
  connection card. Grip is disabled only while a pod is held. **While stopped the Home chip is active** (`accent/fill`,
  `accent/on` text); the Stop chip stays normal.
- **Stopped banner:** "Stopped. Press Home (H) or click Home." (no second line), over the scrim, centred.
- **Finish banner:** no scrim; at the top of the space between the rows (the finish camera puts the lander below it).
  Title "Cargo loaded. Lift-off." with the check icon; then "3 pods in 1:42" (15 semibold, `accent/fill`); "The 3D mouse
  began as a control for space robot arms." (13 regular, `text/secondary`); "Home (H) to start again" (13 regular,
  `text/secondary`).
- **In the scene** (colours as below): a pod that Grip would hold has two amber rims (unlit `accent/fill`, at its top and
  foot); the pad's outer ring lights amber while a held pod is over it; the **drop line** is an unlit rod 5 cm thick from
  the jaws (or the held pod's bottom) to what is under it, with a 0.3 m ring there: white at 75 %, amber over a pod
  (nothing held) or over the pad (holding). The pad is beside the lander with four corner marks of its own in the middle;
  a big rock (0.6 m radius, 1.3 m high) stands in front of the third pod.


The keys' icons are this demo's own set, `excavator-icons.openorbital-recipe` (drawn in `excavator-icons.figcraft` in
the same design folder; `design/icons.png` is drawn from the recipe). The device frames draw the set's real icons
(path data taken from its build script).

## What is a placeholder and what must match

- **The scene is a placeholder.** It only shows where things sit: grey plain, black sky, the Earth low over the
  horizon (right of centre), the excavator in the middle seen from behind and above, a lander on a marked pad to the
  right, cargo pods lying around. Build the real scene in SceneKit with the scene colours below; the shapes in the
  pictures are not a model to copy.
- **The HUD must match:** layout, sizes, texts, colours and states.
- The device frames are illustrations of what Open Orbital draws from the demo's recipe blocks. Open Orbital renders
  them, not the demo; they show the intended blocks, labels and states.

## Window

- Content 1180 × 720 (resizable is fine: the HUD keeps its margins and the rows stretch). Dark only.
- Layers, back to front: the 3D view (fills the window) → in Stopped and Cargo loaded a scrim (`hud/scrim`, the whole
  window) → the HUD.
- **HUD** = a vertical stack, padding 20 on all sides, top row at the top, bottom row at the bottom (space between).
  A banner, when shown, sits in the space between the rows, centred horizontally.

### Top row (y 20, full width 1140)

Three parts: a left area and a right area of equal width (each takes half of what the view switch leaves), with the
view switch exactly centred between them. Items align to the top.

**Connection card** (`hud.connection`, left-aligned): card style, padding 16, gap 16, horizontal, centred vertically.
Hugs its content (378 × 72 with "2 devices" and Disconnect).
- Left: a column, gap 4:
  - `hud.title` "Moon Excavator": 15 pt semibold, line 20, `text/primary`.
  - `hud.connection.line`: a dot 8 × 8 and `hud.connection.status`, gap 8, centred. Status 12 pt regular, line 16,
    `text/secondary`. The dot is `accent/fill` when connected, `text/disabled` when not.
- Right: `hud.connection.button`, a Button (below).

| State | Status text | Button |
|---|---|---|
| Two devices | Connected to Open Orbital · 2 devices | Disconnect (Secondary) |
| One device | Connected to Open Orbital · 1 device | Disconnect (Secondary) |
| Not connected | Not connected · keyboard only | Connect (Primary) |

**View switch** (`hud.view`, centred, about 170 × 36): a pill, `hud/card` fill with a `hud/hairline` 1 pt inside border,
padding top 4, right 8, bottom 4, left 4, gap 8. Children: segment "Outside", segment "Cab", key cap with the letter at
the C key's place (shown in the user's layout). The current view's segment is Selected, the other Normal. Clicking a
segment, pressing that key or the device's View key switches. No Disabled state. The R key (reset view) has no control
and no cap. (Until 2026-12-20 a Dig | Travel switch sat here, with this one below it: both the modes and the switch are
gone.)

**Task card** (`hud.task`, right-aligned; 112 × 68): card style, padding 16, gap 8, vertical, right-aligned content.
- `hud.task.label` "Cargo 1 / 3": 15 pt semibold, line 20, `text/primary`.
- `hud.task.pips`: three pips, 24 × 8 each, gap 4, pill corners. Done = `accent/fill`, Open = `hud/key`. Pips count
  pods on the pad, left to right.

### Bottom row (bottom edge at y 700, full width 1140)

Three parts aligned to the bottom: the **Drive** panel on the left (320 wide), the command card (centred), the **Arm**
panel on the right (320 wide), space between. The drive keys sit on the left of the keyboard and the arm's on the
right, so the panels sit on the same sides.

**Command card** (`hud.commands`; 409 × 44, or 409 × 80 with two devices): card style but padding 8, gap 8, vertical, centred.
- Row 1 `hud.commands.keys`, gap 4: four command chips:

  | Layer | Label | Key | State |
  |---|---|---|---|
  | `hud.command.grip` | Grip | space | Normal; Disabled while a pod is held, and while stopped |
  | `hud.command.release` | Release | ⇧ space | Normal; Disabled while stopped; while the jaws rest fully open it reads **"Jaws open"**, Disabled (nothing to release, not broken), with the reason on the pointer |
  | `hud.command.home` | Home | H | Normal |
  | `hud.command.stop` | Stop | esc | Normal; Active while stopped |

- Row 2, only with two devices: Button "Swap devices" (Secondary), centred. It swaps which device is the arm.

**Hand panel** (`hand.drive`, `hand.arm`): card style, fixed width 320, padding 16, gap 12, vertical. Height hugs: the
Arm panel (five rows) is 24 taller than the Drive panel (four rows); the panels keep their bottom edge.
- Header, full width, space between, centred: the title "Drive" / "Arm" (13 pt semibold, line 20, `text/primary`)
  and the source chip.
- The indicator, centred: the stick (88 × 88), and on the Arm panel the tilt bar 8 to its right.
- Rows, vertical, gap 4. Each row 20 high, gap 8: the gesture (11 pt medium, line 14, `text/tertiary`, 64 wide),
  the two actions joined by " / " (12 pt medium, line 16, `text/primary`, fills the rest, one line), and on a
  keyboard hand two key caps 4 apart (the first action's key first). An unused row reads "Not used": caption and
  text `text/disabled`, no key caps.

| Panel | Gesture | Text | Keys (US layout) |
|---|---|---|---|
| Drive | Push or tilt | Drive forward / Drive back | W S |
| Drive | Sideways | Steer left / Steer right | A D |
| Drive | Twist | Turn cab left / Turn cab right | Q E |
| Drive | Lift / press | Not used | |
| Arm | Push / pull | Grapple out / Grapple in | I K |
| Arm | Lift / press | Grapple up / Grapple down | P ; |
| Arm | Tilt | Tilt in / Tilt out | J L |
| Arm | Twist | Rotate left / Rotate right | U O |
| Arm | Tilt sideways | Jaws left / right | , . |

On a Belgian keyboard the window shows Z S, Q D, A E and I K, P M, J L, U O, ; :. The fifth row fits the 320 wide panel
with its two key caps; the Arm panel is 24 taller than the Drive panel, and the window's smallest size (1160 × 700) still
holds both panels, the command card and the banner without overlap (checked with `-snapshot`).

**Stick** (88 × 88): back to front
- ring: circle 88, fill `hud/control`, border 1 pt `hud/hairline` inside;
- cross: a horizontal line 72 × 1 at (8, 44) and a vertical line 1 × 72 at (44, 8), `hud/hairline`;
- dead zone: circle 16 at (36, 36), border 1 pt `hud/hairline`, no fill;
- twist arc (only while the hand moves and twists): a ring segment of the outer circle, inner radius 0.86 of the outer,
  fill `accent/fill`, from 12 o'clock, clockwise for a clockwise twist; sweep = |twist| × 90°. Drive: the cab's turn
  (Turn cab left runs anticlockwise). Arm: the grapple's rotation;
- dot: circle 16, `accent/fill` while the hand moves, `text/disabled` and centred when idle. Centre =
  (44 + x × 32, 44 − y × 32). **Drive** is a top view: x = steer, y = drive. **Arm** is the cap from above too: y = out
  (push away moves the dot up), x = **the side tilt** (the cap tilted right moves its top, and the dot, right). Up/down and
  the in/out tilt have their slim bars ("Lift", "Tilt"). The side tilt takes the dot's free axis rather than a third bar:
  a third 26 pt bar does not fit the row's 288 points beside the limit words and the Holding mark, and a tick on the twist
  arc would mix two turns in one ring.

**Tilt bar** (Arm only, 8 × 88, 8 right of the stick): a pill, fill `hud/control`, border 1 pt `hud/hairline`, a
6 × 1 hairline across its middle; while tilting, an `accent/fill` pill 6 wide grows from the middle, down for Tilt in
(the jaws swing down and in), up for Tilt out, 40 pt at a full tilt.

In the pictures: Window 1 drive: steer −0.3, drive 0.5, cab left 0.4; arm: out 0.6, up −0.3, tilt in 0.5, rotate right
0.3. Window 2: drive on the keyboard, W held (drive 1); arm out 0.6, up 0.4. The other windows are idle.

Source chip text: the device's name ("SpaceMouse Wireless", "SpaceMouse Enterprise") with the Device style, or
"Keyboard" with the Keyboard style.

### Banners (Stopped, Cargo loaded)

Banner: card with `hud/card-strong` fill, `hud/hairline` border, radius 20, padding 20 top and bottom, 24 left and right,
gap 8, vertical, centred. Headline row, gap 12: a 24 pt icon in `accent/text` and the title (20 pt semibold, line 24,
`text/primary`).

| Frame | Icon | Title | Subtitle (13 pt regular, line 20, `text/secondary`) | Other changes |
|---|---|---|---|---|
| Stopped | stop in a circle | Stopped — press Home (H) | none | scrim on; Stop chip Active; sticks idle (the panels show nothing while stopped) |
| Cargo loaded | check in a circle | Cargo loaded. Lift-off. | three stars (SF Symbols `star.fill` / `star`, 20 pt, amber for each won, `text/disabled` for the others), then "3 pods in 1:38" (15 pt semibold, amber), "New best!" (the same, amber) or "Best 1:42" (13 pt regular), the wink, "Home (H) to start again" | scrim on; "Cargo 3 / 3", three pips Done; lander lifted off; sticks idle |

In the pictures the banner sits at about y 223 (Stopped, 351 × 64) and y 209 (Cargo loaded, 303 × 92): centred in the space
between the top and the bottom row.

## Parts (components in the file)

All controls are pills (radius 1000) unless said otherwise.

| Part | Size and layout | Variants |
|---|---|---|
| **Card style** | fill `hud/card`, border 1 pt `hud/hairline` inside (not taking layout space), radius 20 | — |
| **KeyCap** | height 20, min width 20, padding 0 × 4, radius 4, fill `hud/key`, border 1 pt `hud/hairline`; text 11 pt medium, line 14, centred, `text/primary` | Normal; Dimmed: fill `hud/control`, text `text/disabled` |
| **Button** | padding 4 × 12 (28 high), text 13 pt semibold, line 20 | Secondary: fill `hud/key`, text `text/primary`. Primary: fill `accent/fill`, text `accent/on` |
| **ModeSegment** (the view switch) | padding 4 × 12 (28 high), text 13 pt semibold, line 20 | Selected: fill `accent/fill`, text `accent/on`. Normal: no fill, text `text/secondary` |
| **CommandChip** | padding top 4, right 4, bottom 4, left 12; gap 8; label 13 pt medium, line 20; then a KeyCap | Normal: fill `hud/control`, label `text/primary`. Disabled: fill `hud/control`, label `text/disabled`, key cap Dimmed. Active: fill `accent/tint`, label `accent/text` |
| **SourceChip** | padding 4 × 8, gap 4: a 14 pt icon and the name, 11 pt medium, line 14 | Device: fill `accent/tint`, icon and text `accent/text`, joystick icon. Keyboard: fill `hud/control`, `text/secondary`, keyboard icon |
| **Pip** | 24 × 8 | Done `accent/fill`; Open `hud/key` |
| **HandRow**, **Stick**, **TiltBar**, **Banner** | above | — |

Icons in the window are Phosphor (regular): joystick, keyboard, stop-circle, check-circle. SF Symbols of the same meaning
are fine in the app (gamecontroller / keyboard / stop.circle / checkmark.circle). On the device the keys show this
demo's icon set (`excavator.grip`, `release`, `cab`, `home`, `stop`; the blocks `excavator.cargo` and the machine's
`excavator.excavator`).

## Tokens

Font: SF Pro Text (system font) for the HUD; the device frames use SF Pro Display.

**Colour** (`Color` collection, mode Dark; values via the `Palette`):

| Token | Value | Use |
|---|---|---|
| `bg/sky` | #000000 | window background, sky |
| `hud/card` | #0E0F12 at 92 % (#0E0F12EB) | cards, view switch |
| `hud/card-strong` | #0E0F12 at 96 % (#0E0F12F5) | banners |
| `hud/scrim` | #000000 at 40 % (#00000066) | over the scene while a banner shows |
| `hud/control` | #FFFFFF at 8 % (#FFFFFF14) | chip fills, stick ring, dimmed key caps |
| `hud/key` | #FFFFFF at 12 % (#FFFFFF1F) | key caps, Secondary button, open pips |
| `hud/hairline` | #FFFFFF at 10 % (#FFFFFF1A) | borders, stick cross |
| `text/primary` | #F2F3F5 | |
| `text/secondary` | #B0B4BA | |
| `text/tertiary` | #9A9FA6 | captions (the gesture names) |
| `text/disabled` | #868B92 | greyed and dimmed text, idle dot, not-connected dot |
| `accent/fill`, `accent/text` | #F2A93B (amber) | the active state, selected segments, live dot and arc |
| `accent/on` | #17181B | text on amber |
| `accent/tint` | #F2A93B at 16 % (#F2A93B29) | device chips, active Stop chip |

Scene colours (for the SceneKit materials; adjust to the light, keep the hues):

| Token | Value | |
|---|---|---|
| `scene/ground`, `scene/ground-far` | #5E6166, #4A4D52 | plain, distant band and ridge |
| `scene/crater`, `scene/rock` | #55585D, #3F4247 | |
| `scene/shadow` | #000000 at 40 % | |
| `scene/earth`, `scene/earth-night` | #3D7BD9, #000000 at 55 % | the only blue in the app |
| `scene/machine`, `scene/machine-dark` | #F2A93B, #26282C | the excavator: amber house and boom, dark arm and parts |
| `scene/track`, `scene/glass` | #17181B, #0E0F12 | tracks and grapple jaws, cab glass |
| `scene/pod`, `scene/pod-band` | #C4C7CC, #868B92 | cargo pods |
| `scene/lander`, `scene/lander-dark` | #D9D9D9, #868B92 | lander body, legs and engine |
| `scene/pad`, `scene/pad-mark` | #55585D, #FFFFFF at 24 % | pad and its two rings |

Device screen colours (`Screen` collection): `screen/bg` #000000, `screen/tile` #333333, `screen/tile-dim` #1C1C1C,
`screen/track` #4A4D52, `screen/label` #D9D9D9, `screen/dim` #868B92, `screen/accent` #F2A93B,
`screen/on-accent` #17181B.

**Spacing:** 4, 6 (device screen only), 8, 12, 16, 20, 24. **Radius:** key cap 4, control 8 (device keys and blocks),
card 20, pill 1000.

**Type** (size / line height): caption 11/14, label 12/16, body 13/20, title 15/20, banner 20/24; device label 15/20,
device value 18/24. Weights: titles and buttons semibold (600), labels and chips medium (500), status and subtitle
regular (400).

## Scene

The 3D scene under the HUD (`Sources/Excavator/MoonScene.swift` and the files it names). Colours are sRGB hex; PBR is
SceneKit's physically based model; values are what the code uses.

**Light.** One directional sun from the left behind the default camera, 14° up (towards it: −0.44, 0.25, 0.86), intensity
2600, warm white #FFF6EC; shadows black, 4 cascades of 2048 px over 80 m (low: 2 of 1024 over 45 m), 6 samples, radius
1.2. Earthshine: directional from the Earth's side, intensity 80, #C9D3E6, no shadow. The sky's lighting environment is
black above the horizon and lit regolith below (intensity 0.5), so faces in shade keep a little form from the ground.
Work lights: two spots on the cab's roof (70, 70° cone) and one on the boom (50, 60°), #FFE9CC, reach 18–26 m, constant
for the first 2.5 m so they never burn the machine; the lander's floodlight on the pad (40); the pad's amber lamp (20,
only while lit); the rack's lamp over its front (30); the plume's light (120 × thrust, 400 at the ignition's flash). The
machine is never lit by its own lamps (its light category).

**Camera.** HDR, no exposure adaptation, exposure −0.85 EV, white point 3, contrast 0.08, vignette 0.35; bloom 0.8 above
2.2 (only lamps, the drop line, the reticle and the plume reach it); ambient occlusion 1.1 over 0.6 m. Low: no bloom, no
ambient occlusion. After a hard stop (`stoppedHard`) the eye shakes up to 4 cm, damped in about 0.3 s (never in pictures).

**Materials.**

| Part | Material |
|---|---|
| Regolith | PBR; colour from a 1024 px map over 192 m (#4C4F54 … #777A7F, darker crater floors, baked crater shadows), ×4 to make up for Lambert shading under a grazing sun (the Moon hardly darkens there); 4 m tiling normal map, 2.9 m speckle, roughness 0.86–0.98 |
| Rocks | PBR #5A5D62, roughness 0.92, dust (linear 0.17) on faces that look up |
| Paint | amber #F2A93B (house, boom, cab, grapple head; roughness 0.55) and dark #2B2D31 (arm, frames, hood panel; 0.7), both with worn edges and dust rising from the bottom; the counterweight cast grey #3C3E43 with an amber band, grille and two tail lamps; panel seams on the engine cover |
| Tracks, steel | #26272A dusty, metalness 0.35 / 0.6; rods #B4B7BC metal, roughness 0.35 |
| Cab glass | #101216, 70 % opaque, soft sheen, one-sided (not drawn from inside) |
| Pods | #C4C7CC painted, frame and ribs #34363B, band #2A2C30; everything inside the pod's own cylinder (r 0.35, h 0.70) |
| Grapple | head: the core's capsule (r 0.15) in amber with a steel ring; tines and links: the core's capsules (r 0.04) in steel and dark; tilt pin, yoke and side-tilt pin in steel inside the head's capsule |
| Rack | the core's boxes: walls and back #4A4E55 ribbed steel panels, roof, base and posts in dark paint, cradle and shelf #2E3034; stencilled slot numbers 1 and 2 |
| Lander | foil #D1B987 metal with large soft crinkles, paint #D2D3D5 (roughness 0.38), engine #3B3631 |
| Pad | #6A6D72 sintered tiles, markings #C9CBCF, 16 lamps #F2A93B (dim 0.12, lit 4–6) |
| Marks | drop line and reticle white (1.2) or amber #F2A93B (3); pod rim #F2A93B (6) and its ground halo; a racked pod in reach shows only the rim round the end that sticks out |
| Earth | the only blue: oceans #1D4F9C/#123A7A, land #8A7F66/#5E6A4A, clouds; its day and night are shaded in its own shader |

**Effects** (from `site.events` and `site.visual`). Track dust: billboards from where the shoes leave the ground, about 70
a second per track for each m/s of `leftTrack`/`rightTrack`, 10–26 cm, #CDCFD2, ballistic at 1.62 m/s², gone when they land
(no drag, no haze); at most 700. `podLanded` and `podBounced`: a ring of grains thrown outward, scaled by the speed (a third
as much off a pod, the lander or the machine). `podHitByTracks`: a low spray of grit. `podHitByGrapple`, `podsCollided`: a
few grains shaken off. `podLeftRack`: dust trickling from the slot's mouth. Track marks: 260 segments per track, one
continuous pressed band per track with faint cross bars, fading over the oldest half. Lift-off: the plume (a soft cone and
a hot core under the bell, flickering) sized by `thrust`, its light on the ground, a flash at ignition, a dust sheet
spreading to about 11 m and 72 radial streaks from ignition on, fading as the lander climbs past 12 m; a function of the
time since loading ended, so pictures and play agree. The chassis leans (`pitch`, `roll`) and the boom bounces
(`boomBounce`); a held pod follows the drawn grapple. A soft contact shadow under the machine and dust at the rack's feet.
The beacon flashes amber.

## Device screens (640 × 150)

The device's screens (one for each mode, in one screen file, `screens/excavator.openorbital-layout`) are specified in
`SCREEN.md`, with their pictures in `design/device-*.png`. The task card's small mark "★ 1 perfect" (12 pt semibold,
amber, before "1 / 3 loaded") appears after a perfect drop.

**Limit words** (amber, 12 pt semibold, 62 wide) take up to three lines and shrink to 80 % when needed, so the longest,
"Load against the machine", shows whole.

## Decisions taken in the design

- **The hand panels are lists of rows, not a cross of labels round the stick:** the arm has four motions and the
  drive three, which a cross cannot hold. Gesture, action and keys read as one line, as in the CONTROLS.md table.
- **Swap devices sits alone in the command card's second row**, shown only with two devices; with one device the card
  is one row.
- **Grip and Release follow the jaws, not the cargo:** Grip is Disabled while the grapple is fully closed, Release
  while it is fully open, so a missed grip can always be opened again.
- **The view switch sits at the top centre**, where the mode switch was: the modes are gone.
- A hand panel on the keyboard is as tall as one on a device (key caps sit in the rows).
- One accent (amber) for the machine and every active state; blue only for the Earth. No manufacturer or agency names,
  colours or craft.
