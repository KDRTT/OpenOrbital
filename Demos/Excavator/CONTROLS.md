# Moon Excavator: the control scheme, version 2

*Proposed 2026-12-20, after the maintainer's first try on the device; confirmed by the maintainer (grapple-point control, twist
= cab) and built the same day (section 5 lists where the build differs). It replaces the "two joysticks
in the ISO pattern plus a Travel mode" scheme in `README.md` and `docs/history/PLAN-excavator-demo.md`.*

The maintainer's points: use the cap's slides, not only its tilts; one device drives the whole arm, the other drives the
machine and turns the cab (or the keyboard does, when there is only one device); the grapple opens and closes only with
Grip and Release; it stays a demo that is learnt in a minute from the labels in the window.

## 1. The recommendation

**The arm hand moves the grapple, not the joints.** Push the cap away and the grapple goes straight out; lift it and the
grapple goes straight up. Boom and arm follow by themselves (inverse kinematics), as on a space station's robot arm.

| Cap gesture | Arm hand (one cap) | Drive hand (other cap) | Arm keys | Drive keys |
|---|---|---|---|---|
| Push away / pull | Grapple out / in | Drive forward / back | I / K | W / S |
| Tilt forward / back | Tilt grapple in / out (curl / dump) | Same as push: forward / back | J / L | (W / S) |
| Lift / press | Grapple up / down | Not used | P / ; | |
| Slide right / left | Not used | Steer right / left | | D / A |
| Tilt right / left | Not used | Same as slide: steer | | (D / A) |
| Twist anticlockwise / clockwise | Rotate grapple left / right | Turn cab left / right | U / O | Q / E |
| Keys (device or keyboard) | Grip (space), Release (shift-space), View (C), Home (H), Stop (esc), Reset view (R) | | | |

- Keys are bound by place (ANSI). On a Belgian AZERTY keyboard the window shows: drive Z / S, Q / D, A / E; arm I / K,
  J / L, U / O, P / M.
- "Out", "up" and "steer" are the machine's own directions (out = along the boom, forward = where the tracks point), not
  the camera's. The outside camera follows the cab's direction, so the arm's out/in and left/right are the screen's
  there too (from behind the cab); forward for driving is where the tracks point, shown by an amber chevron on each track
  frame and, while they move, an arrow on the ground.
- Steer with no push turns the machine on the spot. Steer while driving makes an arc.
- **One device:** it is the arm hand; the keyboard drives. **No device:** the keyboard does both. **Two devices:** the first
  in Open Orbital's list (the SpaceMouse Enterprise) is the arm; "Swap devices" changes it and is kept by device id.

## 2. Why

**Arm hand: grapple-point control, not joint mapping.** Joint mapping (push = arm out/in, lift = boom up/down, tilt =
grapple, twist = rotate) was the alternative. Rejected because a pushed arm swings the grapple along an arc: to move it
straight over a pod, or to lower it straight down onto it, you must blend two axes by hand. That is the skill a real
operator spends weeks on, and the demo has a minute. With grapple-point control each gesture does what it shows: the cap
is the grapple. It also keeps the grapple's angle to the ground while the arm moves, so a held pod stays level. It shows
four of the six axes doing four separate things, and it is the space-robotics wink in its truest form: the 3D mouse began
as a hand controller for a robot arm. Cost: two-link inverse kinematics in a vertical plane, closed form, about 40 lines.
The arm's fold stays within 25°…150°, so the arm is never straight or folded flat: there is no singular pose inside the
limits, and joint speeds stay finite.

**Tilt the grapple with a tilt of the cap.** Tilting the cap forward turns the grapple the same way: its jaws swing down
and in (curl). The grapple turns about its jaw point, so the jaws stay over the pod while it tilts.

**Arm hand, slide left/right: not used.** It would mean "grapple sideways", which is turning the cab, and the maintainer put
that on the other hand. A dimmed row in the panel says so. (If the maintainer wants it later: slide sideways = turn the cab,
added to the drive hand's twist.)

**Drive hand: push drives, sideways steers, twist turns the cab.** The alternative was twist = turn the machine and
sideways = turn the cab. Chosen this way because: (1) the cab is turned most of all while loading (pod, swing, pad,
swing back), and the twist is the cleanest axis of a cap, with the least leak from the others; (2) the picture is easy:
*the cap is the cab, the base is the tracks*: twist the cap and the cab turns; (3) forward plus sideways on one stick is
the steering everyone knows from games and RC tanks. Driving is **arcade style** (forward + steer, mixed into the two
tracks), not two tracks on two axes: tank drive needs both hands, and one device now drives.

**Cross-talk: two rules, one per hand.** A push forward always leaks some tilt forward, and the reverse.
- **Drive hand:** a slide and the tilt in the same direction *mean the same thing*. The larger of the two counts (not
  the sum, so the speed does not depend on how you hold the cap). This is also the maintainer's first point: both ways work.
- **Arm hand:** push/pull and tilt forward/back mean different things, so they form a *pair*: only the larger of the
  two counts, the other is zeroed. Pushing out no longer curls the grapple. You cannot push out and curl at once; it is
  rarely needed. Lift/press and twist leak little; they get a dead zone each.
- The 3DxWare "dominant axis" (only the largest of all six) was rejected: it would forbid out-and-up together, which is
  the move you make most.

**The keyboard has the same shape on both hands.** W/S and I/K are push/pull; Q/E and U/O are the twist; A/D and J/L
are the left/right pair (steer, and the grapple's tilt). The arm's fourth pair, up/down, is P / ; beside the cluster.
All keys work on a laptop without a number pad, and none of them is space, tab, H, esc, C or R. Tab becomes free.

**The device is the arm when there is one.** The arm needs four analogue motions at once; driving is fine with keys.

**Modes: `empty` and `carrying`** instead of `dig` and `travel`. Travel goes, because driving has its own hand. The new
modes are honest: they change what the next step is (empty: go to a pod and Grip; carrying: go to the pad and Release),
and a device screen per mode can show it. The camera view (outside/cab) is not a mode: it changes nothing on the device.

## 3. What changes in the app (checklist)

**Core (`ExcavatorCore`)**
- [x] Remove `Mode` (`dig`/`travel`), `ControlPattern` (ISO/SAE), `Machine.setMode`, the `.travel` command and the travel
      branch of `step`. `MachineState.mode` goes.
- [x] Replace `Side` (`left`/`right`) with `Hand` (`arm`, `drive`). `HandAssignment` keeps its logic: the first device is
      the arm. Read old stored values as `right` → `arm`, `left` → `drive`.
- [x] Replace `Stick` with two inputs, each −1…1: `ArmInput(out, up, tilt, rotate)` and `DriveInput(drive, steer, turnCab)`.
      From the cap (stream frame): out = `y`, up = `z`, tilt = −`rx` (forward positive = curl), rotate = −`rz`
      (clockwise positive); drive = larger of `y` and −`rx`; steer = larger of `x` and `ry`; turnCab = `rz` (positive
      anticlockwise = left). "Larger" = by size, keeping its sign.
- [x] `Response`: dead zone per axis (slides 0.10, tilts 0.12, twist 0.15), then the square curve as today. Then the arm
      pair rule (out vs tilt: the smaller is zeroed). Clamp after the user's speed (values may exceed 1).
- [x] `Machine.step(arm:drive:seconds:)`:
  - Arm: read the jaw point (r, h) and the grapple's angle φ (= boom − arm + tilt) from the state. Add
    out × 1.0 m/s to r, up × 0.8 m/s to h, and subtract tilt × 0.9 rad/s from φ (a curl lowers φ). Solve: wrist = (r − G cos φ, h − G sin φ);
    from the boom pivot d² = dx² + dy²; fold `arm` = acos((d² − B² − A²) / 2AB); `boom` = atan2(dy, dx) +
    atan2(A sin arm, B + A cos arm); `tilt` = φ − (boom − arm). No stored target: read from the state each frame, so
    nothing drifts.
  - Apply out, then up, then tilt, each kept only if `allowed` (as `apply` does today): at the ground, at the house
    (`minReach`) and at the reach boundary the blocked motion stops and the others go on, so the grapple slides along
    the edge. If only the tilt joint's limit blocks an out/up step, clamp `tilt` at its limit and let φ follow
    (position wins over angle).
  - If a step asks a joint for more than its top speed (boom 0.5, arm 0.7 rad/s: raised from 0.35 / 0.5), shrink the
    whole step so the path stays straight.
  - rotate × 1.5 rad/s on `turn`, as today.
  - Drive: left track = drive + k·steer, right track = drive − k·steer (k = 0.4), both scaled down together if one
    exceeds 1; speed = mean × 2.0 m/s; turn = (left − right) × 2.0 / gauge (steer right turns clockwise, also when
    reversing). On the spot this gives 0.8 rad/s. turnCab × 0.6 rad/s on `swing`, limits ±180° as today.
- [x] `ExcavatorCommand`: grip, release, view, home, stop. `view` toggles outside/cab (handled by the app, not `Machine`).
- [x] `Site.unavailable`: `grip` while the grapple is fully closed, `release` while it is fully open (today Release is grey
      while nothing is held, so after a missed grip the device cannot open the grapple). `Site.context`: `carrying` when
      a pod is held, else `empty`.
- [x] `Site.machineTitle`: "Driving · 0.8 m/s" while the tracks move, else "Out 4.1 m · up 0.7 m" (the jaw point).
- [x] `KeyboardSticks` → `KeyboardHands`, ANSI codes: drive W 13 / S 1, A 0 / D 2, Q 12 / E 14; arm I 34 / K 40,
      J 38 (curl) / L 37 (dump), U 32 (rotate left) / O 31 (rotate right), P 35 (up) / ; 41 (down). Remove the arrows
      and `,` `.`. Tab (48) no longer does anything. Ramp 0.3 s (was 0.2), so a tap is a small move.
- [x] `HandLabels.of(hand)`: the texts below; no mode or pattern.

**Recipe (`excavator.openorbital-recipe`, version 2.0)**
- [x] `contexts`: `empty` "Empty", `carrying` "Carrying".
- [x] `commands`: drop `excavator.travel`; add `excavator.view` (label "View", hint "View", icon `excavator.excavator`
      until a cab icon exists, `run: stream`). Grip and Release keep their `appCommands`.
- [x] Blocks: `excavator.grapple` 2 = Grip, Release; 3 = Grip, Release, View. `excavator.controls` 3 = View, Home, Stop,
      label "View, home and stop". Live blocks unchanged. Detail text: "One cap moves the grapple, the other drives and
      turns the cab; the keys grip, release, view, home and stop".
- [x] Run `OpenOrbital --validate-recipe` on it. The icon set keeps `excavator.travel` (other screens may use it).

**Window (`HUD.swift`, `main.swift`)**
- [x] Remove the Dig / Travel switch and the Pattern switch. Outside / Cab moves up to where Dig / Travel was.
- [x] "Swap hands" → "Swap devices", shown only with two devices.
- [x] Two panels: **Drive** on the left, **Arm** on the right (the keys sit on those sides). Each row: gesture, action,
      key caps (only when that hand is on the keyboard). Unused rows dimmed. Exact texts:

| Panel | Row (gesture) | Texts | Keys |
|---|---|---|---|
| Drive | Push or tilt | Drive forward / Drive back | W / S |
| Drive | Sideways | Steer left / Steer right | A / D |
| Drive | Twist | Turn cab left / Turn cab right | Q / E |
| Drive | Lift / press | Not used | |
| Arm | Push / pull | Grapple out / Grapple in | I / K |
| Arm | Lift / press | Grapple up / Grapple down | P / ; |
| Arm | Tilt | Tilt in / Tilt out | J / L |
| Arm | Twist | Rotate left / Rotate right | U / O |
| Arm | Sideways | Not used | |

- [x] The dot: Drive shows a top view (steer across, drive up) with the twist arc for the cab. Arm shows a side view
      (out across, up up) with the twist arc for rotate.
- [x] Banner on a stop, connection card, camera: unchanged. `-snapshot` states: `dig` → `empty`, `travel` → `carrying`;
      re-render `design/built-*.png`.
- [x] Tests: IK round trip over the reach area; a full push out keeps the jaw height within 1 cm; φ held while moving;
      at the reach edge out stops and up still moves; at the ground down stops; tilt limit lets φ give; the pair rule;
      the same-direction rule; drive mixing (on the spot, arc, reverse); key codes unique and none taken.
- [x] Docs: `README.md` (Driving, the tables, "What it shows", the recipe), `DESIGN.md` (hand panels), the plan's maintainer
      list (one line: done). (Not built, on the maintainer's word: a launch argument `-arm joints` with the old joint
      mapping.)

## 4. To try on the device (questions for the maintainer)

1. Grapple-point control: does "push = straight out, lift = straight up" feel right, or do you miss driving boom and arm
   yourself (try `-arm joints`)?
2. Tilt the cap forward = grapple curls in. Right way round, or reversed?
3. Does pushing out still tilt the grapple, or does the pair rule eat moves you meant? Are the dead zones (0.10 / 0.12
   / 0.15) too big or too small?
4. Drive hand: steer sideways and turn the cab with a twist, or the other way round?
5. Speeds: grapple 1.0 m/s out, 0.8 m/s up; driving 2.0 m/s; turning on the spot 0.6 rad/s; cab 0.9 rad/s (since the
   reviews; section 6). Which feel too fast or too slow? And which device should be the arm by default?
6. Inertia (section 6): does the machine feel heavy in a good way, or late? Try the accelerations first (grapple point 3
   up / 4 down m/s², cab 1.5 rad/s², tracks 2.5 / 4 m/s²).

## 5. As built (2026-12-20): where the build differs

- **Up and down at the edge of the reach slide along it.** Stopping the blocked motion alone was not enough: at full reach
  "up" needs a little more reach, so the grapple could not rise at all. When up/down is blocked by the reach (arm
  stretched to 25°, or folded to 150°), the wrist keeps its distance from the boom's pivot and the grapple rises or sinks
  along that edge (its reach shrinks a little). Out/in at an edge simply stops. A blocked step also goes as far as it can
  (found by halving), so the grapple reaches the edge instead of stopping up to one frame short.
- **The top-speed rule** is measured on the moves that can be made (the whole step and each part alone): a part that a
  limit blocks would otherwise slow down the others. The slide along the reach edge is not speed-limited.
- **The pair rule is for the cap only;** keys add after it, so I and J held together move out and curl.
- **`HandLabels`** has `title(hand)` and `rows(hand)` (gesture, the two texts, the keys) instead of `of(hand)`.
- **The panels:** 320 wide (the longest row, "Turn cab left / Turn cab right" with two key caps, needs it); the Arm's
  extra axis (the tilt) is a slim bar beside the stick, the dot is out/up (side view) as section 3 says.
- **`excavator.controls` also has size 2** (Home, Stop), for screens a user builds from the recipe's key blocks (since
  2026-12-20 the demo's own screen file, `screens/excavator.openorbital-layout`, uses built keys: `SCREEN.md`). The View command's icon is the new `excavator.cab` (icon set 1.1), not `excavator.excavator`.
- **The machine block reads "Driving"** also while the machine turns on the spot (at 0.0 m/s): the tracks move.
- **The keyboard ramp is 0.3 s** as written here (it was 0.2 s).
- **Old settings:** the stored `hands` values `right`/`left` read as arm/drive; the stored `pattern` is removed at launch.
- **`-snapshot` states** are `two-devices` (was `dig`) and `one-device` (was `travel`: arm on the device, drive on the
  keyboard), not `empty`/`carrying`: what changes in the window is where each hand comes from, not the cargo.
- **Also built:** a scripted playtest (`Excavator -play`, README "Trying it without a person"), and the camera never rolls
  (it was built with SceneKit's `look(at:)`, which takes the node's own current up as "up", so a roll could creep in).

## 6. As built after the three cold reviews (2026-12-20)

Three reviewers (game design, UI/UX, physics) played the demo through `-play`; the orchestrator chose what to build
(`docs/history/PLAN-excavator-demo.md`, "What the three reviews found and what was built"). What changed in the controls, all in
`Sources/ExcavatorCore/` and tested:

- **Inertia** (`MachineMotion`, `MachineLimits`): every commanded speed changes at most `a·dt` a frame,
  `v += clamp(target − v, −a·dt, a·dt)`: the grapple point 3 m/s² speeding up and 4 m/s² slowing down (also when it
  reverses), tilt and rotation 3 rad/s², the cab 1.5 rad/s², the tracks 2.5 m/s² up and 4 m/s² down, their turn 3 rad/s².
  A motion cut by a limit loses its speed at once (no stored push against a wall). **Stop** sets every speed to zero at
  once. A 0.1 s tap at full deflection moves the grapple 1.5–5 cm (about 2.5); a small deflection still reaches its speed.
  The dead zones and the square curve are unchanged.
- **The workspace:** boom up to 75° (was 65°), the grapple's tilt ±100° (was ±70°). The highest point at reach 2.5 / 3 /
  3.5 / 4 m with the grapple at −66° is now 1.40 / 1.65 / 2.08 / 4.90 m (the reviewer's `ik.py`; tested). **At the
  boom's limit** a blocked up/down or out/in slides along that edge: the boom stays at its limit and the arm moves the
  grapple along its circle round the boom's tip, keeping the grapple's angle while the tilt joint allows and turning arm
  and grapple as one link when it does not; no faster along the circle than the commanded speed. Up then in moves. At the
  corner where the boom is at 75° and the arm fully stretched, "in" can only come down along that arc.
- **The cab turns without end:** no swing limit, the angle wraps to −π…π; top speed 0.9 rad/s (was 0.6). Spinning on the
  spot 0.6 rad/s (was 0.8: `steerShare` 0.3).
- **The pair rule on the arm cap:** a tilt counts only when it is more than 1.5 times the push (`Response.tiltOverPush`);
  otherwise the push wins. The drive cap's rule is unchanged.
- **The rest pose hangs plumb:** boom 0.8, arm 1.95, tilt −0.42 rad, so the grapple's angle is −90°; the jaw point is at
  3.7 m out, 0.6 m up (in the grip window of a pod on the ground).
- **The grip window:** within 0.45 m of the pod's axis, and between its centre − 0.30 m and its top + 0.20 m (was 0.75 m
  from the centre in any direction). "In reach" (the glow, the hint) uses the same rule. **Grip on closed jaws without a
  pod** opens them to 0.32 and closes them again (`Machine.regrip`, about 0.43 s), so the closing is a new grip. Grip is
  `unavailable` only while a pod is held.
- **Home:** each joint eases (smoothstep) from where it was to rest; the time is the slowest joint at its own top speed
  (an ease peaks at 1.5 × its mean speed), at least 1 s. The cab takes the short way. When the blend would put the jaws or
  the arm's tip under the ground, the jaw point is lifted. A held pod stays held. After the task, Home puts the machine
  back at its start and resets the task.
- **Keep-outs** (`Obstacle`): the lander and the big rock. The tracks' centre keeps 3.6 m from the lander's axis and 2.5 m
  from the rock's; the grapple's point keeps 1.3 m / 0.6 m from them below 4.1 m / 1.3 m (with a held pod: plus its radius,
  and its bottom counts). Blocked moves are reported as `lander` / `rock` on the hand that made them. A tracks step that
  would enter one is not made; its turn alone is tried. The tracks push a pod on the ground out of their footprint, along
  the side it is nearest to.
- **Limit words** for the panels (`LimitWords`): reach → Full reach, house and arm → Too close, boom → Boom limit,
  ground and armTip → Ground, site → Site edge, lander → Lander in the way, rock → Rock in the way, turn → Rotation limit;
  the tilt joint's own limit has none (the position wins). A word stays 0.3 s after the limit last stopped a motion.
- **Chosen differently from the brief:** the rock in front of the third pod is a keep-out for the grapple and the tracks
  (the brief said the grapple must be lifted over it, and also that rocks stay decoration: only this one rock is an
  obstacle, so lifting over it is real). It adds the words "Rock in the way" and, for the grapple's own turn limit,
  "Rotation limit" to the brief's list.


## 7. Physics, as built (2026-12-20)

Things now have weight. Everything is in `Sources/ExcavatorCore/` (`Physics.swift`, the pods in `Task.swift`), pure and
deterministic (fixed steps, no clock, no randomness), and tested (`Tests/ExcavatorCoreTests/PhysicsTests.swift`). The
machine's true kinematics are unchanged: the grapple point, its limits and slides, the curves, dead zones, accelerations,
Stop and Home, the grip window and the texts are as before.

### For the scene

What a scene should draw, read after each `site.step(...)`. Frame: SceneKit's (x right, y up, the machine starts facing
−z); metres, seconds, radians.

**Pods** (`site.task.pods[i]`, type `Pod`):

| Property | Type | Unit | Meaning |
|---|---|---|---|
| `position` | `Point3` | m | The pod's centre (physics). Draw at `drawPosition` instead. |
| `drawPosition` | `Point3` | m | Where to put the pod's centre: a loose pod's centre lifted so the low edge of its base stays on the ground while it leans; a held or racked pod's `position`. |
| `axis` | `Point3` | unit | **The pod's full orientation**: its axis from bottom to top (upright (0, 1, 0); lying in a slot (0, 0, 1); held: the grapple's axis reversed, `−site.machine.pose.axis`, tilted with the grapple; flying: righting itself). SceneKit: an outer node at `drawPosition` with `simdOrientation = simd_quatf(from: [0, 1, 0], to: axis)`; for a nearly upside-down axis use any quarter turn as the helper. |
| `spin` | `Double` | rad | Turn about the pod's own axis, positive anticlockwise seen from its top (−π…π). Inner node: `eulerAngles.y = spin`. A held pod turns with the cab and the grapple's rotation. |
| `leanX`, `leanZ`, `tilt` | `Double` | rad | The same orientation as a lean (the top towards +x by `leanX`, towards +z by `leanZ`; `tilt` its size, the angle from upright, up to π/2 lying and more when held upside down). `axis` is the one to draw with; the small-angle Euler form of step 1 (`eulerAngles.x = leanZ`, `eulerAngles.z = -leanX`) is only right below about 0.3. |
| `slot` | `Int?` | | The rack slot it is in (0 lower, 1 upper), also while it is held and not yet out; nil once clear. |
| `holdOffset` | `Double` | m | Held: its centre is this far from the jaw point along the grapple's axis, towards the head (−0.15…0.38). `position == pose.jaw − pose.axis × holdOffset` once it has moved into the jaws. |
| `velocity` | `Point3` | m/s | For motion blur or dust trails. |
| `state` | `Pod.State` | | `.ground`, `.loaded` (at rest; on the pad), `.held`, `.moving` (flying, hopping, sliding, pushed), `.racked` (lying in its slot). |
| `atRest` | `Bool` | | `.ground` or `.loaded`. |
| `support` | `SiteEvent.Surface?` | | What it stands on now (`ground`, `pad`, `pod`, `lander`, `rock`, `machine`, `rack`); nil in the air, held or racked. |

A held pod is on the true grapple's axis; if the scene draws the machine with the offsets below, add
`site.visual.jawOffset` to the held pod's drawn position so it stays in the drawn jaws.

**Machine weight** (`site.visual`, type `MachineVisual`, visual only, all settle to 0):

| Property | Type | Unit | Sign / use |
|---|---|---|---|
| `pitch` | `Double` | rad | Positive lifts the front of the tracks (the way they face). At most 0.05. |
| `roll` | `Double` | rad | Positive lifts the right side (right of the tracks' facing). At most 0.05. Draw both on a node inside the tracks node (its origin is on the ground under the tracks' centre, its `eulerAngles.y = heading`) and above everything else of the machine: `eulerAngles.x = pitch`, `eulerAngles.z = roll`. |
| `boomBounce` | `Double` | rad | Add to the boom's angle: `boom.eulerAngles.x = s.boom + boomBounce`. Positive raises it. At most 0.02. |
| `jawOffset` | `Point3` | m | The drawn jaw point minus the true one (tilt and bounce together). |
| `leftTrack`, `rightTrack` | `Double` | m/s | Each track's speed, positive forward. Also `site.machine.trackSpeeds`. |
| `leftTravel`, `rightTravel` | `Double` | m | How far each track has run since the start (signed): scroll the tread texture by it. |

**Lift-off** (`site.task`): `thrust` (`Double`, 0 off … 1 full: 0 until ignition, rises to 0.35 over 1 s, 0.6 when it
leaves the ground, 1.0 in the fast stage, 0 at the 400 m ceiling) for the plume's size and light; `liftStage`
(`SiteEvent.LiftStage?`: `.loading`, `.ignition`, `.rising`, nil before); `landerHeight` (m) as before. During loading
the pods slide one after another to the lander's side (no jump), leaning against their acceleration.

**Events** (`site.events: [SiteEvent]`, the events of the last step only; the next step clears them). Pods are indices
0–2; `at` is a world point; speeds are m/s and never negative.

| Event | When | Suggested effect |
|---|---|---|
| `podLanded(pod:at:speed:on:)` | Every touchdown from the air at ≥ 0.15 m/s; `at` = the base's centre on the surface; `on` = `.ground`, `.pad`, `.pod`, `.lander`, `.rock`, `.machine` | Dust puff scaled by speed, thud |
| `podBounced(pod:at:speed:)` | It hops off again (rebound ≥ 0.15 m/s) | — |
| `podHitByTracks(pod:at:speed:)` | The tracks or the house start to touch a pod (once per contact); `at` = contact point | Scrape, dust |
| `podHitByGrapple(pod:at:speed:)` | Boom, arm, the grapple's head or closed jaws start to touch a pod | Clang |
| `podsCollided(pod:other:at:speed:)` | Two pods meet side to side | Clunk |
| `podAtRest(pod:at:onPad:)` | A pod came to rest (the count follows only now) | Small settle; pad ring flash if `onPad` |
| `jawsClosed(onPod:)` | The jaws closed: on that pod (`Int`) or on nothing (nil) | Grip clack |
| `podReleased(pod:velocity:)` | A held pod was let go, with that velocity (`Point3`) | Release click |
| `tracks(left:right:)` | The tracks started, stopped, or either speed moved ≥ 0.25 m/s since the last one | Engine/track sound pitch |
| `liftOff(_:)` | `.loading`, `.ignition`, `.rising`, once each | Ignition flash, rumble |
| `stoppedHard(speed:)` | The machine lost ≥ 0.5 m/s in one step beyond normal braking (Stop, a limit) | Jolt sound, small camera shake |
| `limitHit(_:)` | A limit (as `MachineState.limits`, now also `pod`) began to stop a motion | Bump sound |

The `-play` log carries the same events (see README).

**The grapple** (step 2, `Grapple` and `site.machine.pose`, type `Grapple.Pose`). Draw exactly these shapes; the
physics and the limits use them.

| Name | Value | Meaning |
|---|---|---|
| The chain | | SceneKit, each node a child of the one before: tracks (`eulerAngles.y = heading`) → house (`y = swing`) → boom (`x = boom`) → arm (`x = −arm`) → grapple tilt (`x = tilt`) → **side tilt (new node at the wrist, `eulerAngles.y = −side`)** → rotator (`z = −turn`). The grapple's own frame points along −z (wrist → jaw point), so a rotation about its local y by −side tilts the axis to the right for positive side. |
| `pose.wrist`, `pose.axis`, `pose.jaw` | `Point3` | The arm's tip (the wrist; the side tilt never moves it), the grapple's axis (unit, wrist → jaw point), the jaw point = wrist + axis × 0.9. The side tilt swings the jaw point on a 0.9 m circle round the wrist. |
| `pose.across`, `pose.normal` | `Point3` | Two unit vectors across the axis: the house's right turned by the side tilt, and the house-plane normal (`−sin φ · forward + cos φ · up`). Tine k stands in the direction `cos a · across + sin a · normal`, a = k · 120° − turn (`pose.tineDirection(k)`): the same as the rotator's local x/y. |
| Head | capsule r 0.15 | On the axis from 0.05 m above the wrist (`headTop = −0.05`) to the wrist; its lowest point is 0.15 m below the wrist along the axis (`Grapple.hinge`). Draw a capsule (`SCNCapsule(capRadius: 0.15, height: 0.35)` centred 0.025 m above the wrist on the axis). |
| Tines | 3 × capsule r 0.04 | Parallel to the axis, from the hinge plane (0.15 m below the wrist) to the jaw plane (`Grapple.tineLength` 0.75 m long), at `Grapple.tineOffset(opening)` from the axis (`pose.tine(k)` gives both ends). |
| Links | 3 × capsule r 0.04 | In the hinge plane, from 0.1 m off the axis out to the tine (`pose.link(k)`). |
| `Grapple.aperture(opening)` | m | The clear width between the tines: 0.06 closed … 1.0 fully open, straight in between. `tineOffset = aperture / 2 + 0.04`. |
| `Grapple.holdOpening` | 0.6809 | The opening at which the aperture is the pod's 0.70 m: the jaws stop there on a pod and stay there while it is held. Fully closed (0) only on nothing. The rest pose is now fully open (1.0). |

**The rack** (`Rack`, square to the world; its front faces +z, towards the start).

| Name | Value | Meaning |
|---|---|---|
| `Rack.front` | (−1.5, 0, −11) | The middle of its front edge on the ground. `Rack.heading = π` in the machine's heading convention (it faces +z). |
| `Rack.out` | (0, 0, 1) | The slots' axis, out of the front. |
| `Rack.slotHeights` | 1.05, 2.10 m | The lower and upper slot's axis. |
| `Rack.seat(slot)` | (−1.5, 1.05 / 2.10, −11.1167) | A racked pod's centre: a third of its length (`sticksOut` 0.233 m) sticks out of the front. |
| `Rack.mouth` | 0.25 m | The slots are open this deep for the tines; the cradles start behind. |
| `Rack.boxes` | world boxes (min … max) | left wall x −2.45…−2.25, y 0…2.95, z −11.9…−11.0 · right wall x −0.75…−0.55, same · back x −2.25…−0.75, y 0…2.95, z −11.9…−11.8 · roof x −2.25…−0.75, y 2.85…2.95, z −11.8…−11.0 · base x −2.25…−0.75, y 0…0.40, z −11.8…−11.0 · lower cradle x −2.25…−0.75, y 0.40…0.70, z −11.8…−11.25 · shelf x −2.25…−0.75, y 1.52…1.75, z −11.8…−11.25. Each `Rack.Box` has `name`, `min`, `max`. |
| `Rack.block` | x −2.45…−0.55, y 0…2.95, z −11.9…−11.0 | The whole rack as loose pods and the tracks meet it. |
| A racked pod | `position`, `axis` | Loose in its slot: it follows open tines aimed at it (its centre up to 0.30 m across and 0.08 m up/down from its seat, its axis up to 25° in yaw and 8° in pitch), then goes back. Draw it where it is. |

**New limit words** (`site.limitWord(hand)`): "Pod in the way" (a tine or the head on a pod that cannot give way;
also the jaws stalling on a pod they cannot hold), "Rack in the way", "Side tilt limit", "Load on the ground",
"Load against the lander", "Load against the rock", "Load against the rack", "Load against the machine".

**New hints** (`site.hint(...)`): "Tilt the grapple level to reach into the rack", "Pull it straight out", "Point the
grapple down to grip it", "Straighten the grapple to grip it"; the others as before.

**New event**: `podLeftRack(pod: Int)` — a pod pulled out of its slot is clear of it (once).

**The panel (for the integration step; the HUD is not in the core):** the arm's fifth row is now
`HandLabels.rows(.arm)[4]` = "Tilt sideways — Jaws left / right" with the keys at the ANSI `,` and `.` places
(key codes 43, 47; roles `arm.sideLeft`, `arm.sideRight`). The window shows them on the Arm panel's fifth row with the
letters of the user's layout (`;` and `:` on a Belgian keyboard; `KeyLabels.ansi` falls back to `,` and `.`), and the
stick's dot shows the side tilt across (DESIGN.md, "Stick").

### The rules

- **Pods are rigid bodies:** upright cylinders r 0.35 m, h 0.70 m, equal mass. Lunar gravity 1.62 m/s², integrated
  exactly for a constant pull in 4 sub-steps per frame (1/240 s at 60 Hz). Speeds are capped at 8 m/s, heights at 12 m.
- **Release throws:** the pod takes the velocity it had in the jaws (the grapple point's motion, the cab's swing and the
  tracks together), capped at 4 m/s along the ground and ±2 m/s up/down. For 0.5 s after a release the grapple ignores it.
- **Bounce:** restitution 0.3 on every surface; an impact under 0.2 m/s does not bounce. A drop from 2 m (base height)
  touches down after 1.571 s at 2.546 m/s and hops 0.18 m, then 0.016 m. The impact keeps the energy (the speed at the
  moment of touching, not after the sub-step's overshoot).
- **Friction:** Coulomb, μ 0.6 (a slide slows by 0.97 m/s²), against the surface's own velocity (a pod on a moving pod is
  carried). At an impact the friction also takes up to μ·(1 + e)·impact speed of the slide (a pod landing at 2.55 m/s
  loses up to 1.99 m/s along the ground).
- **Surfaces a pod cannot stand on** (the lander's top, the rock's top, the tracks' and house's tops, and a pod's top when
  its axis is more than 0.35 m from the lower pod's axis): it slides off outwards at 0.6·g, paying for the speed by sinking
  up to 0.08 m into the edge (it tips over), so no energy is made; it leaves at about 0.5 m/s.
- **Stacking:** within 0.35 m of the lower pod's axis it stays on top; further out it slides off. A surface counts as
  "under" a pod when it is at most 0.1 m above the pod's base (step tolerance); else it is a side contact.
- **Pod against pod** (side): pushed apart along the line between the axes (half each), the momentum along that line
  shared with restitution 0.3. A held pod does not give.
- **Lander and rock:** upright cylinders for the pods: the lander's body r 0.95 m up to 3.8 m, the rock r 0.6 m up to
  1.3 m; the pod is put back outside and its speed into them bounces (0.3). **Site edge:** 45 m from the middle, the same.
- **Machine:** the tracks a box 3.6 × 2.6 m (±1.8 along, ±1.3 across) from 0 to 0.75 m; the house a box from 1.8 m behind the swing
  axis to 0.95 m ahead of it, ±1.2 m across, 0.95–2.0 m high, turning with the cab. A pod is pushed out
  along the nearest side and takes the box's own speed at that point with restitution 0.3 (at 2 m/s the tracks flick it at
  2.6 m/s; slowly they push it). While the tracks touch a pod they lose 15 % of their speed. A pod caught between the
  machine and something that does not give (the lander, the rock, the site's edge, a held pod) stops the machine where it
  was: the tracks and the cab lose their speed and the limit `pod` ("Pod in the way") shows on the Drive panel. Mid-step
  overlaps stay under 3 cm.
- **Grapple:** capsules: boom r 0.25 (pivot to boom tip), arm r 0.2 (boom tip to wrist), head r 0.18 (wrist 0.12 m along
  the grapple), jaws r 0.15 + 0.15 × opening (from 0.25 m below the wrist to the jaw point). Each knocks a pod it touches:
  the pod is pushed out and takes the part's own speed with restitution 0.3. A pod pressed down onto what it stands on is
  moved only by the sideways part of the push (a capsule pressing straight down can pass into it).
- **The grip window stays friendly:** open jaws (opening ≥ 0.3) and the head pass round a pod while the jaw point is
  between the pod's centre − 0.30 m and its top + 0.20 + 0.35 m, at any distance: lowering the open grapple onto a pod
  never knocks it (tested from the rest pose at full speed down, on the axis and up to 0.42 m off it). Closed jaws without
  a pod rest on a pod's top: the jaw point keeps out of 0.25 m round a free pod's axis below its top + 0.05 m (limit `pod`),
  still inside the grip window, so Grip (which opens and closes them) then holds it. Closed jaws swept sideways knock it.
- **At rest:** slower than 0.05 m/s on a surface it can stand on for 0.3 s. Only then a pod counts: `loaded` at rest with
  its axis over the pad, and the toast "Loaded n / 3". A thrown or dropped pod, or one that was on the pad, that comes to
  rest beside it gives "Dropped beside the pad". A resting pod that is hit moves again (`.moving`) and is counted again
  only when it rests. Grip holds only a pod at rest.
- **Wobble (visual):** the lean is a damped spring, 1.2 Hz, damping ratio 0.25, while the pod stands on something; a change
  of its velocity by a contact or friction leans the top the other way (0.6 rad/s per m/s); a straight impact adds 0.08 rad/s
  per m/s of impact; at most 0.3 rad; a pod always ends upright. Spin slows on a surface at 3 rad/s².
- **Machine weight (visual):** chassis spring 1.0 Hz, damping 0.35, at most 0.05 rad (target at most 0.035): a change of the
  tracks' speed kicks the lean rate by 0.26 rad/s per m/s (at most 0.2 rad/s a step); turning leans it out 0.01 rad per
  m/s² sideways; the cab speeding up leans the house the other way 0.004 rad per rad/s² per metre of reach; a held pod
  leans it towards the load 0.0023 rad per metre of reach. Boom spring 1.6 Hz, damping 0.12, at most 0.02 rad; a grip kicks
  it −0.06 rad/s, a release +0.08 rad/s (the arm rises a touch), a sudden stop of the grapple's up/down 0.12 rad/s per m/s
  lost beyond normal braking. These never touch the true grapple point.
- **Lift-off:** 1.5 s after the third pod rests on the pad, the pods slide to the lander's side one after another (1.4 s
  each, 0.4 s apart: loading ends at 3.7 s), ignition 1.0 s, then it rises (4.7 s after the finish) as before: 0.8 m/s² for
  3 s, then 3 m/s², up to 400 m.

### Measured

- A pod dropped from 2 m: touchdown at 1.571 s, hops 0.180 m and 0.016 m, at rest at 3.2 s. From 0.2–6 m and thrown at up
  to 4 m/s: at rest within 7 s, upright.
- Released at v m/s from 2 m it first lands v × 1.571 m away (1.57 / 3.15 / 4.72 / 6.30 m for 1–4 m/s); below about
  2 m/s the landing's friction stops it there, at 3 m/s it slides on about 1.1 m, at 4 m/s about 3 m.
- 200 seeded random runs of 10 s (all inputs and commands, pods thrown at the lander, the rock and the machine, one held in
  a third of the runs): no NaN, nothing outside the site, in the lander or the rock, above 12 m or under the ground; at
  rest no two pods overlap; the deepest mid-step overlaps were 0.000 m pod–pod and 0.030 m pod–machine. The runs saw 251
  track hits, 47 grapple hits, 26 pod–pod hits, 283 and 944 frames against the lander and the rock, 60 throws.
- The playtests: `one-pod.json` 14.8 s (unchanged), `three-pods.json` 59.0 s, **3 pods in 0:50** (was 0:48: each pod
  now needs about 2 s to hop and come to rest before it counts; the tracks also push pod 1 across the pad while turning,
  and it stays on it), `mistakes.json` 24.2 s (the closed jaws now rest on the pod: "Pod in the way" for 0.2 s),
  `throw.json` 19.4 s (thrown at 3.7 m/s, lands on the pad 4.4 m away, hops twice, rests on the pad).

### To try on the device

Does throwing feel fun, or does it make loading frustrating? The things to tune if it does: the throw cap (4 m/s), the
landing friction (μ 0.6; lower makes throws slide further and makes plain drops onto the pad's edge slide off more), the
restitution (0.3; lower means fewer hops), and the rest time (0.3 s before a pod counts).

## 8. A true grip, the rack and the side tilt, as built (2026-12-20)

The maintainer: "the gripper grips through the crates", and "maybe some crates in a rack could be taken out horizontally",
and "tilting it left and right would require another axis of freedom". Everything in `Sources/ExcavatorCore/`
(`Grapple.swift` new; `Task.swift`, `Machine.swift`, `Hands.swift`, `Physics.swift`) and tested
(`GripRackSideTests.swift` new, the others updated).

### The rules

- **No shape of the grapple ever goes into a pod.** The head, the tines and the links (and the boom, the arm and a held
  pod) push a loose pod out of their way when it can give way (on the ground only sideways); when it cannot (pressed onto
  the ground, racked, caught), the machine's step is undone and the hands that moved lose their speed ("Pod in the way";
  a Home in progress stops). This happens only when the overlap would be deeper than 1 mm and deeper than before the
  step, so a machine already touching a pod can always move away. The tines meet a pod as it is drawn (its `axis`); the
  grapple gives no lean kick to a pod.
- **The funnel**: open tines coming down over an upright pod within 0.45 m (axis to axis, measured where the grapple's
  axis crosses the pod's top) guide it to their axis as their tips pass from 0.25 m to 0.05 m above its top: the pod may
  then be at most the tines' fit (`aperture / 2 − 0.35`, less 5 mm) off; it slides sideways at most 2.25 m per metre the
  tips come down. Further out a tine lands on the pod (three tines leave gaps: a pod 0.6 m off between two tines is
  missed, one under a tine is landed on).
- **The grip** (one rule): closing jaws hold a pod when it is between the tines and the grapple's axis is within the cone
  of the pod's own: **35° of straight down** for a loose pod (at rest, or moving slower than 1.5 m/s and upright: a pod
  just let go can be caught), **25° of the slot's axis** for a racked one. A loose pod's window: the jaw point from its
  centre less 0.30 m to its centre plus 0.15 m along the grapple's axis, within the tines' fit + 2 cm across it. A racked
  pod's: the jaw point from 0.25 m before its centre to 0.05 m past it along the pod's own axis, within the fit + 2 cm.
  Closing on it, the tines centre it and tip it into line with the grapple (in line by half way), lifting it so it never
  goes into the ground; at `holdOpening` it is held. On a pod they cannot hold the jaws stall where the tines touch it.
  Grip while holding does nothing; Grip on closed empty jaws opens them (they cannot close round a pod they did not
  straddle).
- **Held**: rigid on the grapple's axis at `holdOffset` (the pod's centre along the axis at the grip, within −0.15…0.38 m,
  raised when a tilted hold would put it into the ground). It moves into the jaws in 0.15 s. It is part of the machine
  for the limits: "Load on the ground" (its lowest point under the ground or the pad), "Load against the lander" (the
  body r 0.95 up to 3.8 m), "Load against the rock", "Load against the rack" (the rack's boxes), "Load against the
  machine" (its own tracks and house); it pushes loose pods (and is never in one).
- **Release**: out of the rack, with the jaws' velocity as before; a pod let go tilted waits 0.25 s, then rights itself
  (damping ratio 0.8 while its lean is over 0.3 rad, 0.25 below), in the air or on the ground, and comes to rest only
  upright (lean under 0.1 rad). Let go still in its slot, it slides back to its seat (0.3 s).
- **The rack's slot**: a held pod still in its slot moves only along it: a motion that takes its centre further than
  0.30 m across (plus 0.6 m per metre it is out) or 0.12 m up/down from the slot's axis, its axis more than 25° off the
  slot's, or deeper than its seat, is stopped ("Rack in the way"; tracks and cab too). Out by its length plus 5 cm
  (0.517 m) it is clear: `podLeftRack`. The rack is solid for the tracks and the house (its block), the boom, the arm,
  the head and the tines (its boxes; the slots' mouths are open 0.25 m deep), a held pod and loose pods (its block, with
  a slippery top, and the racked pods' ends).
- **The side tilt** (second wrist axis): rate control from the arm cap's sideways tilt (`ry`, right positive), dead zone
  0.15, the square curve, 0.7 rad/s at full deflection, 3 rad/s² (the tilt's), limits ±0.70 rad (±40°, "Side tilt
  limit"); with no input and within 4° of centre it eases to exactly 0 at 0.2 rad/s; Home centres it. It turns the
  grapple about the wrist (the wrist does not move; out/in and up/down still move the wrist exactly as before). The pair
  rule: the side tilt counts only when it is more than 1.5 × the larger of the curl and the twist; then those count only
  when they are not 1.5 × smaller than it (so an honest twist or curl never tilts sideways, and an honest side tilt does
  not twist or curl). Keys: the ANSI `,` and `.` places (left, right), with the 0.3 s ramp.
- **The hints**: near the rack (the jaw point within 2.5 m of its front) with a pod in it and the grapple more than 25°
  from level: "Tilt the grapple level to reach into the rack"; holding a pod still in its slot: "Pull it straight out";
  a pod placed for a grip but the angle wrong: "Straighten the grapple to grip it" when the side tilt alone is to blame,
  else "Point the grapple down to grip it" (or the rack's hint for a racked pod).
- **The layout**: the rack at (−1.5, −11), its front facing the start: from the start, drive 6 m straight ahead, turn the
  cab 17° left, lower to the slot, tilt level, reach in. Both slots are reachable level with the jaw point 4.0 to 6.5 m
  from the swing axis (lower: boom 17…40°, tilt 32…87°; upper: boom 28…62°, tilt 19…63°; the tilt joint's limit is ±100°).
  The ring of open tines round the lower pod reaches 1.63 m, the upper pod's underside is at 1.75 m.

### Measured (the tests)

- **No overlap**: 200 seeded random runs of 10 s (also at the rack, with racked and held pods, random side tilts and
  grips): the deepest any grapple shape or held pod was ever in a pod after a step: **0.83 mm** (a fast pod hitting a
  tine is pushed out within the frame); the machine's body in a pod 0.32 mm; pod in pod 0. Every grip, funnel and rack
  test also checks 0 overlap.
- **The funnel** (rest pose lifted, full speed down, then Grip): pods 0, 0.15, 0.30 and 0.45 m off the axis are all
  gripped; 0.6 m under a tine: the tine lands on it, "Pod in the way", the pod never moves.
- **The maintainer's question: side tilt vs gripping a pod on the ground** (jaw point over the pod at the offset, full speed
  down, Grip):

  | Side tilt | 0 m off | 0.15 m | 0.30 m | 0.45 m |
  |---|---|---|---|---|
  | 0° | grips | grips | grips | grips |
  | 10° | grips | grips | grips | grips |
  | 20° | grips | grips | grips | not in reach (the funnel does not bring it in) |
  | 30° | grips | grips | grips | not in reach |
  | 40° | "Straighten the grapple to grip it" | same | not in reach | "Pod in the way" (a tine on it) |

  The pod tips into line with a tilted grapple as the tines close (up to the 35° cone).
- **At the rack** (cab turned off square about the jaw point, reach in, Grip, pull out):

  | Cab off square | no side tilt | with side tilt |
  |---|---|---|
  | 0° | grips, out | — |
  | 15° | grips, out (the loose pod turns with the tines) | grips, out (15°) |
  | 30° | "Rack in the way": the tines hit the slot | grips, out (15° or 30°) |
  | 40° | — | grips, out (40°) |

  So the side tilt widens what can be taken from the rack (30° and 40° off square become possible) and costs nothing on
  the ground up to 30°; past 35° it stops a grip, and the hint says why.
- **A clumsy hand** (the three-pod script with a leak on the cap's sideways tilt during every other arm motion): leaks
  of 0.2 / 0.25 / 0.3 give a largest side tilt of 0.006 / 0.026 / 0.058 rad (0.3° / 1.5° / 3.3°), the detent returns it to
  exactly 0 six times, and the run is unchanged (3 pods in 1:42). A leak of 0.4 lets it wander to 0.58 rad (33°) and the
  run fails (2 / 3). With the leaks of the earlier review (0.15–0.25 on another axis) an honest twist, curl or push
  moves the side tilt by nothing (twist, curl) or under 0.02 (push).
- **The playtests**: `one-pod.json` (a rack pod to the pad) 26.6 s; `three-pods.json` (the ground pod over the rock,
  then both rack pods) 113.8 s, **3 pods in 1:42** (was 0:50 with all three on the ground: each rack pod needs the cab
  turned, the grapple levelled, a reach in, a pull out and the grapple pointed down again, and the planner's steps are
  slow and careful, with pauses); `mistakes.json` 40.4 s; `rack.json` 29.4 s; `side-tilt.json` 27.7 s; `throw.json`
  31.6 s (now from the rack: released at 2.7 m/s, lands on the pad, hops, rests).

### Simplified

- A loose pod meets the ground, the pad, other loose pods, the lander, the rock, the rack and the machine's body as an
  upright cylinder (its drawn tilt is ignored there; a cylinder of r 0.35 and h 0.70 has the same height lying as
  upright); only the grapple and a held pod meet it as drawn.
- A racked pod rests on its cradle only behind the mouth (its centre of mass is 0.12 m in front of the cradle: it does
  not tip, the rack holds it by rule). A pod gripped up to 25° off the slot turns in its loose slot; up to 8° of pitch.
  The tines are straight bars parallel to the axis (no curved fingers).
- The lift-off still slides the pods by rule; they can pass through each other on the way to the lander's side.
- Three tines leave gaps: the funnel and the fit treat them as a full ring (safe), but a pod 0.6 m off can pass
  between two tines.

### To try on the device

1. The rack: drive straight ahead, turn the cab to the lower slot, lift, tilt level, push in, Grip, pull straight back.
   Is "level" easy to find? (The cone is 25°; the hint says so near the rack.)
2. The side tilt on `ry`: does it stay out of the way when you twist or curl, and does the detent catch small leaks?
   If it gets in the way, the smallest change is a stronger detent (8° instead of 4°), then a spring back to centre when
   the cap is let go (so it never stays crooked), before a wider cone.
3. A first grip of the ground pod with the rest pose: does the funnel feel natural (the pod slides in as the tines come
   down), or like the game cheating?
