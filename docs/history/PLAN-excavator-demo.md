History: a working document from the development, kept for reference; it may be out of date.

# Plan: the Moon Excavator demo (two caps, one machine)

*First written 2026-12-19 as an idea. Rewritten 2026-12-20 as the plan that is being built, on the branch
`excavator-demo`. The owner asked for a functional demo, not a game: small, and it must show what Open Orbital can do.*

## The idea

The 3D mouse grew out of space robotics: a control ball made to steer robot arms, tried on a Space Shuttle mission in
1993. This demo gives it a wink. **An excavator stands on the Moon and loads three cargo pods onto a lander's pad.** You
drive it with two SpaceMice: one moves the grapple, the other drives the machine and turns its cab (control scheme 2,
`Demos/Excavator/CONTROLS.md`; the first build used two joysticks in the ISO pattern and a Travel mode).

- It is a second demo, **beside** the Robot Arm (`Demos/Excavator/`, app name "Moon Excavator"). The Robot Arm stays the
  small example that the stream's documents point to.
- Like the Robot Arm it is an outside app: it does not depend on Open Orbital's code, only on the motion stream.
- **Our own design.** The machine, the lander and the scene are simple shapes of our own. No manufacturer's or space
  agency's name, logo, colours or craft, and nothing copied from an existing game or simulator.

## What it shows of Open Orbital

| Function | In the demo |
|---|---|
| Two devices at once (new: stream version 2) | One cap moves the grapple, the other drives and turns the cab, each with its own movement |
| All six axes of a cap | The arm hand: push/pull, lift/press, tilt, twist; the drive hand: push, slide, tilt, twist |
| Keys over the stream | Grip, Release, View, Home, Stop |
| Live blocks | "Cargo 1 / 3" with a bar; the machine's state ("Out 4.1 m · up 0.7 m", "Driving · 0.8 m/s") |
| Modes (`context`) | `empty` and `carrying`: the device can show another screen while a pod is held |
| Keys that cannot run (`unavailable`) | Grip is grey while the grapple is fully closed, Release while it is fully open |
| A ready-made screen file | `screens/excavator.openorbital-layout`: one file with a screen for every mode of the game, on the Enterprise's display |

## Controls

Control scheme 2 (2026-12-20, confirmed by the owner; the full mapping, reasons and formulas are in
`Demos/Excavator/CONTROLS.md`):

| Cap gesture | Arm hand | Drive hand |
|---|---|---|
| Push away / pull | Grapple out / in | Drive forward / back |
| Tilt forward / back | Tilt the grapple in / out | Same as push |
| Lift / press | Grapple up / down | Not used |
| Slide or tilt sideways | Not used | Steer (on the spot when not driving) |
| Twist | Rotate the grapple | Turn the cab |

- **The arm hand moves the grapple point,** not the joints: boom and arm follow by two-link inverse kinematics, so
  "out" is a straight line and a held pod stays level. At a limit the blocked motion stops and the others go on.
- **The grapple opens and closes only with Grip and Release,** never with a movement of the cap (the owner's decision, 2026-12-20).
- **One device:** it is the arm and the keyboard drives. **No device:** the keyboard does both. **Two devices:** the first
  in Open Orbital's list is the arm; "Swap devices" changes it, kept by the device's id.
- **The keyboard** is bound by key place and shown in the user's layout: drive W/S, A/D, Q/E; arm I/K, J/L, U/O, P/;.
  A held key reaches full speed in 0.3 s.
- **Commands:** Grip (space), Release (shift-space), View (C: outside or cab), Home (H: joints back, also clears a stop),
  Stop (esc: everything freezes until Home).
- **The machine stops by itself** when a device's messages stop for 250 ms after one that was not zero (the stream's rule
  for machines).

## The scene and the task

- The excavator: tracks, a house that swings, boom, arm, and a grapple that tilts, turns, opens and closes. Simple shapes
  built in code (SceneKit), no model files.
- The Moon: a grey plain with a few rocks and shallow craters, a black sky, the Earth low over the horizon, low gravity (a
  dropped pod falls slowly).
- Three cargo pods lie around; a lander stands on a marked pad. Close the grapple (Grip) on a pod to hold it, open it (Release) to drop it.
  A pod dropped on the pad counts. At three: "Cargo loaded", and the lander lifts off. Home starts again.
- **Two cameras:** outside, it follows the machine and orbits it (drag, scroll or pinch to zoom, double click or R for the
  default view; the orbit is relative to the tracks' heading, so swinging the house does not swing the camera); in the cab,
  it sits at the operator's eye and turns with the house (drag looks around a little). C toggles; the HUD has an
  Outside / Cab switch at the top centre, and the device's View key.
- **Left out on purpose:** digging in the ground, weight and tipping, a crane mode, sound, scores, levels.

## The stream, version 2: each device's cap

Version 1 gives an app one cap: with two devices the pushed one has the stream until it rests. Version 2 adds, and
changes nothing for a version-1 app:

- The app's hello says `"stream":2` and asks `"want":{…,"devices":true}`.
- The answer, when both sides speak version 2 and movement is granted, says `"stream":2`, `"granted":{…,"devices":true}`
  and lists the devices whose cap the app can receive now:
  `"devices":[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"},{"id":"spaceMouseWireless","name":"SpaceMouse Wireless"}]`.
  `device` stays, as in version 1. The id is the device's stable settings name. The hello comes again when a device comes
  or goes.
- Each motion message then names its device: `{"t":"motion","d":"spaceMouseWireless","seq":3,"dt":0.016,"v":[…]}`.
  `seq`, `dt`, the rate, the keep-alive and the rest message count **for each device**.
- `active`, keys, blocks, modes and every limit stay as they are. A key message does not name a device.
- An app that speaks version 1 gets exactly what it gets today. An app that says version 2 without asking for `devices`
  gets `"stream":2` in the answer and nothing else new.
- The id names a kind of device, not one unit: two devices of the same kind share one stream.

**Rulings taken for the owner (each can be undone):**

1. **No new recipe field and no new question.** `devices` is granted whenever movement is granted. It is the same data the
   app already may receive, the cap's movement, said per device. The question a program without a recipe's team gets
   already says "the movement".
2. **Who receives does not change:** the app in front, the lock, "also in the background" and a built-in part's hold on
   the cap decide as today, for all devices together. While SolidCraft's navigation has a device, that device's movement does
   not go to the stream.
3. **The device's id is its settings name** (`DeviceKind.settingsKey`), which already never changes.

## Steps

1. **Stream version 2 in Open Orbital** (`StreamHub`, the messages, fixtures in `Tests/Fixtures/stream/2/`, tests,
   `docs/motion-stream.md`, the rulings in `docs/DESIGN-motion-stream.md`). Version 1's fixtures and behaviour unchanged.
2. **The window's design in FigCraft** (a new file, `excavator-demo.figcraft`, in the maintainer's design folder).
3. **Build `Demos/Excavator/`** after the design: the stream client for version 2 (and version 1 as a fallback), the
   machine, the scene, the window, the recipe, tests, a README.
4. **A review** of the stream change by a fresh reader, for its security rulings.
5. **For the owner:** try it on both devices (directions, speeds, dead zones, which hand feels right), then merge.

## Not verified until the owner tries it

Nothing here has been driven by a real device. The directions of the axes follow the stream's frame; speeds and dead zones
are first guesses.

## The owner's list after the first try (2026-12-20)

Collected while the owner tries the demo; built in one batch.

- [x] The grapple opens and closes only with Grip and Release, never with a twist (done, `520b4fb`).
- [x] An icon set of the demo's own (14 icons, prefix `excavator`), drawn in FigCraft, named by the demo's recipe (done).
- [x] **Camera with the mouse** (done): drag to orbit around the machine, scroll to zoom, because the excavator sometimes stands in
      front of the pod or the pad. The camera still follows the machine; a key or a double click brings the default view back.
- [x] **Cab view** (done): a toggle between the outside view and a view from the cab.
- [x] **The horizon stays level:** the mouse camera rolled, so the whole landscape tilted (the owner's report). Done (see below).
- [x] **Cold reviews, then improve:** review agents with game-design and UI/UX experience play the demo through a scripted
      playtest mode (`-play`), give feedback on the design and the physics, and the findings are built.
- [x] **All arm movement on one device (grapple point), driving and cab on the other or the keyboard; the cap's slides are
      used** (done: control scheme 2, `Demos/Excavator/CONTROLS.md`; the Travel mode and the ISO/SAE pattern are gone).
- [x] **A ready-made screen file with the demo's icons** (done: now `Demos/Excavator/screens/excavator.openorbital-layout`, one version-2 file for every mode, and a `cab`
      icon for the View key).
- [x] **The horizon stays level** while orbiting and in the cab (done: the camera is built with the world's up).
- [x] **Trying it without a person** (done: `Excavator -play <script> -out <folder>`, scripts in `Demos/Excavator/playtest/`).

### What the three reviews found and what was built (2026-12-20)

Three cold reviewers (game design, UI/UX, physics) played the demo through `-play`. Built (details in
`Demos/Excavator/CONTROLS.md` section 6 and `DESIGN.md` "Since the reviews"; 120 tests):

1. **Camera:** it orbits the work (0.6 of the way to the grapple), from the side and above; the heading is followed
   slowly; the eye stays 5 m from the tracks; a hint until first moved; the finish frames the lander; cab view at 60°.
2. **Feedback:** the goal on the cargo card, a hint line that follows the task, toasts, an amber rim on the pod in reach,
   the lit pad ring, a drop line as the depth cue, a Holding mark, limit words on the panels, "Turning" on the device.
3. **Motion:** inertia on every speed (Stop still freezes at once); boom to 75° and tilt ±100° with a slide along the
   boom's edge; the cab turns without end; the tilt counts only at 1.5 × the push; the grapple rests plumb.
4. **Task:** a tighter grip window and a second Grip that reopens closed jaws; pods stack and never land inside the lander;
   the pad beside the lander, a rock to lift over; the lander and rock as keep-outs; the tracks push pods; a staged
   lift-off; Home eases joint by joint and restarts after the finish; a clock from the first input.
5. **Window:** both sticks seen from above with Lift and Tilt bars; plain row texts; Swap devices and the device line in
   the connection card; one-row command bar; amber Home while stopped; Hide labels (T); VoiceOver labels, 12 pt captions,
   minimum size 1160 × 700. Also the connection fix: the demo sends only what Open Orbital granted.
- **Left out on purpose:** sound and scores (a functional demo of an input device, not a game); a rule that the grapple
  must be turned or tilted to grip (would punish newcomers for no gain in showing the device); a physics engine (the
  rules above are enough and stay deterministic for `-play`); rocks and craters as obstacles (only the one rock is);
  auto-collapsing panels (the T toggle does it on request); a tutorial (the hint line does the job).

- [x] **Physics with weight** (2026-12-20): pods bounce, slide, collide and can be thrown; the machine leans (`0f2b964`).
- [x] **Graphics:** a lunar scene with real light and materials, a detailed machine, dust and track marks, all in code. Done.
- [x] **The gripper must never pass through a crate** (the owner: "it's sad that the gripper grips through it"): tines
      that straddle a pod, stop on its surface and guide it to the centre. Done.
- [x] **A reason to grip horizontally:** two of the three pods lie in a rack and are pulled straight out with the grapple
      tilted level. Done.
- [x] **The Enterprise's screen as a game and crane display:** a cold review and a concept (screens per game state,
      instruments, custom symbols, a clock and a rating). Done.
- [x] **An app icon,** drawn by the app itself. Done.
- [x] **A sideways tilt of the grapple** (the owner: "maybe that would really be cool"): the arm cap's tilt left and
      right; measured, gripping stays easy up to 30 degrees of it. Done.
- [x] **Four features in Open Orbital for this screen:** one file for all mode screens, a tone and an icon for a live
      block, a pulse on a built block; reviewed for security and fixed (`e01acfa`, `cc04d21`).
- [ ] **Settings: Screen, Keys, Special and Cap per app,** with "Any Application" for general use. Designed in FigCraft
      (the page "Settings · Apps with their own bar"); waits for the owner's answers before it is built.
