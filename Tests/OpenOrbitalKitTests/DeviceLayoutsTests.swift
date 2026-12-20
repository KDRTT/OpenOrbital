import Testing
import OpenOrbitalProviders
import CoreGraphics
import Foundation
@testable import OpenOrbitalKit

/// Stage 4, task 2: the settings' editing model, and that what it writes is what own mode reads.
struct DeviceLayoutsTests {
    static let device = "spaceMouseEnterprise"
    static let xcode = "com.apple.dt.Xcode", claude = HelperConfiguration.default.targetBundleID, music = AppleMusicPlayer.bundleID

    func fresh() -> (UserDefaults, String) {
        let name = "test.devicelayouts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func blockLabelsRoundTripAndEmptyOnesAreNotStored() throws {
        var block = Block.action(.keystroke("cmd+b", .frontApp), key: 4)
        block.labels = [4: "Build"]
        #expect(try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block)) == block)
        let plain = String(decoding: try JSONEncoder().encode(Block(kind: "action", keys: [4], labels: [4: ""])), as: UTF8.self)
        #expect(!plain.contains("labels"))
        // A layout stored before labels existed still reads.
        let old = try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"action","keys":[4],"actions":{"4":"none"}}"#.utf8))
        #expect(old.labels.isEmpty && old.action(for: 4) == .nothing)
    }

    @Test func placingABlockFitsItsGroupAndRow() {
        #expect(DeviceLayouts.keys(forSize: 1, at: 11) == [11])
        #expect(DeviceLayouts.keys(forSize: 3, at: 11) == [10, 11, 12])         // moved left to fit
        #expect(DeviceLayouts.keys(forSize: 2, at: 3) == [2, 3])
        #expect(DeviceLayouts.keys(forSize: 2, at: 7) == [7, 8])
        #expect(DeviceLayouts.keys(forSize: 6, at: 5) == [4, 5, 6, 10, 11, 12])
        #expect(DeviceLayouts.keys(forSize: 4, at: 1) == nil && DeviceLayouts.keys(forSize: 1, at: 13) == nil)
        for size in [1, 2, 3, 6] { for key in 1...12 { #expect(Block(kind: "x", keys: DeviceLayouts.keys(forSize: size, at: key)!).hasValidShape) } }
    }

    /// The stage's "done when": a layout for an app without a module is built, changed and removed, and own mode reads it.
    @Test func anAppWithoutAModuleIsBuiltChangedAndRemoved() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var model = DeviceLayouts.load(from: defaults, device: Self.device)
        #expect(model.apps == [Self.claude, Self.music, ModuleCatalog.solidCraftApp])
        let added = model.addApp(Self.xcode, name: "Xcode")
        let twice = model.addApp(Self.xcode, name: "Xcode"), builtIn = model.addApp(Self.claude, name: "Claude")
        #expect(added && !twice && !builtIn)
        #expect(model.apps.last == Self.xcode && !model.hasScreen(.app(Self.xcode)))
        let xcode = LayoutScope.app(Self.xcode)
        model.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), label: "  Build  ", in: xcode)
        model.setDisplayKey(2, to: .keystroke("cmd+r", .app(Self.xcode)), in: xcode)
        model.setSideKey("esc", to: .keystroke("cmd+.", .frontApp), in: xcode)
        model.save(to: defaults)

        // What own mode reads.
        let stored = LayoutStore.layouts(in: defaults, device: Self.device)
        #expect(stored.map(\.id) == [Self.xcode])
        #expect(stored[0].app == Self.xcode && stored[0].name == "Xcode")
        let resolved = LayoutResolver.resolve(layouts: stored, device: Self.device, frontApp: Self.xcode)
        #expect(resolved.action(forDisplayKey: 1) == .keystroke("cmd+b", .frontApp))
        #expect(resolved.display[1]?.block.labels[1] == "Build")
        #expect(resolved.action(forDisplayKey: 2) == .keystroke("cmd+r", .app(Self.xcode)))
        #expect(resolved.action(forKey: "esc") == .keystroke("cmd+.", .frontApp))

        // Changed.
        var again = DeviceLayouts.load(from: defaults, device: Self.device)
        #expect(again == model)
        again.setDisplayKey(1, to: .media(.playPause), in: xcode)
        again.clearDisplayKey(2, in: xcode)
        again.setSideKey("esc", to: .builtIn, in: xcode)
        again.save(to: defaults)
        let changed = LayoutStore.layouts(in: defaults, device: Self.device)[0]
        #expect(changed.blocks == [.action(.media(.playPause), key: 1)] && changed.keys.isEmpty)

        // Removed: nothing of it stays.
        again.removeApp(Self.xcode)
        again.save(to: defaults)
        #expect(LayoutStore.layouts(in: defaults, device: Self.device).isEmpty)
        #expect(!(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("layout.") && $0.contains("Xcode") }))
    }

    @Test func aBuiltInAppsScreenIsItsLayerAndItsKeysAreItsAppLayout() {
        var model = DeviceLayouts(device: Self.device, defaultScreens: ProviderScreens.all(showSessions: false))
        let claude = LayoutScope.app(Self.claude)
        #expect(model.screen(claude) == ClaudeScreen.layout(showSessions: false) && model.hasScreen(claude))
        model.setDisplayKey(4, to: .command("music.playpause"), in: claude)
        model.setSideKey("esc", to: .command("claude.stop"), in: claude)
        let layer = model.layouts.first { $0.id == "claude" }!
        #expect(layer.isLayer && layer.app == nil)
        #expect(layer.action(forKey: 4) == .command("music.playpause"))
        #expect(layer.block(covering: 1)?.kind == "action")                    // the rest of the built-in screen (chats off) stays
        let keys = model.layouts.first { $0.id == Self.claude }!
        #expect(!keys.isLayer && keys.app == Self.claude && keys.blocks.isEmpty && keys.keys["esc"] == .command("claude.stop"))
        // Removing resets: the built-in screen comes back.
        #expect(model.hasStoredLayout(Self.claude))
        model.removeApp(Self.claude)
        #expect(model.layouts.isEmpty && model.screen(claude) == ClaudeScreen.layout(showSessions: false))
    }

    @Test func aLiveBlockReplacesWhatItCoversWhole() {
        var model = DeviceLayouts(device: Self.device, defaultScreens: ProviderScreens.all(showSessions: true))
        let claude = LayoutScope.app(Self.claude)
        #expect(model.placeBlock("music.nowPlaying", size: 3, at: 8, in: claude) == [7, 8, 9])
        let screen = model.screen(claude)
        #expect(screen.block(covering: 1) == nil)                             // the six chats went, whole
        #expect(screen.block(covering: 9)?.kind == "music.nowPlaying" && screen.problems.isEmpty)
        #expect(model.placeBlock("music.nowPlaying", size: 2, at: 1, in: claude) == nil)   // not a size it has
        // A one-key action on a key of a bigger block takes the whole block away.
        model.setDisplayKey(8, to: .nothing, in: claude)
        #expect(model.screen(claude).block(covering: 7) == nil && model.screen(claude).action(forKey: 8) == .nothing)
    }

    @Test func pinningMovesABlockToEveryScreenAndBack() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var model = DeviceLayouts(device: Self.device)
        let claude = LayoutScope.app(Self.claude), xcode = LayoutScope.app(Self.xcode)
        model.addApp(Self.xcode, name: "Xcode")
        model.setDisplayKey(11, to: .command("music.playpause"), label: "Play", in: claude)
        model.pin(11, from: claude)
        #expect(model.isPinned(11) && model.screen(claude).block(covering: 11) == nil)
        #expect(model.shownScreen(xcode).action(forKey: 11) == .command("music.playpause"))
        #expect(model.block(at: 11, xcode)?.pinned == true)
        // Changing a pinned key changes it everywhere.
        model.setDisplayKey(11, to: .command("music.next"), in: xcode)
        #expect(model.pinned == [.action(.command("music.next"), key: 11)])
        model.setLabel("Next", forKey: 11, in: xcode)
        #expect(model.pinned[0].labels == [11: "Next"])
        model.save(to: defaults)
        #expect(LayoutStore.pinned(in: defaults, device: Self.device) == model.pinned)
        // What own mode reads: the pin over Xcode's screen.
        let resolved = LayoutResolver.resolve(layouts: LayoutStore.layouts(in: defaults, device: Self.device), device: Self.device,
                                              frontApp: Self.xcode, pinned: LayoutStore.pinned(in: defaults, device: Self.device))
        #expect(resolved.display[11]?.pinned == true && resolved.action(forDisplayKey: 11) == .command("music.next"))
        // Unpinned into Xcode: back on Xcode's screen only.
        model.unpin(11, into: xcode)
        #expect(model.pinned.isEmpty && model.screen(xcode).action(forKey: 11) == .command("music.next"))
        model.save(to: defaults)
        #expect(defaults.data(forKey: "layout.spaceMouseEnterprise._pinned") == nil)
    }

    @Test func copyingAnyApplicationAndSideKeysFallingBack() {
        var model = DeviceLayouts(device: Self.device)
        model.setDisplayKey(1, to: .keystroke("cmd+c", .frontApp), in: .anyApp)
        model.setSideKey("menu", to: .keystroke("cmd+s", .frontApp), in: .anyApp)
        model.addApp(Self.xcode, name: "Xcode")
        let xcode = LayoutScope.app(Self.xcode)
        #expect(model.effectiveSideKey("menu", in: xcode).from == .anyApp)
        #expect(model.effectiveSideKey("tab", in: xcode).from == nil)
        model.copyAnyApplication(into: Self.xcode)
        #expect(model.screen(xcode).action(forKey: 1) == .keystroke("cmd+c", .frontApp))
        #expect(model.effectiveSideKey("menu", in: xcode).from == xcode)
        #expect(model.layouts.filter { $0.app == Self.xcode }.count == 1)       // one layout for screen and keys
        #expect(model.sideKeyElsewhere("menu").map(\.scope) == [.anyApp, xcode])
    }

    @Test func anyApplicationsSideKeysStayInThe010KeysWhereTheyCan() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var model = DeviceLayouts(device: Self.device)
        model.setSideKey("esc", to: .nothing, in: .anyApp)
        model.setSideKey("menu", to: .keystroke("cmd+s", .frontApp), in: .anyApp)
        model.setSideKey("fit", to: .media(.mute), in: .anyApp)
        model.save(to: defaults)
        let old = EnterpriseKeyActions.load(from: defaults)
        #expect(old.action(for: .esc) == .nothing && old.action(for: .menu) == .shortcut(KeyShortcut("cmd+s")!))
        #expect(old.action(for: .fit) == .passThrough)
        // And the stage-2 migration would read back the same keystroke and nothing.
        #expect(LayoutStore.layouts(in: defaults, device: Self.device).first?.keys["fit"] == .media(.mute))
    }

    @Test func removingAnAppForgetsItsFocusSettings() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var focus = FocusSettings()
        focus.apps[Self.xcode] = AppFocus(behaviour: .onRequest, attentionSnap: true)
        focus.keep(.cap, on: Self.xcode, true)
        focus.keep(.keys, on: ModuleCatalog.solidCraftApp, true)
        focus.keep(.keys, on: Self.xcode, false)                              // doesn't free a part kept on another app
        #expect(focus.keeper(of: .keys) == ModuleCatalog.solidCraftApp && focus.keeper(of: .cap) == Self.xcode)
        focus.save(to: defaults, device: Self.device)
        #expect(defaults.string(forKey: "focus.spaceMouseEnterprise.part.cap") == Self.xcode)
        #expect(defaults.string(forKey: "focus.spaceMouseEnterprise.app.com.apple.dt.Xcode.behaviour") == "request")
        focus.removeApp(Self.xcode)
        focus.save(to: defaults, device: Self.device)
        let read = FocusSettings.load(from: defaults, device: Self.device)
        #expect(read == focus && read.part(.cap) == .follow && read.app(Self.xcode) == AppFocus())
        #expect(defaults.object(forKey: "focus.spaceMouseEnterprise.app.com.apple.dt.Xcode.behaviour") == nil)
        #expect(defaults.object(forKey: "focus.spaceMouseEnterprise.part.cap") == nil)
    }
}

/// Stage 4, task 2: the settings' words for actions, keys and special actions.
struct SettingsTextTests {
    @Test func actionsAreDescribedInWords() {
        let name: (String) -> String = { $0 == "com.apple.dt.Xcode" ? "Xcode" : $0 }
        #expect(ActionText.describe(.command("music.playpause")) == "Music › Play / Pause")
        #expect(ActionText.describe(.command("claude.stop")) == "Claude › Stop")
        #expect(ActionText.describe(.keystroke("cmd+shift+k", .frontApp)) == "Keystroke ⇧⌘K")
        #expect(ActionText.describe(.keystroke("cmd+b", .app("com.apple.dt.Xcode")), appName: name) == "Keystroke ⌘B to Xcode")
        #expect(ActionText.describe(.media(.mute)) == "Media key: Mute")
        #expect(ActionText.describe(.showLayer("music")) == "Show the Music screen (V2)")
        #expect(ActionText.describe(.system(.lockMac)) == "Lock the Mac")
        #expect(ActionText.describe(.builtIn, builtIn: "Escape") == "Escape" && ActionText.describe(.nothing) == "Nothing")
        #expect(ActionText.short(.keystroke("ctrl+opt+return", .frontApp)) == "⌃⌥↩")
        #expect(KeyShortcut.symbols("cmd++") == "⌘+")
        // A recorded keystroke is stored in the form KeyShortcut reads back.
        #expect(KeyShortcut.text(keyCode: 11, modifiers: [.command, .shift]) == "cmd+shift+b")
        #expect(KeyShortcut.text(keyCode: 36, modifiers: []) == "return" && KeyShortcut.text(keyCode: 53, modifiers: [.control]) == "ctrl+escape")
        #expect(KeyShortcut.text(keyCode: 24, modifiers: []) == "=" && KeyShortcut.text(keyCode: 999, modifiers: []) == nil)
        for code in [0, 11, 36, 48, 53, 123] as [CGKeyCode] {
            let text = KeyShortcut.text(keyCode: code, modifiers: [.command, .option])!
            #expect(KeyShortcut(text)?.keyCode == code && KeyShortcut(text)?.modifiers == [.command, .option])
        }
        #expect(ActionText.app(of: .command("music.next")) == AppleMusicPlayer.bundleID && ActionText.app(of: .media(.next)) == nil)
        #expect(EnterpriseKeyID.display11.label == "Key 11" && EnterpriseKeyID.topBottom.label == "T/B")
    }
}

/// Stage 4, task 2: what the settings write is what the controller shows and runs.
@MainActor
struct SettingsAgreementTests {
    typealias Spy = DefaultFocusTests.Spy
    static let xcode = "com.apple.dt.Xcode"

    @Test func aScreenBuiltInTheSettingsShowsAndRunsInOwnMode() {
        let name = "test.agree.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var model = DeviceLayouts.load(from: defaults, device: "spaceMouseEnterprise")
        model.addApp(Self.xcode, name: "Xcode")
        model.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), label: "Build", in: .app(Self.xcode))
        model.setSideKey("menu", to: .keystroke("cmd+r", .frontApp), in: .app(Self.xcode))
        model.save(to: defaults)
        var focus = FocusSettings.load(from: defaults, device: "spaceMouseEnterprise")
        focus.apps[AppleMusicPlayer.bundleID] = AppFocus(behaviour: .onRequest)
        focus.save(to: defaults, device: "spaceMouseEnterprise")

        let spy = Spy(), c = DefaultFocusTests().make(spy)
        c.layouts = LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise")
        c.pinned = LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise")
        c.focusSettings = FocusSettings.load(from: defaults, device: "spaceMouseEnterprise")
        c.frontmostChanged(bundleID: Self.xcode, pid: 7)
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))   // V1: leave the layer, follow the apps
        #expect(c.screenState.layout?.id == Self.xcode && c.keysApp == Self.xcode)
        c.handle(.key(code: 13, down: true)); c.handle(.key(code: 0, down: false))    // display key 1
        #expect(spy.sent.last?.0 == "cmd+b" && spy.sent.last?.1 == 7)
        c.handle(.key(code: 1, down: true))                                            // Menu
        #expect(spy.sent.last?.0 == "cmd+r")
        c.frontmostChanged(bundleID: AppleMusicPlayer.bundleID, pid: 8)                   // on request: the screen stays
        #expect(c.screenState.layout?.id == Self.xcode)
    }
}
