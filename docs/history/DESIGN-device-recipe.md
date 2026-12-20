History: a working document from the development, kept for reference; it may be out of date.

# Design: the device recipe (task A2)

Design accepted 2026-12-13; built 2026-12-13 (steps 2 to 8 on `stageA-registry`). The contract in
docs/history/PLAN-open-platform.md points here.

This is the design of task A2 of stage A (`docs/history/PLAN-open-platform.md`): the format of a recipe of kind `device`,
version 1, and the plan to make the app's three built-in devices come from such files. Line numbers refer to the
files as committed at `17c0b11` (after A1: `ab00579`, `3f0a7cb`, `2a23a17`).

## 1. Inventory: what is hard-coded about devices today

Class: **(a)** plain data that can move to a recipe now. **(b)** data that only drives behaviour once stage D's
generic report reader exists. **(c)** behaviour that stays a core driver.

### Identity and matching
| Fact | Where | Class |
|---|---|---|
| Vendor `0x256F` | `OpenOrbitalCore/DeviceKind.swift:14`; DeviceMonitor watches only this vendor (`DeviceMonitor.swift:87`) | (a) as data; the monitor's watch list is (c) until D |
| Product → kind: `C633` Enterprise, `C654` CadMouse, `C652` receiver = SpaceMouse Wireless | `DeviceKind.swift:16-26` | (a) |
| `settingsKey`: `spaceMouseEnterprise`, `cadMouseProWireless`, `spaceMouseWireless`, `3dconnexion-%04x`, `other` | `DeviceKind.swift:29-37` | (a). Stored, must not change |
| `displayName` | `DeviceKind.swift:39-47` | (a) |
| 3DxWare virtual devices skipped; `physicalKey` grouping | `DeviceKind.swift:68-76` | (c) |
| Enterprise ids inside the drivers | `TDxDirect/TDxDirectDevice.m:10`, USB interface 0 lookup `:55-66`, `TDxLEDControl.m:4,21` | (c); the recipe must agree |
| Receiver match `C652` + page `0xFF00`, opened seized | `OpenOrbitalKit/SpaceMouseWireless.swift:99-100`, seize `:114` | match (b), seize policy (c) |
| CadMouse vendor interface `C654` + page `0xFF00` | `CadMouseController.swift:253-254` | (c), a pointer device |
| CadMouse recognised by kind | `CadMouseController.swift:135` | (c), reads `DeviceKind` |
| Firmware looked up as `"Product ID: 0xC654"` in system_profiler | `OpenOrbital/AppController.swift:95` | (c) |
| `"256F:C654"` shown in settings | `OpenOrbitalSettingsUI/CadMouseSettingsView.swift:32` | (a), from `match` |

### What the device has
| Fact | Where | Class |
|---|---|---|
| Device picker and tab lists per model; per-model battery and mode lines | `DeviceSettingsView.swift:41-57, 117-125, 134-146` | (a): tabs can follow from `has` |
| The 640×150 screen | `StandaloneController.swift:7`, `ScreenLayout.swift:6-7`, `TDxDirectDevice.m:11` | (a) geometry, (c) writing |
| Lights: ring = bit 0, lock = bit 1 | `TDxDirectDevice.h:31`, `TDxLEDControl.h:5` | names (a), writing (c) |
| Battery: Wireless report 23 byte 1 | `SpaceMouseWireless.swift:9, 23-24` | (b) |
| Battery: CadMouse report 23 | `CadMouseController.swift:17-19, 276` | (c) |
| Cap axis names `x y z pitch roll yaw`, stored in BridgeAxes JSON | `BridgeAxes.swift:5-21` | (a) |
| Pointer and wheel (CadMouse) | `CadMouseController.swift` | (c) |

### Key names and stored ids
| Fact | Where | Class |
|---|---|---|
| `EnterpriseKeyID` raw values (stored as `device.spaceMouseEnterprise.key.<id>`, layout `keys`, `special.<device>.pair.<a>.<b>`) | `EnterpriseKeyActions.swift:5-9` | (a), must not change |
| `isDisplayKey`, `isAssignable`, `builtIn` text, `defaultShortcut` | `EnterpriseKeyActions.swift:12, 15, 18-31, 34-43` | (a) |
| Labels, `doesNothingAlone`, `sideKeys` order | `ActionText.swift:9-33, 37, 40` | (a) |
| `canStartPair` (needs a report-3 bit and no long press) | `SpecialActions.swift:24-33` | (a); the rule can be checked against the input map |
| Default pairs: shift+lock and fit+lock → `system:lockMac` | `SpecialActions.swift:62-65` | (a); users' `none` entries depend on them |
| `EnterpriseKey` enum and its mapping to ids | `EnterpriseInput.swift:4-7, 41-64` | (b) |
| `CadMouseButton` ids, labels, defaults | `CadMouseSettings.swift:76-111` | (a) |
| `CadMouseButton.eventButton` (2, 3, 4) | `CadMouseSettings.swift:80-87` | (c), pointer |
| `WirelessButton` ids and labels | `SpaceMouseWirelessSettings.swift:5-12` | (a) |
| `WirelessButton` mask | same file, `:9` | (b) |
| Wireless defaults `view:iso` / `view:fit` | same file, `:56-58` | (a), as `command:solidcraft.view.*` |

### Input report parsing
| Fact | Where | Class |
|---|---|---|
| Report 28 byte 1 codes | `EnterpriseInput.swift:10-36`, `:130`; dispatch `TDxDirectDevice.m:30-33` | (b) |
| Report 3 bits | `EnterpriseInput.swift:109-127`, `TDxDirectDevice.m:34-36` | (b) |
| Report 1: six little-endian int16, length ≥ 13 | `TDxDirectDevice.m:38-41`, `SpaceMouseWireless.swift:18-20` | (b) |
| Tracker: report 3 wins once it has arrived | `EnterpriseInput.swift:147-191` | (c) now; a fixed rule of the stage-D reader |
| Lock key code 27 read in 3DxWare mode | `TDxLEDControl.m:15`, `LEDController.swift:52` | (c) |
| CadMouse radial button: report 3 byte 1 `0x20` | `CadMouseController.swift:270-277` | (c) |
| Tilt scrolling: dead zone 70, full push 350 | `EnterpriseInput.swift:79-104` | (c); "full = 350" is data (b) |
| Wireless cap driver | `SpaceMouseWireless.swift:32-70` | (c) |
| T/B, F/BK, R/L → SolidCraft views, long press 0.5 s | `NavBridge.swift:87-102`, `SolidCraftModule.swift:70-91` | (c), SolidCraft provider |

### Screen geometry
| Fact | Where | Class |
|---|---|---|
| Cells: 100×68, gap 4, left x 6, right x 326, y 4 and 78; groups 1 2 3 / 7 8 9 and 4 5 6 / 10 11 12 | `ScreenLayout.swift:10-25` | (a) |
| Block placement by group | `DeviceLayouts.swift:233-241` | (a) |
| Hard-coded `1...12` | `DeviceLayouts.swift:194,234`, `Layouts.swift:237,293,323`, `LayoutFile.swift:99`, `LayoutEditorView.swift:372` | (a); count comes from the recipe in D |
| 512-byte header, BGR565, brightness feature report `0x11` | `TDxDirectDevice.m:11,131,162`, `ScreenRenderer.swift:89` | (c) |

### Lights
| Fact | Where | Class |
|---|---|---|
| Output report 4 (LED mask) | `TDxDirectDevice.m:168-169`, `TDxLEDControl.m:35-36` | (c) |
| LED controller, always connects | `LEDController.swift:22-115`, `AppController.swift:21` | (c) |

### Settings tabs shown
| Fact | Where | Class |
|---|---|---|
| Enterprise: Device · Apps · Screen · Keys · Special · Cap · Tools | `DeviceSettingsView.swift:54-57` | (a), rule below |
| CadMouse: Device · Scrolling · Buttons · Tools | `DeviceSettingsView.swift:48` | (a) |
| Wireless: Device · Cap · Buttons | `DeviceSettingsView.swift:53` | (a) |
| Tools = the driver's setup checks | `EnterpriseSettingsView.swift:55-63`, `CadMouseSettingsView.swift:127-135` | (c) |
| Tabs hidden in 3DxWare mode | `EnterpriseSettingsView.swift:8` | (c) |
| Stored UI values `ui.device` (`cadMouse` / `enterprise` / `wireless`) and `ui.*Tab` | `DeviceSettingsView.swift:16, 34-37` | UI state; migrate in D |

### Drawing and clickable areas
| Fact | Where | Class |
|---|---|---|
| Drawings: Enterprise 420×690, CadMouse top 400×690 and side 860×350, Wireless 400×400 | `DeviceLineArtData.swift:5-127`, generated by `scripts/dev/lineart.py` | (a) |
| Model: rect, ellipse, path with M L C Z | `LineArt.swift:8-75` | (a) |
| Fixed keys: Enterprise = not assignable | `LayoutEditorView.swift:206` | (a) |
| Fixed keys: CadMouse left/right, plus thumbs while 3DxWare holds the mouse | `CadMouseSettingsView.swift:81` | left/right (a), the 3DxWare part is runtime (c) |
| Device card PNGs | `DevicePicture.swift:12-22`, `Resources/device-*.png` | (c): a recipe cannot carry a raster image |

### Default jobs of keys
| Fact | Where | Class |
|---|---|---|
| Default shortcut becomes `key:…@front` | `StandaloneController.swift:299-307` | logic (c), data (a) |
| ButtonAction → Action mapping | `LayoutStore.swift:49-55` | (c) |
| CadMouse and Wireless defaults, default pairs | above | (a) |
| Claude's screen on V1 | the Claude app recipe's `screen.key`, read at `ModuleCatalog.swift:57` | already a recipe (A1) |

**Other stored uses of `settingsKey`:** `layout.<key>.*`, `focus.<key>.*`, `special.<key>.*`, the `device` field of
exported `.openorbital-layout` files (`LayoutFile.swift:18`), `StandaloneController.swift:296`,
`SettingsStore.swift:95`, `LayoutStore.swift:46`, `Snapshot.swift:60`, `ModuleCatalog.swift:107, 122, 128`.

## 2. Kind `device`, format version 1

The header and the text rule are as in the contract, with `kind` = `"device"`. Unknown fields are ignored. Numbers
are JSON integers unless the rule says otherwise.

| Field | Rule |
|---|---|
| `brand` | text, 1–40 characters. The settings group devices by it. |
| `settingsKey` | `^[a-z][A-Za-z0-9-]{0,39}$`. Settings, layouts, focus and special actions are stored under it (`device.<settingsKey>.…`), and it is the `device` of `.openorbital-layout` files. Never changes once released; unique across loaded recipes. Reserved: `other` and `3dconnexion-` + 4 hex digits. `spaceMouseEnterprise`, `cadMouseProWireless` and `spaceMouseWireless` are allowed only in `openorbital.` recipes. |
| `match` | `{ "vendorId", "productId", "usagePage"?, "usage"? }`, each a string `^0x[0-9A-F]{4}$`. Vendor and product may not be `0x0000` or `0xFFFF`; the vendor never Apple's `0x05AC` or `0x004C` (stage D review). One value each: no list, range or wildcard. If two loaded recipes share vendor and product, both must give `usagePage` and differ in page or usage; otherwise the second is refused. Refused pairs (keyboard, keypad, mouse): page `0x0001` with usage `0x0001`, `0x0002`, `0x0006` or `0x0007`, and page `0x0007` with any usage. `usage` requires `usagePage`; `usagePage` `0x0001` requires `usage` (without one it would take every generic-desktop interface, keyboard and mouse included) (A2 review, 2026-12-13). Page `0x000D` (digitizer: pens and touch surfaces) is refused with any usage. A recipe with `input` must give `usagePage`, unless it names a known (built-in) driver, which opens the device itself (the Enterprise's page was measured on 2026-12-16) (A6 review, 2026-12-13). |
| `driver` | optional, `^[a-z][a-z0-9-]{0,31}$`. A core driver from the table in code: `tdx-enterprise`, `tdx-cadmouse`, `tdx-receiver`. For a known driver, `match` must be one of the ids the driver itself accepts, or the recipe is refused. An unknown name loads, but everything that needs a driver counts as absent and the review sheet says so. |
| `has` | object, every field optional: `screen`, `cap`, `wheel` (bool), `pointer` (bool), `lights`, `battery` (bool). The device has keys when `keys` is not empty. |
| `has.screen` | `{ "width", "height": 1–2048, "cell": { "width", "height": 1–2048, "gapX", "gapY": 0–256 }, "groups": 1–8 × { "x", "y": ≥ 0, "rows": 1–4 rows of 1–6 cell numbers } }`. Cell numbers run 1…n without gaps (n ≤ 64), each used once. Every cell lies inside the screen; no two cells overlap. Needs a driver that provides a screen of exactly this width and height. |
| `has.cap` | `{ "axes": 1–6 different names from "x", "y", "z", "pitch", "roll", "yaw" }`. Device frame as in `BridgeAxes.swift:3-4`. |
| `has.lights` | 1–8 ids `^[a-z][A-Za-z0-9]{0,23}$`. Each needs a driver that provides that light. |
| `has.pointer`, `has.wheel` | `true` needs a driver that provides it. A recipe with either one has no `input`. |
| `has.battery` | `true` needs a driver that provides it, or a `battery` part in `input`. |
| `keys` | at most 128, in the order the settings list them. |
| key `id` | `^[a-z][A-Za-z0-9]{0,31}$`, unique. No dots, because it goes into `special.<device>.pair.<first>.<second>`. Stored in users' settings. |
| key `label` | text, 1–24 characters, as printed on the key. |
| key `job` | `"key"` (the default), `"screenKey"`, `"showScreen"` or `"lock"`. |
| key `cell` | required with `screenKey` and only allowed there: a cell of `has.screen`. Each cell has at most one key. |
| key `shows` | required with `showScreen` and only allowed there: `"V1"`, `"V2"` or `"V3"`, unique. This links to the app contract's `screen.key`. |
| key `assignable` | bool, default `true` for job `key`. `true` with any other job is refused. |
| key `default` | job `key` only, at most 200 characters. An action in the layouts' stored form. `builtin` (the default), `none` and `command:<id>` are allowed, plus everything `run` allows in kind `app` (same shortcut, target and `open:` rules). Never `layer:`. Sensitive points as in kind `app`. The command does not have to exist when the recipe loads. |
| key `does` | job `key` only; text, at most 120 characters: what the key does when nothing is assigned. For the other jobs the core supplies the sentence. |
| key `canHold` | bool, default `false`: the key may be the first key of a pair. `true` needs the key in a `bits` list of `input`, because the device must report its release while another key is down. |
| key `modifier` | bool, default `false`; job `key` only. The key does nothing alone, so a pair that starts with it slows no key. |
| `pairs` | at most 16 default special actions: `{ "first", "second", "run" }`. Both are key ids and differ; `first` has `canHold`. `run` follows the key `default` rules, but `builtin`, `none` and `command:` are refused. |
| `input` | optional: how to read the device. `{ "reports": 1–16 }`. Stage A validates and stores it and does nothing with it. |
| report | `{ "id": 0–255 (0 = the device sends no report id), "minLength"?: 1–64, "axes"?, "bits"?, "code"?, "battery"? }`, at least one part. Ids are unique; id 0 only as the single report. Bytes are counted with the report id as byte 0, as `docs/enterprise-keymap.json` does (for id 0, byte 0 is a 0 the driver puts in front); no part reads byte 0. `minLength` (default 1) must hold the code byte and the battery byte. |
| `axes` | 1–6 × `{ "axis", "byte": 1–63, "size": 1, 2 or 4, "signed": bool, "order": "little" or "big" (default little), "full": 1–999999999, "invert"?: bool }`. Each `has.cap` axis appears exactly once across all reports. `full` is the raw value at full push; the reader scales it to ±350. |
| `bits` | 1–256 × `{ "key", "byte": 1–63, "bit": 0–7 }`; a set bit means pressed. Each byte and bit, and each key, at most once per report. |
| `code` | `{ "byte": 1–63, "release": 0–255 (default 0), "codes": 1–256 × { "key", "code": 0–255, ≠ release } }`. One key at a time; codes and keys unique. |
| `battery` | `{ "byte": 1–63, "max": 1–255 (default 100) }`. Percent = value × 100 / max; larger values are ignored. |
| Reader rules (fixed in v1) | A key that has both a bit and a code is read from its bit once a bits report that carries its bit has arrived. Bytes past the end of a bits report read as 0. A report shorter than `minLength`, or too short for one of its axes, is ignored. Several presses (and several releases) in one bits report are reported in the order of the `bits` list, releases first. In a code report the same code twice is a release, then a new press; the release value or an unknown code holds no key. (Stage D, 2026-12-13.) |
| `drawings` | at most 4 × `{ "id": ^[a-z][a-z0-9-]{0,23}$, "width", "height": 1–4096, "outline": shape, "details": ≤ 400 × shape + "style" ("line", "fine" or "accent"), "keys": ≤ 128 × { "key", shape, "name"?: ≤ 40 characters (default: the key's label), "text"?: ≤ 12, "textSize"?: 4–32 (default 8), "textRotation"?: −180…180 (default 0), "drawn"?: bool (default true) } }`. Every `key` names a key of the recipe, at most once per drawing. |
| shape | exactly one of: `"rect": [x, y, w, h]` with `"radius"?` 0–100; `"ellipse": [x, y, w, h]`; or `"path"`, a string of at most 8,000 characters using only absolute `M`, `L`, `C`, `Z`, numbers, spaces and commas. A path starts with `M`, has the right count of numbers per command and at most 2,000 numbers. All numbers are finite and between −4096 and 8192; at most 40,000 drawing numbers per recipe. This is the subset `LineArtDrawing` draws (`LineArt.swift:56-75`). |
| `translations` | optional. At most 40 languages, `^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$`, each a map of at most 1,000 text keys → text. Allowed keys: `name`, `brand`, `key.<id>.label`, `key.<id>.does`, `drawing.<id>.key.<key>.name`, `drawing.<id>.key.<key>.text`. Each must name an existing field and keeps that field's length limit. Stage A validates and stores; stage C reads. |

**What stage A reads:** the header, `brand`, `settingsKey`, `match.vendorId` and `productId` (to look up
`DeviceKind`), `driver`, `has`, `keys`, `pairs`, `drawings` (build step 7).
**Validated and stored only:** `match.usagePage` and `usage`, `input` and `has.screen` (D gives them consumers; A2
checks them only by test), `translations` (C).

### How the validator enforces the device rules

1. **Exact ids.** `match` values are single strings matching `^0x[0-9A-F]{4}$`; arrays, `*`, ranges and `0x0000` /
   `0xFFFF` fail. A duplicate match is refused.
2. **Never a keyboard, keypad or mouse interface.**
   - From the file: the refused usage pairs above. `input` is refused when `has.pointer` or `has.wheel` is set, or
     when the named known driver provides a pointer or a wheel, whatever `has` says; and `has` must not claim less than
     a known driver provides for the pointer and the wheel (A2 review, 2026-12-13). So the CadMouse stays a core driver.
   - Numbers are JSON integers as written: `10.0` and `6.4e2` are refused even though their value is whole (both kinds).
   - At run time (stage D): the content cannot prove what an interface really is. The reader checks the device's
     interfaces through IORegistry `PrimaryUsagePage` / `PrimaryUsage` (already read in `DeviceMonitor.swift:33,
     127`); see ruling 4 for whole device or per interface. It opens an interface only when its values equal the
     recipe's, when the recipe gives them.
3. **Reading only.**
   - The format has no field for output or feature reports. Report parts are input types only. Unknown fields are
     ignored and never read, so nothing can be slipped in.
   - Screens and lights exist only through `driver`. The driver list and each driver's accepted ids are core code
     (`OpenOrbitalCore/DeviceDrivers.swift`), so a recipe cannot aim the screen writer at another device.
   - A test fails if the generic reader's source calls `IOHIDDeviceSetReport` or `IOUSBHost` write APIs.
4. **Interface 1, reset, seizing, hand-back.** No field can express any of them. They stay core policy: the stage-D
   reader seizes only in own mode with the bridge on, as `SpaceMouseWireless.swift:113-122` does now.

### Settings tabs from `has` (computed in A2, shown in D)

Device always · Apps and Screen if `screen` · Keys if `screen` and keys · Special if any key has `canHold` ·
Scrolling if `wheel` · Cap if `cap` · Buttons if keys and no `screen` · Tools if the driver has setup checks.

This gives exactly today's three lists:
- Enterprise: Device · Apps · Screen · Keys · Special · Cap · Tools
- CadMouse: Device · Scrolling · Buttons · Tools
- Wireless: Device · Cap · Buttons

### Complete example: `Resources/Recipes/openorbital.spacemouse-enterprise.openorbital-recipe`

The values come from `EnterpriseInput.swift`, `ScreenLayout.swift`, `SpecialActions.swift`, `ActionText.swift`,
`EnterpriseKeyActions.swift`, `DeviceLineArtData.swift` and the two measured JSON files.
- `match` names the device's one interface, measured 2026-12-16 (ruling 1).
- Report 3 has `minLength` 2 and report 28 has `minLength` 2, matching `length > 1` in `TDxDirectDevice.m:30,34`.
  Report 1 has 13, matching `length >= 13` at `:38`.
- The `nl` translation shows the form only.

```json
{
  "format": "openorbital.recipe",
  "kind": "device",
  "formatVersion": 1,
  "id": "openorbital.spacemouse-enterprise",
  "name": "SpaceMouse Enterprise",
  "version": "1",
  "author": "Open Orbital",
  "license": "MIT",
  "brand": "3Dconnexion",
  "settingsKey": "spaceMouseEnterprise",
  "match": {"vendorId": "0x256F", "productId": "0xC633", "usagePage": "0x0001", "usage": "0x0008"},
  "driver": "tdx-enterprise",
  "has": {
    "screen": {
      "width": 640,
      "height": 150,
      "cell": {"width": 100, "height": 68, "gapX": 4, "gapY": 6},
      "groups": [{"x": 6, "y": 4, "rows": [[1, 2, 3], [7, 8, 9]]}, {"x": 326, "y": 4, "rows": [[4, 5, 6], [10, 11, 12]]}]
    },
    "cap": {"axes": ["x", "y", "z", "pitch", "roll", "yaw"]},
    "lights": ["ring", "lockKey"]
  },
  "keys": [
    {"id": "display1", "label": "Key 1", "job": "screenKey", "cell": 1, "canHold": true},
    {"id": "display2", "label": "Key 2", "job": "screenKey", "cell": 2, "canHold": true},
    {"id": "display3", "label": "Key 3", "job": "screenKey", "cell": 3, "canHold": true},
    {"id": "display4", "label": "Key 4", "job": "screenKey", "cell": 4, "canHold": true},
    {"id": "display5", "label": "Key 5", "job": "screenKey", "cell": 5, "canHold": true},
    {"id": "display6", "label": "Key 6", "job": "screenKey", "cell": 6, "canHold": true},
    {"id": "display7", "label": "Key 7", "job": "screenKey", "cell": 7, "canHold": true},
    {"id": "display8", "label": "Key 8", "job": "screenKey", "cell": 8, "canHold": true},
    {"id": "display9", "label": "Key 9", "job": "screenKey", "cell": 9, "canHold": true},
    {"id": "display10", "label": "Key 10", "job": "screenKey", "cell": 10, "canHold": true},
    {"id": "display11", "label": "Key 11", "job": "screenKey", "cell": 11},
    {"id": "display12", "label": "Key 12", "job": "screenKey", "cell": 12},
    {
      "id": "esc",
      "label": "Esc",
      "default": "key:escape@front",
      "does": "Sends the key to the app in front.",
      "canHold": true
    },
    {"id": "enter", "label": "Enter", "default": "key:return@front", "does": "Sends the key to the app in front."},
    {"id": "tab", "label": "Tab", "default": "key:tab@front", "does": "Sends the key to the app in front."},
    {"id": "shift", "label": "Shift", "does": "Does nothing yet.", "modifier": true, "canHold": true},
    {"id": "ctrl", "label": "Ctrl", "does": "Does nothing yet.", "modifier": true, "canHold": true},
    {"id": "alt", "label": "Alt", "does": "Does nothing yet.", "modifier": true, "canHold": true},
    {"id": "space", "label": "Space", "default": "key:space@front", "does": "Sends the key to the app in front."},
    {"id": "menu", "label": "Menu", "does": "Does nothing yet.", "modifier": true, "canHold": true},
    {
      "id": "delete",
      "label": "Delete",
      "default": "key:delete@front",
      "does": "Sends the key to the app in front."
    },
    {"id": "v1", "label": "V1", "job": "showScreen", "shows": "V1"},
    {"id": "v2", "label": "V2", "job": "showScreen", "shows": "V2"},
    {"id": "v3", "label": "V3", "job": "showScreen", "shows": "V3"},
    {"id": "roll", "label": "Roll", "does": "Does nothing yet.", "canHold": true},
    {"id": "topBottom", "label": "T/B", "does": "Standard view in SolidCraft. Hold for the opposite view."},
    {"id": "frontBack", "label": "F/BK", "does": "Standard view in SolidCraft. Hold for the opposite view."},
    {"id": "rightLeft", "label": "R/L", "does": "Standard view in SolidCraft. Hold for the opposite view."},
    {"id": "lock", "label": "Lock", "job": "lock", "canHold": true},
    {"id": "iso", "label": "ISO", "does": "Isometric view in SolidCraft.", "canHold": true},
    {"id": "fit", "label": "Fit", "does": "Fit all in SolidCraft.", "canHold": true}
  ],
  "pairs": [
    {"first": "shift", "second": "lock", "run": "system:lockMac"},
    {"first": "fit", "second": "lock", "run": "system:lockMac"}
  ],
  "input": {
    "reports": [
      {
        "id": 1,
        "minLength": 13,
        "axes": [
          {"axis": "x", "byte": 1, "size": 2, "signed": true, "order": "little", "full": 350},
          {"axis": "y", "byte": 3, "size": 2, "signed": true, "order": "little", "full": 350},
          {"axis": "z", "byte": 5, "size": 2, "signed": true, "order": "little", "full": 350},
          {"axis": "pitch", "byte": 7, "size": 2, "signed": true, "order": "little", "full": 350},
          {"axis": "roll", "byte": 9, "size": 2, "signed": true, "order": "little", "full": 350},
          {"axis": "yaw", "byte": 11, "size": 2, "signed": true, "order": "little", "full": 350}
        ]
      },
      {
        "id": 3,
        "minLength": 2,
        "bits": [
          {"key": "menu", "byte": 1, "bit": 0},
          {"key": "fit", "byte": 1, "bit": 1},
          {"key": "topBottom", "byte": 1, "bit": 2},
          {"key": "rightLeft", "byte": 1, "bit": 4},
          {"key": "frontBack", "byte": 1, "bit": 5},
          {"key": "roll", "byte": 2, "bit": 0},
          {"key": "iso", "byte": 2, "bit": 2},
          {"key": "display1", "byte": 2, "bit": 4},
          {"key": "display2", "byte": 2, "bit": 5},
          {"key": "display3", "byte": 2, "bit": 6},
          {"key": "display4", "byte": 2, "bit": 7},
          {"key": "display5", "byte": 3, "bit": 0},
          {"key": "display6", "byte": 3, "bit": 1},
          {"key": "display7", "byte": 3, "bit": 2},
          {"key": "display8", "byte": 3, "bit": 3},
          {"key": "display9", "byte": 3, "bit": 4},
          {"key": "display10", "byte": 3, "bit": 5},
          {"key": "esc", "byte": 3, "bit": 6},
          {"key": "alt", "byte": 3, "bit": 7},
          {"key": "shift", "byte": 4, "bit": 0},
          {"key": "ctrl", "byte": 4, "bit": 1},
          {"key": "lock", "byte": 4, "bit": 2}
        ]
      },
      {
        "id": 28,
        "minLength": 2,
        "code": {
          "byte": 1,
          "release": 0,
          "codes": [
            {"key": "display1", "code": 13},
            {"key": "display2", "code": 14},
            {"key": "display3", "code": 15},
            {"key": "display4", "code": 16},
            {"key": "display5", "code": 17},
            {"key": "display6", "code": 18},
            {"key": "display7", "code": 19},
            {"key": "display8", "code": 20},
            {"key": "display9", "code": 21},
            {"key": "display10", "code": 22},
            {"key": "display11", "code": 77},
            {"key": "display12", "code": 78},
            {"key": "esc", "code": 23},
            {"key": "enter", "code": 36},
            {"key": "tab", "code": 175},
            {"key": "shift", "code": 25},
            {"key": "ctrl", "code": 26},
            {"key": "alt", "code": 24},
            {"key": "space", "code": 176},
            {"key": "menu", "code": 1},
            {"key": "delete", "code": 37},
            {"key": "v1", "code": 103},
            {"key": "v2", "code": 104},
            {"key": "v3", "code": 105},
            {"key": "roll", "code": 9},
            {"key": "topBottom", "code": 3},
            {"key": "frontBack", "code": 6},
            {"key": "rightLeft", "code": 5},
            {"key": "lock", "code": 27},
            {"key": "iso", "code": 11},
            {"key": "fit", "code": 2}
          ]
        }
      }
    ]
  },
  "drawings": [
    {
      "id": "top",
      "width": 420,
      "height": 690,
      "outline": {
        "path": "M 31 26 C 120 6 300 6 385 26 C 400 70 413 120 413 180 L 413 310 C 413 350 392 380 380 410 C 368 440 363 480 362 540 L 365 650 C 366 668 340 676 300 677 L 120 677 C 80 676 60 668 58 650 L 58 540 C 58 500 60 480 52 450 C 44 410 7 360 7 310 L 7 180 C 7 120 20 70 31 26 Z"
      },
      "details": [
        {"rect": [48, 58, 334, 80], "radius": 7, "style": "line"},
        {"rect": [55, 65, 320, 66], "radius": 3, "style": "fine"},
        {"path": "M 215 65 L 215 131", "style": "fine"},
        {"rect": [62, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [115, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [167, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [220, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [273, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [325, 76, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [62, 105, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [115, 105, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [167, 105, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [220, 105, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [273, 105, 26, 18], "radius": 3, "style": "fine"},
        {"rect": [325, 105, 26, 18], "radius": 3, "style": "fine"},
        {"ellipse": [132, 222, 152, 152], "style": "accent"},
        {"ellipse": [140, 230, 136, 136], "style": "line"},
        {"ellipse": [158, 248, 100, 100], "style": "line"},
        {"ellipse": [172, 262, 72, 72], "style": "fine"},
        {"path": "M 70 505 C 130 540 290 540 350 505", "style": "fine"},
        {"rect": [376, 217, 8, 3], "radius": 1, "style": "accent"},
        {"rect": [374, 242, 8, 3], "radius": 1, "style": "accent"},
        {"rect": [369, 268, 8, 3], "radius": 1, "style": "accent"}
      ],
      "keys": [
        {"key": "display1", "rect": [29, 144, 51, 20], "radius": 4, "text": "1", "textSize": 9},
        {"key": "display2", "rect": [85, 144, 52, 20], "radius": 4, "text": "2", "textSize": 9},
        {"key": "display3", "rect": [141, 144, 52, 20], "radius": 4, "text": "3", "textSize": 9},
        {"key": "display4", "rect": [248, 144, 44, 20], "radius": 4, "text": "4", "textSize": 9},
        {"key": "display5", "rect": [297, 144, 44, 20], "radius": 4, "text": "5", "textSize": 9},
        {"key": "display6", "rect": [345, 144, 45, 20], "radius": 4, "text": "6", "textSize": 9},
        {"key": "display7", "rect": [29, 169, 51, 20], "radius": 4, "text": "7", "textSize": 9},
        {"key": "display8", "rect": [85, 169, 52, 20], "radius": 4, "text": "8", "textSize": 9},
        {"key": "display9", "rect": [141, 169, 52, 20], "radius": 4, "text": "9", "textSize": 9},
        {"key": "display10", "rect": [248, 169, 44, 20], "radius": 4, "text": "10", "textSize": 9},
        {"key": "display11", "rect": [297, 169, 44, 20], "radius": 4, "text": "11", "textSize": 9},
        {"key": "display12", "rect": [345, 169, 45, 20], "radius": 4, "text": "12", "textSize": 9},
        {"key": "esc", "rect": [26, 213, 58, 23], "radius": 5, "text": "ESC"},
        {"key": "enter", "rect": [92, 207, 57, 21], "radius": 5, "text": "ENTER"},
        {"key": "tab", "rect": [28, 247, 68, 30], "radius": 5, "text": "TAB"},
        {"key": "shift", "rect": [32, 281, 20, 48], "radius": 5, "text": "SHIFT", "textSize": 7, "textRotation": -90},
        {"key": "ctrl", "rect": [59, 286, 50, 40], "radius": 5, "text": "CTRL"},
        {"key": "alt", "rect": [51, 333, 62, 36], "radius": 5, "text": "ALT"},
        {"key": "space", "rect": [56, 375, 63, 22], "radius": 5, "text": "SPACE"},
        {"key": "menu", "rect": [72, 411, 45, 16], "radius": 4, "text": "MENU", "textSize": 7},
        {"key": "delete", "rect": [271, 205, 56, 20], "radius": 5, "text": "DELETE"},
        {"key": "v1", "rect": [330, 211, 61, 20], "radius": 4, "text": "V1"},
        {"key": "v2", "rect": [328, 236, 61, 20], "radius": 4, "text": "V2"},
        {"key": "v3", "rect": [323, 262, 64, 20], "radius": 4, "text": "V3"},
        {"key": "roll", "rect": [309, 286, 35, 36], "radius": 7, "text": "ROLL", "textSize": 7},
        {"key": "topBottom", "rect": [350, 290, 35, 36], "radius": 7, "text": "T/B", "name": "Top / Bottom"},
        {"key": "lock", "rect": [333, 329, 28, 25], "radius": 6, "text": "LOCK", "textSize": 6},
        {
          "key": "frontBack",
          "rect": [310, 358, 32, 29],
          "radius": 7,
          "text": "F/BK",
          "textSize": 7,
          "name": "Front / Back"
        },
        {
          "key": "rightLeft",
          "rect": [352, 362, 32, 29],
          "radius": 7,
          "text": "R/L",
          "textSize": 7,
          "name": "Right / Left"
        },
        {"key": "iso", "rect": [302, 397, 62, 22], "radius": 5, "text": "ISO"},
        {"key": "fit", "rect": [306, 431, 44, 16], "radius": 4, "text": "FIT", "textSize": 7}
      ]
    }
  ],
  "translations": {"nl": {"key.esc.does": "Stuurt de toets naar de app vooraan.", "key.shift.does": "Doet nog niets."}}
}
```

## 3. The three devices in this format

**Driver table** (`OpenOrbitalCore/DeviceDrivers.swift`, plain data that the Kit and TDxDirect code agree with):

| Driver | Accepts | Provides | Notes |
|---|---|---|---|
| `tdx-enterprise` | `0x256F:0xC633`, page `0x0001` usage `0x0008` (a recipe may leave the interface out, never name another) | screen 640×150; lights `ring`, `lockKey`; Tools checks | Opens the device; the recipe's `input` says what the reports mean (stage D, part 1). |
| `tdx-cadmouse` | `0x256F:0xC654` | pointer, wheel, battery; Tools checks | |
| `tdx-receiver` | `0x256F:0xC652`, page `0xFF00` | battery | Writes nothing. Opens the device (seized with the bridge on); the recipe's `input` says what the reports mean (stage D, part 1). The recipe keeps `driver`: seizing stays core code. |

**SpaceMouse Enterprise.** The recipe is the example above.
- **Stored names kept:** `settingsKey` = `spaceMouseEnterprise`, and every key `id` = an `EnterpriseKeyID` raw
  value, in `allCases` order. Display keys carry `cell` = n, which is how blocks already store them
  (`Block.keys: [Int]`).
- **Stays core:** all of TDxDirect (USB interface 0 bulk OUT 0x01, 512-byte header, BGR565, brightness, LED output
  report 4, exclusive opening); `EnterpriseKeyTracker` until D; `PairDetector`; the lock behaviour; the SolidCraft
  views and 0.5 s long press (SolidCraft provider); the 3DxWare / Navlib mode (decision 4).
- **Cannot be expressed:** the PNG card picture (rasters are not allowed); the long press; the `does` text of V1–V3
  and Lock, which the core keeps (A3 replaces V1–V3 anyway).

**CadMouse Pro Wireless** (`openorbital.cadmouse-pro-wireless`):
- `settingsKey` `cadMouseProWireless`; `match` `0x256F` / `0xC654`; `driver` `tdx-cadmouse`; `has` =
  `{ "pointer": true, "wheel": true, "battery": true }`; no `input` (refused for pointer devices).
- Keys, in this order:
  - `left` and `right`: label "Left button" / "Right button", `assignable: false`.
  - `middle`: label "Middle button", default `builtin`.
  - `thumbBack`: label "Back thumb button (◀)", `key:cmd+[@front`.
  - `thumbForward`: label "Forward thumb button (▶)", `key:cmd+]@front`.
  - `radial`: label "Radial menu button", `key:ctrl+up@front`.
- Drawings `top` (400×690) and `side` (860×350), with the drawing `name`s "Middle button (wheel click)", "Back
  thumb button" and so on.
- **Stored names kept:** the four assignable ids equal `CadMouseButton` raw values
  (`device.cadMouseProWireless.button.<id>`). Users' stored values stay in `ButtonAction` text ("cmd+["); only the
  recipe's default uses the layout form. `LayoutStore.swift:49-55` already converts between the two.
- **Stays core:** the event tap and field-87 sender matching, the smoother, `eventButton` 2/3/4, the vendor interface
  (radial `0x20`, battery report 23), excluded apps, firmware lookup, the Smart Scrolling check.
- **Cannot be expressed:** button numbers (pointer devices are core by rule); "reserved while 3DxWare holds the
  mouse" (a run-time state).

**SpaceMouse Wireless through the Universal Receiver** (`openorbital.spacemouse-wireless`):
- `settingsKey` `spaceMouseWireless`; `match` `0x256F` / `0xC652`, `usagePage` `"0xFF00"` (measured); `driver`
  `tdx-receiver`; `has` = `{ "cap": { all six }, "battery": true }`.
- Keys: `left` with default `command:solidcraft.view.iso` and `right` with default `command:solidcraft.view.fit`
  (labels "Left button" / "Right button").
- `input`:
  - report 1, `minLength` 13, the same six axes as the Enterprise, `full` 350;
  - report 3, `minLength` 2, bits: `left` = byte 1 bit 0, `right` = byte 1 bit 1;
  - report 23, `minLength` 2, battery byte 1, max 100.
- Drawing `top`, 400×400.
- **Stored names kept:** `WirelessButton` raw values. Users keep their stored `view:<name>` text. The agreement test
  maps `view:x` ↔ `command:solidcraft.view.x`; those command ids exist in `SolidCraftBlocks.swift:40`.
- **Stays core:** exclusive opening only in own mode with the bridge on; `WirelessCapDriver` (bridge lines; "one
  press, one action, left wins"; views only while the bridge has a client).
- **Cannot be expressed:** a CadMouse on the same receiver (ruling 5).

## 4. Build plan for A2

Every step is one commit with the tests green and no behaviour change.

1. **Contract** (docs only). Add the "Kind `device`" table, the driver table and the tab rule to
   `docs/history/PLAN-open-platform.md`. Can run in parallel: `Schemas/recipe-device-1.schema.json` (A5).
2. **Model and validator** (Core):
   - `DeviceRecipe.swift`: `DeviceRecipe` with `Key`, `Screen`, `Input` (`Report`, `Axis`, `Bit`, `Code`,
     `Battery`), `Drawing`, `Shape`, and a pure `DrawingPath` tokenizer.
   - `DeviceDrivers.swift`.
   - `Recipe.swift`: next to `case app(AppRecipe)` (`:93`) add `case device(DeviceRecipe)`; give `ValidatedRecipe`
     (`:124`) a `device` accessor; widen `SensitivePoint` (`:105`) from "command" to "command or key".
   - `RecipeValidator.swift`: take `device` out of `laterKinds` at `:15` and branch at `:43`.
   - `RecipeRegistry.swift`: `devices`, `device(settingsKey:)`, `device(vendorID:productID:usagePage:usage:)`,
     uniqueness of `settingsKey` and `match`.
   - Tests in `DeviceRecipeTests.swift`: one per refusal rule (wildcard-like id, keyboard or mouse usage, `input` on
     a pointer device, driver/id mismatch, screen without a driver, `canHold` without a bit, duplicate cell or
     `shows`, bad path token, out-of-range number, unknown key in a drawing or pair, reserved `settingsKey` in a
     non-`openorbital.` recipe, duplicate match), plus a valid minimal recipe.
3. **The three recipe files** in `Resources/Recipes/`. Drawings written by a new `scripts/dev/lineart.py recipe`
   subcommand. Copies in `Tests/Fixtures/recipes/device-1/`.
   - **Agreement tests** in `DeviceRecipeAgreementTests.swift`:
     - Enterprise codes and bits vs `EnterpriseKey.init(code:)` / `report3Bit` / `allCodes`, and vs
       `docs/enterprise-keymap.json` (matched by code).
     - Keys vs `EnterpriseKeyID.allCases`: order, `label`, `isAssignable`, `isDisplayKey`/`cell`,
       `defaultShortcut`/`default`, `builtIn`/`does` for job `key`, `canStartPair`/`canHold`,
       `doesNothingAlone`/`modifier`.
     - `pairs` vs `SpecialActions.defaultPairs`.
     - The screen vs `ScreenLayout.cell(forKey:)` for 1…12, and vs `DeviceLayouts.keys(forSize:at:)` for every size
       and key.
     - Axes vs `docs/enterprise-motion.json`; Wireless vs `WirelessReport` on synthetic bytes, `WirelessButton.mask`
       and the defaults.
     - CadMouse ids, labels and defaults vs `CadMouseButton`.
     - Every drawing vs `DeviceLineArtData`.
     - Computed tabs vs today's three lists.
   - Add `deviceIdentifiersNeverChange`: the `settingsKey`s and all key ids.
   - Nothing reads the recipes yet.
4. **`DeviceKind` becomes a struct** (`DeviceKind.swift`) holding `settingsKey`:
   - `static let spaceMouseEnterprise`, `cadMouseProWireless`, `spaceMouseWireless`, `other`;
     `static func unknown3Dconnexion(productID:)`.
   - `init(vendorID:productID:)` asks `RecipeRegistry.current` (`RecipeRegistry.swift:14`) and falls back to
     unknown / other as today.
   - `displayName` and a new `recipe` come from the registry.
   - Existing `==`, `switch … case .x` (through `~=`) and `.settingsKey` call sites compile unchanged:
     `CadMouseController.swift:135`, `AppController.swift:71,113,122`, `InputProbe.swift:72,76`,
     `DevicePicture.swift:13-18` (already has `default`), `DeviceSettingsView.swift:44-46`, and the stored-key sites
     listed in §1.
   - Tests: `DeviceTests.swift:7-17` and `StoredKeysTests.swift:101` still pass. New: an empty registry (through the
     `@TaskLocal` `RecipeRegistry.override`, `RecipeRegistry.swift:11`) makes `0xC633` → `unknown3Dconnexion`.
5. **Drivers use `DeviceDrivers`** (can run in parallel with 4). `SpaceMouseWireless.swift:99-100`,
   `CadMouseController.swift:253-254`, `AppController.swift:95` and `CadMouseSettingsView.swift:32` read the
   constants. Add class properties `vendorID` / `productID` to `TDxDirectDevice.h` so a test can compare them to
   `tdx-enterprise`.
6. **Settings text from the recipe** (optional in A2; can run in parallel with 7):
   - `ActionText.swift:9-40` (label, `sideKeys`), `LayoutEditorView.swift:204-214`, `SpecialActionsView.swift:91`,
     the labels in `CadMouseSettingsView` and `WirelessSettingsView` read `DeviceRecipe.keys`, falling back to the
     raw id.
   - The device picker lists `RecipeRegistry.current.devices`. Sorted by name, that is today's order: CadMouse,
     Enterprise, Wireless.
   - Map old `ui.device` values to `settingsKey`.
   - Behaviour code (`StandaloneController`, `PairDetector`, `SolidCraftModule`, `EnterpriseKeyTracker`) keeps its
     enums.
7. **Drawings from the recipe** (can run in parallel with 6, after 3):
   - `LineArtDrawing.init(DeviceRecipe.Drawing)`; uses at `LayoutEditorView.swift:211`,
     `CadMouseSettingsView.swift:85, 88, 107, 122`, `WirelessSettingsView.swift:33, 36`.
   - Delete `DeviceLineArtData.swift`; `lineart.py` keeps only `svg`, now read from the recipe.
   - The step-3 drawing agreement test becomes a fixture test.
8. **Drivers start only for a switched-on device recipe** (ruling 8). Add `RecipeRegistry.devices(driver:)`.
   `AppController` (the LED controller, `AppController.swift:21`; the CadMouse controller) and `OwnRoute` (TDxDirect
   and the receiver) start a driver only when an enabled recipe names it. With all built-in recipes on, nothing
   changes. Tests: with each device recipe switched off, its driver does not start; the app runs with none.

**Deliberately left for stage D:**
- The generic report reader and run-time usage-page checks.
- `DeviceMonitor` watching every vendor in the registry.
- Tabs from `has` in the UI and a single settings view; removing the `EnterpriseKey` / `EnterpriseKeyID` /
  `WirelessReport` parsing.
- `1...12` becoming the cell count; the card picture from the drawing; "Add a Device…".
- Translations (stage C).
- Optional in A2: a pure decoder for `input`, used only by the step-3 agreement test, so D starts from tested code.

## Rulings (2026-12-13)

1. *(Measured 2026-12-16 from the IORegistry: one interface, page `0x0001` usage `0x0008`, no keyboard, mouse or pointer; the
   recipe names it now.)* The Enterprise recipe leaves `usagePage` and `usage` out for now. Before stage D, the maintainer measures them on
   the secondary device with `OpenOrbital --device-probe`, which logs page and usage per interface
   (`InputProbe.swift:229-230`). The same run answers whether the Enterprise has a keyboard interface.
2. Drawings are JSON shapes with path data (M, L, C, Z), not SVG text. This refines decision 1 of the plan. An SVG
   import comes with stage D's "Add a Device…".
3. A device recipe may name an app's commands in `default` and app behaviour in `does`. The command does not have to
   exist when the recipe loads.
4. In stage D, a device that has any keyboard, keypad or mouse interface is refused as a whole. If measurement (1)
   shows the Enterprise has such an interface, the rule becomes per interface instead.
5. A CadMouse on the Universal Receiver is not supported in version 1.
6. Drivers accept exact ids, and a duplicate match is refused: kept.
7. Ids are hex strings (`"0x256F"`).
8. Starting a driver only for a switched-on device recipe is part of A2's last step (step 8), because A4 is being
   built now without device recipes.

### Rulings after the schema was written (2026-12-13)

- Required in kind `device`, besides the header: `brand`, `settingsKey`, `match`. Everything else is optional.
- A drawing requires `id`, `width`, `height`, `outline`; a detail requires `style`; a drawing key requires `key`.
- All numbers are integers in version 1, in shapes and inside path text too (no `.` and no exponent). Allowing
  decimals later does not break a file.
- `default` and a pair's `run` never take a `provider` form.
- `default`, `does` and `modifier` on a key whose job is not `key` are refused, as `assignable: true` is.
- `radius` without `rect` is refused. An axis's `full` must fit its `size` and `signed`.
- A translation key must name a field that exists in the recipe.
- A device recipe has no app of its own, so a keystroke to **any** named app is a sensitive point; one to `front`
  is not. Also sensitive: "this recipe reads a device", and a driver name the app does not know.
- The fixture `Tests/Fixtures/recipes-waiting/device-1-sixkeys.openorbital-recipe` moves to
  `Tests/Fixtures/recipes/` in the commit that makes the validator read kind `device` (build step 2).

### Ruling for stage D (after the A6 final check, 2026-12-13)

- **The primary usage page of an interface is not enough.** Before the stage D reader opens an interface for a
  recipe, it parses the interface's HID report descriptor and refuses the interface when **any** collection in it is a
  keyboard, keypad, mouse, pointer, digitizer or touch collection (generic desktop 0x01 usages 0x01, 0x02, 0x06, 0x07;
  the keyboard page 0x07; the digitizer page 0x0D). A keyboard's consumer-control interface or a trackpad's vendor page
  would otherwise pass the `match` check.
- The `has.pointer` rule (a pointer or a wheel is read by a core driver, so a recipe has no `input`) applies to every
  recipe, not only to one that names a known driver: the reader refuses `input` on any interface whose descriptor
  shows a pointer or a wheel.

## Stage D foundation, built 2026-12-13

Branch `stageD/report-reader`. Pure code in `OpenOrbitalCore`; nothing opens, reads or writes a device, and no device
switched over to it yet. A test checks that the three files use no IOKit.

**`InputReportReader`** (`InputReportReader.swift`), made from a validated recipe with `input`. `read(_ bytes:)` takes one
input report with the report id as byte 0 and returns events: `keyDown` / `keyUp` (by key id), `axes` (the report's axes
in the recipe's order, scaled so `full` is ±350, `invert` applied, not clamped, rounded toward zero) and `battery`
(percent). The order within one report: the bits part's releases, then its presses (both in the `bits` list's order),
then the code part's release and press, then the axes, then the battery. It keeps which keys are held, which keys are
read from their bit, and the key each code part holds; `reset()` forgets all three and sends no releases. Its tables are
built from the recipe (a 256-entry report table, one 256-entry code table per code part); nothing grows with what a
device sends. The reader rules as built:
- A key with a bit and a code is read from its bit once **a bits report that carries its bit** has arrived (the
  stricter reading of "once a bits report has arrived"; the same for the built-in devices, which have one bits report).
- Bytes past the end of a bits report read as 0. A report shorter than `minLength`, or than its last axis, is ignored
  as a whole.
- A code part holds one key: a new value releases the key held before; the release value or a code the recipe does
  not know holds none; **the same code again is a release and a new press** (as `EnterpriseKeyTracker` does).
- A report too short for its code byte or its battery byte cannot pass the validator (`minLength` holds them); for a
  recipe built in code that part says nothing.
- A device without report ids: the recipe's only report has id 0 and the driver puts a 0 in front of each report, so
  byte numbers stay as the recipe counts them. A recipe built in code that mixes id 0 with other ids is refused.

**Agreement with today's code** (`InputReportReaderTests.swift`): the reader with the built-in recipes against
`EnterpriseKeyTracker` + `EnterpriseKey` (as `TDxDirectDevice.m` and `StandaloneController.handle` feed it) and against
`WirelessReport` (with the button mask compared as `WirelessCapDriver` does), report by report: every key by bit and by
code, all pairs of keys, presses by code before and after the first report 3, roll-over, the release report, all six
axes at 0, ±350 and the int16 limits, short reports, trailing bytes, unknown ids, the battery report, and 6,000 random
reports per device (fixed seeds). They agree event for event and in the same order. The differences found on the first run, and what was done
(all five accepted by the orchestrator, 2026-12-13):

1. **Order of several keys in one report 3.** The recipe listed `lock` before `fit`, so the reader gave Lock first when
   Fit and Lock arrived in one report, and the pair detector saw no Fit+Lock. *Done:* the Enterprise's `bits` list is in
   report-28 code order (menu, fit, topBottom, rightLeft, frontBack, roll, iso, display1–10, esc, alt, shift, ctrl, lock)
   in `Resources/Recipes/`, its frozen copy and the example above; the reader rules state the order. A test drives
   `PairDetector` with the reader's events: Shift+Lock and Fit+Lock in one report both lock the Mac. The Wireless (no
   pairs; left, which wins, listed first) and the six-key fixture (key1 before key2) were checked the same way.
2. **Unknown report-28 codes** give no event from the reader. Today they become a key change without a key, and
   `SolidCraftModule.keyEvent` takes such a release as the release of its pending view key. **Required step at the
   switch-over:** `SolidCraftModule` releases its pending view key only on the release of that key (match by key id,
   drop the `key == nil` case), with a test that a pending T/B view still fires on T/B's own release.
3. **The same code twice** is a release, then a new press: now in the reader rules.
4. **`full`** is 1–999,999,999 in the table, the schema, the guide and the validator (which reads no number of 10⁹ or
   more).
5. **Validator rules added:** report id 0 only as the single report; `minLength` must hold the code byte and the battery
   byte; and no part reads byte 0 (the report id, or the 0 in front for a device without ids). The reader keeps its own
   guards for a recipe built in code.

**`HIDDescriptor`** (`HIDDescriptor.swift`) parses a report descriptor: short items, long items (their meaning is
undefined in HID 1.11, so one is an error), global items with push and pop, local items with usage ranges (kept as
ranges, never expanded) and delimiters (all alternatives kept). Each end of a usage range is read on the page in force at its own item; ends
on different pages (by size or by a page change between them) are an error. It returns the collections (type, usage, depth,
parent), the input, output and feature reports with their length counted as a recipe counts it (1 + data bytes), and
every usage named. A short usage takes the page in force at the usage item and, when the page changes before the main
item, the page in force then too: parsers differ here, so both readings are checked. Errors, each with a stable code:
empty, longer than 16 KiB, truncated item, long item, reserved item or collection type, end without collection,
collection not closed, deeper than 32, more than 1,024 collections or 1,024 local usages, push deeper than 8, pop
without push, report id 0 or above 255, reports with and without ids, report size above 256 bits, count above 12,288 or
a report above 16 KiB, a usage page above 0xFFFF, a usage range with one end, backwards or across pages, an unbalanced
delimiter.

**`DeviceInterfaceCheck`** (`DeviceInterfaceCheck.swift`) answers `allowed(warnings:)` or `refused(reason)`, in this
order: an Apple device (USB vendor 0x05AC or Bluetooth company id 0x004C, on the device or in the recipe), a vendor
that is not the recipe's, an unreadable descriptor; then any usage in any collection or field, or any main item while
the page is in force (a field needs no usage item to be on a page), that is: a keyboard (0x01:0x06), keypad
(0x01:0x07), a key of the keyboard page (0x07), a mouse (0x01:0x02), a pointer (0x01:0x01), a wheel (0x01:0x38, or the
Consumer scroll usages 0x0C:0x0233–0x0238, AC Scroll Up to AC Pan), a digitizer (page 0x0D: pens, touch screens, touch
pads), a security key (FIDO page 0xF1D0), the Consumer Numeric Key Pad (0x0C:0x02), a telephony key pad (0x0B:0x06,
phone keys 0x0B:0xB0–0xBF), the Unicode page (0x10), the Braille Display page (0x41) or the Magnetic Stripe Reading
page (0x8E); then a primary usage that is no top-level collection of the descriptor, a recipe `usagePage` or `usage`
that differs from the interface's. Usages left before an End Collection or after the last main item are checked too; a
4-byte usage whose page part is 0 is read on the page in force (page 0 holds nothing). Zero bytes after a complete
descriptor are padding, as Linux reads them; nothing else may follow it. Warnings (not refusals): a recipe input report
the descriptor does not declare, and one that needs more bytes in the recipe (its `minLength`, or the last byte it reads + 1
when larger) than declared (needing fewer is fine, since 2026-12-16: see "Stage D, part 1"). Strict points to know: a consumer-control interface whose usage range covers the
scroll usages (many use 0x000–0x3FF) is refused as a wheel.

**Ruling (review, 2026-12-13): joysticks and gamepads are allowed.** Generic desktop Joystick (0x01:0x04) and Gamepad
(0x01:0x05) are neither keyboards nor pointers, and a 3D controller can present as one; a Pointer collection
(0x01:0x01) inside one is still refused. Tests: a gamepad without a Pointer collection is allowed, one with it refused.

**Axis range.** Every scaled axis is clamped to −32,768…32,767, a 16-bit integer's range, so no later conversion to
16 or 32 bits can trap. Not ±3,500: the SpaceMouse's raw int16 values (its `full` is 350, so raw and scaled are the
same) must pass unchanged for the byte-for-byte agreement, and nothing else in the app treats ±350 as a limit. With the
clamp, `full` needs no lower bound by size (a 4-byte field may carry small values), so the validator keeps 1–999,999,999.

**Apple over Bluetooth.** Over Bluetooth macOS gives Apple's HID devices the company id 0x004C as their vendor id; the
validator refuses a recipe naming 0x004C or 0x05AC (`apple-device`) and the check refuses both. That alone does not
close it: **the switch-over must also read the device's `VendorIDSource` (USB or Bluetooth) and its `Transport`, and
refuse an Apple device by them**, and the whole-device rule (ruling 4: any refused interface refuses the device) is
what finally closes it, because an Apple keyboard or trackpad always has a refused interface.

**Validator.** `has.pointer` and `has.wheel` now need a driver of the core's table that provides them; an unknown
driver name no longer counts (the last ruling: the rule applies to every recipe). Everything else that needs a driver
still counts as absent with an unknown name. `input` on a pointer device was refused already.

### What the next step needs

*(Done on 2026-12-16, see "Stage D, part 1" below; the receiver's measurement is still open.)*

1. **The measurement** (ruling 1), on the secondary device: `OpenOrbital --device-probe` for the Enterprise
   (`0x256F:0xC633`) and the Universal Receiver (`0x256F:0xC652`): each HID interface's `PrimaryUsagePage`,
   `PrimaryUsage` and its descriptor bytes. Extend the probe to log the descriptor (`ReportDescriptor`) as hex, then run
   `DeviceInterfaceCheck` on the logged bytes in a test before any switch-over. Questions it answers: the Enterprise's
   page and usage for its recipe; whether either device has a keyboard, mouse or pointer interface (ruling 4: the whole
   device is refused, so a receiver that also serves a CadMouse's pointer would be refused, and the rule must become
   per interface for it); whether a six-axis interface carries a pointer collection the check would refuse; and the
   declared report lengths (the warnings).
2. **Where the descriptor comes from:** `IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey)` (CFData), with
   `kIOHIDPrimaryUsagePageKey`, `kIOHIDPrimaryUsageKey` and `kIOHIDVendorIDKey`, read before `IOHIDDeviceOpen` /
   `IOHIDManagerOpen`. For ruling 4, every `IOHIDDevice` of the same physical device (vendor, product and
   `kIOHIDLocationIDKey`) is checked, not only the one that matches.
3. **Who calls the reader:** for the Enterprise, `TDxDirectDevice.m` `OnReport` (today it filters reports 28, 3 and 1
   by length) needs an unfiltered raw-report callback, and `OwnRoute.swift:207-216` feeds it to
   `StandaloneController.handle` (`StandaloneController.swift:481-488`), whose `EnterpriseKeyTracker` the reader replaces;
   key ids map back to `EnterpriseKeyID` by raw value, and `PairDetector` / `KeyChange` move from codes to key ids. For
   the Wireless, `SpaceMouseWirelessController.received` (`SpaceMouseWireless.swift:148-158`) gives the bytes to the
   reader instead of `WirelessReport`, and `WirelessCapDriver` takes key and axis events. The 3DxWare-mode Lock key
   (`TDxLEDControl.m:15`, code 27) stays as it is.
4. **At the switch-over:** the `SolidCraftModule` step of difference 2; keep the agreement tests until `EnterpriseKey`
   and `WirelessReport` are removed.

## Stage D, part 1: the input path runs from recipes (built 2026-12-16)

Branch `stageD/switch-over`. Nothing here was tried on a device; the tests use recorded and made-up bytes.

**Measured** (2026-12-16, read from the IORegistry with `ioreg`, no device opened;
`Tests/Fixtures/hid/spacemouse-enterprise.json`). The Enterprise has one HID interface, page `0x0001` usage `0x0008`
(Multi-axis Controller), over USB, with no keyboard, mouse, pointer or wheel part. So ruling 4 (the whole device is
refused) stays as it is. `DeviceInterfaceCheck` allows it. It declares input reports 1 (13 bytes with the id), 3 (5),
28 (13: **six** 16-bit key codes, of which the app has always read the first one's low byte) and 29 (2, not read).

**Both SpaceMouse devices read through their recipe.** `TDxDirectDevice.onReport` hands over every raw report;
`StandaloneController.handle(report:)` and `SpaceMouseWirelessController.received` read it with `InputReportReader`.
`KeyChange` and `PairDetector` work on key ids (`KeyPair`), `OwnModule.keyEvent` takes an `EnterpriseKeyID`. Opening,
seizing, releasing, the LEDs and the screen are unchanged. The old parsing (`EnterpriseKey`, `EnterpriseKeyTracker`,
`WirelessReport`) is now only in `Tests/OpenOrbitalKitTests/ReferenceInput.swift`, as the reference of the agreement
tests; the older controller tests feed the same events as raw reports through the recipe. One wanted difference
(difference 2): a report-28 code nobody knows is no key event any more, and a pending SolidCraft view key fires only on
its own release. The key log (`debugKeys`) names the key and no longer its code.

**The check before opening** (`DeviceCheck.swift`, pure; `HIDInterfaceReader` reads the IORegistry). `checkDevice`
takes every HID interface of one physical device (same vendor, product and location; an interface without a location
counts for each) and refuses the device when one of them is refused. New refusals: `transport` (only USB, Bluetooth and
BluetoothLowEnergy are read; what is built into a Mac or made by software is not) and `vendor-id-source`.

**The generic driver** (`AddedDevices.swift`, `LiveHIDInputs.swift`) serves every switched-on recipe with `input` that
names no core driver. It opens the checked interface by its registry id, shared; it has no call that writes or seizes
(a test reads its sources). It runs inside own mode. Keys: the user's layout for the device (`layout.<settingsKey>.…`,
per app and context), else the recipe's `default`; `pairs`; job `lock` is the Lock key and `showScreen` the V keys. The
cap goes to the modules as the Enterprise's does. Axes in two reports are joined. A device whose interfaces are still
arriving is opened one second after the last one; when a refused interface shows up later it is closed at once.

### Rulings made while building (reversible)

1. **Needing fewer bytes than declared is no warning.** The check's one warning on the measured descriptor was report 28
   (recipe 2 bytes, declared 13). The recipe's `minLength` is a minimum, so only needing *more* than declared is a
   disagreement. No refusal changed.
2. **A driver's page is the driver's alone.** With a known driver in either recipe, two recipes for one vendor and
   product must differ in `usagePage`; a different `usage` is not enough. `tdx-enterprise` accepts its measured interface
   or none named. So only the built-in recipes can drive a core driver, and the check for added recipes never has to
   guard one.
3. **The receiver's check is only logged** ("receiver check (logged only): …"), because its descriptors are not measured
   and it also serves mice. When a person has measured it, decide between the whole-device and a per-interface rule.
4. **A vendor id given by the Bluetooth SIG is refused.** A recipe names USB ids, and the same number is another maker
   there. Version 1 cannot say which it means; allowing it later needs a new field.
5. ~~An added device works only while own mode runs~~, so it needs the Enterprise. *(Replaced by "Stage D, part 2",
   ruling 1.)*
6. **An added device shares the Enterprise's SolidCraft axes, speed and tilt scrolling** until it has settings of its own.
7. **A core driver's device is never read by the generic driver**, whatever interface a recipe names.

### What the next builder (settings, drawing, "Add a Device…") uses

- **The gate.** `RecipeInbox.acceptsDeviceRecipes` is still `false`: no device recipe loads from a file, so the generic
  driver serves nothing in the app yet. Turn it on together with the review texts for a device.
- **State.** `OwnRoute.addedDevices` gives `AddedDeviceState` by `settingsKey` (`notConnected`, `refused(Refusal)`,
  `cannotOpen`, `listening`), `onAddedDevicesChanged` tells when it changes, `onAddedDeviceBattery` gives the battery.
  `AppController` must publish them through `SettingsLink` for the pane; nothing listens yet. `Refusal.code` is stable;
  the sentences for the user (through `tr()`) are still to write.
- **Keys.** Store what the user picks as a `Layout` with `device` = the recipe's `settingsKey` and the key ids in `keys`
  (`LayoutStore.save`), and post the settings change: the driver reads them again. Offer only `assignable` keys; "default"
  means the recipe's `defaultAction`. `SpecialActions` still knows only the Enterprise's keys, so an added device has just
  its recipe's `pairs`; stored pairs need `SpecialPair` on key ids.
- **Cap.** `BridgeAxes.load(from:kind:)` takes any `DeviceKind`; `SolidCraftModule` needs a mapper per device to use it.
- **Connected devices.** `DeviceMonitor` still watches 3Dconnexion only; for the device list it must watch the vendors in
  the registry.
- **Learning mode.** List candidates with `HIDInterfaceReader`, group them with `physicalDevices`, and show a raw report
  only from a device that `checkDevice` allows, for a draft recipe with the interface filled in. `LiveHIDInputs.listen`
  gives the raw reports; use no other way to open a device.

### For a person, on the devices

1. **Enterprise, own mode:** every key, the cap in SolidCraft, Shift+Lock and Fit+Lock, T/B, F/BK and R/L short and long,
   V1–V3, Lock with and without SolidCraft in front, tilt scrolling in Claude, lock and unlock the Mac, hand back.
2. **SpaceMouse Wireless:** cap, both buttons, battery; then look in the log for "receiver check (logged only)".
3. **Receiver and CadMouse, unmeasured:** plug in the receiver (with and without a CadMouse paired) and run
   `OpenOrbital --device-probe 10`; it prints each interface's descriptor as hex. Put the receiver's bytes in
   `Tests/Fixtures/hid/` and settle ruling 3.
4. **An added device:** any controller without a keyboard or pointer part, once the gate is on: keys, cap, unplugging while
   it is in use, and whether macOS asks for Input Monitoring.

## Stage D, part 2: devices on their own, the settings, "Add a Device…"

Branch `stageD/devices-ui`, from 2026-12-16. Nothing here was tried on a device.

### Rulings

1. **An added device works in every mode, also without the Enterprise and without 3DxWare** (`AddedDevicesController`). One
   driver listens for as long as the app runs. Its keys and cap go to own mode's controller while own mode runs, and
   otherwise to a controller without a screen (`drawsScreen` false): nothing is drawn, V1–V3 and "show a screen" do
   nothing, Claude's chats and usage are not read. That controller exists only while an added device is listened to, so the
   app does nothing new for a user without one.
   - *Own mode, the hand-back and the seize rules are unchanged.* `OwnRoute` only tells who its controller is
     (`onController`): before a run starts anything, and as the last step of `stop`, after the device is closed. The mode
     controller knows nothing of added devices, and "hand back to 3DxWare" does nothing for them without own mode: nothing
     was taken.
   - *Listen-only as before:* shared, never seized, never written.
   - *The bridge without own mode* runs only while an added device **with a cap** is listened to, the bridge setting is on
     and SolidCraft's recipe is on. It claims that device's own name (plain letters, digits, spaces, "-_."), so SolidCraft
     goes on reading the Enterprise through 3DxWare (made stricter after the review, ruling 9). The rule "the bridge only while the Enterprise is held" is about the
     Enterprise's cap and stays true for it. A bridge that finds the port just let go tries again (10 times, half a second).
   - *Focus:* without own mode an added device follows the app in front; the Lock key locks it into an app. The
     Enterprise's focus settings count only in own mode.
   - *Stops:* on quit every device is let go first, before the hand-back; at sleep they are let go until the Mac wakes;
     while the Mac is locked they are read (so no key stays "held") and nothing gets through; whatever was half done (a
     held first key, the cap's last push) is dropped at lock, unlock and every change of mode.
2. **Every watch begins with the wait.** A device may be arriving when the app starts or when a recipe is added, so nothing
   is opened before its interfaces were quiet for a second; what is open already stays open.
3. **Bluetooth needs a stated vendor source.** Over USB macOS gives none and the id is a USB one; over Bluetooth only source
   2 (USB-IF) is read.
4. **Stored settings of an added device** (new names, added on purpose to `StoredKeys` and the backup rules; `<dk>` is never
   a built-in device, so no name has two meanings): `device.<dk>.pair.<first>.<second>` (an action's text, `none` for a pair
   of the recipe that is off), `device.<dk>.bridgeSpeed`, `device.<dk>.scrollInverted` (absent: the app's scroll
   direction). Its axes and its keys use the names every device has (`device.<dk>.bridgeAxes`, `layout.<dk>.…`).
   `DevicePairs` and `CapSettings` read and write all devices through one type; the Enterprise's and the SpaceMouse
   Wireless's stored names are unchanged. Each added cap has its own axes, speed and clock in the bridge (this replaces
   part 1's ruling 6). A pair stored for a key the recipe no longer has stays stored and does nothing.
5. **What the app publishes** (`status.*`, never backed up): `status.addedDevices` (settings key → "listening",
   "cannotOpen", "notConnected" or "refused:<code>"), `status.addedDeviceBatteries` and `…BatteryDates`. Connected devices
   are those of every recipe (`DeviceMonitor.follow`: 3Dconnexion's whole vendor, the exact ids of the others); a recipe
   whose interface is not there does not count as connected.
6. **One settings page for every device.** `DevicePage` (pure) says which tabs, rows and checks a device gets, from its
   recipe and its driver; `DevicePages.swift` draws them. The three per-model views are gone. The built-in devices' pages
   were compared picture by picture with the old ones: the same. An added device has About, what went wrong (one sentence
   per refusal, `DeviceReason`), its switch, Special (if a key can be held), Cap and Buttons. Its Buttons tab is the
   Enterprise's Keys tab: per app, on the recipe's drawing; keys no drawing shows are a list. The card shows the drawing
   when the app has no picture of its own. Tabs are kept under `ui.tab.<settingsKey>`; the first three devices keep their
   old names.
7. **Device recipes from a file are open** (`RecipeInbox.acceptsDeviceRecipes` is true; false refuses them again
   everywhere). They go the way of every recipe: the validator, the sheet, the approval, the folder, a backup, the General
   page. A recipe for a built-in device, or one that names its driver, is set aside beside the built-in one. No tombstone
   is kept for a removed device recipe: no key names it, and its settings stay stored for when it comes back. The sheet
   says whether the device is connected and what it calls itself; whether the connected device may be read is checked
   when it is opened, and its page says why not.
8. **"Add a Device…"** (`AddDeviceModel`, `LearningSession`, `LearningCheck`, `AddDeviceWindow`; texts and frames AD01–AD20
   from the design notes). Rulings made while building, all reversible:
   - *The device's own actions pause because nothing of the app reads it.* A device a built-in recipe or driver reads
     ("supported") or one the user added ("added") is refused in step 1 and again in the check right before opening. So no
     driver of the app acts on the device while it is taught; other software can (it is opened shared).
   - *The whole `settings.addDevice.` area is guarded* (`GuardedTexts`): what the window promises before it listens, its
     warnings and the reasons a device is refused come only from a shipped language. `review.arrival.addDevice` already was
     (`review.`). `choose.ownScreenNote` is dropped: an added device works in every mode (ruling 1).
   - *Numbers in one place:* `LearningRules` (10 minutes, "more time" from 2 minutes left, "nothing heard" after 15 s, whether
     Input Monitoring is asked before opening or only reported when opening fails, at most 20,000 cap reports kept).
   - *One interface is listened to:* a multi-axis controller's first, else a vendor page's, else the first with input reports.
     A recipe has one byte of key codes per report, so a code in a second byte of the same report is not added
     (`TaughtDevice.accepts`).
   - *Names from the device* are shown with `RecipeText.quote` (the app's curly quotes in every language), at most 40
     characters. Default key names are "Key n" in the language in use and are stored as typed.
   - *Native controls:* a radio group, a segmented control, system buttons, an `NSAlert` sheet for AD20 (Return and Escape
     keep going). The list of step 1 is read again every 2 s while it shows (the IORegistry only).
   - *Drawing:* a key from "Not placed yet" goes back by a click (to the first free place); dragging is on the drawing only.
     The cap bars run from the middle to the right as far as the movement is made.
   - *Not built here:* stage E's `watch_device` (it can use `LearningSession`: reports with their time, the end, the time
     left).
9. **After the review of 2026-12-16** (each with a test, all reversible):
   - *Nothing acts on a device while it is taught, also when that changes during the lesson.* The whole check runs again
     whenever a HID device comes or goes; `tick` asks only whether a recipe now reads the device (the descriptor can't
     change while the device stays, and reading the IORegistry ten times a second would cost too much). Either ends the
     lesson (`End.refused`; the window says why and keeps what was taught). The other side: `AddedDeviceDriver` opens
     nothing of a device with the ids of one being taught (`refused:being-taught`) and tries again when the lesson ends
     (`LearningSession.didChange`).
   - *Choosing another device* forgets the keys, the cap, the reports kept and the drawing of the one before. Choosing the
     same device again keeps them.
   - *The name being typed lives in the model* (`draft`) and is kept before the model handles anything else: the next key,
     Continue, Go Back, a click on another name. Undo drops it and takes back the last change (with a new key's field open:
     that key). A click on a name in the list opens a field in its row.
   - *At most `RecipeValidator.maxKeys` (128) keys*; the next one shows "No more keys fit" until a key is removed.
   - *Bounded work at Start:* `CapTeacher` and `LearningDecoder` look only at values that start in bytes 1–63, at most
     4,096 places of fields, and `CapTeacher` keeps at most 64 numbers. A hostile descriptor parsed within the parser's own
     limits took 2.8 s on the main thread before.
   - *3Dconnexion's devices* (vendor 0x256F, and Logitech's 0x046D products 0xC600–0xC6FF, its older 3D mice) that no
     recipe of the app reads may be taught. An added recipe for one is left alone while 3DconnexionHelper runs
     (`refused:3dxware-running`, said on its page and in step 2); the app never quits or starts the helper for it. Whether
     the helper runs is read as `LiveDriverHelper` reads it, again when it starts or quits.
   - *SolidCraft gets a movement once.* The bridge without own mode fixes its claim when it opens: the product name of the
     first listened device with a cap, only when that name goes into the hello unchanged (not empty, plain, at most 60
     characters; else SolidCraft's own reader would not recognise it and read it too, so such a device's cap is not
     bridged). SolidCraft leaves alone every device whose name *contains* the claimed one, ignoring case (read in its
     `Claim::claims`, 2026-12-16), so the caps of exactly those devices go through the bridge (`ClaimedBridge`); any other
     cap device is left to SolidCraft's own reader. The setting for the port turns this bridge off too. When the claimed devices go, the bridge opens again with the next claim. Own mode's
     bridge is not involved (the added devices' bridge stops when own mode starts, ruling 1).
   - *"Add a Device…" also beside the device list* at the top of every settings page, besides the General page's button.

