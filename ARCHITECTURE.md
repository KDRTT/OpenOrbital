# Architecture

This is a map of the code for a contributor who has not seen it before. Read `CLAUDE.md` for the rules and
`CONTRIBUTING.md` for how to build, test and send a change. The recipe formats are described in `docs/recipes/`.

Open Orbital is a macOS menu-bar app. It puts screens and actions on a 3Dconnexion SpaceMouse with a display. It is
built and tested on the SpaceMouse Enterprise and the SpaceMouse Wireless. Open Orbital is not affiliated with Anthropic, 3Dconnexion or Apple.

## 1. Targets and their jobs

All targets are in `Package.swift`. Swift 6, macOS 13 or later.

| Target (product) | What it owns | May depend on |
|---|---|---|
| `TDxNavlib` | Objective-C++ bridge to 3Dconnexion's Navlib (`TDxNavlibSession`). The only code that includes 3Dconnexion headers. Weak-links `3DconnexionNavlib`. With `OPENORBITAL_NO_NAVLIB=1` it builds as a stub that never opens a session (CI). | Cocoa |
| `TDxDirect` | Direct device access for own mode (`TDxDirectDevice`, `TDxLEDControl`): the screen over IOUSBHost, keys and cap over IOKit HID. No libusb. | IOKit, IOUSBHost, zlib |
| `OpenOrbitalCore` | Plain data and rules, no device access: settings, `DeviceKind`, layouts, recipes (`RecipeValidator`, `RecipeRegistry`, `DeviceRecipe`, `InputReportReader`), `DeviceDrivers`, backups, the `tr()` text lookup. | No target; Foundation, CoreGraphics, CryptoKit |
| `OpenOrbitalDrawing` | AppKit drawing shared by the device and the settings: the Lucide icon set (`IconLibrary`, `IconArtist`) and built blocks (`BlockArtist`). | Core |
| `OpenOrbitalProviders` | The default screens of the built-in providers as data (`ProviderScreens`), so the settings and the device show the same screen. | Core |
| `OpenOrbitalBridge` | The local Unix socket: listener, connections, line framing, limits, rate limiter, and the peer's code signature (`PeerCheck`). Used by the MCP bridge and the motion stream. | Foundation and Security only (no target) |
| `OpenOrbitalKit` | All app logic: both routes, `ModeController`, `StandaloneController` and its modules, `ScreenRenderer`, added devices, the SolidCraft bridge (`NavBridge`), the motion stream (`Stream/`), the app's side of MCP (`MCPHost/`), setup checks. | Core, Drawing, Providers, Bridge, TDxNavlib, TDxDirect |
| `OpenOrbitalSettingsUI` | The SwiftUI settings screens and device drawings. Used by the settings window and by the pane. | Core, Drawing, Providers (not Kit) |
| `OpenOrbitalPane` (dynamic library) | The System Settings pane (`NSPreferencePane`). UI only: it never touches a device. `scripts/build.sh` wraps it into `OpenOrbital.prefPane`. | SettingsUI |
| `OpenOrbital` (executable) | The app: `main.swift`, `AppController`, menu bar, windows, command-line options such as `--validate-recipe`. | Kit, SettingsUI, Providers, Bridge |
| `OpenOrbitalMCP` | The MCP server: tools, resources, prompts, the stdio loop, the offline validator. No AppKit, no device code, no third-party code. | Core, Bridge |
| `OpenOrbitalMCPHelper` (`openorbital-mcp`) | The helper executable an AI client starts over stdio. `scripts/build.sh` puts it in `OpenOrbital.app/Contents/Helpers`. | MCP |
| `OpenOrbitalBridgeTests` | Socket, framing and peer-check tests. | Bridge |
| `OpenOrbitalMCPTests` | MCP contract and tool tests. `MCPPackageTests` pins the helper's dependencies. | MCP, Core, Drawing |
| `OpenOrbitalKitTests` | Everything else, including the safety tests and the real helper over pipes (`MCPHelperProcessTests`). | Kit, Core, Drawing, SettingsUI, Providers, Bridge |

The pane cannot link the Kit. That is why settings logic that the pane needs lives in Core, Drawing or Providers.

Folders that are not Swift targets:

| Folder | What |
|---|---|
| `Schemas/` | JSON Schemas of the file formats: app recipe (versions 1 and 2), device, icons, language, layout (versions 1 and 2), backup. |
| `Recipes/community/` | Reviewed recipes from contributors. Not part of the app; users add them by hand. See its `README.md`. |
| `Resources/Recipes/`, `Resources/Languages/` | The recipes and translations that ship inside the app (ids start with `openorbital.`). Only the maintainer changes these. `en.core.openorbital-recipe` is generated. |
| `Languages/` | Translator material: `context/core.json` (generated, then filled in by people), `<tag>/glossary.md`, and the language gates' allow lists (`not-converted.json`, `logic-on-text.json`). |
| `Resources/` | `Info.plist`, `Pane-Info.plist`, entitlements, app icon, device pictures (our own drawings), `lucide-icons.json` and its licence. |
| `Demos/` | `Excavator`: a separate Swift package that is a motion-stream client. It does not depend on the main package. |
| `scripts/` | `build.sh`, `test.sh`, `run.sh`, `install.sh`, `make-dmg.sh`, `make-icon.sh`, `toolchain.sh`, `navlib-kind.sh`, git hook install, Claude Code hook and status line scripts. `ci/` holds the recipe check of pull requests. `dev/` holds developer-only tools that the app never calls. |
| `.github/` | `workflows/tests.yml` (tests, packaging smoke test, demos), `workflows/recipes.yml` (validates changed recipe files), issue and pull request templates. |

## 2. The two modes

The app runs one route at a time. Both conform to `Route` (`Sources/OpenOrbitalKit/Route.swift`).

- **Own screen mode** (`AppMode.own`): `OwnRoute` opens the Enterprise with `TDxDirectDevice` and hands it to a
  `StandaloneController`, which draws the 640x150 screen and reads keys and cap. Before that, the mode controller quits
  `3DconnexionHelper` (`LiveDriverHelper.releaseDevice`). Every way out starts it again.
- **3DxWare mode** (`AppMode.official`): `OfficialRoute` runs a `HelperController`. While the target app (Claude,
  `HelperConfiguration.targetBundleID`) is in front, it opens a Navlib session (`TDxNavlibSession`), publishes the
  command set and takes the device. When the app goes to the back, it closes the session. It holds nothing while the
  Claude recipe or the Enterprise recipe is off (`OfficialRoute.wanted`).

`ModeController` (`Sources/OpenOrbitalKit/ModeController.swift`) is the only thing that switches. `AppController`
creates it and calls `start`, `switchTo` and `shutdown`. If own mode cannot start, or fails later (device unplugged,
30 failed screen writes, the Enterprise recipe switched off, key 12 asks for a hand-back), it falls back to 3DxWare mode.

## 3. Threading rules

**The main actor owns the state.** `ModeController`, `Route`, `OwnRoute`, `OfficialRoute`, `HelperController`,
`StandaloneController` and its modules (`OwnModule`), `StreamService`, `StreamHub`, `NavBridgeServer` and the added
devices are `@MainActor`.

**Device input arrives on the main run loop.** This is on purpose: the handlers are short. The HID callbacks are
scheduled on `CFRunLoopGetMain()` in `TDxDirectDevice.m`, `TDxLEDControl.m`, `CadMouseController`,
`SpaceMouseWireless` and `LiveHIDInputs`. The Swift side enters the actor with `MainActor.assumeIsolated`. Navlib
callbacks in `TDxNavlibSession.mm` hop to the main queue with `dispatch_async(dispatch_get_main_queue(), ...)`.
Keep this work small; a busy main thread holds back every scroll event on the Mac.

**Slow work runs on a background queue, with a time limit when it waits on another app:**

| Work | Where | Limit |
|---|---|---|
| USB screen writes (60 to 80 ms a frame) | `DirectDeviceAdapter`, queue `OpenOrbital.display` (`OwnRoute.swift`). Only the newest waiting frame is written. | 30 failures in a row end own mode |
| Apple Music over `osascript` | `AppleMusicPlayer`, queue `com.kdrtt.openorbital.music` | 4 s per script |
| Claude voice (Accessibility) | `ClaudeVoiceControl`, queue `com.kdrtt.openorbital.claude-voice` | `AXUIElementSetMessagingTimeout` 0.5 s |
| An app's menus (Accessibility) | `MenuReader.read` (async) | 2 s messaging timeout |
| Claude chats and usage | `DesktopSessionSource`, `UsageSource` queues `claude-sessions`, `claude-usage` | |
| System actions | `MacActions`, queue `OpenOrbital.macActions` | |
| Recipe folders | `RecipeFolderWatcher` queues `recipes.watch`, `recipes.load` | |
| Backups | `BackupService`, queue `com.kdrtt.openorbital.backup` | |
| Unix sockets | `LocalSocketListener` (queues `listener`, `listener.check` for the signature check), one queue per `LocalSocketConnection` | line, unsent-bytes and hello limits |
| MCP answers in the app | `HostServices.offMain`, queue `com.kdrtt.openorbital.assistants` | rate limits in `BridgeServer` |
| MCP helper | `StdioLoop`, concurrent queue `com.kdrtt.openorbital.mcp.calls`, at most 8 calls waiting | |

The SolidCraft bridge (`NavBridgeServer`, TCP on 127.0.0.1 port 8765) runs its `NWListener` and connections on the main
queue; its user lookup runs off the main thread.

**How results come back.** Two patterns, both in the code today:

1. Push: `DispatchQueue.main.async { MainActor.assumeIsolated { ... } }` (screen write failures, socket lines to
   `StreamHub`, a removed device).
2. Pull: the background side keeps its latest result behind an `NSLock`; the main actor reads it on its next tick
   (`AppleMusicPlayer.nowPlaying` on each redraw check, `DesktopSessionSource.latest`).

Never call another app synchronously from the main actor. Tests check that scans and walks run off the main thread
(for example `StageBScreensTests`, `SessionTests`, `NavBridgeServerTests`, `BackupImportTests`).

## 4. Data flow

### (a) From a key or the cap to the screen (own mode)

1. `TDxDirectDevice` gets a raw HID input report on the main run loop and calls `onReport`.
2. `StandaloneController.handle(report:)` decodes it with `InputReportReader` (Core), built from the Enterprise's
   device recipe (the recipe in use that names the driver `tdx-enterprise`). Out come key-down, key-up and axes events.
3. Keys go through `PairDetector` (two-key combinations), then `keyChanged`:
   side keys look up their action with `LayoutResolver` (layouts, the app in front, its modes);
   modules get `keyEvent`; display keys find their block in the current screen layout (`act(onKey:)`).
4. The cap goes to `capMoved`: each module's `motion` first (SolidCraft's bridge), then the motion stream
   (`StreamHub.motion`), then tilt-to-scroll (`ScrollSmoother`, `hooks.scroll`).
5. `perform(Action)` runs the action: `.command(id)` goes to the module whose `run(command:)` takes it; a keystroke goes
   to a process through `KeystrokeSender`; media keys, `open:` and the rest through `StandaloneController.Hooks`.
   `LayoutValidator.isRunnable` is checked first.
6. A 50 ms timer calls `redrawIfNeeded`. Modules update `ScreenState` in `beforeRedraw`. If the state differs from the
   last frame drawn, `ScreenRenderer.renderFrame` draws it and `PixelFormat` packs it to 16-bit pixels.
7. `DirectDeviceAdapter.write(frame:)` queues the frame; `TDxDirectDevice.writeFrame` sends it on USB interface 0,
   bulk OUT endpoint 0x01.

### (b) From the cap to a motion-stream client

Spec: `docs/motion-stream.md`. Design: `docs/DESIGN-motion-stream.md`.

1. In own mode, `OwnRoute.start` starts `StreamService`. It listens on
   `~/Library/Application Support/OpenOrbital/motion.sock` through `LocalSocketListener`.
2. On connect, the listener reads the peer's credentials and code signature (`PeerCredentials`, read into a
   `StreamProgram`) off the main thread. Lines from the client are framed by the connection's queue and handed to
   `StreamHub` on the main queue.
3. A client must say hello within 2 seconds. The hub grants what the program's approved app recipe allows. A program
   without a recipe is asked about once (`StreamQuestion`) and gets movement only.
4. `StandaloneController.capMoved` calls `StreamHub.motion(report, from: kind)`. The hub decides who receives it (the
   app in front, or one the user allowed in the background) and writes JSON lines to the connection.
5. A 10 ms timer (`StreamService.tick`) runs while needed: rate limiting, rest after silence, keep-alive. Clients that
   do not read are closed. Clients fill their recipe's live blocks; the renderer shows them (`LiveBlockText`).

SolidCraft can use the same socket with the private `navigation` profile, or the older TCP port 8765 (`NavBridgeLinks`
picks one so a view never moves twice).

### (c) The MCP helper and the app

Guide: `docs/recipes/mcp.md`. Design (history): `docs/history/DESIGN-mcp.md`.

1. An AI client starts `openorbital-mcp` and speaks JSON-RPC over stdio (`StdioLoop`, `MCPServer`).
2. Offline tools (`get_status`, `get_recipe_format`, `validate_recipe`, `search_icons`) answer inside the helper, from
   the bundled schemas and guides and the Core validator.
3. Other tools ask the app through `BridgeClient` (the `AppLink` protocol) on the Unix socket `app.sock`
   (`MCPPaths.socketCandidates`: under `~/Library/Application Support/OpenOrbital/MCP`, else a temporary folder).
4. The app serves that socket (`BridgeServer`, started by `AssistantHost`) only while Settings, General, "Let AI
   assistants help" is on. It accepts only its own signed helper (`PeerCheck.policyForHelpers`), applies rate limits,
   and passes a closed list of operations (`BridgeOp`) to `HostServices`.
5. `HostServices` reads, never writes. Text from outside is wrapped as `{"untrusted": ...}`. A proposal waits in
   `ProposalQueue` until the user approves it on the review sheet.

## 5. Safety invariants

Keep these. Each change near them needs a test.

| Rule | Where it lives | Guarded by |
|---|---|---|
| Every exit path of own mode starts `3DconnexionHelper` again and checks that it runs. A crash is covered by a flag file and a watchdog. | `ModeController.shutdown`, `fallBackFromOwn`, `HandBackGuard` / `LiveHandBackGuard`; signals in `main.swift`; `applicationShouldTerminate` | `ModeControllerTests` (for example `shutdownFromOwnModeRestartsTheDriverHelper`, `quittingDuringASwitchToOwnModeStillHandsBack`, `aLaunchAfterACrashStartsTheHelperAgain`, the watchdog tests) |
| Never claim USB interface 1. Never reset or re-enumerate the device. | `TDxDirectDevice.m` opens interface 0 only | `DeviceSafetyTests.aFailedWriteSendsNothingToTheDevice` (no clear-stall, reset or re-enumerate). Interface 1 has no test; it is a code comment and review rule. |
| Seize a HID device only in own mode with the navigation bridge on; release it on every exit path. | `OwnRoute.start` reads `settings.navBridge`; `TDxDirectDevice` and `SpaceMouseWireless` | `DeviceSafetyTests.onlyTheTwoOwnModeDriversMaySeizeADevice`, `aRefusedSeizeKeepsTheBridgeOffAndSaysWhy`, receiver tests |
| Navlib only on the 3DxWare route. Release means `NlClose`, not `focus = false`. Never bundle 3Dconnexion frameworks; weak-link and check `isAvailable`. | `TDxNavlibSession.mm`, `HelperController`, `OfficialRoute.stop` | `ModeControllerTests.theEnterpriseRecipeOffClosesTheSessionAfterReleasingTheLock`; `NavlibKindTests` (a stub build only on purpose) |
| Never write 3DxWare's files (`com.3dconnexion.mappingsV2.plist`, `~/Library/Preferences/3Dconnexion/`). | `scripts/dev/assign-keys.py` is a developer tool only | No test; review rule |
| Never block the main thread on another app. | Section 3 | The off-main tests named in section 3 |
| Stable identifiers: command ids, `claude.set`, recipe ids, block kinds. | `ClaudeCommands`, recipes | `ClaudeCommandTests.releasedIdentifiersNeverChange`, `ReleasedFixturesTests`, `MCPContractTests` |

## 6. Extension points

| Contribution | What you edit | Read first |
|---|---|---|
| Device recipe | A new `.openorbital-recipe` file in `Recipes/community/devices/`. No code. A screen, lights, pointer or wheel need a built-in driver. | `docs/recipes/device.md`, `docs/history/DESIGN-device-recipe.md` |
| App recipe | A file in `Recipes/community/apps/`. Commands with `run` actions need no code. Version 2 adds motion-stream keys and live blocks. | `docs/recipes/app.md`, `docs/motion-stream.md` |
| Icon set | A file in `Recipes/community/icons/`. | `docs/recipes/icons.md` |
| Language | A file in `Recipes/community/languages/`, plus `Languages/<tag>/glossary.md` for a shipped language. | `docs/recipes/language.md`, `docs/history/DESIGN-languages.md` |
| Screen file | A `.openorbital-layout` in `Recipes/community/layouts/`. | `docs/recipes/screen.md` |
| Built-in command | Claude: `ClaudeCommands` (`ClaudeCommand.swift`), `HelperConfiguration`, `Resources/Recipes/openorbital.claude.openorbital-recipe`, and `releasedIdentifiersNeverChange` on purpose. Music: its recipe, `MusicModule.run`, `ProviderScreens.musicCommands`, the tile look in `ScreenRenderer`. `CatalogTests` keeps recipe and code equal. | `docs/history/PLAN-app-layouts.md` |
| Block type | A provider block: its kind in the recipe's `blocks`, drawn in `ScreenRenderer`. A built-block option: `BuiltBlock` (Core), `BlockArtist` (Drawing), `BlockEditorView` (SettingsUI), `Schemas/layout-*.schema.json`. | `docs/recipes/screen.md`, `docs/history/PLAN-app-layouts.md` |
| Device driver in code | `DeviceDrivers` (Core: name and accepted ids), a controller in Kit (like `CadMouseController` or `SpaceMouseWireless`), its start in `OwnRoute` or `AppController` via `DriverSwitch`, `StatusMenu` quick switches, `DeviceKind`. Obey section 5. | `docs/history/PLAN-multi-device.md`, `docs/history/DESIGN-device-recipe.md` |
| Live provider | See below. Consider first whether a version 2 app recipe plus a stream client is enough: live blocks without code in the app. | `docs/history/PLAN-open-platform.md` |

**A new live provider** (a built-in data source on the screen, like Music). Modelled on how `music` is wired, it
touches **12 places**. Places 1 to 4, 7, 8 and 12 are always needed; the others depend on what it shows.

1. `Sources/OpenOrbitalKit/ClaudeProvider.swift`: a case in `BuiltInProvider`.
2. `Sources/OpenOrbitalCore/RecipeValidator.swift`: the name in `builtInProviders` (a test keeps it equal to 1).
3. `Sources/OpenOrbitalKit/<Name>Module.swift`: a class that conforms to `OwnModule`, plus its data source (like
   `MediaPlayer.swift`), off the main thread with a time limit.
4. `Sources/OpenOrbitalKit/StandaloneController+BuiltIn.swift`: a case in `makeModule`.
5. `Sources/OpenOrbitalKit/ScreenRenderer.swift`: a field on `ScreenState` and a `case` for its block kind (and tile
   looks if the renderer draws its commands).
6. `Sources/OpenOrbitalProviders/ProviderScreens.swift`: its default screen in `screen(for:)`, if it has one.
7. `Sources/OpenOrbitalKit/StatusMenu.swift`: `quickSwitches` switches over every provider (the compiler asks).
8. `Resources/Recipes/openorbital.<name>.openorbital-recipe`: the recipe that names the provider, its commands
   (`"run": "provider"`), blocks and screen.
9. Shown texts: `tr("key", "English")` in the code, then `scripts/dev/strings-export.py` regenerates
   `Resources/Languages/en.core.openorbital-recipe` and `Languages/context/core.json`; Dutch in
   `Resources/Languages/nl.core.openorbital-recipe` and `nl.openorbital.<name>.openorbital-recipe`.
10. `Resources/Info.plist`: a privacy usage text if it needs a new permission (Music uses
    `NSAppleEventsUsageDescription`, which names Music today).
11. `Sources/OpenOrbitalKit/MCPHost/ScreenPreview.swift` (`ownLook`) and `Sources/OpenOrbitalKit/ScreenSamples.swift`
    if previews and the screen fingerprints should show it.
12. Tests: `CatalogTests` (recipe equals code, every block kind is drawn), `RecipeTests`, `RecipeModuleTests`,
    `ScreenFixtureTests` (new fingerprints), and the module's own tests.

## 7. Tests and gates

`scripts/test.sh` must be green before every commit. It:

1. Builds the tests, and in a debug run also `openorbital-mcp` (the 8 `MCPHelperProcessTests` need it; it fails if it
   is missing).
2. Runs the three test targets one at a time, each in its own process, with `OPENORBITAL_LANGUAGE=en`:
   `OpenOrbitalBridgeTests`, `OpenOrbitalMCPTests` (with `--no-parallel`), `OpenOrbitalKitTests`.
3. Runs the language gates: `scripts/dev/strings-inventory.py` fails on a shown text outside `tr()` and on logic that
   reads shown text (the allow lists in `Languages/` may only shrink).
4. Runs `scripts/dev/strings-export.py --check`: the English table and the context file must match the code.
5. Runs `scripts/dev/language-check.py` for every `Languages/<tag>/glossary.md`.

The gates' own Python tests in `scripts/dev/tests/` run first. `scripts/test.sh --release` runs the tests in the release
configuration before a release.

Without the 3DxWare driver, set `OPENORBITAL_NO_NAVLIB=1` (CI does). Without it, a Mac without the driver fails to
build, on purpose, and `scripts/build.sh` refuses a stub.

**Pre-commit hook.** Install it once per clone with `scripts/install-git-hooks.sh` (it sets `core.hooksPath` to
`scripts/git-hooks`). `scripts/git-hooks/pre-commit` lets commits through at once that touch no code, tests, scripts,
languages, recipes, schemas or resources. Otherwise it refuses a commit with fewer `@Test` cases than `HEAD` (unless
`ALLOW_FEWER_TESTS=1`), then runs `scripts/test.sh`.

**CI.** `.github/workflows/tests.yml` runs `scripts/test.sh`, a packaging smoke test of `scripts/build.sh` (stub, ad hoc
signed) and the demos' tests. `.github/workflows/recipes.yml` validates the recipe files a pull request changes with
`OpenOrbital --validate-recipe`, built from the base branch.
