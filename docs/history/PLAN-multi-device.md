History: a working document from the development, kept for reference; it may be out of date.

# Plan: several devices, settings per device, staged replacement of 3DxWare

Status: **stage 1 largely built** (updated 2026-12-03; direction agreed 2026-11-28). Done: device detection,
settings per device, the CadMouse's smooth scrolling and buttons, the SpaceMouse Wireless in own mode, the
settings window and the System Settings pane. Open: pointer speed, per-app profiles (see Next steps).
The maintainer's full notes are outside this repo (see `.claude/local.md` if present).

## Direction

Open Orbital grows from "screens on a SpaceMouse Enterprise" into the app that improves
3Dconnexion devices, and in the end replaces the 3DxWare driver and settings. This happens in stages.

| Stage | Open Orbital owns | 3DxWare still does |
|---|---|---|
| **1** | Device detection; settings per device; the **CadMouse Pro Wireless completely** (buttons, pointer speed, smooth scrolling, per-app profiles); the **SpaceMouse Enterprise's keys, display and settings**. | Only SpaceMouse 3D navigation in CAD apps (Blender, Bambu Studio and others call 3Dconnexion's framework). |
| **2** (research) | SpaceMouse 3D navigation too, so 3DxWare can be removed. | Nothing. |

Stage 2 conflicts with standing rules in `CLAUDE.md` (seizing a SpaceMouse only in own mode with the
navigation bridge on, hand-back, Navlib only). Those rules stay until the maintainer decides otherwise.
Since 2026-11-29 own mode already does 3D navigation for SolidCraft, through its navigation bridge.

## Measured facts

- CadMouse Pro Wireless: vendor `0x256F`, product `0xC654`, Bluetooth LE. HID interfaces: mouse
  (page 1 / usage 2) and vendor (page `0xFF00`). Its pointer and wheel use macOS's own HID path.
- SpaceMouse Enterprise: vendor `0x256F`, product `0xC633`.
- SpaceMouse Wireless through the Universal Receiver (2026-12-03): vendor `0x256F`, product `0xC652` (the receiver's).
  Interfaces 1–4 are the receiver's own (page `0xFF0A`, feature reports only). Interface 0 (page `0xFF00`) carries the
  device: report 1 = six signed 16-bit axes x y z rx ry rz (−350…350), report 3 byte 1 = buttons (bit 0 left, bit 1
  right), report 23 byte 1 = battery %, report 4 = LED output. Seized while own mode runs with the navigation bridge
  on, so the cap moves no pointer (first read shared; changed 2026-12-03); released when own mode stops. After plugging in, interface 0 sometimes got no driver until the receiver was replugged.
- 3DxWare publishes virtual devices ("3Dconnexion Virtual Mouse" `0xC671`, "Virtual Keyboard",
  "Virtual Data"); skip them (serial starts with `com.3dconnexion.`).
- The CadMouse wheel sends non-continuous scroll events (no phase, no momentum): stepwise feel.
  3DxWare's Smart Scrolling makes it worse (bursts every ~0.4 s).
- Every scroll `CGEvent` carries the sender's IORegistry entry id in undocumented field 87. It
  identified CadMouse, a Logitech MX and the trackpad correctly in 1027 of 1027 events. Not yet
  checked for button and move events.

## Stage 1 design

1. **Device layer**: `DeviceKind` in `OpenOrbitalCore` (`.spaceMouseEnterprise`,
   `.cadMouseProWireless`, `.spaceMouseWireless`, `.unknown3Dconnexion(productID)`) and a `DeviceMonitor` in
   `OpenOrbitalKit` on one `IOHIDManager` for vendor `0x256F`, never seized. Connect / disconnect events with kind,
   transport, registry id. `TDxDirectDevice` gets presence from the monitor.
2. **Settings per device:** defaults keys `device.<kind>.<key>`; one-time migration of today's flat
   keys to `device.spaceMouseEnterprise.*`. Per-app profiles per device.
3. **CadMouse input pipeline:** one active `CGEventTap`. Events whose sender is not the CadMouse
   pass through untouched. CadMouse events go to: a **smoother** (continuous pixel scroll events
   with phases and momentum; per-app exclusions, default the CAD apps), a **button mapper**, and
   **pointer speed / acceleration**. If the tap is disabled or the sender id is missing, events
   pass through unchanged. Smoother, mapper and speed curve are pure, unit-tested types.
4. **Coexisting with 3DxWare:** setup checks tell the user to switch off Smart Scrolling and the
   CadMouse mappings in 3DxWare. The app never writes 3DxWare's files.
5. **Settings UI in two places, one set of SwiftUI views:**
   - the app's own settings window;
   - a **System Settings pane** (`OpenOrbital.prefPane`, `NSPreferencePane`, installed in
     `~/Library/PreferencePanes`). UI only: it runs in Apple's `legacyLoader` host, reads and
     writes the shared defaults domain and tells the app about changes with a distributed
     notification. `NSPreferencePane` is not deprecated in the macOS 26 SDK; the in-app window is
     the fallback if Apple drops panes.
   - Layout: `Configure: [Any Application ▾]`, a device picker (picture, connection, battery),
     tabs per kind. Enterprise: Device · Cap · Keys · Screens · Tools. CadMouse: Device · Scrolling
     · Buttons · Tools. SpaceMouse Wireless: Device · Cap · Buttons. Own drawings, no 3Dconnexion images or logo.
     Built: device picker and tabs, shared by `OpenOrbitalSettingsUI`. Not yet built: the `Configure:` app picker.

## Open points

1. Field 87 is undocumented. Fallback: read the CadMouse's HID reports (not seized) and match in time.
2. ~~Field 87 for button and move events~~: works for moves, drags and clicks (spike, 2026-11-28).
3. CadMouse buttons with 3DxWare running: only left and right come from the CadMouse; middle arrives from 3DxWare's
   Virtual Mouse; thumbs and radial menu give no macOS event. 3DxWare holds the CadMouse exclusively
   (`kIOReturnExclusiveAccess` when opening it, even without seizing).
4. With `3DconnexionHelper` quit, the exclusive hold is gone and the CadMouse is a plain 5-button mouse (0 left, 1 right,
   2 middle, 3–4 thumbs). The radial menu button exists only on the vendor interface (page `0xFF00`): report 3, byte 1 `0x20` =
   pressed, `0x00` = released. Report 23 (`17 56 00`, every ~20 s) is probably the battery level. Open: can 3DxWare leave the CadMouse alone while it still
   serves the SpaceMouse? Tool: `OpenOrbital --device-probe [seconds] [--hid]`.
5. CadMouse DPI and extra functions sit behind the vendor interface; protocol unknown (not needed
   for stage 1).
6. CadMouse over the Universal Receiver (USB) would share the receiver's id `0xC652`; Open Orbital treats `0xC652` as
   the SpaceMouse Wireless for now (`DeviceKind`).

## Next steps

1. ~~Mockup of the System Settings pane~~: done 2026-11-28 (maintainer's notes; all tabs of both devices drawn; the mockup uses 3Dconnexion product photos, the shipped pane must use own drawings).
2. ~~Spike~~: branch `spike/device-monitor` (`DeviceKind`, `DeviceMonitor`, `InputProbe`, `--device-probe`); open
   points 2–4 measured.
3. ~~Smoother, button mapper, per-device settings, settings window and pane~~: done.
4. Open: CadMouse pointer speed and acceleration, per-app profiles (now `docs/history/PLAN-app-layouts.md`), the setup
   check for 3DxWare's Smart Scrolling (today a hint in the CadMouse settings), the one-time migration of
   older flat settings keys.
