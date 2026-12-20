# Moon Excavator: two caps, one machine

A small Mac app with an excavator on the Moon. It loads three cargo pods onto a lander's pad. One SpaceMouse moves the
grapple, the other drives the machine and turns its cab, through Open Orbital's motion stream. With one device the keyboard
drives; without a device the keyboard does both.

It is a functional demo with a small game around it (a clock, a best time, stars). It is not part of Open Orbital and does
not depend on its code: it only speaks the motion stream.

The 3D mouse grew out of space robotics: a control ball made to steer robot arms, tried on a Space Shuttle mission in 1993.
This demo gives it a wink, and puts it back to work on the Moon.

## What it shows of Open Orbital

| Function | In the demo |
|---|---|
| Two devices at once (stream version 2) | One cap moves the grapple, the other drives and turns the cab, each with its own movement |
| All six axes of a cap | The arm hand uses push/pull, lift/press, tilt, sideways tilt and twist; the drive hand push, slide, tilt and twist |
| Keys over the stream | Grip, Release, View, Home, Stop |
| Live blocks, with tone and icon (stream version 2) | Four: what to do next ("Pod in reach · Grip now" in green), the cargo count, the grapple's reach, the clock against the best time |
| Modes (`context`) | Seven, each with its own screen: `empty`, `inreach`, `pulling`, `carrying`, `overpad`, `stopped`, `finished`, with fallbacks |
| Keys that cannot run (`unavailable`) | Grip is grey while a pod is held, Release while the grapple is fully open, both while stopped: on the device's built keys too |
| One screen file for every mode (layout version 2) | `screens/excavator.openorbital-layout`: the demo's screen for each mode, with pulsing keys, in one file and one review sheet |

## Build and run

Needs macOS 13 or later and Swift 6 (Xcode or the Command Line Tools).

```bash
cd Demos/Excavator
swift test           # the stream client, the hands, the machine and the task
swift run Excavator  # run it straight from the package
./make-app.sh        # or build "build/Moon Excavator.app" (needed for its recipe: see below)
```

The app icon is drawn by the app itself, like the rest of the demo (no picture files): `Sources/Excavator/AppIcon.swift`,
with a simpler, larger machine at 16 and 32 px. `Excavator -make-icon <folder>` writes `AppIcon.iconset` there and quits;
`make-app.sh` calls it, turns the set into `Contents/Resources/AppIcon.icns` with `iconutil` and signs the bundle after.
`swift run Excavator` sets the same drawing as the Dock icon. Open Orbital asks macOS for the bundle's icon, so the recipe
needs nothing for it. The sizes side by side: `design/app-icon.png`.

## Driving

The full scheme and its reasons are in `CONTROLS.md`. In short: **the arm hand moves the grapple, not the joints.** Push the
cap away and the grapple goes straight out; lift it and the grapple goes straight up. Boom and arm follow by themselves
(inverse kinematics), as on a space station's robot arm. **The drive hand drives** (push away/pull), **steers** (slide or
tilt sideways; with no push it turns the machine on the spot) and **turns the cab** (twist).

| Cap gesture | Arm hand | Drive hand |
|---|---|---|
| Push away / pull | Grapple out / in | Drive forward / back |
| Tilt forward / back | Tilt the grapple in / out (curl / dump) | Same as push: forward / back |
| Lift / press | Grapple up / down | Not used |
| Slide right / left | Not used | Steer right / left |
| Tilt right / left | Tilt the grapple right / left about the wrist (the side tilt, ±40°) | Same as slide: steer |
| Twist anticlockwise / clockwise | Rotate the grapple left / right | Turn the cab left / right |

- "Out", "up" and "steer" are the machine's own directions (out = along the boom, forward = where the tracks point), not
  the camera's. In the cab view they are also the screen's.
- Each motion goes at a speed: the further you push, the faster (grapple 1.0 m/s out, 0.8 m/s up; driving 2.0 m/s;
  turning on the spot 0.6 rad/s; the cab 0.9 rad/s). A dead zone (slides 0.10, tilts 0.12, twist 0.15) and a slow start
  make small moves precise. Boom and arm keep to their own top speeds: a move that would ask more is slowed as a whole,
  so the grapple's path stays straight.
- **Inertia:** every speed is reached and lost at a set rate (the grapple point 3 m/s² up to speed and 4 m/s² down, tilt
  and rotation 3 rad/s², the cab 1.5 rad/s², the tracks 2.5 m/s² and 4 m/s², their turn 3 rad/s²), so the machine
  starts and stops like a heavy thing. A 0.1 s tap at full deflection still moves the grapple only about 2.5 cm, and a
  small deflection still reaches its own speed. **Stop** freezes everything at once.
- **Cross-talk:** on the arm hand push/pull and tilt are a pair: a tilt counts only when it is clearly larger than the push
  (1.5 times), otherwise the push wins, so pushing out does not curl the grapple. The side tilt counts only when it is 1.5
  times the larger of the curl and the twist, so an honest twist or curl never tilts sideways; with no input and within
  4° of centre it eases back to exactly 0, and Home centres it. On the drive hand a slide and the tilt
  the same way mean the same: the larger counts, not the sum.
- **Limits:** every joint has its range (the boom up to 75°, the grapple's tilt ±100°), the jaws never go below the
  ground, the grapple never into the house, the lander or the big rock. At a limit the blocked motion stops and the others
  go on: at full reach the grapple still goes up and down along the edge, at the boom's top limit up and in still move
  (the arm slides the grapple along that edge; in, there, follows the arc round the boom's tip), on the ground it still
  goes out and in. When only the grapple's tilt joint is at its end, the position wins and the grapple's angle gives.
  The panel of the hand whose motion is stopped says why, in a few words, while it lasts: Full reach, Too close, Boom
  limit, Ground, Site edge, Lander in the way, Rock in the way, Pod in the way, Rack in the way, Side tilt limit, and for a
  held pod Load on the ground, Load against the lander, … the rock, … the rack, … the machine.
- **The cab turns without end** (no stop at half a turn); Home takes it back the short way.
- **The tracks** cannot drive into the lander or the big rock, and push a pod on the ground ahead of them instead of
  driving over it. Other rocks and the craters are decoration.
- **The grapple opens and closes only with Grip and Release** (the device keys, the window's buttons, space and shift-space),
  never with a movement of the cap. **Grip on jaws that are already closed and hold nothing opens them**, so a grip made
  too early is never a dead end; Grip is grey only while a pod is held. **Release is grey while the jaws rest fully
  open**: the window's chip then reads "Jaws open" (nothing to release). While stopped both are grey: they do nothing
  until Home.
- **At rest the grapple hangs plumb with its jaws fully open**, also after Home.
- **Which device is which hand:** with two devices the first in Open Orbital's list (the SpaceMouse Enterprise) is the arm
  and the other drives; the connection card names them ("Arm: SpaceMouse Enterprise · Drive: SpaceMouse Wireless").
  With one device it is the arm and the keyboard drives. **Swap devices** (in the connection card, shown with two
  devices) changes it; the choice is kept by the device's id.
- **The machine stops by itself** when a device's messages stop for 250 ms after one that was not zero.

**The keyboard** always works, and drives a hand that has no device. Keys are bound by their place on the keyboard, not by
their letter; the window shows the letters of your own layout. A held key grows to full speed in 0.3 s, so a tap is a small
move.

| | Drive hand (US) | Arm hand (US) | On a Belgian keyboard |
|---|---|---|---|
| Push away / pull | W / S | I / K | drive Z / S, arm I / K |
| Sideways / tilt | A / D (steer) | J / L (tilt in / out) | Q / D, J / L |
| Twist | Q / E (cab left / right) | U / O (rotate left / right) | A / E, U / O |
| Lift / press | | P / ; (up / down) | P / M |
| Tilt sideways | | , / . (side tilt left / right) | ; / : |

| Command | Key | Button | From Open Orbital |
|---|---|---|---|
| Grip | space | Grip | the recipe's Grip key |
| Release | shift-space | Release | the recipe's Release key |
| View | C (the C key's place) | Outside / Cab | the recipe's View key: the outside view or the view from the cab |
| Home | H | Home | the recipe's Home key: each joint eases back to rest at its own pace (at least 1 s, longer from far away; a held pod stays held), a stop is cleared; after the task (also during the lift-off) the machine goes back to its start and the task starts again |
| Stop | esc | Stop | the recipe's Stop key (and the device's Esc key with the screen file): everything freezes at once until Home; the Home button turns amber |
| Reset view | R (the R key's place) | none | none: a window key only |
| Hide labels | T (the T key's place) | the small switch in each panel's header | none: the panels shrink to their header and stick, so more of the scene shows; remembered |

## The camera

Outside, the camera looks at **the work**: its centre is a point 0.6 of the way from the tracks to the grapple (on the
ground), followed quickly (0.4 s), so the grapple stays in view when the cab turns. It starts from the side and above
(0.9 rad to the right of the boom, the side away from the cab's window; 34° down; 20 m away) so out and in read as
sideways motion and the pad, the pods and the grapple are visible. You can move it with the mouse (on the 3D view, not on
the cards):

- **Drag** (left button) to orbit: all the way round, from just above the ground to nearly straight down.
- **Scroll** (wheel or two fingers) or **pinch** to zoom, between 7 and 45 m. The eye never comes closer than 5 m to the
  tracks' centre, so it never enters the machine.
- **Double click**, or **R**, brings the default view back, smoothly. The camera never goes below the ground.
- The orbit is relative to **the cab's direction in the world** (tracks plus cab), followed smoothly (0.6 s), because the
  arm's controls are the cab's: from behind and to the side of the cab, pushing the arm cap away moves the grapple away
  from you and "jaws right" is the screen's right at every cab angle. The tracks turning under a cab that keeps its world
  direction turn nothing. The tracks may then point anywhere on the screen (as on a real excavator, driving is the tracks'
  own forward): an amber chevron on each track frame points forward (the idlers are at the front, the toothed sprockets at
  the back), and while the tracks move an amber arrow on the ground ahead of them shows "forward".
- A faint hint under the view switch, "Drag: orbit · Scroll: zoom · R: reset" ("Drag: look around" in the cab), stays
  until the camera has been moved once.
- The horizon stays level, always: the camera is built from its place and its target with the world's up, never with a
  roll.
- **At the finish** the camera eases (3.5 s) to frame the lander, below the banner, and tilts up with the lift-off for
  its first 30 m, then stays. Home gives the normal view back.

**Cab view** (**C**, the device's View key, or Outside / Cab at the top) puts the camera at the operator's eye in the house,
looking down at the work (60° field of view; the boom runs up the picture's right side). It turns with the house and
travels with the machine; the cab's own body is hidden so it does not cover the picture, and the cards are nearly
opaque so the boom never shows through their text. A drag looks around within limits (60° sideways, 35° down, 25° up);
double click or **R** centres it; zoom does nothing.

## The task

The task card says it: **"Load 3 pods onto the pad"**, with "1 / 3 loaded", three pips and, after a perfect drop, "★ 1
perfect". The pad is a marked cargo area (two rings and four corner marks) beside the lander. Two pods lie in a **rack**
(two slots, one above the other, their ends sticking out towards the start); the third lies on the ground behind a big
rock, so the grapple has to be lifted over it.

**A pod on the ground:** drive near it, turn the cab to it, push the grapple out over it and lower it onto the pod with
the jaws open, and press Grip. Open tines coming down over a pod within 0.45 m of their axis guide it in (the funnel).
The jaws hold a pod when it is between the tines and the grapple's axis is within 35° of straight down. **A pod in the
rack:** turn the cab to its slot, tilt the grapple level (within 25° of the slot), reach in round the pod's end, Grip, and
pull it straight out: until it is clear of the slot (0.52 m) it moves only along it ("Rack in the way" otherwise).
The **side tilt** lines the grapple up with a slot when the cab is not square to it. No part of the grapple ever goes
into a pod: a pod that cannot give way stops the machine ("Pod in the way"). The full rules: `CONTROLS.md`, section 8.

Lift, drive or turn the cab over the pad and press Release: the pod leaves the jaws with their velocity, so a release
while the cab swings or the tracks drive throws it (slowly and far, as on the Moon). Pods have weight (`CONTROLS.md`,
section 7): they fall in lunar gravity, bounce low, slide, rock and settle upright; they knock each other and stack; the
tracks push and can flick them; nothing ends inside the lander, the rock, the rack or the machine. A pod counts only when
it has come to rest on the pad ("Loaded 2 / 3" then); one that comes to rest off the pad after a release gives "Dropped
beside the pad". 1.5 s after the third rests on the pad the pods slide to the lander's side one after another, the
engine lights, and it lifts off (gently for 3 s, then fast, up to 400 m).

**The game:** the clock starts at your first input and stops when the third pod rests on the pad. The finish banner shows
the stars, the time ("3 pods in 1:38"), "New best!" or the best time, a line for the wink, and "Home (H) to start again".
★★★ within 1:30 and no pod left off the pad, ★★ within 4:00 and at most one, ★ for the finish (first guesses, chosen in
`SCREEN.md`). A **perfect drop** is released at most 0.15 m above the pad within 1.0 m of its centre and rests there.
The best time is kept between launches.

**What helps you on the way:**

- **The hint line** under the top row follows the task: "Drive near a pod and lower the grapple onto it"; "In reach:
  press Grip (space)"; "Pull it straight out"; "Carry it over the pad"; "Over the pad: press Release (⇧ space)"; and when
  the grapple's angle is what is missing, "Tilt the grapple level to reach into the rack", "Point the grapple down to grip
  it" or "Straighten the grapple to grip it".
- **In the scene:** a pod that Grip would hold now has an amber rim; the pad's ring lights amber while a held pod is over
  it; a thin line runs from the jaws (or the held pod) straight down to the ground with a ring where it meets it, amber
  when it is over a pod (nothing held) or over the pad (holding). The line is the depth cue, in both views.
- **Short messages** (1.5 s, one at a time): "Gripped", "Nothing in reach", "Dropped beside the pad", "Loaded 2 / 3"
  ("Perfect drop · Loaded 2 / 3" after a perfect drop). The Arm panel shows "Holding" while a pod is held. A gripped pod
  moves into the jaws in 0.15 s.
- **Limit words** on the panel whose motion is stopped (see "Driving").
- **The device's screen** (SpaceMouse Enterprise) changes with what you do: a big green pulsing GRIP when a pod is in
  reach, PULL OUT at the rack, a pulsing RELEASE over the pad, STOPPED and a pulsing Home after Stop, AGAIN at the finish;
  above them the next target with its distance and which way to turn the cab, the cargo count, the reach and the clock
  against your best. Every mode, block and line: `SCREEN.md`.

## How it connects

`Sources/ExcavatorCore/StreamInput.swift` is the only file that knows Open Orbital's protocol, the **motion stream**
(`docs/motion-stream.md`). It says hello with `"stream":2` and `"devices":true`, and then reads each device's cap by itself:
every motion message names its device in `d`. With a version 1 server, or when `devices` is not granted, it reads one
unnamed device as the arm. It sends back its four live blocks (with `tone` and `icon` only to a server that answered with
version 2), its mode with a fallback (`context`) and the commands that cannot run now (`unavailable`), only when they
change: the target at most 4 lines a second, the reach and the cargo 2, the clock 1, the mode and the grey keys 5.

1. In Open Orbital: own screen mode, and add the demo's three files (see "The recipe, the icons and the screen" below).
2. Build the app with `./make-app.sh`, open it and click **Connect**. It remembers that for the next start.
3. Open Orbital asks whether "Moon Excavator" may receive the movement, because this build is signed ad hoc. Allow it. Every
   new build asks again.

**Without the demo's recipe** Open Orbital grants the movement only: both caps drive the machine, but the device's keys,
its four live blocks and its modes are not there. The connection card then says "Movement only · add the demo's recipe in
Open Orbital for keys and the screen". The demo reads what each answer grants and sends only that: `show` (the blocks)
only while `blocks` is granted, `context` and `unavailable` only while `keys` is granted (a recipe with commands sent
over the stream is the sign that the demo's recipe is in use). A line that was not granted is never sent, because Open
Orbital refuses it and closes the connection after 20 refusals in 10 seconds (until 2026-12-20 that is why the connection
dropped every few seconds without the recipe). When a later answer grants more (you added the recipe while connected),
the current state goes out at once. If Open Orbital still closes the
connection for too many messages, the demo waits 10 s before it tries again and says so ("Open Orbital closed the
connection (too many messages)").

**When the demo's recipe in Open Orbital is older than the demo** (a block or a mode the old recipe does not have), Open
Orbital refuses those lines without a word, so the demo starts gently (at most one line a second for the first 12 seconds
after every answer, under the server's 20 refusals in 10 seconds), and if Open Orbital still closes the connection for too
many messages, the demo reconnects in **movement-only mode**: it sends the hello and nothing else, so the connection stays
up and the machine can be driven. The card says "Connected · movement only. The demo's recipe in Open Orbital looks out of
date: add excavator.openorbital-recipe and the screens again." Adding the new recipe (Open Orbital then sends a new
answer), or Disconnect and Connect, or a restart, brings the keys and the screen back.

- The caps drive the machine while its window is in front. To drive it from behind, switch on Settings › Apps › Moon
  Excavator › **Also in the background** in Open Orbital.
- `swift run Excavator` works too, but has no bundle id: it gets the movement after the question, and no keys or blocks.
- For a fake server: `swift run Excavator -connect YES -socket /tmp/my.sock`.

**Two devices, today.** Open Orbital reads the SpaceMouse Enterprise in own screen mode. The SpaceMouse Wireless (through its
USB receiver) is read only in own screen mode **while Open Orbital's setting "Move SolidCraft's view" is on and the
SolidCraft and receiver recipes are on**. And while SolidCraft's navigation has a device, that device's movement does not
reach the stream. This is a current limit of Open Orbital, not of the demo. With one device the keyboard drives.

## The recipe, the icons and the screen

A user adds **three files** in Open Orbital (Settings › General › Add Recipe… for the first two; the screen file by a
double click, or Settings › Screen › Open a Screen File…):

1. `excavator-icons.openorbital-recipe`: the demo's own icon set (prefix `excavator`, version 1.3, 19 icons): grip,
   release, cab (View), home and stop for the keys; pod, rack, liftoff and target for the screen's modes and live blocks;
   and travel, dig, excavator, boom, arm, swing, cargo, lander, pad and earth for your own screens. `design/icons.png`
   shows them all, drawn from the recipe's path text as Open Orbital draws them. Without this file the keys show a dashed
   square in place of each icon.
2. `excavator.openorbital-recipe`: the app recipe, format version 2, version 2.2. All six axes; seven modes (`empty`,
   `inreach`, `pulling`, `carrying`, `overpad`, `stopped`, `finished`); five commands whose keys go over the stream
   (`"run": "stream"`; Grip and Release name their `appCommands`, so their keys turn grey when the demo says they cannot
   run); four live blocks (`excavator.target`, `excavator.cargo`, `excavator.machine` labelled Reach, `excavator.clock`);
   and two blocks of keys for screens of your own (`excavator.grapple`: Grip, Release and View; `excavator.controls`:
   View, Home and Stop, or Home and Stop).
3. `screens/excavator.openorbital-layout`: **one** screen file (layout format version 2) with the app's own screen and a
   screen for each mode, the device's Esc key as Stop and its Fit key as Home. One review sheet, one Replace. It is written
   by `screens/make-screens.py`; the screens, mode by mode, and how they were checked: `SCREEN.md` and
   `design/device-*.png`.

- The icons are not only for this demo's keys: once the set is added, any key or block can use them in the block editor's
  icon picker (search "grapple", "lander", or in Dutch "grijper", "cabine").
- The set was drawn in FigCraft for this demo (file `excavator-icons.figcraft` in the maintainer's design folder, made
  by a build script that also writes this recipe, so the drawing and the recipe cannot differ). Own work, no
  manufacturer's or agency's shapes, licence MIT. Lines on Lucide's 24 grid, so they sit beside the built-in icons.
- All three files pass Open Orbital's own validator (`OpenOrbital --validate-recipe <file>`, which also checks screen
  files of both versions).

## The look

The Moon as photographs show it, with a small machine on it: one hard, low sun (14° up) with long, nearly black shadows,
no atmosphere, a faint cool earthshine, a black sky with stars and the Earth. **There are no asset files:** every model,
texture and effect is made in code at start-up (`Sources/Excavator/Scene*.swift`, `ExcavatorModel.swift`,
`LanderModel.swift`, `RackModel.swift`), from seeded noise, so every run and every picture draws the same Moon.

**The scene draws the simulation exactly** (`CONTROLS.md`, "For the scene"): the grapple is the core's own shapes (the
head's capsule, three tines of its length and radius at `Grapple.tineOffset(opening)`, their links), so a drawn tine never
cuts into a pod (checked: drawn and simulated tines agree to under 0.01 mm in every playtest picture); the pods are bodies
at their `drawPosition`, turned to their `axis` and `spin`; a held pod follows the drawn jaws (with the machine's weight);
the side tilt is a yoke and a second pin at the wrist; the rack is its collision boxes; the tracks run at their own
speeds and travel; the chassis leans and the boom bounces (`site.visual`); dust, scrapes, the slot's trickle, the
ignition's flash and a small camera shake after a hard stop come from `site.events`; the plume's size and light follow
the `thrust`.

- **Procedural:** the regolith's micro-relief, pebbles and grain (a tiling normal map and speckle), its broad tonal swathes,
  the craters' darker floors, bright ejecta and the shadows the sun casts inside them (baked: the sun never moves), the
  rocks (noise-pushed icosahedra), the hills on the horizon, the star field, the Earth (oceans, land, clouds, ice), the
  worn and dusty paint, the lander's crinkled foil, the pad's markings, the rack's ribbed panels and slot numbers, and the
  track print. Pebbles are real meshes scattered at random (a tiling texture made them a visible pattern).
- **The ground stays flat for the simulation.** Inside the site the craters are at most 5 cm deep as geometry; their depth
  is in the normals and the baked shadows.
- **Effects:** treads that move with each track's travel, track marks left behind the machine (two pressed bands that
  fade), dust thrown by the tracks, by a landing or bouncing pod and by a scrape in flat arcs that fall straight back, a
  trickle from a rack slot, the engine plume with its light and an ignition flash, a dust sheet and streaks at lift-off,
  work lights that light the ground, a lamp over the rack, an amber beacon.
- **Cost:** built in about 0.18 s (textures 0.09 s) in a release build on Apple silicon; a debug build (`swift run`)
  takes several seconds, as its noise loops are not optimised. The heaviest frame measured (the default view, 2360 × 1440
  px, 4× MSAA, offscreen with read-back) renders in about 13.5 ms (the lift-off with its plume 6.6 ms); at 1180 × 720 px
  about 5 ms.
- **`-graphics low`** (`Excavator -graphics low`, or `open "build/Moon Excavator.app" --args -graphics low`) turns off
  the ambient occlusion, the bloom and the dust particles, uses 2 shadow cascades of 1024 px instead of 4 of 2048 px and
  halves the textures, for older Macs (the same default view: about 11 ms).
- In pictures (`-snapshot`, `-play`) the effects that belong to the moment are played from a fixed seed: dust and marks
  behind moving tracks as if it had been driving like this for a few seconds, the events of the picture's step, a puff
  under a pod that is hopping and while a landing's message is young; no camera shake. Track marks from before a
  picture's moment are not kept (each picture builds its own scene).
- `design/built-*.jpg` are those pictures (1180 px wide). `built-rack.jpg` is `rack.json`'s `in-reach`, `built-finish.jpg`
  `three-pods.json`'s `finish-8s`; `built-beauty.jpg` is `-snapshot … -state two-devices -orbit-yaw 0.12 -orbit-pitch 0.08 -orbit-distance 15` (low
  along the ground towards the Earth). For developers: `EXCAVATOR_TIMING=1` prints the build time, `EXCAVATOR_BENCH=2360x1440`
  with `-snapshot` or `-play` renders the first picture's scene 30 more times and prints the time per frame,
  `EXCAVATOR_CHECK_GRAPPLE=1` prints how far the drawn tines are from the simulation's, `EXCAVATOR_LOOK="distance,yaw,pitch"`
  (and `EXCAVATOR_LOOK_AT="x,y,z"`) puts the camera close to the jaw point or a point, for close-ups.
- **The live window, checked without a window:** `EXCAVATOR_LIVE_PLAY=<script.json> EXCAVATOR_LIVE_OUT=<folder>` with any
  `-snapshot` keeps ONE scene alive over the whole script and feeds it every frame, as the live window does, so track marks
  and dust from earlier moments are in its pictures (`<name>.png`, the 3D view, and `<name>-next.png`, the frame after, with
  how much they differ). Pictures from `-play` build a fresh scene each and cannot show this: that is how the black track
  marks of the live window (fixed 2026-12-20) were missed.

## Checking the window without a person

`Excavator -snapshot <file.png> -state two-devices|one-device|movement-only|stopped|loaded|disconnected` builds the window in
that state, renders it at 1180 × 720 points (2x; `-width` and `-height` for another size, `-hide-labels YES`) to a PNG and
quits. `-devices "id=Name,id=Name"` replaces the state's device list (the first is the arm). `-view outside|cab`;
`-orbit-yaw`, `-orbit-pitch`, `-orbit-distance` (radians, radians, metres) set the outside view; `-cab-yaw`, `-cab-pitch`
(radians) look around in the cab; `-limit "Load against the machine"` puts limit words on both panels (to check the
longest fits). The pictures `design/built-two-devices.jpg`, `built-one-device.jpg` (arm on the device,
drive on the keyboard) and `built-cab.jpg` (`-view cab`) were made this way; `built-in-reach.jpg` and `built-finish.jpg`
come from `-play` with `-scale 2` (`one-pod.json`'s `in-reach`, `three-pods.json`'s `finish-8s`). Compare them with the
design in `design/0*.png` (`DESIGN.md`). The key caps show the letters of the keyboard layout of the Mac that rendered
them. The window's smallest size is 1160 × 700 points: checked in every state, nothing overlaps or is cut there (also with
the Arm panel's fifth row and keys, and the longest limit word on three lines).

## Trying it without a person

`Excavator -play <script.json> -out <folder>` plays a script on the demo's real simulation and quits: fixed steps of 1/60 s,
no clock and no window, so it runs faster than real time and the same script always gives the same run. The caps' values go
through exactly the path of a real device's motion messages (the speeds held per device, then the dead zones, the curve and
the cross-talk rules; one message per step, so the 250 ms rule never fires while a value is held), and keyboard keys
through the same 0.3 s ramp as a person's. In the folder it writes:

- `log.json`: the state every 0.1 s of simulated time: `time`; `tracks` (`x`, `z`, `heading`); `cab` (the cab's turn),
  `boom`, `arm` (radians); `grapple` (`x`, `y`, `z` of the jaw point, `out` from the swing axis, `angle` to the
  horizontal, `tilt`, `rotation`, `opening` 0 closed … 1 open, `side` the side tilt, `axis`); `limits` (what stopped a
  motion since the line before: `reach`, `arm`, `boom`, `tilt`, `ground`, `armTip`, `house`, `turn`, `swing`, `site`,
  `side`, `rack`, `loadGround`, `loadLander`, `loadRock`, `loadRack`, `loadMachine`); `pods` (each `x`, `y`, `z`,
  `state` `ground`|`held`|`falling`|`sliding`|`pad`|`rack`, `slot` (1 lower, 2 upper, 0 none), `atRest`, the velocity
  `vx`, `vy`, `vz`, its `lean` and `axis`, and `distance` to the grapple point); `cargo`; `landerHeight`; `stopped`;
  `mode` (`empty`|`carrying`, the old two-mode rule); `screen` (the device screen's mode, `SCREEN.md`) and `contexts`
  (the ids sent with it, fallback included); `unavailable`; `view`; `blocks` (the four live blocks' `show` lines, exactly
  as sent to a version-2 server, by kind); `drops` and `perfect` (pods left off the pad, perfect drops); `limitWords` (`arm`,
  `drive`: what each panel says); `hint`; `toast`; `inReach` (the pod Grip would hold, 1–3, or 0); `clock`; `events` (the
  scene's events since the line before, each with a `type`: `podLanded`, `podBounced`, `podHitByTracks`,
  `podHitByGrapple`, `podsCollided`, `podAtRest`, `jawsClosed`, `podReleased`, `tracks`, `liftOff`, `stoppedHard`,
  `limitHit`, and its fields; pods numbered 1–3, `jawsClosed` on nothing has pod 0); `visual` (`pitch`, `roll`,
  `boomBounce` in radians, `leftTrack`, `rightTrack` in m/s); `thrust` (0–1). The limits also name `lander`, `rock` and
  `pod` (closed jaws resting on a pod, or a pod caught by the machine).
- one PNG (1180 × 720, 1x; `-scale 2` for 2x) per requested snapshot: the whole window with its HUD, the sticks showing
  the scripted input.
- On the terminal one line: simulated seconds, pods loaded (with the finish time and the stars after a lift-off), and for
  how long each limit was hit.

**The script** is JSON: a list of steps, or `{"devices": 2, "steps": [...]}`. `devices` is 2 (an arm device and a drive
device: the SpaceMouse Enterprise and the SpaceMouse Wireless), 1 (the arm device; the keyboard drives) or 0 (keyboard
only); the default is 2. A step:

| Field | Meaning |
|---|---|
| `for` | Required. Seconds, 0 to 600 (rounded to whole 1/60 s). |
| `arm`, `drive` | The raw cap of the device that is that hand, held during the step: `{"x":0,"y":0.8,"z":0,"rx":0,"ry":0,"rz":0}` in the stream's frame (x right, y away, z up; `rx` positive = tilted back, `ry` positive = tilted right, `rz` positive = twisted anticlockwise), each −1…1; axes left out are 0. A hand without a device for it is refused. |
| `keys` | Keyboard keys held during the step, by role: `drive.forward`, `drive.back`, `drive.left`, `drive.right`, `drive.cabLeft`, `drive.cabRight`, `arm.out`, `arm.in`, `arm.up`, `arm.down`, `arm.tiltIn`, `arm.tiltOut`, `arm.rotateLeft`, `arm.rotateRight`, `arm.sideLeft`, `arm.sideRight`. A key held in two steps in a row stays down (its ramp goes on). |
| `commands` | Fired at the step's start, in order: `grip`, `release`, `view`, `home`, `stop`. |
| `snapshot` | A picture taken at the step's end: a name of letters, digits, `-` and `_` (the file is `<name>.png`). |
| `view` | `outside` or `cab`, set at the step's start. |
| `yaw`, `pitch`, `distance` | The outside view, set at the step's start (radians, radians, metres), as if the mouse had put it there. |
| `labels` | `shown` or `hidden`: the panels' labels from this step on (for the pictures). |
| `note` | Free text, ignored. |

Anything else is refused with a message naming the step (an unknown field, key, axis or command, a number out of range).
Six scripts are in `playtest/`, made by a planner that measured each step's length on this simulation (so they replay
exactly), and the tests play all six:

- `one-pod.json` takes the lower rack pod to the pad: `played 26.6 s · pods loaded 1 / 3 · limits hit: none`.
- `three-pods.json` loads all three (the ground pod over the rock, then both rack pods) and the lander lifts off:
  `played 113.8 s · pods loaded 3 / 3 (lift-off; 3 pods in 1:42; ★ ★ ☆) · limits hit: none` (the clock stops when the
  third pod comes to rest on the pad; the rest is the lift-off).
- `mistakes.json` makes a newcomer's mistakes at the ground pod on purpose: grip with nothing in reach ("Nothing in
  reach"), the closed jaws resting on the pod ("Pod in the way") and the second grip ("Gripped"), full reach while
  carrying ("Full reach"), Stop and Home while carrying (the pod stays held), set it down beside the pad ("Dropped beside
  the pad"): `played 40.4 s · pods loaded 0 / 3 · limits hit: pod 0.3 s, reach 2.0 s`.
- `rack.json` makes the rack's mistakes: grip with the grapple pointing down (the hint says to tilt it level), lift before
  the pod is out ("Rack in the way"); then done right: `played 29.4 s · pods loaded 1 / 3 · limits hit: rack 0.8 s`.
- `side-tilt.json` takes a rack pod with the cab 20° off square, the side tilt lining the grapple up with the slot:
  `played 27.7 s · pods loaded 1 / 3 · limits hit: none`.
- `throw.json` releases a rack pod mid-swing: it leaves at 2.7 m/s, lands on the pad, hops and rests there:
  `played 31.6 s · pods loaded 1 / 3 · limits hit: none`.

## Not verified

The tests (189) cover the parser against every server message of the stream's fixtures (versions 1 and 2), the grants
(movement only sends nothing; a later grant sends the state; the 10 s back-off after `bye limit`), each device's speed and
the 250 ms rule, the client against a fake server on a socket in a temporary folder, each axis of both hands, the dead
zones and cross-talk rules (the side tilt's pair rule too), the keyboard, the inverse kinematics and its limits and edges,
inertia, driving and the keep-outs, the true grip (the funnel, the cone, the window, the rack's slot and its pull-out, the
side tilt on the ground and at the rack, no shape ever in a pod over 200 seeded random runs), landing and stacking, the
lift-off's timing, Home, the clock, the hints, toasts and limit words, the camera, the pods' physics, the machine's
visual weight, the events, the six playtest scripts, and the device screen (`DeviceScreenTests.swift`: each mode's rule
and its hysteresis from scripted state sequences and from the scripts, the exact `show` lines with tone and icon and
without them for a version-1 server, every line of a whole run within the protocol's limits, the send rates over a whole
run, the best time, the stars at each threshold, a perfect drop, Home starting a new run, the panel's side-tilt row).
The app ran against a fake server, and its window was rendered to pictures in every state; the device screens were drawn
with Open Orbital's own tile code (`design/device-*.png`).

**Nothing was driven by a real device**, and nobody has played it by hand: not the control scheme, the rack, the side
tilt, nor the game (the star thresholds are first guesses). **The screens were not shown on the real display.** The
physics' constants (bounce, friction, throw cap, rest time) are first guesses. Known simplifications: `CONTROLS.md`,
sections 7 and 8. The directions follow the stream's frame; the speeds, accelerations, dead zones and which device is the
arm are first guesses (questions for the maintainer: `CONTROLS.md`, section 4).
