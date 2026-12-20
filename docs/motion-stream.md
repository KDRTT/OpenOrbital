# The motion stream, versions 1 and 2

Any app on your Mac can receive the movement of a SpaceMouse's cap, and the keys the user gives it, from Open Orbital.
This is the specification for the maker of such an app. Why it is built this way: `docs/DESIGN-motion-stream.md`. A
complete example app: `Demos/Excavator/`.

Contents: [In short](#in-short) · [Connect](#connect) · [The hello](#the-hello) ·
[What your app receives](#what-your-app-receives) · [Axes and units](#axes-and-units) ·
[What your app may send](#what-your-app-may-send) · [Limits](#limits) · [Who may connect](#who-may-connect) ·
[A small example](#a-small-example) · [When something does not arrive](#when-something-does-not-arrive) ·
[Version 2: each device's cap](#version-2-each-devices-cap) · [Details](#details) · [Versions](#versions)

## In short

- Open Orbital serves a Unix socket while it runs in **own screen mode**. Your app connects and says what it wants.
- The **app in front** receives the cap. The user can let one app receive it in the background too, except while the device
  is locked into another app.
- Your app needs a [recipe](recipes/app.md#format-version-2-the-motion-stream) (a JSON file the user approves) for keys,
  blocks and modes. Without one, the user is asked once, and the program gets only the movement.
- Your app can show values in its own blocks on the device (with version 2 also a colour from a fixed set and an installed
  icon) and say which mode it is in. It can do nothing else.

## Connect

The socket is `~/Library/Application Support/OpenOrbital/motion.sock`. It is there only while own screen mode runs: when you
cannot connect, or the connection closes, try again every few seconds.

Both sides send JSON objects, one per line, in UTF-8, each line ended by `\n` and at most 4,096 bytes.

## The hello

Your app speaks first, within 2 seconds:

```json
{"t":"hello","stream":1,"name":"Robot Arm","profile":"axes","want":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true}}
```

| Field | Meaning |
|---|---|
| `stream` | The highest version of this specification your app speaks: 1 or 2 (see [Version 2](#version-2-each-devices-cap)) |
| `name` | 1 to 40 characters. Shown as what your program calls itself |
| `profile` | `"axes"`. (`"navigation"` is reserved for SolidCraft: private, and it may change. It is not described here) |
| `want.axes` | The axes you want, from `x` `y` `z` `rx` `ry` `rz`. Left out: no movement |
| `want.keys` | `true`: the keys of your recipe's `stream` commands |
| `want.rate` | At most this many motion messages a second: 10 to 120, 60 when left out |
| `want.blocks` | `true`: your app fills its recipe's live blocks |

**Wait for the answer before you send anything else.** It can take a while: the user may have to allow your program first.

```json
{"t":"hello","stream":1,"server":"Open Orbital","app":"com.example.robotarm","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true}}
```

`app` is what macOS says about your program's signature. `granted` is what you get: what you asked for and your recipe
allows. The same message can come again later, when the user changed your recipe. The last one counts.

A hello that breaks a rule gets `{"t":"error","code":"hello","field":"want.rate"}`, a version below 1 gets
`{"t":"error","code":"version","max":2}` (`max`: the highest version Open Orbital speaks; it was 1 before version 2), and
the connection closes.

## What your app receives

| Message | When |
|---|---|
| `{"t":"motion","seq":812,"dt":0.016,"v":[0.5,0,0,0,0,0]}` | While the cap is off rest and your app receives it. `v` has the granted axes, in the order of `granted.axes` |
| the same with only zeros in `v` | Once, when the cap is at rest again or your app stops receiving |
| `{"t":"active","on":true}` | Your app receives the cap from now on |
| `{"t":"active","on":false,"why":"app"}` | It does not. `why`: `app` (another app has the cap), `lock` (the device is locked into another app), `mac` (the Mac is locked), `mode` (own screen mode stops) |
| `{"t":"key","id":"robotarm.grip","down":true}` | A key with one of your recipe's `stream` commands went down; `false` when it comes up |
| `{"t":"filter","rotation":false}` | The rotation lock: turns are sent as 0 (SolidCraft's own lock; other apps do not get it today) |
| `{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"robotarm.grip"}` | Version 2 only: a line of yours was refused or partly left out ([When something does not arrive](#when-something-does-not-arrive)). Once for each distinct refusal, 16 at most for a connection |
| `{"t":"bye","why":"removed"}` | Open Orbital closes the connection. `slow` (you do not read), `limit` (you send too much, or too many programs are connected), `quit` (own screen mode stops), `removed` (no recipe or no permission, or a newer connection of your app took its place) |

Ignore a message or a field you do not know.

**If your app drives a machine:** while the cap is off rest a motion message comes at least every 50 ms. When you see
none for **250 ms** after one that was not zero, act as if the cap were at rest. Do not keep the last speed.

Movement is a state, not a list. When your app reads slowly it misses messages and gets the newest one. What lies in the
system's own socket buffer can still be older, so read everything that is there and use the last motion message.

## Axes and units

The frame is the user's, right-handed: **`x` right, `y` away from the user, `z` up**. `rx`, `ry` and `rz` turn about those axes.

| Value | Positive when the cap |
|---|---|
| `x`, `y`, `z` | is pushed right, pushed away, lifted |
| `rx` | is tilted back (its front tips up) |
| `ry` | is tilted to the right |
| `rz` | is twisted anticlockwise, seen from above |

A device recipe names the same movements `x`, `y`, `z`, `pitch`, `roll` and `yaw` in the device's own frame (`y` towards
the user, `z` down). Open Orbital turns them into this frame for you; both sets of names stay:

| Device recipe (`has.cap`, `input`): the device's frame | Motion stream and app recipe (`motion.axes`): the user's frame |
|---|---|
| `x`: pushed right | `x` = `x` |
| `y`: pulled towards the user | `y` = −`y` (pushed away) |
| `z`: pushed down | `z` = −`z` (lifted) |
| `pitch`: turned about `x` | `rx` = `pitch` |
| `roll`: turned about `y` | `ry` = −`roll` |
| `yaw`: turned about `z` | `rz` = −`yaw` |

A value is how far the cap is pushed, from −1 to 1, times the speed the user chose for that axis (0.25 to 4). `dt` is the
time in seconds since your previous motion message, at most 0.05, and 0 in the first one. Use `v` as a speed, or add up
`v` × `dt` for a distance.

## What your app may send

After the answer, and only what the recipe allows:

```json
{"t":"show","kind":"robotarm.status","title":"Gripper","line":"Holding","value":0.82,"unit":"kg","level":0.4}
```

| Field | Meaning |
|---|---|
| `kind` | One of your recipe's blocks with `"live": true` |
| `title` | 1 to 24 characters. Left out: the block's label |
| `line` | At most 40 characters |
| `value`, `unit` | A number, shown with at most 6 digits, and up to 6 characters |
| `level` | 0 to 1, drawn as a bar |
| `tone` | Version 2 only: `neutral` (left out), `go`, `warn`, `alert` or `gold`. Colours the bar, the title and the icon, from a fixed palette ([below](#tone-and-icon-version-2)) |
| `icon` | Version 2 only: the name of an icon the user has, drawn small before the title |

Refused when `kind` is not a block of your recipe with `"live": true` (`not-a-live-block`), when the hello's `granted` said
`"blocks":false` (`not-granted`), or when a field breaks its rule (the field's own code).

Each message replaces the whole block. When your app disconnects the block shows its label and "–". A block one key wide
that shows a `value` and no `line` draws the value large, to be read at arm's length. This is how Open Orbital draws such a
block for every client, version 1 included (the only drawing change a version 1 client sees).

```json
{"t":"context","ids":["teach"]}
```

The modes your app is in, the most specific first, at most 8, from your recipe's `contexts`. The device shows the first
one the user made a screen for. An empty list: no mode. Forgotten when your app disconnects. Refused when your recipe lists no
`contexts` (`no-contexts`) or an id is not an id; an id your recipe does not list is left out of the list, and the rest is
used (version 2 says so: `unknown-context`, with the `id`).

```json
{"t":"unavailable","commands":["sketch.line"]}
```

Your own ids of commands that cannot run now. It replaces the list you sent before; an empty list: all can run. A key whose
command names them in your recipe (`appCommands`) is drawn grey while none of them can start. The key still works. Refused
when your recipe has no `commands` (`no-commands`).

Nothing your app sends can press a key, open something, change a setting or reach another app.

## Limits

| What | Limit |
|---|---|
| The first line | within 2 seconds |
| A line | 4,096 bytes, 4 levels of nesting |
| Lines you send | 100 in any 2 seconds; more: `bye`, `limit` |
| `show` | 10 a second. More wait: the newest for each block is shown a little later. A `tone` or an `icon` changes nothing here |
| `context` | 5 a second; the newest waits too |
| Refused messages | 20 in 10 seconds; more: `bye`, `limit` (version 2: with `"refused"`, the last refusal's code) |
| `refused` notices | Version 2: once for each distinct refusal, 16 at most for a connection; then none, and refusals still count |
| Events you do not read | 32 may wait; more: `bye`, `slow` |
| Connections | one for each app, 8 in all. A program the user has not allowed yet: one connection, and such programs together 4 at most |

## Who may connect

macOS tells Open Orbital which program is at the other end of the socket. What your program says about itself changes nothing.

- **An app signed with a Developer ID certificate of the team its recipe names** (`team`, see the
  [recipe guide](recipes/app.md#format-version-2-the-motion-stream)) is let in at once.
- **Any other program** (a script, an app signed ad hoc, an app signed by another team, an app whose recipe names no team, an
  app without a recipe) makes Open Orbital ask the user. The question names the program's real path, the app it claims to be
  (as a claim) and exactly what it would get: everything the recipe of that app gives, or the movement alone. The answer is
  kept for this program at this path with this exact code; for a program signed with a Developer ID, for its team and bundle
  id, so an update is not asked about again. The user can take the answer back in Settings › General. A program the user
  allowed and that has no recipe receives the movement whenever no other app uses the cap, except while the device is locked
  into an app.
- **An app that is connected keeps its place.** Another program that claims the same app is closed (`limit`); only the same
  program connecting again, or the app proven by its recipe's `team`, takes the place of the older connection (`removed`).
- **A program without any signature** is refused. On Apple silicon every program has one; on an Intel Mac sign yours
  yourself: `codesign -s - <program>`.
- A script is run by its interpreter. Allowing `python3` allows every script that `python3` runs.

**Do not build security on it.** Open Orbital uses the identity to choose whose screen and whose movement it is, and for
nothing more. A program can connect and then become another one, and a program the user runs can start yours. So a
connection never carries anything a wrong program could do harm with: the cap's movement and the keys of one app go out; a
few short texts, numbers and mode names come in.

An app from the Mac App Store runs in a sandbox and cannot reach the socket.

## A small example

Python 3, no packages. Start it, allow it, and move the cap. It needs no recipe.

```python
import json, os, socket

path = os.path.expanduser("~/Library/Application Support/OpenOrbital/motion.sock")
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(path)
hello = {"t": "hello", "stream": 2, "name": "My script", "profile": "axes",
         "want": {"axes": ["x", "y", "z", "rz"], "rate": 30}}
s.sendall((json.dumps(hello) + "\n").encode())

position = [0.0, 0.0, 0.0, 0.0]
for line in s.makefile("r", encoding="utf-8"):
    message = json.loads(line)
    if message["t"] == "hello":
        print("connected to", message["device"]["name"])
    elif message["t"] == "motion":
        position = [p + v * message["dt"] for p, v in zip(position, message["v"])]
        print(" ".join(f"{p:7.3f}" for p in position))
    elif message["t"] == "refused":
        # A line of yours was refused: what, and why (see "When something does not arrive").
        print("refused:", message.get("of"), message["code"], message.get("field"), message.get("kind") or message.get("id") or "")
    elif message["t"] in ("active", "bye", "error"):
        print(message)
```

## When something does not arrive

Open Orbital checks every line your app sends. A line it refuses does nothing, and counts: 20 refused lines in 10 seconds
close the connection with `bye` `limit`. With version 2 (your hello said `"stream":2`) it also tells your app, once:

```json
{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"excavator.target"}
```

| Field | Meaning |
|---|---|
| `of` | The refused message's type (`show`, `context`, `unavailable`, `hello`, or a type this version does not know). Left out when the line was no message at all |
| `code` | Why, as a stable code: the field rules' codes (`missing`, `wrong-type`, `bad-value`, `text-length`, `bad-character`, `duplicate`, and `duplicate-key` for a line that names one key twice in an object), and `not-a-live-block`, `not-granted`, `no-contexts`, `unknown-context`, `no-commands`, `second-hello`, `unknown-type`; for no message at all `not-json`, `not-utf8`, `too-deep` |
| `field` | The field it is about, by the protocol's own field names |
| `kind` | For a `show`: its `kind`, when that is a block kind by the recipe rule (letters, digits and dots, 1 to 64) |
| `id` | For `unknown-context`: the mode id your recipe does not list |

Nothing else of your line comes back, and nothing about other apps, the user's screens or settings: only which of your own
lines was refused and why. Each distinct notice comes once for a connection (again when the recipe changes: the server then
sends a new hello), 16 at most; after that, refusals are still counted but not told. Notices come only after the server's
hello, to a program that is let in: a program the user has not answered yet, or refused, hears none. They come only with the
`axes` profile (SolidCraft's `navigation` profile never gets them, whatever version it says). A line that is not JSON, not
UTF-8 or nested too deep closes the connection as before; version 2 hears `{"t":"refused","code":"not-json"}` (or
`not-utf8`, `too-deep`) as the last line, after every notice before it. A line longer than 4,096 bytes closes the
connection at once, **without** a notice: the line is never read, so nothing is said about it. A type
this version does not know is not counted, and is told once (`unknown-type`). At the limit a version 2 client gets
`{"t":"bye","why":"limit","refused":"not-a-live-block"}`: the last refusal's code. A version 1 client gets none of this.

The common causes:

- **The user's installed recipe is older than your app.** Your app shows a block or a mode the recipe does not list yet:
  `not-a-live-block` with the `kind`, `unknown-context` with the `id`. Ask the user to add the new recipe; the hello comes
  again when they do.
- **A block is not `live`.** Only blocks with `"live": true` take `show`.
- **The mode is not in `contexts`.** Add it to the recipe.
- **The hello's `granted` said no.** `"blocks":false` refuses every `show` (`not-granted`); without `commands` in the recipe,
  `unavailable` is refused.

A well-behaved app stops sending what was refused until a new hello arrives (the recipe changed), and logs the notice for
its developer.

## Version 2: each device's cap

With version 1 your app gets one cap: when two devices are connected, the one that is pushed has the stream until it rests.
Version 2 lets your app receive each device's cap on its own, for instance one SpaceMouse in each hand. Everything else stays
as in version 1.

**Ask for it.** Say `"stream":2` and add `"devices":true` to `want`:

| Hello field | Meaning |
|---|---|
| `stream` | 2 |
| `want.devices` | `true`: each device's cap as a stream of its own. Anything but `true`, `false` or `null` is a hello error on `want.devices` |

**The answer** says `"stream":2`. When your app gets movement (some axis is granted), `granted` also says `"devices":true`,
and the answer lists the devices whose cap your app can receive now, in a fixed order (the SpaceMouse Enterprise first):

| Answer field | Meaning |
|---|---|
| `granted.devices` | `true` |
| `devices` | `[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"},{"id":"spaceMouseWireless","name":"SpaceMouse Wireless"}]` |
| `devices[].id` | The device's name in the settings. It never changes: keep your own choices for a device by it. It names a kind of device, not one unit: two devices of the same kind share one stream, as in version 1 |
| `devices[].name` | The device's name as shown, at most 64 characters. For display only |
| `device` | As in version 1 |

**The hello comes again** when a device comes or goes, or a device's name changes, with the new list. The last one counts.
With many devices listed this hello can be longer than 4,096 bytes, the limit for the lines your app sends: read it whole.

**Each motion message names its device** in `d`:

| Message | When |
|---|---|
| `{"t":"motion","d":"spaceMouseWireless","seq":3,"dt":0.016,"v":[0.5,0,0,0,0,0]}` | While that device's cap is off rest and your app receives |
| the same with only zeros in `v` | Once for that device, when its cap is at rest again, when your app stops receiving, or when the device goes away |

`seq`, `dt`, the rate (`want.rate`), the 50 ms keep-alive and the rest message count **for each device**. Two caps pushed
at once give two streams, their messages interleaved. Each device's values use the axis table the user set for that device
and your app. A message can name a device that the last hello did not list yet: treat it as one more device.

**If your app drives a machine,** apply the 250 ms rule to each device: when a device's messages stop for 250 ms after one
that was not zero, act as if that device's cap were at rest.

The rest does not change: `active`, keys, blocks, modes and every limit are the same, and count for your app as a whole.
A key message names no device. Who receives is decided as in version 1, for all devices together; while a built-in part of
Open Orbital (SolidCraft's navigation, Claude's tilt scrolling) uses the cap, no device's movement reaches your app.

An app that says `"stream":2` without `want.devices` gets a version 2 answer and otherwise exactly what a version 1 app gets,
and may use `tone` and `icon` in `show`.

### Tone and icon (version 2)

When both sides speak version 2 (your hello said `"stream":2` and the answer says `"stream":2`), a `show` may carry two more
fields. They change only how your live block looks; they reach nothing else.

```json
{"t":"show","kind":"robotarm.status","title":"Gripper","value":0.82,"unit":"kg","level":0.4,"tone":"warn","icon":"hand"}
```

| `tone` | Colour | For |
|---|---|---|
| `neutral` | the block's own: a grey title and the screen's orange bar | the default, as in version 1 |
| `go` | green `#34C759` | all is well, ready, in reach |
| `warn` | amber `#FF9F0A` | take care: close to a limit |
| `alert` | red `#FF453A` | stop: a limit reached, something went wrong |
| `gold` | yellow `#FFD60A` | a reward: a goal reached, a record |

The tone colours the level bar, the title and the icon, and nothing else: the value stays white and the line grey. The
colours are fixed, chosen for the device's 16-bit panel and for contrast on the block's dark grey tile; your app never
sends a colour. Any other `tone` refuses the message (`{"code":"bad-value","field":"tone"}`, as every bad field).

`icon` is an icon's name by the rule of [icons.md](recipes/icons.md): a built-in icon (`hand`, `gauge`, `triangle-alert`), or
`<prefix>.<name>` of an icon set the user added and switched on (`^([a-z][a-z0-9]{0,23}\.)?[a-z0-9-]{1,60}$`). It is drawn
13 pixels high before the title, in the tone's colour (the grey title's colour for `neutral`). A name that is not installed
draws nothing, and the title keeps its place: ship your icons in an icon set and name it in your recipe's documentation. A
name that breaks the rule refuses the message (`{"code":"bad-value","field":"icon"}`). Any installed icon may be named: it is
a picture the user chose to install, and it shows only in your own block.

**From a version 1 client both fields are unknown and ignored**, as every unknown field always was: the block looks as in
version 1, and a bad value refuses nothing. An Open Orbital that speaks only version 1 does the same. So send them only when
the answer said `"stream":2`; sending them anyway does no harm.

## Details

The facts a client needs that the sections above leave out. They hold for versions 1 and 2.

- **The version.** A hello may say any `stream` from 1 up. The answer uses the lower of the two versions, silently: a
  hello with `"stream":3` is answered with `"stream":2` today, and your app must then speak version 2. Only a `stream`
  below 1 is an error (`"code":"version"`).
- **No hello, no answer.** When your app's first line does not arrive within 2 seconds, or the first line is not a
  hello (another type, or a line without `"t"`), the connection closes without a word. A hello that breaks a rule gets
  the `error` above.
- **`seq`** starts at 1 in the first motion message of a connection (version 2 with `devices`: of each device) and goes up
  by 1 with each motion message, the rest message included. It never goes back while the connection lasts.
- **`active`** comes once right after the server's hello when your hello asked for axes, also when your app does not
  receive yet, and then whenever that changes.
- **Text lengths** (`name`, `title`, `line`, `unit`) count Unicode scalars (code points), not bytes and not what the eye
  sees as one letter: `é` written as `e` and a combining accent is 2.
- **The dead zone.** The cap reports about 350 raw counts at full deflection. Below 20 counts a value is 0; above it the
  value grows in a straight line to 1 at 350 counts, then stays 1 (before the user's speed is applied).
- **The axis table is the user's.** The signs in [Axes and units](#axes-and-units) are the defaults. The user can choose,
  for your app and each device, which movement of the cap drives each of your axes, turn its direction round, and set its
  speed. Do not rely on a sign or on which physical movement drives an axis: offer your own settings for that only if
  you must.
- **`unavailable`** may also carry `"more":true`: your list was cut to fit the 4,096 bytes of a line. It must be `true`,
  `false` or left out (anything else refuses the line), and it changes nothing yet. Each id in `commands` is 1 to 64
  letters, digits and `. _ : / -` (`^[A-Za-z0-9._:/-]{1,64}$`); an id that is not refuses the whole line
  (`bad-value`, `commands`).
- **A key named twice** in one object refuses the line (`duplicate-key`): parsers disagree about which value counts.
- **Slow readers.** More than 32 events waiting for your app: `{"t":"bye","why":"slow"}`, and the connection closes. More
  than 64 KB sent to your app and not yet read: the connection closes at once (a `bye` could not reach a client that does
  not read).
- **The `navigation` profile** is reserved for SolidCraft. It is private and may change in any release; a third-party
  client must use `axes`.

## Versions

Open Orbital speaks versions 1 and 2. The rule for a released version, as for the file formats
([app.md](recipes/app.md#versions)): a message or an optional field may be added within a version only if a client of that
version ignores it without harm (every client must ignore what it does not know); anything that changes behaviour or
refuses what was accepted gets a new version number. A field never changes its meaning. Both
sides use the lower of the two versions: a version 1 app gets exactly what it got before version 2, except that the version
error now says `"max":2`. Version 2 adds `want.devices` and `d` (each device's cap), `show`'s `tone` and `icon`, and the `refused` notice and the
`refused` field of `bye`; Open
Orbital reads a version 2 field only from a client whose hello said 2 or more, and ignores it from a version 1 client. `Tests/Fixtures/stream/1/`
holds every message of version 1 as released, and `Tests/Fixtures/stream/2/` every message that version 2 added or
changed (`client/show.json` with `tone` and `icon`, the refused ones in `show-refused.json`, the notices in `server/refused-*.json`
and `server/bye-refused.json`). A released file there never changes: `Tests/Fixtures/released-fixtures.sha256` holds the
hash of each, and a test checks them.
