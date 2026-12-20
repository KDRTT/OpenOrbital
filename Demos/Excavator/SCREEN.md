# Moon Excavator: the device screen

What the demo shows on the SpaceMouse Enterprise's display (640 × 150), as built: the modes the demo sends, what its four
live blocks say, and the game around the task (the clock, the best time, the stars, the perfect drop). The rule and the
texts are in the core (`Sources/ExcavatorCore/DeviceScreen.swift`, tested in `DeviceScreenTests.swift`); the lines are
made in `StreamInput.swift`, the only file that knows the protocol.

| File | What |
|---|---|
| `excavator-icons.openorbital-recipe` | The icon set `excavator`, version 1.3 (19 icons, `rack` new). Drawn in `design/icons.png` |
| `excavator.openorbital-recipe` | The app recipe, version 2.2: commands, four live blocks, seven modes, two key blocks |
| `screens/excavator.openorbital-layout` | **One** screen file (layout format version 2): the app's own screen and one screen for each of the seven modes, the built blocks listed once |
| `screens/make-screens.py` | Writes the screen file (the single source: edit it, run it, never edit the file by hand) |
| `design/device-<mode>.png`, `design/device-not-connected.png` | Each screen drawn at 2x with lines the core sent in a scripted run, by Open Orbital's own tile code, loud keys at the bright moment of their pulse |

## Geometry

Two groups of 3 × 2 keys, each key 100 × 68 px:

```
 1  2  3     4  5  6
 7  8  9    10 11 12
```

Every screen keeps the same places, so the hands learn them once:

| Keys | Block | Kind |
|---|---|---|
| 1, 2 | Target: what to do next | live `excavator.target`, size 2 |
| 3 | Cargo: pods loaded, the number large | live `excavator.cargo`, size 1 |
| 4, 5 | Reach: where the grapple is | live `excavator.machine`, size 2 (label "Reach") |
| 6 | Clock | live `excavator.clock`, size 1 |
| 7, 8 | The main action: Grip, PULL OUT, Release, STOPPED or AGAIN, always in this spot | built, size 2 |
| 9 | The other jaw key (Release or Grip; Lift-off at the finish) | built, size 1 |
| 10 | View | built, cyan eye |
| 11 | Home | built (solid amber and pulsing while stopped, dim after the lift-off) |
| 12 | Stop | built, always red |
| side key `esc` | Stop | |
| side key `fit` | Home | |

The keys run the recipe's commands (`command:excavator.grip`, `.release`, `.view`, `.home`, `.stop`) and reach the demo
over the stream as key down and key up, the same as a recipe key.

Colours are solid (the panel is 16-bit): calm tile `#2B2B2B` with an amber icon `#FFB000` and white text; the loud key
green `#136B30` with a 3 px outline `#7CF29A` and white; STOPPED solid `#B71C1C`; PULL OUT and Lift-off amber on dark amber
`#3A2A00`; View's icon `#5CC8FF`; Stop at rest `#3A1010` with `#FF4D4D`; Home while stopped `#FFB000` with `#1A1200`; Home
after the lift-off dim, `#161616` with `#5C5C5C`. Icons are 28 on single keys, 32 on the calm main key, 34–38 on the loud
and alarm keys. The greens and the red are darker than in the first draft so the white text keeps its contrast at the
bright moment of the pulse (the pulse mixes the tile 25 % towards its icon colour).

**Pulse.** The loud keys breathe (`tile.pulse`): GRIP in `inreach`, RELEASE in `overpad`, AGAIN in `finished`, and in
`stopped` both STOPPED and the amber Home (the most a screen may have: two).

**Key 9 and grey keys: one mechanism.** Key 9 has the same calm look in every mode, and Open Orbital veils it grey when
the demo reports its command `unavailable` (`Site.unavailable`): Grip while a pod is held, Release while the jaws rest
fully open, both while the machine is stopped (they do nothing until Home). So a key is greyed only when it truly cannot
run, and never twice (a dim tile under the veil would vanish). The one tile that is dim by design is Home after the
lift-off; its command is never reported, so it is never veiled.

## The modes

The demo sends `{"t":"context","ids":[…]}` with the mode first and a fallback after it, so a user whose file lacks a mode's
screen still gets the nearest one, and in the end the app's own screen. Rules in priority order (the first that holds
wins), `ModeTracker` in the core:

| # | Mode | When | `ids` sent | What the player does |
|---|---|---|---|---|
| 1 | `finished` | All three pods are loaded (the lift-off has begun) | `["finished"]` | Watch; AGAIN (Home) to play again |
| 2 | `stopped` | Stop was pressed and Home not yet | `["stopped"]` | Home |
| 3 | `pulling` | A pod is held and still in its rack slot | `["pulling", "carrying"]` | Pull it straight out (watch the bar) |
| 4 | `overpad` | A pod is held, out of the rack, its centre over the pad (flat distance ≤ 2.5 m) | `["overpad", "carrying"]` | Lower it, Release |
| 5 | `carrying` | A pod is held | `["carrying"]` | Carry it to the pad |
| 6 | `inreach` | Nothing held, and closing the jaws now would hold a pod lying on the ground or in the rack: the core's own grip rule (`CargoTask.check`) | `["inreach", "empty"]` | Grip |
| 7 | `empty` | Otherwise | `["empty"]` | Drive to the next pod |

A pod already loaded on the pad, and a pod still moving (just let go: the core lets the jaws catch it), never make
`inreach`: the screen never says "Grip" for the pod the player just put down.

Hysteresis, so the main key does not flicker:

- `inreach`: comes at once; goes only after no pod has been in reach for 0.25 s.
- `overpad`: comes after the pod has been over the pad for 0.15 s without a break; goes after 0.25 s away from it.
- Every other change takes effect at once: a grip goes from `inreach` straight to `pulling` or `carrying`, a release from
  `overpad` straight to `empty`.

The context goes out only when it changes (the protocol allows 5 a second). When the demo disconnects, Open Orbital
forgets the context and shows the app's own screen.

The scripts go through these modes (tested): `one-pod.json` empty → inreach → pulling → carrying → overpad → empty;
`three-pods.json` the same three times (the ground pod without `pulling`), then finished; `mistakes.json` empty → inreach →
carrying → stopped → carrying → empty.

## The live blocks

A `show` replaces the whole block: `title` (1–24 characters), `value` with `unit` (at most 6 characters), `line` (at most
40), `level` (0–1, a bar); from version 2 of the stream also `tone` (`go` green, `warn` amber, `alert` red, `gold`; left
out when neutral) and `icon` (drawn small before the title). The demo reads the version from the answer to its hello and
sends `tone` and `icon` only to a server that answered `"stream":2`; to a version-1 server the same lines go without them.
The big text is the value with its unit; without a value, the line. A one-key block with a value and no line draws the
value large (the cargo count). Numbers are shown in the user's language and sent in their shortest form (`3.4`).

Send rates (`DeviceBlocks.every`, kept by the demo's outbox, each line only when it changed): target at most 4 a second,
reach 2, cargo 2 (it changes on events only), clock 1: 9 a second at worst, under the protocol's 10 (tested over the
whole three-pod run).

### `excavator.target` (keys 1–2)

| When | `title` | `value` `unit` | `line` | `level` | `tone` | `icon` |
|---|---|---|---|---|---|---|
| `empty` | `Nearest pod` | distance from the jaws to the nearest pod not loaded, 1 decimal, `m` | `Cab ◀ 40°` / `Cab ▶ 25°` (turn the cab left / right, steps of 5°), `Cab ahead` within 10° | 1 − d / 12 | — | `excavator.target` |
| `empty`, the grapple's angle blocks a grip (the core's hint) | `Nearest pod` | as above | `Tilt level`, `Point down` or `Straighten` | as above | `warn` | `excavator.target` |
| `empty`, the jaws stall on a pod or meet the rack | `Nearest pod` | as above | `Pod in the way` / `Rack in the way` | as above | `warn` | `excavator.target` |
| `empty`, after a release, while that pod moves | `Released` | — | `In flight…` (in the air) or `Settling…` (hopping, sliding) | — | — | `excavator.pod` |
| `inreach` | `Pod in reach` | — | `Grip now` | 1 | `go` | `excavator.pod` |
| `pulling` | `In the rack` | — | `Pull it straight out` (or `Rack in the way`, `warn`) | how far out ÷ the 0.517 m to clear the slot | — | `excavator.rack` |
| `carrying` | `To the pad` | flat distance from the held pod to the pad's centre, `m` | the cab's turn towards the pad, as above (or a `Load …` limit word, `warn`) | 1 − d / 12 | — | `excavator.pad` |
| `overpad` | `Over the pad` | height of the pod's bottom above the pad, `m` | `Lower it, then Release`; at ≤ 0.15 m `Release now` (centre within 1.0 m: `go`) or `Move to the middle` | 1 − h / 3 | `go` when low and centred | `excavator.pad` |
| `stopped` | `Machine stopped` | — | `Press Home` | — | `alert` | `excavator.stop` |
| `finished` | `3 pods in 1:38` | — | the stars: `★ ★ ★`, `★ ★ ☆` or `★ ☆ ☆` | 1 | `gold` | `excavator.liftoff` |

Messages, shown for 1.5 s in place of the target (not over `stopped` or `finished`; the mode goes on):

- A pod comes to rest on the pad: `Pod loaded` / `2 to go` (`go`), or after a perfect drop `Perfect drop` / `2 to go`
  (`gold`); icon `excavator.pad`, level 1. None after the third: the finish follows.
- A pod comes to rest off the pad after a release (the core's "Dropped beside the pad"): `Off the pad` / `Pick it up
  again` (`warn`, `excavator.pod`). It counts against the stars.

The count moves only when the core counts a pod, at rest on the pad.

Example lines, as sent (version 2):

```
{"icon":"excavator.target","kind":"excavator.target","level":0.6,"line":"Cab ▶ 35°","t":"show","title":"Nearest pod","unit":"m","value":4.8}
{"icon":"excavator.pod","kind":"excavator.target","level":1,"line":"Grip now","t":"show","title":"Pod in reach","tone":"go"}
{"icon":"excavator.rack","kind":"excavator.target","level":0.51,"line":"Pull it straight out","t":"show","title":"In the rack"}
{"icon":"excavator.pad","kind":"excavator.target","level":0.26,"line":"Cab ◀ 175°","t":"show","title":"To the pad","unit":"m","value":8.9}
{"icon":"excavator.pad","kind":"excavator.target","level":0.81,"line":"Lower it, then Release","t":"show","title":"Over the pad","unit":"m","value":0.6}
{"icon":"excavator.stop","kind":"excavator.target","line":"Press Home","t":"show","title":"Machine stopped","tone":"alert"}
{"icon":"excavator.liftoff","kind":"excavator.target","level":1,"line":"★ ★ ☆","t":"show","title":"3 pods in 1:42","tone":"gold"}
```

The same stopped line to a version-1 server: `{"kind":"excavator.target","line":"Press Home","t":"show","title":"Machine stopped"}`.

### `excavator.cargo` (key 3)

`title` `Cargo`, `value` the pods loaded, `unit` `/ 3` (so the big text reads `1 / 3`), `level` loaded ÷ 3, icon
`excavator.pod`; `gold` once all three are loaded.
`{"icon":"excavator.pod","kind":"excavator.cargo","level":0.33,"t":"show","title":"Cargo","unit":"/ 3","value":1}`

### `excavator.machine` (keys 4–5, label "Reach")

| When | `title` | `value` `unit` | `line` | `level` | `tone` |
|---|---|---|---|---|---|
| still | `Reach · up 0.7 m` (the jaws' height above the ground) | flat distance from the swing axis to the jaws, `m` | — | reach ÷ 7.0 m (pivot, boom, arm and grapple in a line) | — |
| the grapple tilted sideways | `Up 0.7 m · side 12° R` (or `L`; whole degrees) | as above | — | as above | — |
| the tracks move | `Driving · 1.0 m/s` (steps of 0.5) or `Turning` | as above | — | as above | — |
| a limit stops a motion (not while stopped) | as above | as above | the panel's limit word: `Full reach`, `Side tilt limit`, `Load on the ground`… | as above | `warn` |
| `finished` | `Lander altitude` | the lander's height, whole metres, `m` | — | altitude ÷ 60 | — |

Icon `excavator.arm` (`excavator.liftoff` at the finish).
`{"icon":"excavator.arm","kind":"excavator.machine","level":0.61,"t":"show","title":"Reach · up 0.3 m","unit":"m","value":4.3}`

### `excavator.clock` (key 6)

The clock starts at the first input and stops when the third pod rests on the pad; it runs on while stopped. Times are
`m:ss`, sent as `line`.

| When | `title` | `line` | `level` | `tone` | `icon` |
|---|---|---|---|---|---|
| running, no best time yet | `Time` | `0:52` | — | — | `timer` |
| running, a best time | `Best 1:42` | `0:52` | time ÷ best | `warn` once slower than the best | `timer` |
| finished, faster than the best (or the first finish) | `New best!` | `1:38` | 1 | `gold` | `trophy` |
| finished, not faster | `Best 1:42` | `1:51` | 1 | — | `timer` |

`{"icon":"trophy","kind":"excavator.clock","level":1,"line":"1:38","t":"show","title":"New best!","tone":"gold"}`

The best time is kept by the demo in its own settings (`bestTime`), never by Open Orbital. Home after the finish starts
a new run: the clock, the drops and the perfect drops go back to 0, the best stays.

## Stars and the perfect drop

`GameRules` in the core holds every number in one place:

- ★ — all three pods loaded.
- ★★ — and done within **4:00**, with at most one pod left off the pad.
- ★★★ — and done within **1:30**, with no pod left off the pad.

"Left off the pad" is a pod that came to rest off the pad after a release, as the core reports it ("Dropped beside the
pad"): also one set down on purpose and gripped again.

How the thresholds were chosen (first guesses, to calibrate with players): the scripted run (`three-pods.json`) loads
all three in 1:42. It is a planner's run: it never errs, but makes one motion at a time and waits 28.5 s in pauses
before the finish. A practised player who knows the way moves both caps at once and saves most of that: about 1:15–1:30,
so ★★★ is 1:30 and the scripted run earns ★★ (there is something to win). A first-time player learns the rack and the
side tilt on the way: two to three times the scripted run, so ★★ is 4:00.

**A perfect drop:** the pod was released with its bottom at most 0.15 m above the pad and its centre within 1.0 m of the
pad's centre, and it came to rest on the pad within 1.0 m of its centre (a bouncing pod that hops away is not perfect).
It shows as the `Perfect drop` message, as "Perfect drop · Loaded 2 / 3" in the window and as "★ 1 perfect" on the
window's task card. It does not change the stars yet.

## The screens, mode by mode

| Mode | 7–8 | 9 | 10 | 11 | 12 |
|---|---|---|---|---|---|
| own (no mode), `empty` | Grip, calm | Release (grey while the jaws are fully open) | View | Home | Stop |
| `inreach` | **GRIP**, loud green, pulsing | Release | View | Home | Stop |
| `pulling` | **PULL OUT**, amber on dark amber, no action (the cap pulls) | Release (puts the pod back in its slot) | View | Home | Stop |
| `carrying` | Release, calm | Grip (grey: a pod is held) | View | Home | Stop |
| `overpad` | **RELEASE**, loud green, pulsing | Grip (grey) | View | Home | Stop |
| `stopped` | **STOPPED**, solid red, pulsing, runs Home | Release (grey: stopped) | View | Home, solid amber, pulsing | Stop, solid red |
| `finished` | **AGAIN**, loud green (`rotate-ccw`), pulsing, runs Home | Lift-off, amber on dark amber, no action | View | Home, dim | Stop |

In the pictures (`design/device-<mode>.png`): each from a moment of the scripted runs (the lines the core sent then, the
grey keys it reported), the pulsing tiles at their bright moment. `device-not-connected.png` is the app's own screen with
no demo connected: each live block shows its label and "–".

## How a user adds the screens

Own screen mode, on a SpaceMouse Enterprise:

1. Add the icon set: `excavator-icons.openorbital-recipe` (Settings › General › Add Recipe…, or a double click). Without
   it the keys show a dashed square in place of each icon.
2. Add the app recipe: `excavator.openorbital-recipe`. It must come before the screens: it makes the app and its modes
   known.
3. Open **one** screen file: `screens/excavator.openorbital-layout` (a double click, or Settings › Screen › Open a Screen
   File…). One review sheet lists every screen ("The Pod in reach screen: new", …); **Replace** puts them all in place at
   once, with their side keys, and adds the built keys to the block library once.

**When the demo is updated, update its recipe too.** A new version of the demo can send blocks and modes that an older
`excavator.openorbital-recipe` in Open Orbital does not have, and Open Orbital drops such lines without telling the demo.
If you do not, the screen stays partly empty and, after a few seconds of refused lines, Open Orbital closes the connection;
the demo then reconnects in movement-only mode (the caps still drive the machine) and its connection card says that the
recipe looks out of date. Add the new `excavator.openorbital-recipe` again (the screens follow): the demo notices at once
and sends everything.

## Wishes for Open Orbital

Built since the first draft (2026-12-20, used here): one file for all mode screens (layout version 2), a tone for live
blocks, an icon in a live block, a pulse on a built block, a bigger main text in a one-key live block, and grey for built
blocks whose command is unavailable. The sentence about `context` in `docs/recipes/screen.md` is corrected too (an app
says its mode over the stream).

Not built, most useful first:

1. **A recipe accent colour** in place of the fixed orange bar of a neutral block.
2. **A gauge style** for a live block's level (an arc, or a bar with a mark for the target).
