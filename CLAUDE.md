# Open Orbital — agent instructions

Read this first.

**Building or shipping?** If the skill `app-build-playbook` is available, use it
for app work (plans, TestFlight, reviews, store release): it reads the owner's
cross-project lessons section by section. This file's rules win when they disagree.

## What this repo is

**Open Orbital is a macOS menu-bar app** that puts screens and actions on a 3Dconnexion
SpaceMouse with a display (built and tested on the **SpaceMouse Enterprise** only). One app,
two modes:

- **Own screen mode** (`OwnRoute`, `StandaloneController`, `TDxDirect`): the app draws the
  640×150 display over USB (Apple's IOUSBHost) and reads keys and cap over raw HID. It quits
  `3DconnexionHelper` while it runs and starts it again on hand-back. Built-in screens: Claude
  (V1 key) and Apple Music (V2 key); every app can have its own screen, keys, special actions and cap.
- **3DxWare mode** (`OfficialRoute`, `HelperController`, `TDxNavlib`): while the Claude app
  (`com.anthropic.claudefordesktop`) is frontmost, the app opens a 3Dconnexion **Navlib**
  session, publishes a command set and claims the device; when Claude goes to the back it
  closes the session.

Direction: a setup interface to build screens for other apps modularly; the Claude and
Music screens become modules. **Since 2026-11-28 also:** support several 3Dconnexion devices
(CadMouse Pro Wireless next) with settings per device and a System Settings pane, and replace
3DxWare in stages. **Since 2026-12-03:** the SpaceMouse Wireless through its USB Universal Receiver
(`SpaceMouseWireless.swift`) drives SolidCraft's bridge in own mode, next to the Enterprise. Read `docs/history/PLAN-multi-device.md` before working on devices, input or settings.
**Since 2026-12-03 also:** the app becomes generic: Claude is one module among many, layouts can mix several apps,
and each device follows, locks onto or snaps to apps. Read `docs/history/PLAN-app-layouts.md` before working on screens, keys or modes.
**Proposed 2026-12-13:** the app becomes an open platform: devices, apps, languages and icon sets come from recipe
files (data, never code), an MCP server lets an AI propose recipes, and the built-in devices and apps become optional.
Read `docs/history/PLAN-open-platform.md` before working on devices, modules, import/export, languages or anything a contributor's file can reach.
Not affiliated with Anthropic, 3Dconnexion or Apple.

## Maintainer notes

The maintainer keeps design notes outside this repo. If the untracked `.claude/local.md`
exists it says where; read the project index it names before larger changes. If it is
missing, work from this file, the README and the code. Never commit a local path.

## Layout

The map of the code, its threading rules and data flow: `ARCHITECTURE.md`.

| Path | What |
|---|---|
| `Sources/TDxNavlib/` | Objective-C++ bridge. **The only code that includes 3Dconnexion headers.** |
| `Sources/TDxDirect/` | Direct device access for own mode (IOUSBHost + IOKit HID, no libusb). |
| `Sources/OpenOrbitalCore/` | Plain settings, device types (`DeviceKind`, per-device settings, axes), recipes (`RecipeValidator`, `RecipeRegistry`), layouts, backups and the `tr()` text lookup; no device access. Shared by the app, the pane and the MCP helper. |
| `Sources/OpenOrbitalDrawing/` | AppKit drawing shared by the device screen and the settings: the built-in icon set (Lucide, `Resources/lucide-icons.json`) and built blocks (`BlockArtist`), so the editor's preview is the device's code. |
| `Sources/OpenOrbitalProviders/` | The built-in providers' default screens as data (`ProviderScreens`), shared by the settings and the device. |
| `Sources/OpenOrbitalKit/` | All logic: commands, layouts, renderer, both routes, mode switching, hand-back guard, setup checks, device controllers, navigation bridge, the motion stream (`Stream/`), the app's side of MCP (`MCPHost/`). Tested. |
| `Sources/OpenOrbitalBridge/` | The local Unix sockets (listener, framing, limits, peer code-signature check), used by the MCP bridge and the motion stream. |
| `Sources/OpenOrbitalMCP/` | The MCP server: tools, resources, prompts, the offline validator. No AppKit, no device code. |
| `Sources/openorbital-mcp/` | The helper executable (`openorbital-mcp`, target `OpenOrbitalMCPHelper`) an AI client starts; `build.sh` puts it in `Contents/Helpers`. |
| `Sources/OpenOrbitalSettingsUI/` | The SwiftUI settings screens and device drawings, used by the settings window and the pane. |
| `Sources/OpenOrbitalPane/` | The System Settings pane (`NSPreferencePane`). UI only: it never touches a device. |
| `Sources/OpenOrbital/` | The app: menu bar, setup and settings windows, command-line options (`--validate-recipe`, `--version`). |
| `Tests/` | Swift Testing: `OpenOrbitalKitTests`, `OpenOrbitalBridgeTests`, `OpenOrbitalMCPTests`; `Fixtures/` (released fixtures are pinned by hash). |
| `Schemas/` | JSON Schemas of the file formats (app recipe 1 and 2, device, icons, language, layout 1 and 2, backup). |
| `Recipes/community/` | Reviewed contributed recipes, icon sets, languages and screen files; not part of the app. |
| `Resources/` | `Info.plist` (`LSUIElement`), `Pane-Info.plist`, entitlements, icon, device pictures, `lucide-icons.json` and `Lucide-LICENSE.txt` (made by `scripts/dev/make-lucide.py`; the licence ships whole); `Recipes/` (the built-in recipes) and `Languages/` (the built-in language files; `en.core` is generated). |
| `Languages/` | Translator material: `context/core.json` (generated, then filled in by people), `<tag>/glossary.md`, the language gates' allow lists, `snapshots.json`. |
| `Demos/` | `Excavator`: a separate Swift package, a motion-stream client, independent of the main package. |
| `docs/` | `GUIDE.md` (user guide), `recipes/` (format guides, also shipped to the MCP helper), `motion-stream.md`, `RELEASE.md`, `GOING-PUBLIC.md`; `STAGE-B-KEYS.md` is the stage B text table the string generators read; `history/` holds working documents (plans, designs), kept for reference. |
| `.github/` | `workflows/tests.yml` (tests, packaging smoke test, demos), `workflows/recipes.yml` (validates contributed recipes), issue and pull request templates. |
| `scripts/` | `build.sh`, `test.sh`, `run.sh`, `install.sh`, `make-dmg.sh`, `make-icon.sh`; `toolchain.sh` (sourced by the others: falls back to the Command Line Tools); `install-git-hooks.sh` and `git-hooks/pre-commit` (the commit gate); `claude-attention.sh` and `claude-statusline.sh` (Claude Code hook and status line; the app embeds the same text, a test keeps them identical); `install-statusline.sh`; `ci/` (the recipe check). |
| `scripts/dev/` | Developer-only tools. Never called by the app. |

## Standing rules

- **Navlib only** on the official route. Never use the Client API's
  `ConnexionClientCmdExport.h` — it is marked "company confidential".
- **Never bundle 3Dconnexion frameworks.** Weak-link `3DconnexionNavlib` from
  `/Library/Frameworks` and check `TDxNavlibSession.isAvailable` (SDK rule).
- **Release = `NlClose`.** Writing `focus = false` does not hand the device back; closing
  the session does.
- **The app never writes 3DxWare's files** (`com.3dconnexion.mappingsV2.plist`,
  `~/Library/Preferences/3Dconnexion/`). Users add the app in the 3DxWare settings
  (Configure → Add Application…) and assign keys under Mapping → Exported Commands.
  `scripts/dev/assign-keys.py` is a developer shortcut with a backup — keep it out of the product.
- **The hand-back must always work.** Every exit path of own mode starts
  `/Applications/3DconnexionHelper.app` again (when it is installed) and checks that it runs.
- **Device safety.** Never claim USB interface 1, never reset the device. Seize the HID device only
  in own screen mode with the navigation bridge setting on (2026-11-29, maintainer's decision: without it
  macOS turns the cap into pointer movement); `close` releases it on every exit path. The same holds for the
  SpaceMouse Wireless's receiver (`0xC652`, page `0xFF00`): seized only while own mode runs with the bridge on, released in `stop`. Try new write
  commands on a secondary device first.
- **Never block the main thread on another app.** Accessibility and AppleScript calls run on
  a background queue with a timeout.
- **Stable identifiers.** Command ids, the action set id (`claude.set`) and the profile name
  are stored in users' key assignments. `releasedIdentifiersNeverChange` guards the ids;
  update it only on purpose.
- **Everything Claude-specific lives in `HelperConfiguration` + `ClaudeCommands`** and the
  Claude sources (`SessionSource`, `UsageSource`, `VoiceControl`) — Claude's bundle id,
  shortcuts or window labels can change with a Claude update.
- **Naming.** No Anthropic or 3Dconnexion names in the app name, no logos, and keep the
  "not affiliated" line.
- **Device pictures** are our own illustrations (`Resources/device-*.png`, drawn in FigCraft; the
  source file is in the maintainer's notes). Never 3Dconnexion's photos or images.
- **Never contact 3Dconnexion or Anthropic on the maintainer's behalf.** Draft the question;
  the maintainer sends it.
- **No AI features on GitHub.** Don't enable Copilot code review, AI PR scanning, code
  scanning autofix or any other GitHub AI feature on this repo.
- **No secrets, credentials or login tokens.** The app reads nothing from the Keychain.
- Do not copy code from other SpaceMouse-display projects, space-elevator or PySpaceMouse; the protocol facts are
  re-implemented from our own observation of the device. Check licences first.
- Swift 6, macOS 13+, universal binary. `scripts/test.sh` must be green before committing: the pre-commit
  hook enforces it (run `scripts/install-git-hooks.sh` once per clone). It also refuses a commit with fewer
  `@Test` cases than HEAD unless `ALLOW_FEWER_TESTS=1` is set.
- Releases: see `docs/RELEASE.md` (new version number, notarised, tagged).

## Run it

```bash
scripts/test.sh                 # tests
scripts/run.sh                  # build + run in foreground, logs in the terminal
scripts/dev/assign-keys.py      # DEV ONLY: put the commands on keys 1–6 (3DxWare mode)
```
