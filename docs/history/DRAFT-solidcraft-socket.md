History: a working document from the development, kept for reference; it may be out of date.

**Not sent.** A draft letter to another project, kept for reference.

# Draft for SolidCraft: connect to Open Orbital over its socket

**A draft. Nothing was sent.** The maintainer decides whether, where and when this goes to SolidCraft. Written 2026-12-16 from
Open Orbital's side only; SolidCraft's code was last read on 2026-12-13 (commit a548a830).

## Why

SolidCraft connects to a device's own program on `127.0.0.1:8765` ("Device apps" in its `docs/3d-mouse.md`). Any program of
the user can connect to or pose on that port, and a web page can see that it is open. Open Orbital now also serves a Unix
socket in the user's folder: no other user and no web page reaches it, and macOS says which program is at each end.

## What changes in SolidCraft

1. On macOS, first try the Unix socket `~/Library/Application Support/OpenOrbital/motion.sock`. When it is not there, or
   refuses, use `127.0.0.1:8765` as today. Not both at once.
2. On the socket, the hello is one line, sent within 2 seconds:
   `{"t":"hello","stream":1,"name":"SolidCraft","profile":"navigation"}`
3. Send nothing more until the server's hello came.

## What stays

Everything SolidCraft reads: `axis`, `mode`, `zoom`, `roll` and `view`, with the same units, and the server's hello with
`server` and `device` (the name of the device SolidCraft then leaves alone). The hello on the socket has two fields more:
`"stream":1` and `"state":1`. A line `{"t":"bye","why":"…"}` can come before the connection closes; SolidCraft ignores unknown
types already.

`"state":1` means that SolidCraft may say its state: `{"t":"context","ids":["sketch","sheetmetal","design"]}` and
`{"t":"unavailable","commands":[…]}` for the commands Open Orbital named in `{"t":"watch","commands":[…]}`, as on the
branch `nav-bridge-state`. Open Orbital shows the user's screen for the first id
it knows. It draws the keys of commands in `unavailable` grey.

## What to know

- A SolidCraft signed with a certificate of Apple's is let in at once. A build signed ad hoc makes Open Orbital ask the user
  once for each build.
- A client that does not read misses movement instead of getting old movement later. A view key waits.
- The port stays on until a released SolidCraft uses the socket. Then it is off by default, and one release later it goes.
  The user can switch it off now: Settings › Cap › Also for older versions of SolidCraft.

## To decide with SolidCraft's maintainers

- Is the path of one program in SolidCraft's code acceptable, or should it be a setting? (Another device program could serve
  the same protocol elsewhere.)
- The same step for Windows and Linux: out of scope here.
