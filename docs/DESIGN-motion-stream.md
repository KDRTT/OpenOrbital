History: a working document from the development, kept for reference; it may be out of date.

# Design: the motion stream (stage F)

Status: **designed 2026-12-13; F1 to F8 built 2026-12-16** (see [What is built](#6-what-is-built-and-the-interface-for-the-rest)
and [The server](#7-the-server)); F9, on the device, waits for a person. **Version 2** (each device's cap) built 2026-12-20,
see [section 9](#9-version-2-each-devices-cap). The public specification is `docs/motion-stream.md`,
for stage F of `docs/history/PLAN-open-platform.md`. The demo that
goes with it is `Demos/RobotArm/` (a client of today's bridge). Line numbers are from branch `stageA-registry` on
that day.

Contents: [Today's bridge](#1-todays-bridge-exactly) · [The stream, version 1](#2-the-general-stream-version-1) ·
[Security](#3-security) · [Build plan](#4-build-plan-for-stage-f) · [Open questions and rulings](#5-open-questions) ·
[What is built](#6-what-is-built-and-the-interface-for-the-rest) · [The server](#7-the-server) ·
[On the device](#8-f9-on-the-device-a-checklist-for-a-person) · [Version 2](#9-version-2-each-devices-cap)

---

## 1. Today's bridge, exactly

SolidCraft's "navigation bridge" (SolidCraft's `docs/3d-mouse.md`, "Device apps") is a protocol SolidCraft
defined: a device's own program moves SolidCraft's view, so the device moves no pointer. Open Orbital is that
program in own screen mode.

### Who listens, who connects, the transport

- **Open Orbital listens; SolidCraft connects.** `NavBridgeServer.start` (`Sources/OpenOrbitalKit/NavBridge.swift:141-165`)
  opens an `NWListener` on TCP, bound to `127.0.0.1` only (`:147`), port `8765` (`:117`), with Nagle off (`:144-145`)
  and `allowLocalEndpointReuse` (`:148`). No TLS, no authentication. Handlers run on the main queue (`:163`, `:198`).
- **When it runs.** `OwnRoute.syncBridge` (`Sources/OpenOrbitalKit/OwnRoute.swift:228-255`) starts the server when
  own mode runs, the setting `navBridge` was on at the start of the run (`:125-126`; the setting defaults to on,
  `Sources/OpenOrbitalCore/AppSettings.swift:72-74`), and a recipe that names the `solidcraft` provider is switched on
  (`:230`). It stops when that recipe goes (`:249-253`) and on every stop of own mode (`OwnRoute.swift:266-267`). The
  same switch seizes the Enterprise (`:125`, `:134`) and the SpaceMouse Wireless's receiver
  (`SpaceMouseWireless.swift:113-115`); the seize does not depend on a client being connected.
- **Framing.** UTF-8 JSON, one object per line, each ended by `\n` (`NavBridge.swift:176-180`). Every field is
  written by `String(format:)`, not by a JSON encoder.

### The messages

**Client to server.** SolidCraft sends a hello. Open Orbital never parses it: `drain` reads up to 4096 bytes at a
time and drops them (`NavBridge.swift:202-210`). A closed or failed read cancels the connection (`:206`).

**Server to client.**

| Message | Fields and units | Source |
|---|---|---|
| `{"t":"hello","server":"Open Orbital","device":"<name>"}` | Sent once, when the connection is ready. `device` is "SpaceMouse Enterprise", or "3Dconnexion" while the SpaceMouse Wireless's receiver is present. SolidCraft matches it (ignoring case) against USB manufacturer and product strings and stops reading those devices itself, so the view does not move twice. | `NavBridge.swift:118-127`, `:189`; `OwnRoute.swift:247` |
| `{"t":"mode","mode":"pan","on":true}` … `{"t":"mode","mode":"pan","on":false}` | Brackets one `axis` message that is a pan. | `NavBridge.swift:70-74` |
| `{"t":"axis","x":%.3f,"y":%.3f}` | **Points.** Inside the pan brackets: pan (full speed 480 points a second, `:18-19`). Outside: orbit (250 points a second, `:16-17`). | `:72`, `:75`, `:83` |
| `{"t":"zoom","d":%.4f}` | **Zoom steps** of 8 %, compounded in SolidCraft; full speed 18.75 steps a second. | `:20-21`, `:76` |
| `{"t":"roll","d":%.3f}` | About the line of sight, in the same unit and speed as an orbit. Older SolidCraft builds ignore it. | `:61-68`, `:77` |
| `{"t":"view","name":"…"}` | `top`, `bottom`, `front`, `back`, `right`, `left`, `iso`, `fit`. From the Enterprise's view keys (long press: the opposite view, after 0.5 s) and from the Wireless's buttons. | `:87-104`; `SolidCraftModule.swift:81-104`; `SpaceMouseWireless.swift:59` |

There is **no lock message**. See "the lock" below.

### Scaling and mapping

`CapBridgeMapper.lines` (`NavBridge.swift:51-79`) turns one motion report (six raw axes, about −350…350, the device's
frame: x right, y towards the user, z down; `BridgeAxes.swift:3-6`) into lines:

1. Per movement, the axis table picks a source axis, an invert and a speed 0.25–4 (`NavBridge.swift:43-47`).
2. Dead zone 20 raw units, then linear (curve 1) to full deflection at 350 (`:11-12`, `:22-23`, `:35-40`).
3. Times the time since the previous report, capped at 50 ms (`:54`), times the overall speed 0.25–4 (`:55`), times
   the full speed of that movement (`:57-60`). The values are therefore **increments** (velocity × time), not
   positions and not velocities. The first report after a reset gives nothing, because there is no previous time (`:53`).
4. Roll only for a deliberate sideways tilt: beyond 60 raw units and at least 1.5 times the largest other turn (`:64-68`).
5. At rest nothing is sent (`:69-78`). There is no "stopped" message.

**Per app.** The table is `BridgeAxes`, stored per device and per app (`device.<kind>.app.<bundle id>.bridgeAxes`,
`BridgeAxes.swift:77-89`), but only SolidCraft's is ever read (`BridgeAxes.swift:97-101`; the Wireless has its own,
`SpaceMouseWirelessSettings.swift:92`). Defaults: pan x ← x, pan y ← z, zoom ← y, orbit x ← yaw inverted, orbit y ← pitch,
roll ← roll inverted (`BridgeAxes.swift:59-66`). Every client gets lines made with this one table.

### Rates

One batch of lines per device report. The Enterprise reports about every 16 ms while the cap is off rest
(`NavBridge.swift:214`, the simulator plays that rate). A pan is three lines, so a moving cap sends roughly 100–200
bytes per report, about 6–12 kB a second. There is no rate limit and no coalescing.

### Zero, one, two clients

- **Zero.** `send` returns at once (`NavBridge.swift:177`). `SolidCraftModule.motion` resets the mapper and returns
  false (`SolidCraftModule.swift:107`), so the report goes on to the next module (Claude's tilt scrolling,
  `StandaloneController.swift:448-456`). View keys fall through to their normal job (`SolidCraftModule.swift:87`).
- **One.** It gets every line.
- **Two or more.** Every client gets **the same bytes** (`NavBridge.swift:179`). The bridge does not know which app is
  in front: the cap belongs to the bridge whenever any client is connected, unless Claude is the app whose cap
  scrolls (`SolidCraftModule.swift:19`, `StandaloneController.swift:68`, `ClaudeModule.swift:78`). The hello claim and
  the axis table are SolidCraft's for every client.
- **Back-pressure: none.** Each send's completion is ignored (`.contentProcessed { _ in }`, `NavBridge.swift:179`).
  A client that stops reading makes Network.framework queue the data in Open Orbital's memory, without limit.

### The lock

The **rotation lock** is local to Open Orbital. While a client is connected (or the lock is already on), the Lock key
toggles `rotationLocked` instead of locking the device into the app in front (`SolidCraftModule.swift:37-46`, reached
from `StandaloneController.swift:205`; the key goes there through `AppController.swift:70` and `:252`). The mapper then
sends no orbit and no roll (`NavBridge.swift:57`, `:68`). A SolidCraft command can do the same (`SolidCraftModule.swift:55-61`).
The client is not told: it just stops receiving turns. The device lock into an app (`StandaloneController.swift:194-210`)
is separate and never reaches the bridge. While the Mac is locked nothing is sent (`StandaloneController.swift:441`,
`SpaceMouseWireless.swift:148`).

---

## 2. The general stream, version 1

### Goals

- Any app on this Mac receives the cap's six axes and the keys the user gives it, and nothing else.
- SolidCraft keeps working with **no change** at first, and moves over with a small change (below).
- The connection follows the MCP rules of the plan: no network port that a web page can reach, nothing a recipe can
  turn into code, the user approves.

### Transport and framing

A **Unix domain socket** at `~/Library/Application Support/OpenOrbital/motion.sock` (folder mode 0700, socket 0600),
newline-delimited UTF-8 JSON, one object per line, each line at most 4096 bytes and nested at most 4 deep. The
reasons are in [Security](#3-security). The same listener code serves stage E's MCP helper.

### Versioning and the hello

The client speaks first. A client that sends nothing within 2 s, or a first line that is not a hello, is closed.

```json
{"t":"hello","stream":1,"name":"Robot Arm","profile":"axes",
 "want":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true}}
```

| Field | Rule |
|---|---|
| `stream` | Highest stream version the client speaks; integer ≥ 1. |
| `name` | Text, 1–40 code points, recipe text rule. Only for display in the settings. |
| `profile` | `"axes"` (this section) or `"navigation"` (today's bridge messages, for SolidCraft). |
| `want.axes` | Subset of `x y z rx ry rz`; the others are never sent. Empty: no motion. |
| `want.keys` | `true`: send the key events of this app's recipe commands that use `run: "stream"`. |
| `want.rate` | 10–120 motion messages a second at most; default 60. |
| `want.blocks` | `true`: the client may push values to its recipe's live blocks (see [Security](#values-from-the-app-to-its-blocks)). |

Open Orbital answers with the version it will use (the lower of the two) and what it granted:

```json
{"t":"hello","stream":1,"server":"Open Orbital","app":"com.kdrtt.robotarm-demo",
 "device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true}}
```

`app` is the bundle id Open Orbital read from the client's code signature (not from the hello: the client cannot
claim it). A client asking for a version the server does not speak gets `{"t":"error","code":"version","max":1}` and
the connection closes. **Rules for later versions:** unknown message types and fields are ignored in both directions;
a field never changes meaning; a new meaning gets a new field or a new `stream` number. `Tests/Fixtures/stream/` keeps
every message of every released version, as the recipes do.

### Messages from Open Orbital

| Message | When |
|---|---|
| `{"t":"motion","seq":812,"dt":0.016,"v":[x,y,z,rx,ry,rz]}` | While the cap is off rest and this client is the receiver (below). `v` holds only the granted axes, in the order of `want.axes`. |
| `{"t":"motion","seq":813,"dt":0.016,"v":[0,0,0,0,0,0]}` | Once, when the cap comes back to rest, or the client stops being the receiver. A velocity-driven client (a robot) must stop on it. |
| `{"t":"key","id":"robotarm.grip","down":true}` | A key the user assigned to one of this app's `stream` commands went down or up. |
| `{"t":"active","on":false,"why":"app"}` | The client stops (or starts, `on: true`) being the receiver. `why`: `app` (another app came to the front), `lock` (the device is locked into another app), `mac` (the Mac locked), `mode` (own mode stopped). |
| `{"t":"filter","rotation":false}` | The rotation lock: rotations are now sent as 0. Lets the app show it. |
| `{"t":"bye","why":"slow"}` | Open Orbital closes the connection (`slow`, `limit`, `quit`, `removed`). |

**Coordinate frame and units.** The user's frame, not the device's: **x right, y away from the user, z up**,
right-handed; `rx`, `ry`, `rz` are turns about those axes by the right-hand rule (positive `rx`: the cap's front tips
up; positive `ry`: it tilts right; positive `rz`: it twists anticlockwise seen from above). A value is the
**deflection**, −1…1 after Open Orbital's dead zone, times the user's speed for that app and axis (0.25–4), so it is
in −4…4. `dt` is the time in seconds since the previous motion message to this client (capped at 0.05). A client that
wants an increment multiplies `v` by `dt`; one that wants a velocity uses `v`. Open Orbital applies the user's axis
table for this app (which cap axis, which way, how fast), so the same per-app table that SolidCraft has today works
for every app.

**Watchdog.** While the cap is off rest a motion message comes at least every 50 ms. A client that sees nothing for
250 ms after a non-zero message must treat it as rest. (Robots must not keep the last velocity when a process hangs.)

### Rate and back-pressure

- Motion is a **state**, not a list of events: per client Open Orbital keeps only the newest motion and sends it at
  most `rate` times a second. A slow client misses frames; it never gets old ones.
- Key, active, filter and bye messages are events: kept in order, at most 32 waiting per client.
- Each client has at most 64 kB of unsent data. Past that, `bye` with `slow`, then close. Open Orbital never waits on a
  client and never blocks its main thread on one.

### Several apps: who receives

**One receiver at a time: the active app.** The active app is the device's lock target if the device is locked into
an app, otherwise the app in front (the same rule the keys and screens follow, `StandaloneController.swift:184-215`).
A connected client is the receiver when its process is the active app's process (matched by process id from the
socket, so an app with a hidden helper is matched by its main process) and its app is approved (below). Everyone else
gets nothing, and an `active` message when that changes. A per-app switch **"Also in the background"** (off by default)
lets a client receive while another app is in front, for a robot you watch while reading a manual; with it on, the
order is: the active app if it is a client, otherwise the background apps. While the device is locked into an app, that app
alone: the switch does not override a lock (orchestrator's ruling, 2026-12-16).

Built-in behaviour keeps its place: Claude's tilt scrolling still takes the cap when Claude is the cap app. Keys
assigned in a layout always win, as now (`StandaloneController.swift:484-486`).

### SolidCraft: unchanged now, a small change later

1. **No change.** The TCP listener on `127.0.0.1:8765` stays, as **legacy**: same messages, same hello, made by the
   `navigation` profile with SolidCraft's axis table. It is hardened without changing the wire (step F1 below): it sends
   only while SolidCraft is the active app, the Lock key and view keys go to it only then, and its queue is bounded.
2. **The migration, about twenty lines in SolidCraft.** Connect to the socket path instead of TCP, and send
   `{"t":"hello","stream":1,"name":"SolidCraft","profile":"navigation"}` as its hello. Everything it reads stays as it
   is today. Open Orbital then knows it is SolidCraft from its signature.
3. Once a SolidCraft release with the socket is out, the TCP listener is off by default (a setting), and goes one
   release later.

### The app recipe declares the stream

Proposed field for the app recipe contract (`docs/history/PLAN-open-platform.md`, "Kind `app`"), and a new `run` form:

| Field | Rule |
|---|---|
| `motion` | Optional. `{ "axes": [...], "background": false }`. `axes`: a subset of `x y z rx ry rz`, at least one, no repeats. `background`: the default of the "Also in the background" switch, boolean, default false. Without `motion`, the app's process is never a receiver. |
| `run: "stream"` | A command whose key press goes to the app over the stream as a `key` message (down and up), instead of a keystroke. Allowed only in a recipe with `motion`. When the app is not connected the key shows "Robot Arm is not connected", as SolidCraft's keys do today. |

Live blocks for decision 2: a block may carry `"live": true` and no `keys`; the app fills it with `show` messages.

**Why this is not a security hole.**

- It only lets Open Orbital **send** the user's own cap movement to the app the recipe names, **while that app is the
  active app** (or the user turned on "Also in the background" for it). An app in front can already read the device
  through HID or 3DxWare; this gives it nothing more.
- The app is identified by its **code signature** (the socket gives the peer's audit token), never by what it says.
  A recipe that names someone else's bundle id gives that app the cap while it is in front, nothing else.
- The recipe opens nothing: the socket exists whether or not a recipe uses it, reachable only by the user's own
  processes. No port, no process started, no file named.
- `run: "stream"` sends no keystroke anywhere. It is safer than `key:` and is not a sensitive point. The review sheet
  still says, in plain words, "Receives the cap's movement while Robot Arm is in front" (and "… also in the
  background" when `background` is true; that one is a sensitive point, because the app receives movement made for
  other apps).
- What an app may send back is a closed, validated set (below).

Unsigned or ad-hoc signed clients (a Python script) have no bundle id a recipe can name. They are covered by a
prompt the first time (open question 5).

---

## 3. Security

### Today's port, `127.0.0.1:8765`

**What any local process can do** (any user on this Mac, not only the logged-in one: the loopback address is shared):

| | Today |
|---|---|
| Read the cap's movement and the view-key presses | **Yes.** Connect and read: every client gets the same lines, no authentication (`NavBridge.swift:179`, `:182-200`). It shows when someone is at the desk and moving the cap, nothing typed. |
| Inject anything into Open Orbital | **No.** Everything a client sends is read and dropped (`NavBridge.swift:202-210`). |
| Keep the device seized | **No.** The seize follows own mode and the setting (`OwnRoute.swift:125`, `:134`, `:257-271`; `SpaceMouseWireless.swift:114`, `:119-123`), not the clients. Every exit path still releases it. |
| Change what the device does | **Yes, a little.** While any client is connected: the cap no longer falls through to other modules; the Lock key becomes SolidCraft's rotation lock in every app instead of locking the device into the app in front (`SolidCraftModule.swift:37-39` via `StandaloneController.swift:205`); unassigned view keys go to the bridge (`SolidCraftModule.swift:87`). A process that connects and stays connected takes the Lock key's normal job away. |
| Use memory in Open Orbital | **Yes.** A client that connects and never reads makes Network.framework queue every line without limit (`NavBridge.swift:179`): about 6–12 kB a second while the cap moves, until it disconnects. |
| Pretend to be Open Orbital | **Yes, when it is not serving** (own mode off, the setting off, or the SolidCraft recipe off). Any process can listen on `127.0.0.1:8765`. SolidCraft connects to it, moves its view as told, and, because of the hello's `device`, stops reading matching 3D mice itself ("3Dconnexion" matches them all). Only SolidCraft's view is affected; SolidCraft's protocol has no command beyond navigation. Whether a second listener can share the port while Open Orbital serves (`allowLocalEndpointReuse`, `:148`) is **not tested**. |

**What a web page can do.** A page cannot open a raw TCP connection. It can make the browser send an HTTP request or a
WebSocket handshake to `127.0.0.1:8765` (`fetch`, an image, a form). Open Orbital accepts the connection, sends the
hello and lines, and drops the request. The browser sees no valid HTTP response, so **the page reads nothing and
injects nothing**. Two side effects remain: the page can tell from the timing or error whether the port is open
("this visitor runs Open Orbital in own mode", a fingerprint), and for as long as the browser holds the socket the
server counts a client (the Lock key effect above). Recent browsers ask before a public page reaches a local address,
which narrows this further. This is not tested against a browser.

**Verdict.** Today's port is acceptable for one known client in development. It breaks the plan's MCP rule "no network
port, a web page cannot reach it" in spirit, and it cannot become a public interface as it is.

### Choosing the stream's transport

| | Unix socket in the user's folder | TCP port with a pairing token | XPC |
|---|---|---|---|
| Who can connect | Only the user's own processes (folder 0700, socket 0600) | Every local process of every user; a browser can reach the port | Processes that can look up the Mach service; the service must be registered (LaunchAgent / `SMAppService`) |
| Web page | Cannot reach it | Can reach it; the token keeps it out, but the parser and the token check face the web | Cannot reach it |
| Who is the client | The kernel gives the peer's audit token (`LOCAL_PEERTOKEN`): pid and code signature, so the bundle id is proven | Unknown; a pid can be guessed from the port table (racy) | Audit token and code-signing requirement, built in |
| Secret to manage | None | A token per app: issue, store, show, revoke. It leaks to logs and scripts | None |
| Open Orbital as a sandboxed store build | Works: the socket lives in its container (other apps then need the container's path; macOS may ask the user before they open it) | Works with the network server entitlement | Works for its own XPC services; a Mach service for others is hard to register from the store |
| A sandboxed third-party client (store app) | **Cannot** reach a path outside its container without an exception entitlement the store refuses | Works with the network client entitlement | **Cannot** look up a foreign Mach service |
| Robot demo in Python or a web technology | Python `socket.AF_UNIX`, Node `net.connect(path)`, Electron: a few lines. A page in a browser: no | Easy for all, even a browser page (which is the problem) | Python: only through PyObjC; Node/Electron: a native module. Not realistic for a contributor |

**Recommendation: the Unix socket in the user's folder.** It is the only option that keeps every other user and every
web page out by construction, proves which app is connected without a secret, and is still a few lines of code in
Python, Node or Swift. Its one gap, sandboxed third-party store apps, matters only for an experiment that comes after
stage G, and can be closed then with an XPC front end on the same message set; TCP stays only as SolidCraft's legacy
door until SolidCraft moves.

### Values from the app to its blocks

Decision 2 lets an app push values to its own blocks. Designed now, built in step F6; optional (`want.blocks`).

```json
{"t":"show","kind":"robotarm.status","title":"Gripper","line":"Holding","value":0.82,"unit":"kg","level":0.4}
```

| Field | Rule |
|---|---|
| `kind` | A block kind of **this app's** recipe (matched by the signature, not by the message) that has `"live": true`. Anything else: the message is refused. |
| `title` | Optional text, 1–24 code points. |
| `line` | Optional text, 0–40 code points. |
| `value` | Optional number, finite, \|value\| ≤ 1e9; shown with at most 6 significant digits. |
| `unit` | Optional text, 0–6 code points. |
| `level` | Optional number 0…1, drawn as a bar. |

- **Text rule**: the recipes' rule. No control characters, no direction-override characters (U+200E, U+200F,
  U+202A–U+202E, U+2066–U+2069); over the limit the whole message is refused, never cut. Text is drawn as plain text,
  never parsed as markup or a format string.
- **Limits**: a line at most 4096 bytes, at most 4 levels deep, at most 10 `show` messages a second per app (the
  screen redraws at most every 100 ms anyway, one USB frame takes 60–80 ms, `OwnRoute.swift:11`). Per block the newest
  wins. More than 50 messages a second for 2 s: `bye` with `limit`. Unknown fields are ignored.
- **Lifetime**: shown only while the block is on a screen in use; when the app disconnects the block shows its label
  and "–".

**Never accepted from an app**, in any version: an action or command to run (keystroke, `run`, a command id to
execute, open a link or app, a system action); a URL or a file path; a picture, an SVG, free colours or styles (since
version 2, 2026-12-20, a `show` may name an installed icon and one of five fixed tones: section 9, "Tone and icon"); writing to the device (screen pixels, LEDs, brightness); changing a setting, a layout, a recipe, a key
assignment or the axis table; seizing, releasing, locking or choosing the active app; values for another app's
blocks; anything Open Orbital would pass on to another client (no relaying between clients). The answer to any of these
is to ignore the message; a client that keeps sending refused messages is closed.

---

## 4. Build plan for stage F

**What must come first.**

- **Stage B**: recipes from outside with the review sheet, so `motion`, `run: "stream"` and `live` blocks can be shown
  and approved; the per-version fixture tests, so the new recipe version is guarded.
- **Stage D**: the input path no longer tied to the Enterprise. The stream takes six axes and key events from the
  device layer for any device recipe (today `SolidCraftModule` reads `EnterpriseKey`, `SolidCraftModule.swift:81-104`,
  and the Wireless has its own copy of the mapping, `SpaceMouseWireless.swift:31-70`).
- **Stage E**: the socket listener in the user's folder with the peer check (`LOCAL_PEERTOKEN`, code signature to
  bundle id) and line framing with limits. Stage F reuses it, so build it once, in E, with the stream in mind.

**Steps.**

1. **F1, harden today's bridge, no wire change.** Bound each client's queue and close slow clients; the cap, the Lock
   key and the view keys go to the bridge only while SolidCraft is the active app; log each connecting process (pid and
   bundle id from the port table) and show the connected app in the Cap tab. Tests with fake clients. Can ship before
   B, D and E.
2. **F2, the stream's core in `OpenOrbitalCore`, pure.** The user frame, deflection and `dt`, the per-app axis table
   (`BridgeAxes` generalised to six axes, stored per app under the same key scheme), the message encoder and the
   strict decoder with every limit above. Fixture files for every message in `Tests/Fixtures/stream/`.
3. **F3, the server.** The socket from stage E; hello and version; the receiver rule (active app, lock, background
   switch) with `active` messages; the rest message and the 50 ms keep-alive; per-client coalescing and the 64 kB cap.
4. **F4, the navigation profile.** Today's messages over the socket for `profile: "navigation"`; the TCP listener
   becomes the legacy door behind a setting. Write the migration note for SolidCraft (draft only; the maintainer sends it).
5. **F5, the recipe.** `motion`, `run: "stream"` and `live` in the contract (here first), the validator, the schema,
   `docs/recipes/app.md`, the review sheet's lines, fixtures. Keys of `stream` commands go out as `key` messages.
6. **F6, values to blocks.** `show`, its limits, drawing title, line, value, unit and level in a block.
7. **F7, the demo moves over.** `Demos/RobotArm/Sources/RobotArmCore/BridgeInput.swift` speaks the stream; the
   demo's recipe gets `motion`, its keys `run: "stream"`, and a live status block. Nothing else in the demo changes.
8. **F8, docs.** `docs/motion-stream.md` (the public spec, from section 2), `SECURITY.md`, the README's
   "SolidCraft navigation" section.
9. **F9, on the device.** SolidCraft and the robot arm together: front, lock, background switch, Mac lock, own mode
   stop, a client that hangs.

---

## 5. Open questions

**Ruled 2026-12-16: all six recommendations below are accepted.** The maintainer can overrule. In short: (1) the TCP door
stays on until a SolidCraft release speaks the socket, then off by default, then gone one release later; (2) the active app
only, plus "Also in the background" per app, off by default and a sensitive point when a recipe turns it on; (3) the
user's frame, right-handed; (4) app recipe `formatVersion` 2; (5) a prompt for a process no recipe names, kept per
executable and code hash; (6) sandboxed third-party apps are out of scope.

1. **How long does the TCP door stay?** Recommendation: hardened in F1 and on by default until a SolidCraft release
   speaks the socket; then off by default, removed one release later.
2. **Who receives: the active app only, or also apps in the background?** Recommendation: the active app only, plus
   the per-app "Also in the background" switch, off by default and a sensitive point when a recipe turns it on.
3. **Which frame: the user's (x right, y away, z up) or the device's (x right, y towards you, z down)?**
   Recommendation: the user's, right-handed, documented once; the device frame stays inside Open Orbital and the
   navigation profile keeps SolidCraft's own messages.
4. **Recipe version.** `run: "stream"` would make an older app refuse the whole recipe as an unknown action.
   Recommendation: app recipe `formatVersion` 2 for `motion`, `run: "stream"` and `live` together, so an older app says
   "update Open Orbital"; version 1 files keep loading unchanged.
5. **Clients without a bundle id** (a Python script, a Node process). Recommendation: the first connection from a
   process no recipe names shows a prompt with its name and path ("python3 wants the SpaceMouse's movement"); the
   approval is kept per executable and its code hash, listed in the settings, and can be withdrawn.
6. **Sandboxed third-party apps** (store build era). Recommendation: out of scope for stage F; note it in the plan's
   "Two build targets" table, and if it is ever needed add an XPC front end that speaks the same messages.

## Addition: the app's mode chooses the screen (maintainer, 2026-12-13)

Found in the first device test of stage A. An app such as SolidCraft has modes (its ribbon tabs: Model, Surface,
Assemble, Insert, Inspect, Annotate, Manage, View, Sheet Metal, Weldments; and sketch against model). The device
should show a different screen for each mode, without the user switching by hand.

**Model.** An app has named **contexts**. A screen (a layout) belongs to an app, or to one context of an app.
The shown screen is the one of the app's current context; with none for that context, the app's own screen.
Pinned keys and layers work as today. Side keys can differ per context in the same way.

**How Open Orbital learns the context**, in order of preference:

1. **The app says so** over the stream: one more message from the app, next to the block values of
   "Values from the app to its blocks": `{"t":"context","id":"sheetmetal"}`. The id matches
   `^[a-z][a-z0-9.-]{0,39}$` and must be one the app's recipe lists; anything else is ignored. At most a few
   changes a second. It carries no text and runs nothing, so it adds no new risk: an app can only choose among
   screens the user already has. SolidCraft is open source and the maintainer contributes to it: it sends its
   active tab and whether a sketch is open.
2. **For an app that does not speak the stream**, a rule in its recipe that Open Orbital checks itself through
   Accessibility: which item of a named tab group or toolbar is selected, or a pattern on the window title.
   Declared as data (an element role, an optional title, which attribute to read), read off the main thread with
   a timeout, only for the app in front. It is a sensitive point on the review sheet ("Reads which tab is
   selected in SolidCraft"), and it needs the Accessibility permission the app already has. It breaks when the
   app changes its window, so it is the fallback.

**Recipe fields this needs** (app recipe, format version 2, with the other stream fields): `contexts`, a list of
`{ "id", "label" }`, at most 32; an optional `contextFrom` rule for way 2. A layout gains an optional `context`.
A layout file and a backup carry it.

**Settings.** The Configure picker gets a second level under an app that has contexts: "SolidCraft", then "All
modes", "Model", "Sheet Metal", …. A context without its own screen shows "uses SolidCraft's screen".

**Where it is built.** The model and the settings with stage B's generic recipe module (a screen per context can
be tested by hand with a developer command that sets the context). Way 1 with stage F. Way 2 after stage F, with
"Add from the app's menus", which reads the same app through Accessibility.

**Open:** which of SolidCraft's states are contexts (the ribbon tab only, or also "a sketch is open", "a command
is running"); whether a context can stack (Sheet Metal while sketching).

### What SolidCraft reports today (read in its source, 2026-12-13, commit a548a830)

Decided by the maintainer: "a sketch is open" is a context too.

- **The navigation bridge** (`apps/solidcraft/src/nav_bridge.rs`), the connection Open Orbital uses: SolidCraft
  sends its hello and nothing else. No mode, no state.
- **Its 3Dconnexion driver client on macOS** (`crates/threedx-client`): receives the cap and the buttons from
  3DxWare. It reports nothing back.
- **Its Linux integration with `smed`**, an open-source SpaceMouse Enterprise daemon
  (`apps/solidcraft/src/space_mouse/smed.rs`, `lcd.rs`; crate `smed-client` 0.2.1, MIT or Apache-2.0), over a
  Unix socket in JSON lines. Here SolidCraft already sends: its command catalogue with labels and icons
  (`set_commands`, `set_icon`), named key sets called environments (`set_environments`), which one to show
  (`set_environment`), **the commands that cannot run now** (`set_unavailable`: for example the sketch tools
  while no sketch is open) and whether its window has the focus (`focus`). Today it sends one environment
  (`buttons`), not one per ribbon tab.
- **Its control server** (`crates/ui-egui/src/control.rs`) knows the current workspace (`design`, `drawing`,
  `render`, or a plug-in's) and the feature being edited.

So the state exists inside SolidCraft, and half of the plumbing: it already tells a display daemon which
commands are unavailable and which environment to show. Missing: one environment per ribbon tab and for an open
sketch, and saying it to Open Orbital on macOS.

**Recommendation.** The stream takes the *state* messages in smed's shape, so SolidCraft reuses its code:
`set_environment` (our context), `set_unavailable` (keys drawn greyed and doing nothing) and `focus`. It does
**not** take the *content* messages (`set_commands`, `set_icon`, `set_environments`): in Open Orbital the
commands, icons and screens come from the app's recipe and the user's own layouts, which the user has approved;
an app must not be able to redraw the device at run time. Message shapes are re-implemented from the protocol's
description, not copied from the crate.

New from this: **unavailable keys**. A key whose command the app reports as unavailable is drawn greyed, on any
screen that shows it.

### Wire format of the state lines (contract for the SolidCraft change, 2026-12-13)

On today's navigation bridge (TCP, JSON lines, the `t` field), from the app to the device app. Bridge style,
not smed's field names; the meaning is smed's.

- **Only on request.** The device app's hello carries `"state": 1` when it wants state lines. Without it the app
  sends none, so today's Open Orbital and every other device app see no change.
- `{"t":"context","ids":["sketch","sheetmetal","design"]}`: what the user is in now, **most specific first**.
  Each id matches `^[a-z][a-z0-9.-]{0,39}$`; at most 8 ids. The device app shows the screen of the first id it
  has a screen for, so stacking (a sketch inside Sheet Metal) needs no rule of its own. Sent after the hellos
  and on every change, at most 10 a second, the last state always sent.
- `{"t":"unavailable","commands":["sketch.line","sketch.arc"]}`: the app's own command ids that cannot run now;
  replaces the previous list; empty means all can run. Sent after the hellos and on change, with the same limit.
- **Every line stays under 4,096 bytes** (the device app drops a connection that sends a longer one). A list that
  does not fit is cut to the commands that fit, in sorted order, and the line carries `"more": true`.
- Unknown `t` values are ignored by both sides, as today.

SolidCraft's contexts: `sketch` while a sketch is open; the ribbon tab (`model`, `surface`, `assemble`, `insert`,
`inspect`, `annotate`, `manage`, `view`, `sheetmetal`, `weldments`, or a plug-in tab's own id); the workspace
(`design`, `drawing`, `render`, or a plug-in's).

Open Orbital's side, built 2026-12-16 on today's TCP port too (`NavBridgeServer.onContext`, `onUnavailable`): the hello to a
client that calls itself SolidCraft has `"state":1`, every other client gets the hello as ever; SolidCraft 0.66 ignores the
field (read in its source: it takes only `device` from our hello). The recipe's `appCommands` map its ids to our commands.
The name on TCP is only a claim, so its state can do no more than choose among the user's own screens and grey keys.

### The SolidCraft side as drafted (2026-12-13)

Drafted on a local SolidCraft branch (`nav-bridge-state`, not pushed; the maintainer submits it). What it sends,
for Open Orbital's side to match:

- **Context ids**, most specific first: `sketch` while a sketch is open; then the ribbon tab made into an id
  (lower case, spaces dropped: `model`, `surface`, `assemble`, `insert`, `inspect`, `annotate`, `manage`, `view`,
  `sheetmetal`, `weldments`, `mesh`, `form`, `assemblemode`, and for drawings and renders their own tab names
  such as `drawinglayout`); then the tab a sketch returns to; then the workspace (`design`, `drawing`, `render`,
  or a plug-in's id with `:` and `/` turned into `.`). A sketch in Sheet Metal gives `["sketch","sheetmetal","design"]`.
- **Unavailable commands**: SolidCraft's ribbon commands that cannot start now (about 413 are considered; in an
  empty design 116 cannot start, 2,857 bytes; with a sketch open 24). The whole catalogue (1,161 commands) does not
  fit a 4,096-byte line, so it is not used. Ids are SolidCraft's own (`sketch.line`): the app recipe needs a
  mapping from its commands to them.
- State lines only when the device app's hello carries `"state": 1`; at most ten a second; the last state always sent.

Changed after the review on SolidCraft issue 32009 (2026-12-19): the device app names the commands it shows,
`{"t":"watch","commands":[…]}`, sent again when they change, and `unavailable` lists only those (unknown and
planned ids too, since they never start). Without a `watch`, no `unavailable` line; the cut-off and `"more"`
are gone. The place ids are a fixed list in SolidCraft's `docs/3d-mouse.md`, so renaming a tab can't change them.
Open Orbital sends the `watch` after its hello to a client that calls itself SolidCraft, with every `appCommands`
id of SolidCraft's recipes (`StandaloneController.appCommands(of:)`), and again when the recipes change
(`NavBridgeServer.watchChanged()`).

## 6. What is built, and the interface for the rest

*2026-12-16, branch `stageF/stream-core`: F1, F2 and F5. Nothing listens on a socket yet, so no app can connect; no
message of today's bridge changed.*

### F1 against what A6 had built

| F1 asks | State |
|---|---|
| Bound each client's queue, close slow clients | built in A6 (64 kB) |
| Cap, Lock key and view keys only while SolidCraft is the active app | built in A6 |
| Log each connecting process (pid and bundle id from the port table) | **not possible** without a private API or a subprocess (A6's ruling). In its place the log says what the client calls itself in its hello |
| Show the connected app in the Cap tab | built now, as a claim: "Connected: a program that calls itself “Robot Arm demo”", or "a program that gives no name". Only a client that says it is SolidCraft shows plain "Connected". A program can lie here; the socket proves it |
| Tests with fake clients | built in A6; the names added now |

### F2: the pure core (`Sources/OpenOrbitalCore/`)

| File | What |
|---|---|
| `StreamAxes.swift` | `StreamAxis`, `StreamFrame.user` (device frame to user's frame), `CapDeflection` (dead zone 20, full 350, linear, as the bridge), `StreamAxes` (the table per app and device, `streamAxes`) |
| `StreamMessages.swift` | `StreamLimits`, `StreamServerMessage` with its one encoder (`line`), `StreamMotionWriter` (`seq`, `dt`, the granted axes in order) |
| `StreamClientMessages.swift` | `StreamDecoder.read` (one line, strict), `StreamHello.grant(by:)`, `StreamSession` (hello first, the recipe's blocks and contexts only, the rate limits) |

`Tests/Fixtures/stream/1/` holds every message: `server/` (compared byte for byte with the encoder), `client/`, and
`client-refused.json` (line, code, field). A released file never changes; a new version gets its own folder.

### F5: the recipe

In the plan, "Stage F contract: app recipe, format version 2". In code: `AppRecipe+Stream.swift`,
`RecipeValidator+Stream.swift`, `RecipeReview+Stream.swift`.

### Rulings made while building (2026-12-16; the maintainer can overrule)

- **`context` carries `ids`**, as in the wire contract for SolidCraft, not the single `id` of the first sketch above. Ids
  the recipe does not list are dropped from the list; the others count. An app whose recipe has no contexts, or none in
  use, is refused (`no-contexts`): its message never reads as "no mode" and clears one.
- **`unavailable`** is read on the socket too, with the app's own ids (`[A-Za-z0-9._:/-]{1,64}`). A command's `appCommands`
  (format version 2, 2026-12-16) names them; the key is grey while none can start, and only its look changes. Refused (`no-commands`) without a recipe or with one that has no
  commands; it does not need contexts, because it is about commands.
- **A hello out of bounds is refused, not corrected** (`rate` 9, an unknown axis). The client gets
  `{"t":"error","code":"hello","field":"want.rate"}` before the close, so its maker can see why. `want` and each of its
  fields are optional: no axes, no keys, 60 a second, no blocks. `profile` is required.
- **Null is left out.** An optional field that is `null` counts as absent, in every message, as in the recipes; a required
  one that is `null` is refused as `missing`.
- **UTF-8 only.** A line with a NUL byte is refused: UTF-16 and UTF-32 are valid UTF-8 full of them, the JSON parser would
  read them, and the depth count would have looked at the wrong bytes. The recipe, layout and backup readers do the same.
- **A client that speaks a newer version is answered with ours.** The version error is for a version below 1.
- **`active` has `why` only with `on: false`.**
- **`dt` is 0 in a client's first motion message**, and after a rest it is capped like any other step (0.05).
- **The rotation lock sets `rx`, `ry` and `rz` as sent to 0**, whatever cap axis drives them.
- **The axis table's sources are in the user's frame** (`x` … `rz`), not `CapAxis`. It has its own key `streamAxes`, because
  the movements of `bridgeAxes` (pan, orbit, zoom) are SolidCraft's and an older app could not read other names there.
- **Limits that had no number**: more than 20 refused messages in 10 s closes with `limit`. `show` past 10 a second
  and `context` past 5 a second are *held*, not dropped: the session keeps the newest (per block) and gives it once there
  is room, so the last state always arrives.
- **"More than 50 messages a second for 2 s" is measured as more than 100 lines in any 2 seconds.** A burst of 100 is fine;
  no pattern gets more than 50 a second through for long.
- **A line that is no message** (not JSON, over 4,096 bytes, nested over 4 deep) closes the connection without an answer.
- **A recipe needs `motion` only for `stream` commands**, not for live blocks or contexts.

### The interface for F3 (the server)

- Accept on stage E's socket; read the peer's bundle id from its code signature; make
  `StreamSession(recipe:)` with the app recipe in use for that bundle id (nil: ruling 5's prompt). A recipe with
  `usesStream` false gives its app nothing. One session per app: `StreamSession` counts for one connection, so a second
  connection of the same app replaces the first.
- Split bytes into lines, never holding more than `StreamLimits.maxLine` without a newline. Feed each to
  `session.receive(line, now:)` with a monotonic clock, and do what it answers: send `.hello(…)` with the grant, pass on
  `show`/`context`, close. While `session.hasHeld`, ask `session.due(now:)` about ten times a second and treat what it gives
  as if it had just come in. Close after `helloTimeout` without a hello.
- When recipes change: `session.use(recipe)`. The grant may differ from the one in the hello; send a new `hello` line
  (the client reads the last one), or close with `removed` when the recipe is gone. **F3 decides which.**
- For each motion report of the device in use: `StreamAxes.load(from:kind:app:)` (cached), then
  `deflections(report:rotationLocked:)`. Keep only the newest per client. Send `StreamMotionWriter.message` at most
  `granted.rate` times a second and at least every `keepAlive` while `isRest` is false; `rest(now:)` once when it turns
  true or the client stops being the receiver. The keep-alive wins over a `rate` below 20.
- The receiver rule, `active`, `filter`, `bye`, the 32 waiting events and the 64 kB cap are F3's.
- **The "Also in the background" switch**: its default is `recipe.motion?.background`; it needs its own stored key (per app,
  in `StoredKeys` on purpose) and its place on the app's page.
- A `stream` command: `RecipeModule.run(command:)` now shows "Robot Arm is not connected" for `AppRecipe.Run.stream`. F3
  sends `.key(id:down:)` there for a connected app. `run` hears only the key going down: the key going up needs a path.

### For F4 (SolidCraft's profile)

`StreamHello.profile == .navigation`: today's lines from `CapBridgeMapper` with `bridgeAxes`, over the socket; `grant` then
plays no part (SolidCraft asks for no axes). SolidCraft's built-in recipe moves to version 2 with `contexts`; then the table
in `AppModes` goes. Its state lines on today's port (`"state": 1`) are not asked for yet.

### For F6 (drawing live blocks)

`StreamSession.Outcome.show(StreamShow)`, from `receive` and from `due`. Each message replaces the block's whole content. A live block is
`AppRecipe.Block.live`; until F6 it stands on a screen and draws nothing. `context` goes to the controller's `setContext`.

### For F7 (the demo)

`Demos/RobotArm/` still speaks the bridge. Its messages are in `Tests/Fixtures/stream/1/`; its recipe goes to version 2 as in
`Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe`.

### The sign of the sideways tilt

*Traced 2026-12-16.* An earlier version of this page said that the sideways tilt had no check in this repository. It has one:

1. `docs/enterprise-motion.json`, measured on an Enterprise on 2026-10-16: **tilted right, axis 4 (bytes 9 and 10) peaks at −350**,
   tilted left at +329. The Enterprise's recipe reads `roll` from those bytes, signed.
2. `StreamFrame.user` gives `ry` = −`roll`, so tilted right is **positive**, as the specification says. A test takes the
   measured peaks through to the stream's values, for x, z and the three turns
   (`theMeasuredDirectionsHaveTheGuidesSigns`).
3. SolidCraft agrees: `BridgeAxes.defaults` has roll inverted, "tilting the cap right turns the model clockwise (checked on the
   device 2026-12-02)": a negative raw roll, inverted.

What is *not* measured: the sign of `y` (the file says "inferred": pushing also tilted the cap), though zoom in SolidCraft was
checked with it; and every axis of the SpaceMouse Wireless and of other devices, whose recipes take the Enterprise's frame.
The robot-arm demo had pitch and roll the wrong way round against this measurement; fixed with F7.

## 7. The server

*2026-12-16, branch `stageF/server`: F3, F4, F6, F7, F8 and the modes.*

| Part | Where |
|---|---|
| Who the peer is; one connection's reading side, off the main thread | `Sources/OpenOrbitalKit/Stream/StreamPeer.swift` |
| Every decision: who is let in, who receives, what is sent when, keys, live values, the navigation profile. No socket, no device, no timer of its own | `Stream/StreamHub.swift` |
| The socket (stage E's `LocalSocketListener`) and the 10 ms timer, which runs only while something is due | `Stream/StreamService.swift` |
| The question window | `Sources/OpenOrbital/StreamHost.swift` |
| The controller's side: the situation, `stream` keys down and up, modes, live blocks | `StandaloneController.syncStream`, `RecipeModule`, `ScreenRenderer` |
| Settings | `AppSettings+Stream.swift`; the Cap tab, an app's page, General |

### Rulings made while building (2026-12-16; the maintainer can overrule)

- **The socket exists while own screen mode runs**, also when no recipe uses the stream: ruling 5's question must be able to
  come. It does not depend on "Move SolidCraft's view".
- **The active app is the cap's app**, the one the focus settings name: in front, locked into, or with the cap kept on it.
  In front it is matched by process; kept on an app behind, by the signature's bundle id.
- **A built-in part that uses the cap leaves nothing for anybody**: while Claude scrolls or SolidCraft's bridge has the cap,
  background apps get nothing either (`why`: `app`).
- **Only the team a recipe names is proof** (security review, 2026-12-16; before, any Developer ID team was). An app
  recipe of version 2 may name `team`; a program signed with an Apple-issued certificate of that team, checked by Security,
  is the app. Any other program that claims the app is asked about: one signed ad hoc, one of another team, and every program
  while the recipe names no team. After a yes it gets the recipe of its identifier. A program from the App Store is signed by
  Apple's own certificate, does not pass this check and gets the question too. SolidCraft's built-in recipe names
  `G5QA5U5X2S`, read with `codesign -dv` from the installed app on 2026-12-16 without starting it.
- **The question says what is at stake**: the program's real path, the app it claims to be as a claim (the recipe's name
  quoted, and the bundle id), the developer team when Apple's certificate shows one, and each thing it would get (movement,
  in the background or not, keys, live blocks, modes), then "It can do nothing else". A program without a recipe gets the
  movement alone, in one sentence.
- **Allow works 2 seconds after the question appears** (`StreamQuestion.allowDelay`), as the review sheet's confirm button,
  and Return presses nothing. The window never takes the keyboard, so the delay counts from its appearance, not from a key
  focus. Don't Allow works at once.
- **A newcomer never takes the place of a connection that is in, of another program**: it is closed with `limit`, whatever
  its signature. Only the same program (for a Developer ID program its team and identifier, else its code at its path)
  connecting again replaces its own older connection, with `removed`. One exception: the app itself, proven by the `team` of
  its recipe, takes its place back from a program that only was allowed. So nothing pushes out the real app, and a program
  allowed by mistake cannot keep it out. An app whose recipe names no `team` has no such proof.
- **A program that no recipe or approval knows has one connection at most until it is let in, and such programs together 4**
  (`StreamHub.maxUnknown`), closed with `limit` beyond. The other 4 of the socket's 8 stay for known apps. Counted from the
  connection, before the hello. A local program that opens connections in a loop can still fill the listener's count for the
  moment between accept and this check: the listener does not know the recipes.
- **What a program without a recipe gets**: all axes it asks for, no keys, no blocks, no modes. It receives like a background
  app, because a script is never the app in front; the question says so.
- **No** holds until the app quits; the program is then closed at once each time. **Yes** is kept (code hash, path, date;
  and team and identifier for a Developer ID program). Each program has its own entry, so the same code allowed at two paths
  is kept twice (before 2026-12-16 the hash alone was the key; such an entry is still read).
- **The question never takes the keyboard and has no default button**: the program chooses the moment. At most 4 wait.
- **Code without a valid signature is refused**: there is nothing to recognise it by.
- **A signed app whose recipe has no stream fields is closed with `removed`**, without a question.
- **One connection per app**: the same program's newer one wins, the older hears `removed`.
- **When the recipe changes**: a new hello when the grant changed, `removed` when the recipe is off or gone.
- **`active` is also said once after the hello**, so an app knows at once whether it receives.
- **A device that goes quiet is at rest after 250 ms.** The keep-alive would otherwise repeat the last push for ever when a
  device is unplugged while pushed. A device that reports only changes would be cut off while held still: none is known.
- **With two devices the pushed one has the stream** until it rests. This holds for version 1 clients, and for version 2
  clients that do not ask for `devices`; since 2026-12-20 a client that asks gets each device's cap on its own
  ([section 9](#9-version-2-each-devices-cap)).
- **Motion is sent only when nothing waits for the client**; events go out while less than 4 kB waits, then they queue (32).
- **While the device is locked into an app, only that app receives movement** (orchestrator's ruling, 2026-12-16): "Also in
  the background" does not override a lock. The others hear `active` off with `why`: `lock`.
- **Keys go to their app whether or not it receives the cap**, as a keystroke command would. A key held when the Mac locks,
  own mode stops or the recipe changes comes up at the app. A command run by a pair of keys is down and up at once.
- **The rotation lock stays SolidCraft's.** `filter` is said only to a SolidCraft client with the `axes` profile. A lock for
  other apps needs a key to switch it, and the Lock key keeps its own job there.
- **The navigation profile is for the recipe with SolidCraft's provider.** Its hello is today's with `stream` and `state` added.
  Movement a client does not read is dropped by whole reports; view keys wait. With SolidCraft on the socket, the port's
  clients get no lines, so a view never moves twice.
- **The port's switch is `navBridgePort`**, beside `navBridge`, which still decides the exclusive hold.
- **SolidCraft's five modes are in its recipe (version 2).** Stored screens hold ids, which did not change; a language file with
  the old core keys stays valid. Only listed modes are taken from the app, so **a SolidCraft mode the user typed by hand
  (`weldments`) is not reached over the stream** until the recipe lists it.
- **The approvals and the background switch never go into a backup** (`StoredKeys.neverInBackup`): they let a program in.

### What the listener still lacks (stage E's file; reported, not changed)

- `PeerCheck` gives no code hash, so `StreamProgram.read` asks Security once more.
- A check of the peer before sending too: a program that changed itself and only listens is noticed at its next line.

### Old motion (security review, 2026-12-16)

- The listener got an optional `sendBuffer` in `LocalSocketConnection.Limits` (default nil: macOS's own, about 8 kB). The
  stream sets 1 kB (`StreamLimits.sendBuffer`), about 16 motion messages: a client that stopped reading finds a quarter of a
  second of old motion, not one or two seconds.
- The robot-arm demo keeps of the motion messages in one read only the newest (`StreamParser.feed`), so after a pause it moves
  on from now instead of adding up what piled up.

### The axis table's settings (built)

On a device's Cap tab, one section per app whose recipe has `motion` (`StreamAxesSection.swift`, `SettingsStore.streamAxisApps`):
a row for each axis the recipe asks for, with the same controls as SolidCraft's cap settings (which cap movement drives it,
Reverse, speed 0.25 to 4) and Restore Defaults. Writing is `SettingsStore.setStreamAxes`: read-only mode and an app without a
recipe write nothing; the defaults are stored as no key at all. The sources offered are all six movements, whatever the recipe
asks for. The stream picks up a change at the next `refresh()` (the settings notice). No new stored key.

### Not built

- An "off" switch for one axis of an app's table: `StreamAxisSetting` has none (SolidCraft's has none either); the recipe's
  `motion.axes` is where an axis is left out.
- `contextFrom` (reading a mode through Accessibility).
- The stream without own mode, for added devices alone (stage D, part 2 has a controller for them): that controller needs
  `controller.stream = hub` and `service.start()`, as `OwnRoute` does.

## 8. F9, on the device: a checklist for a person

Own screen mode, the Enterprise, and the robot arm built with `make-app.sh`, its recipe added.

1. Connect the arm: the question appears, shows the right name and path, says it claims to be Robot Arm and lists what it
   gets, and takes no key you type elsewhere. **Allow** is grey for two seconds; Return presses nothing. Press
   **Don't Allow**: it stays away until Open Orbital restarts. Then allow it.
2. Arm in front, one direction at a time: right, away, up, tilt back, **tilt right (the gripper closes: `ry` positive)**, twist.
   Then the same with the SpaceMouse Wireless, whose signs nobody measured.
3. Push and let go: the arm stops at once. Push and bring another app to the front: it stops.
4. Pull the Enterprise's cable while pushing: the arm stops within a quarter of a second.
5. Safari in front: nothing. **Also in the background** on: it moves. Claude in front and tilt: Claude scrolls, the arm stays.
6. Lock the device into the arm, and into Safari: locked into Safari the arm does not move, also with **Also in the
   background** on. Lock the Mac while pushing and with Grip held.
7. The keys Grip, Release, Home and Stop; the status block while the gripper moves, and "–" after the arm quits. Is the
   text readable at one and at two keys?
8. SolidCraft as it is today beside the arm: cap, view keys and Lock key exactly as before, each app in its turn. Port switch
   off: SolidCraft loses the cap, on again: it comes back without a restart.
9. Stop the arm's process (`kill -STOP`) while pushing, go on after ten seconds (`kill -CONT`): no long replay, or a closed
   connection that comes back.
10. Back to 3DxWare mode while the arm is connected: the hand-back works, the arm says it waits.
11. The Python example of `docs/motion-stream.md`. Then remove it in Settings › General: it is closed, and asks again.

## 9. Version 2: each device's cap

*2026-12-20, branch `excavator-demo`, for the Moon Excavator demo (`docs/history/PLAN-excavator-demo.md`). The public text is the
section "Version 2" of `docs/motion-stream.md`; the new and changed messages are in `Tests/Fixtures/stream/2/`.*

What it adds, and nothing else: a hello with `"stream":2` and `"want":{"devices":true}` gets, when movement is granted,
`"granted":{…,"devices":true}` and `"devices":[{"id","name"},…]`, and then every motion message carries `"d"`, the device's
id. `seq`, `dt`, the rate, the keep-alive, the rest and the 250 ms silence count for each device. The server speaks up to
version 2 and answers with the lower version, so a version 1 client gets the same bytes as before (one exception: the
version error's `max` is the server's highest version, now 2; version 1's fixture keeps its released `max` 1).

| Part | Where |
|---|---|
| `want.devices` (read only from a hello of version 2 or later: for version 1 an unknown field, ignored as before), the grant | `StreamClientMessages.swift` (`StreamHello.devices`, `grant(by:)`) |
| `hello2`, `deviceMotion`, `StreamMotionWriter(device:)`, `StreamLimits.negotiated` | `StreamMessages.swift` |
| A `Channel` per stream: version 1's single one, or one per device; `reports` beside version 1's `source` | `StreamHub.swift` |
| The device list: `StreamHub.ownDevices` (set by `OwnRoute`: the Enterprise, and the SpaceMouse Wireless while its receiver is there) and `addedDevices` (set by `AppController`: added devices with a cap that are listening) | `OwnRoute.syncStreamDevices`, `AppController.syncStreamDevices` |

### Rulings (2026-12-20, taken for the owner, can be undone)

1. **No new recipe field and no new question.** `devices` is granted whenever movement is granted. It is the same data the
   app may already receive, the cap's movement, said per device. The question a program without a recipe's team gets
   already says "the movement".
2. **Who receives does not change:** the app in front, the lock, "also in the background" and a built-in part's hold on the
   cap decide as before, for all devices together. While SolidCraft's navigation has the cap, no device's movement goes to
   the stream (the SpaceMouse Wireless then drives the bridge itself and sends nothing to the hub).
3. **The device's id is its settings name** (`DeviceKind.settingsKey`), which already never changes.

### Decisions made while building (2026-12-20, can be undone)

- **Names are guarded** as where the user approves something: `DeviceRecipe.guardedName` (only a language file that came
  with the app translates it), then `UntrustedText.clean` with the 64-character device-name limit. A device recipe can be
  written by a stranger.
- **Order:** the Enterprise, the SpaceMouse Wireless, then the others by id.
- **A device that goes** gets its rest at once, before the new hello. Its last report is forgotten.
- **A report from a device that is not listed** is still sent with its `d` (the spec tells the client to take it as one
  more device): a list that is late must not lose movement.
- **Back-pressure per client stays:** motion goes out only when nothing waits for the client, and then at most one line per
  device in one pass. Two devices add at most one line each to what waits, never a growing backlog; events, `unsentBytes`
  and the 32 waiting events count for the client as a whole, as before.
- **The version 1 rule for two devices is untouched** for clients without `devices`. A report that loses under that rule
  still feeds the per-device streams; for those it wakes only the version 2 clients, so a version 1 client's timing is the
  same as before.
- **The SpaceMouse Wireless's presence** is its receiver's: `SpaceMouseWirelessController.isPresent` (a `didSet` that calls
  `onPresence`; nothing else in that file changed). The receiver says nothing about whether the SpaceMouse itself is on, so
  the Wireless can be listed while it is switched off. Its cap reaches the stream only while own mode runs the receiver,
  which needs "Move SolidCraft's view" on and SolidCraft's recipe and the receiver's recipe switched on
  (`OwnRoute.wanted`).

### Tone and icon in `show` (2026-12-20, taken for the owner, can be undone)

Asked for by the review of the Moon Excavator's device screen: an app's live blocks could say "good", "careful" and "stop"
only in words. Version 2 adds two optional fields to `show`; the public text is `docs/motion-stream.md`, "Tone and icon".

4. **What a client can now cause on the device:** the colour of its own live block's bar, title and icon, chosen from five
   fixed tones (`neutral`, `go`, `warn`, `alert`, `gold`, each one colour of a fixed palette), and a small picture before
   the title, chosen by name among the icons the user has installed (the built-in Lucide set and the icon sets the user
   approved and switched on). Nothing else: no colour value, no picture data, no path, no other block, no other app's
   block, no setting. Both stay within "a few short texts, numbers and mode names come in" (section 3): a tone is a sixth
   value from a list of five words, an icon a short name under the icon rule; neither is parsed as anything else, and both
   are refused whole when they break their rule.
5. **Any installed icon may be named, not only those of sets the app's recipe names.** It is a picture the user chose to
   install, shown only inside the app's own block, and an icon name says nothing the block's title could not say in
   words. A rule per recipe would need a new recipe field and a new review line for no gain in safety.
6. **Read only when both sides speak version 2.** `StreamDecoder.read(_:version:)` takes the negotiated version; from a
   version 1 client `tone` and `icon` are unknown fields, ignored as every unknown field always was (version 1's decoder
   read only the fields it knew, so a client written for version 2 that talks to an older Open Orbital gets today's block,
   never a refusal). A client knows it may send them when the hello's answer says `"stream":2`.
7. **No new limit:** a tone or an icon rides on a `show`, which keeps its 10 a second and its line of 4,096 bytes.

### Decisions made while building the tone and icon (2026-12-20, can be undone)

- **The palette** (`StreamTone.hex`): `go` `#34C759`, `warn` `#FF9F0A`, `alert` `#FF453A`, `gold` `#FFD60A`; `neutral` keeps
  the block's colours exactly as version 1 drew them (grey title, the screen's orange bar), so a version 1 client's block is
  the same pixels as before, with one exception, the larger value below. They are Apple's system green, orange, red and yellow for dark backgrounds: bright enough to read on the
  tile's 14 % grey (contrast on `#242424`: go 7.0, warn 7.6, alert 4.6, gold 11.0 : 1), and four hues that stay apart after the panel's 5-6-5 bits.
- **Bad values:** an unknown tone is `bad-value` on `tone`; a name that breaks the icon rule is `bad-value` on `icon`; a
  wrong type is `wrong-type`; `null` is left out. A name that is not installed is not an error: it draws nothing.
- **The icon** is drawn 13 pixels high, bold line weight, in the tone's colour, and the title moves right by 17 pixels; a
  set's icon whose picture waits draws nothing that frame (the frame is drawn again, as for a key).
- **One extra of the same review:** a live block one key wide that shows a value and no line draws the value at up to 30
  points (it was at most 22), like the usage tile's number, to be read at arm's length. It is a change of how Open Orbital
  draws, not something a client asks for, so it applies to every client, version 1 too: **that one case is the only one where
  a version 1 client's block changes pixels** (security review, 2026-12-20, finding 5; decided to keep it).
- **And:** a built block whose action is a command its app reported as `unavailable` gets the grey veil a recipe's key gets.

### The refused-line notice (2026-12-20, taken for the owner, can be undone)

Asked for by the owner after a newer Moon Excavator met an older installed recipe: its `show` lines were refused five times a
second, silently, until `bye` `limit`, and the only clue was "limit". The public text is `docs/motion-stream.md`, "When something
does not arrive"; the code `StreamSession.notice`, `StreamDecoder.peek`, `StreamNotice`.

8. **Ruling: what a notice may reveal.** A connected program learns, about its own lines only, that the recipe it is connected
   as lacks a block kind or a mode id it named, or that a grant it was refused is missing; before, it could learn the same
   more slowly by being dropped after 20 refusals, and the grant was always in the hello's answer. None of it is about other
   apps, the user's screens or settings: the kinds and ids are the program's own words, repeated only after their pattern
   check, and a recipe is a file the user added (the MCP tools already list recipes to an assistant the user registered).
   A program allowed with movement only (no recipe) learns nothing new either: its `show` is `not-granted` whatever it names.
   Nothing that would say more is in a notice: never free text, never a value of the recipe that the line did not name,
   never which modes or blocks the recipe does have.
9. **Only for version 2, bounded and quiet:** once per distinct (type, code, field, identifier) and 16 a connection; notices
   are events (the same queue, the 32-waiting rule); a refusal counts toward the limit exactly as before, and the limit's
   `bye` carries the last refusal's code (`"refused"`), the server's own word. An unknown type and an unknown context id
   are not counted (as before) but told. A line that is no message closes the connection as before, with its code as the
   last line. Review of 54b0c84: notices go only to a client the hub has let in (the session makes none before its recipe is
   handed over, and the hub drops any for a peer not in: never kept for later), only with the `axes` profile, and a closing
   line (a no-message notice, the limit's `bye`) is written by the main thread after every event queued before it.

### Not tried on a device

Nothing of version 2 has run with real devices. The tests drive the hub with made-up reports of both caps. The tones, the
icon, the larger value and the pulse of a built block were drawn only offscreen, by the renderer's tests; none has been
seen on the device's panel.
