import Testing
import Foundation
@testable import OpenOrbitalKit

struct LayoutTypesTests {
    @Test func actionsKeepTheirStoredText() {
        let all: [Action] = [.builtIn, .nothing, .command("claude.newchat"), .keystroke("cmd+k", .frontApp),
                             .keystroke("cmd+shift+o", .app("com.anthropic.claudefordesktop")), .media(.playPause),
                             .open("com.apple.Music"), .open("https://example.com/a@b"), .showLayer("music")]
            + SystemAction.allCases.map(Action.system)
        for action in all { #expect(Action(text: action.text) == action, "\(action.text)") }
        // The stored names: changing one breaks users' settings.
        #expect(Action.command("claude.send").text == "command:claude.send")
        #expect(Action.keystroke("cmd+k", .frontApp).text == "key:cmd+k@front")
        #expect(Action.keystroke("cmd+k", .app("com.apple.Safari")).text == "key:cmd+k@com.apple.Safari")
        #expect(Action.media(.playPause).text == "media:playPause")
        #expect(Action.showLayer("music").text == "layer:music")
        #expect(SystemAction.allCases.map { Action.system($0).text } == ["system:lockMac", "system:sleepDisplay", "system:handBack"])
        #expect(Action(text: "system:selfDestruct") == nil)
    }

    @Test func unknownActionTextFallsBackToTheKeysOwnJob() throws {
        #expect(Action(text: "teleport:mars") == nil)
        #expect(Action(text: "key:not-a-key@front") == nil)
        let block = try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"action","keys":[4],"actions":{"4":"teleport:mars"}}"#.utf8))
        #expect(block.action(for: 4) == .builtIn)
    }

    @Test func aLayoutRoundTripsThroughJSON() throws {
        let layout = Layout(id: "claude", name: "Claude", device: "spaceMouseEnterprise", app: "com.anthropic.claudefordesktop",
                            blocks: [Block(kind: "claude.chats", keys: [1, 2, 3, 7, 8, 9]),
                                     .action(.command("claude.newchat"), key: 4),
                                     Block(kind: "music.nowPlaying", keys: [10, 11, 12], actions: [12: .media(.next)])],
                            keys: ["fit": .keystroke("cmd+0", .frontApp), "esc": .builtIn])
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(Layout.self, from: data) == layout)
        #expect(layout.keys["esc"] == nil)                                  // the built-in job is never stored
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""version":1"#) && text.contains(#""12":"media:next""#))
    }

    @Test func blockShapes() {
        #expect(Block(kind: "x", keys: [4]).hasValidShape)
        #expect(Block(kind: "x", keys: [2, 3]).hasValidShape)
        #expect(Block(kind: "x", keys: [10, 11, 12]).hasValidShape)
        #expect(Block(kind: "x", keys: [1, 2, 3, 7, 8, 9]).hasValidShape)
        #expect(!Block(kind: "x", keys: [3, 4]).hasValidShape)              // across the gap between the two groups
        #expect(!Block(kind: "x", keys: [1, 7]).hasValidShape)              // a column is not a block
        #expect(!Block(kind: "x", keys: [1, 3]).hasValidShape)              // not neighbours
        #expect(!Block(kind: "x", keys: []).hasValidShape)
        let overlapping = Layout(id: "a", name: "A", device: "d", blocks: [Block(kind: "p", keys: [1, 2]), Block(kind: "q", keys: [2, 3])])
        #expect(overlapping.problems == ["q: key 2 is already p's"])
    }
}

struct LayoutResolverTests {
    let device = "spaceMouseEnterprise"
    var any: Layout {
        Layout(id: "any", name: "Any Application", device: device,
               blocks: [.action(.keystroke("cmd+c", .frontApp), key: 1)],
               keys: ["esc": .nothing, "fit": .keystroke("cmd+0", .frontApp)])
    }
    var claude: Layout {
        Layout(id: "claude", name: "Claude", device: device, app: "com.anthropic.claudefordesktop",
               blocks: [Block(kind: "claude.chats", keys: [1, 2, 3, 7, 8, 9]), .action(.command("claude.newchat"), key: 4)],
               keys: ["fit": .command("claude.send")])
    }
    var music: Layout {
        Layout(id: "music", name: "Music", device: device, isLayer: true, blocks: [Block(kind: "music.nowPlaying", keys: [1, 2, 3, 7, 8, 9])])
    }

    @Test func anAppWithoutALayoutGetsAnyApplication() {
        let resolved = LayoutResolver.resolve(layouts: [any, claude], device: device, frontApp: "com.apple.finder")
        #expect(resolved.layoutID == "any")
        #expect(resolved.action(forDisplayKey: 1) == .keystroke("cmd+c", .frontApp))
        #expect(resolved.display[4] == nil && resolved.action(forDisplayKey: 4) == .builtIn)
        #expect(resolved.action(forKey: "esc") == .nothing)
    }

    @Test func theFrontAppsLayoutIsUsedAndItsSideKeysWin() {
        let resolved = LayoutResolver.resolve(layouts: [any, claude], device: device, frontApp: "com.anthropic.claudefordesktop")
        #expect(resolved.layoutID == "claude")
        #expect(resolved.display[1]?.block.kind == "claude.chats" && resolved.action(forDisplayKey: 1) == .builtIn)
        #expect(resolved.action(forDisplayKey: 4) == .command("claude.newchat"))
        #expect(resolved.action(forKey: "fit") == .command("claude.send"))       // its own
        #expect(resolved.action(forKey: "esc") == .nothing)                      // from Any Application
        #expect(resolved.action(forKey: "tab") == .builtIn)                      // nobody's
    }

    @Test func aLayerCoversEveryApp() {
        let resolved = LayoutResolver.resolve(layouts: [any, claude, music], device: device, layer: "music",
                                              frontApp: "com.anthropic.claudefordesktop")
        #expect(resolved.layoutID == "music" && resolved.display[7]?.block.kind == "music.nowPlaying")
        #expect(LayoutResolver.resolve(layouts: [any], device: device, layer: "gone", frontApp: nil).layoutID == "any")
        // A layer is never the fallback, though it names no app.
        #expect(LayoutResolver.resolve(layouts: [music, any], device: device, frontApp: nil).layoutID == "any")
        #expect(LayoutResolver.resolve(layouts: [music], device: device, frontApp: nil).layoutID == nil)
    }

    @Test func aPinnedBlockWinsOverTheLayoutUnderIt() {
        let strip = Block(kind: "music.transport", keys: [10, 11, 12], actions: [12: .media(.next)])
        let resolved = LayoutResolver.resolve(layouts: [any, claude], device: device,
                                              frontApp: "com.anthropic.claudefordesktop", pinned: [strip, .action(.nothing, key: 1)])
        #expect(resolved.display[1]?.pinned == true && resolved.action(forDisplayKey: 1) == .nothing)
        // The chats block it overlaps goes, whole: a block never shows in part.
        #expect(resolved.display[2] == nil && resolved.display[7] == nil)
        #expect(resolved.action(forDisplayKey: 4) == .command("claude.newchat") && resolved.display[4]?.pinned == false)
        #expect(resolved.action(forDisplayKey: 12) == .media(.next))            // the key's own action wins over its block's
        #expect(resolved.action(forDisplayKey: 11) == .builtIn && resolved.display[11]?.block.kind == "music.transport")
    }

    @Test func otherDevicesLayoutsAreIgnored() {
        var other = claude; other.device = "cadMouseProWireless"; other.id = "cad"
        #expect(LayoutResolver.resolve(layouts: [other], device: device, frontApp: "com.anthropic.claudefordesktop").layoutID == nil)
    }
}

/// Stage 2, task 2: the built-in screens as layouts give, key by key, what the fixed tables gave (`OwnLayout`, removed in
/// task 3; its table is copied here).
@MainActor
struct BuiltInLayoutAgreementTests {
    enum OwnLayout {
        static let chatKeys = [1, 2, 3, 7, 8, 9]
        static let voiceKey = 6
        static func commandID(forKey key: Int, showSessions: Bool) -> String? {
            switch key {
            case 4: return "claude.newchat"
            case 5: return "claude.accept"
            case 12: return "claude.send"
            case 1 where !showSessions: return "claude.sidebar"
            case 2 where !showSessions: return "claude.search"
            case 3 where !showSessions: return "claude.stop"
            default: return nil
            }
        }
    }

    @Test func theClaudeScreenLayoutMatchesOwnLayout() {
        for showSessions in [true, false] {
            let layout = ClaudeScreen.layout(showSessions: showSessions)
            #expect(layout.problems.isEmpty, "\(layout.problems)")
            let resolved = LayoutResolver.resolve(layouts: [layout], device: layout.device, layer: ClaudeScreen.layerID, frontApp: nil)
            for key in 1...12 {
                let shown = resolved.display[key]
                if showSessions && OwnLayout.chatKeys.contains(key) {
                    #expect(shown?.block.kind == "claude.chats", "key \(key)")
                } else if key == OwnLayout.voiceKey {
                    #expect(shown?.block.kind == "claude.voice")
                } else if let id = OwnLayout.commandID(forKey: key, showSessions: showSessions) {
                    #expect(shown?.action == .command(id) && ClaudeCommands.command(withID: id) != nil, "key \(key)")
                } else {
                    // The usage and status areas: they show, and pressing them does nothing.
                    let areas = showSessions ? ["claude.usageAndStatus"] : ["claude.usage", "claude.status"]
                    #expect(areas.contains(shown?.block.kind ?? "") && shown?.action == .builtIn, "key \(key)")
                }
            }
        }
    }

    @Test func theMusicScreenLayoutMatchesTheMusicKeys() {
        let layout = MusicScreen.layout()
        #expect(layout.problems.isEmpty, "\(layout.problems)")
        let resolved = LayoutResolver.resolve(layouts: [layout], device: layout.device, layer: MusicScreen.layerID, frontApp: nil)
        // What each command does, as the Music module does it for its key today.
        let expected = ["music.previous": "previous", "music.playpause": "playpause", "music.next": "next",
                        "music.volumedown": "volume -10", "music.volumeup": "volume 10", "music.open": "open"]
        for key in 1...12 {
            guard case .command(let id)? = resolved.display[key]?.action else {
                #expect([1, 2, 3, 7, 8, 9].contains(key) && resolved.display[key]?.block.kind == "music.nowPlaying", "key \(key)")
                continue
            }
            let player = FakeMediaPlayer()
            let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in },
                                                  handBack: {}, now: { 0 }), media: player,
                                                  settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
            controller.handle(.key(code: 104, down: true)); controller.handle(.key(code: 0, down: false))  // V2
            controller.handle(.key(code: Self.code(forDisplayKey: key), down: true))
            #expect(player.calls.last == expected[id], "key \(key) (\(id)): \(player.calls)")
        }
    }

    /// The report code of a display key (the Enterprise's key map, `EnterpriseKey(code:)`).
    static func code(forDisplayKey key: Int) -> Int { (0...255).first { EnterpriseKey(code: $0) == .display(key) }! }
}

/// Stage 2, task 4: layouts in the settings, and the settings of 0.1.0 turned into layouts.
struct LayoutStoreTests {
    func fresh() -> (UserDefaults, String) {
        let name = "test.layouts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func settingsOf010BecomeTheAnyApplicationLayout() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        // As 0.1.0 writes them (raw keys, not through the current code).
        defaults.set("none", forKey: "device.spaceMouseEnterprise.key.esc")
        defaults.set("cmd+0", forKey: "device.spaceMouseEnterprise.key.fit")
        defaults.set(true, forKey: "showSessions")
        defaults.set("own", forKey: "mode")
        let before = defaults.persistentDomain(forName: name) ?? [:]

        #expect(LayoutStore.migrateIfNeeded(defaults))
        let layouts = LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise")
        #expect(layouts.map(\.id) == ["any"])
        #expect(layouts.first?.app == nil && layouts.first?.isLayer == false)
        #expect(layouts.first?.keys == ["esc": .nothing, "fit": .keystroke("cmd+0", .frontApp)])

        // Nothing was lost or renamed: every old value is still there, unchanged; only the two new keys were added.
        let after = defaults.persistentDomain(forName: name) ?? [:]
        for (key, value) in before { #expect(after[key].map { String(describing: $0) } == String(describing: value), "\(key)") }
        #expect(Set(after.keys).subtracting(before.keys) == ["layout.migrated", "layout.spaceMouseEnterprise.any"])

        // Once: a later change is not overwritten by a second run.
        AppSettings(defaults: defaults).enterpriseKeys = EnterpriseKeyActions()
        #expect(!LayoutStore.migrateIfNeeded(defaults))
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").first?.keys.isEmpty == true)
    }

    @Test func settingsOf010WithoutAssignedKeysWriteNoLayout() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "showSessions")
        #expect(LayoutStore.migrateIfNeeded(defaults))
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").isEmpty)
        #expect(defaults.integer(forKey: "layout.migrated") == 1)
    }

    @Test func theKeysSettingAlsoWritesTheAnyApplicationLayout() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        var keys = EnterpriseKeyActions(); keys.actions[.menu] = .shortcut(KeyShortcut("cmd+s")!)
        settings.enterpriseKeys = keys
        #expect(settings.enterpriseKeys == keys)                                       // still read the old way
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").first?.keys == ["menu": .keystroke("cmd+s", .frontApp)])
    }

    @Test func aBrokenOrForeignValueCostsOnlyItself() throws {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        LayoutStore.save(Layout(id: "claude", name: "Claude", device: "spaceMouseEnterprise", isLayer: true), to: defaults)
        defaults.set(Data("not json".utf8), forKey: "layout.spaceMouseEnterprise.broken")
        LayoutStore.save(Layout(id: "x", name: "X", device: "cadMouseProWireless"), to: defaults)
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").map(\.id) == ["claude"])
        LayoutStore.remove(id: "claude", device: "spaceMouseEnterprise", from: defaults)
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").isEmpty)
    }
}

@MainActor
struct StoredLayerTests {
    @Test func aStoredLayerReplacesTheBuiltInScreen() {
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in },
                                              handBack: {}, now: { 0 }), media: FakeMediaPlayer(),
                                              settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
        #expect(controller.screenState.layout == nil)                                  // built-in Claude screen
        var mine = ClaudeScreen.layout(showSessions: false)
        mine.blocks[0] = .action(.command("claude.newchat"), key: 1)
        controller.layouts = [mine]
        #expect(controller.screenState.screenLayout == mine)
        controller.setLayer("music")
        #expect(controller.screenState.layout == nil)                                  // no stored Music screen
        controller.setLayer("claude")
        #expect(controller.screenState.screenLayout == mine)
    }
}

/// Stage 2, task 5: layouts edited by hand, pinned blocks and every kind of action.
@MainActor
struct EditedLayoutTests {
    final class Spy {
        var sent: [(String, pid_t)] = []; var media: [MediaKey] = []; var opened: [String] = []
    }

    func make(_ spy: Spy, player: FakeMediaPlayer = FakeMediaPlayer()) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 },
            pid: { $0 == "com.apple.Safari" ? 77 : nil },
            media: { spy.media.append($0); return true },
            open: { spy.opened.append($0); return true }),
            media: player, settings: UserDefaults(suiteName: "csm-\(UUID().uuidString)")!)
    }

    func press(_ c: StandaloneController, display key: Int) {
        c.handle(.key(code: BuiltInLayoutAgreementTests.code(forDisplayKey: key), down: true))
        c.handle(.key(code: 0, down: false))
    }

    /// The Claude screen with chats on keys 1–3, Now playing on 7–9 and Play/Pause on key 10, as a user would store it.
    var claudeWithMusic: Layout {
        Layout(id: "claude", name: "Claude", device: "spaceMouseEnterprise", isLayer: true, blocks: [
            Block(kind: "claude.chats", keys: [1, 2, 3]), Block(kind: "music.nowPlaying", keys: [7, 8, 9]),
            .action(.command("claude.newchat"), key: 4), .action(.command("claude.accept"), key: 5),
            Block(kind: "claude.voice", keys: [6]), .action(.command("music.playpause"), key: 10),
            .action(.command("music.next"), key: 11), .action(.command("claude.send"), key: 12)])
    }

    @Test func aNowPlayingBlockOnTheClaudeScreenShowsAndItsKeysWork() throws {
        let spy = Spy(), player = FakeMediaPlayer()
        player.nowPlaying.availability = .playing; player.nowPlaying.title = "Song"; player.nowPlaying.duration = 200
        let c = make(spy, player: player)
        #expect(claudeWithMusic.problems.isEmpty)
        c.layouts = [claudeWithMusic]
        c.redrawIfNeeded()
        #expect(c.screenState.page == "claude" && player.calls.first == "start")          // read on the Claude screen
        #expect(c.screenState.media.title == "Song")
        press(c, display: 10)
        #expect(player.calls.last == "playpause")
        press(c, display: 11)
        #expect(player.calls.last == "next")
        // Without the Music block and keys the player is not read.
        c.layouts = []
        c.redrawIfNeeded()
        #expect(player.calls.last == "stop")
        // It draws something else than the built-in screen.
        var builtIn = c.screenState; builtIn.layout = nil
        var edited = c.screenState; edited.layout = claudeWithMusic
        #expect(ScreenRenderer.render(edited) != ScreenRenderer.render(builtIn))
    }

    @Test func aPinnedBlockShowsOnEveryScreen() {
        let spy = Spy(), player = FakeMediaPlayer(), c = make(spy, player: player)
        c.pinned = [.action(.command("music.playpause"), key: 12)]
        #expect(c.screenState.screenLayout.block(covering: 12)?.action(for: 12) == .command("music.playpause"))
        press(c, display: 12)
        #expect(player.calls.last == "playpause")                                         // not Send
        c.setLayer("music")
        #expect(c.screenState.screenLayout.block(covering: 12)?.action(for: 12) == .command("music.playpause"))
    }

    @Test func everyKindOfActionRuns() {
        let spy = Spy(), c = make(spy)
        c.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        c.pinned = [.action(.keystroke("cmd+t", .app("com.apple.Safari")), key: 1), .action(.media(.next), key: 2),
                    .action(.open("com.apple.Music"), key: 3), .action(.keystroke("cmd+w", .app("com.example.gone")), key: 7),
                    .action(.showLayer("music"), key: 8)]
        press(c, display: 1)
        #expect(spy.sent.last?.0 == "cmd+t" && spy.sent.last?.1 == 77)                    // to Safari, not the app in front
        press(c, display: 2)
        #expect(spy.media == [.next])
        press(c, display: 3)
        #expect(spy.opened == ["com.apple.Music"])
        press(c, display: 7)
        #expect(spy.sent.count == 1 && c.screenState.note == "com.example.gone isn't running")
        press(c, display: 8)
        #expect(c.screenState.page == "music")
    }

    @Test func aSideKeyCanRunACommandOrAMediaKey() {
        let spy = Spy(), player = FakeMediaPlayer(), c = make(spy, player: player)
        c.layouts = [Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise",
                            keys: ["menu": .command("music.playpause"), "alt": .media(.mute)])]
        c.handle(.key(code: 1, down: true))                                               // Menu
        #expect(player.calls.last == "playpause")
        c.handle(.key(code: 24, down: true))                                              // Alt
        #expect(spy.media == [.mute])
    }

    @Test func pinnedBlocksAreStoredOutsideTheLayouts() {
        let name = "test.pinned.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let strip = [Block(kind: "music.nowPlaying", keys: [10, 11, 12])]
        LayoutStore.savePinned(strip, device: "spaceMouseEnterprise", to: defaults)
        #expect(defaults.data(forKey: "layout.spaceMouseEnterprise._pinned") != nil)
        #expect(LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise") == strip)
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").isEmpty)
        LayoutStore.savePinned([], device: "spaceMouseEnterprise", to: defaults)
        #expect(defaults.data(forKey: "layout.spaceMouseEnterprise._pinned") == nil)
    }
}

struct DoubledKeysTests {
    func layout(_ blocks: [Block]) -> Layout { Layout(id: "t", name: "T", device: "enterprise", blocks: blocks) }

    @Test func sameActionOnThreeKeysIsDoubled() {
        let accept = Action.command("claude.accept")
        let l = layout([.action(accept, key: 5), .action(accept, key: 11), .action(accept, key: 12), .action(.command("claude.newchat"), key: 4)])
        #expect(l.doubledKeys() == [5: [11, 12], 11: [5, 12], 12: [5, 11]])
    }

    @Test func emptyAndNothingKeysAreNeverDoubled() {
        let l = layout([.action(.nothing, key: 1), .action(.nothing, key: 2), .action(.media(.playPause), key: 3)])
        #expect(l.doubledKeys().isEmpty)
    }

    @Test func aLiveBlockTwiceIsDoubledAtItsFirstKey() {
        let l = layout([Block(kind: "claude.sessions", keys: [1, 2]), Block(kind: "claude.sessions", keys: [7, 8])])
        #expect(l.doubledKeys() == [1: [7], 7: [1]])
    }

    @Test func differentTargetsAreDifferentActions() {
        let l = layout([.action(.keystroke("cmd+k", .frontApp), key: 1), .action(.keystroke("cmd+k", .app("com.apple.Music")), key: 2)])
        #expect(l.doubledKeys().isEmpty)
    }
}
