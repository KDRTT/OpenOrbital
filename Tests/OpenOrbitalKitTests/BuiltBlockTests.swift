import Testing
import Foundation
@testable import OpenOrbitalKit

/// Stage 4b task 3: a block the user built, as data (stored in the library, inside layouts and in exported files).
struct BuiltBlockTests {
    static let build = BuiltBlock(id: "b-build", name: "Build", app: "com.apple.dt.Xcode", size: 1, icon: .line("hammer"),
                                  iconWeight: .regular, iconSize: 24, iconColour: .blue, label: "Build", textSize: .medium,
                                  textBold: true, textPlace: .below, textColour: .white, background: .tileBlue, outline: 2,
                                  outlineColour: .blue, corners: 8, action: .keystroke("cmd+b", .app("com.apple.dt.Xcode")),
                                  pressedLook: .fill, activeWhen: .appInFront)

    @Test func roundTripsAndKeepsItsStoredNames() throws {
        let data = try JSONEncoder().encode(Self.build)
        #expect(try JSONDecoder().decode(BuiltBlock.self, from: data) == Self.build)
        // The stored form, grouped as the plan describes a block. These names are in users' settings and files.
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["id", "name", "app", "size", "icon", "text", "tile", "behaviour"])
        #expect(json["icon"] as? [String: AnyHashable] == ["source": "line:hammer", "weight": "regular", "size": 24.0, "colour": "#4C9BF5"])
        #expect(json["text"] as? [String: AnyHashable] == ["label": "Build", "size": "medium", "bold": true, "place": "below", "colour": "#FFFFFF"])
        #expect(json["tile"] as? [String: AnyHashable] == ["background": "#12233F", "outline": 2, "outlineColour": "#4C9BF5", "corners": 8.0])
        #expect(json["behaviour"] as? [String: AnyHashable] == ["action": "key:cmd+b@com.apple.dt.Xcode", "pressed": "fill", "active": "appInFront"])
    }

    @Test func readsWhatAnotherVersionOrAHandWrote() throws {
        // Missing parts take the defaults; values out of range are brought back; unknown words fall back.
        let empty = try JSONDecoder().decode(BuiltBlock.self, from: Data("{}".utf8))
        #expect(empty.id.hasPrefix("b-") && empty.size == 1 && empty.action == .nothing && empty.icon == .line("square"))
        let odd = try JSONDecoder().decode(BuiltBlock.self, from: Data("""
            {"id":"b-x","size":5,"icon":{"source":"letters:ABCDE","weight":"heavy","size":400,"colour":"pink"},
             "text":{"label":"\(String(repeating: "x", count: 40))","place":"above"},
             "tile":{"outline":9,"corners":-3},"behaviour":{"action":"teleport:home","pressed":"glow","active":"sometimes"}}
            """.utf8))
        #expect(odd.size == 1)
        #expect(odd.icon == .letters("ABC"))
        #expect(odd.iconWeight == .regular && odd.iconSize == 44 && odd.iconColour == .white)
        #expect(odd.label.count == BuiltBlock.labelLimit && odd.textPlace == .below)
        #expect(odd.outline == 3 && odd.corners == 0)
        #expect(odd.action == .nothing && odd.pressedLook == .fill && odd.activeWhen == .never)
    }

    @Test func colourHex() {
        #expect(BlockColour(hex: "#4C9BF5")?.hex == "#4C9BF5")
        #expect(BlockColour(hex: "4c9bf5")?.hex == "#4C9BF5")
        #expect(BlockColour(hex: "#12345") == nil && BlockColour(hex: "#GGGGGG") == nil)
        #expect(BlockColour(red: 2, green: -1, blue: 0.5).hex == "#FF0080")
    }

    @Test func aPlacedBuiltBlockCarriesItsDefinitionAndAction() throws {
        let block = Block.built(Self.build, keys: [4])
        #expect(block.kind == "built" && block.action(for: 4) == Self.build.action)
        let layout = Layout(id: "com.apple.dt.Xcode", name: "Xcode", device: "spaceMouseEnterprise", app: "com.apple.dt.Xcode", blocks: [block])
        let back = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        #expect(back == layout && back.blocks[0].built == Self.build)
        // A block stored before stage 4b (no "built") reads as before.
        let old = try JSONDecoder().decode(Block.self, from: Data(#"{"kind":"action","keys":[4],"actions":{"4":"media:mute"}}"#.utf8))
        #expect(old.built == nil && old.action(for: 4) == .media(.mute))
        // A key's own action still wins over the block's.
        var overridden = block; overridden.actions[4] = .media(.mute)
        #expect(overridden.action(for: 4) == .media(.mute))
    }

    @Test func activeWhen() {
        var block = Self.build
        #expect(block.isActive(frontApp: "com.apple.dt.Xcode", musicPlaying: false))
        #expect(!block.isActive(frontApp: "com.apple.Safari", musicPlaying: true))
        block.app = nil                                                             // for any app: where its action goes
        #expect(block.activeApp == "com.apple.dt.Xcode")
        block.action = .keystroke("cmd+b", .frontApp)
        #expect(block.activeApp == nil && !block.isActive(frontApp: "com.apple.dt.Xcode", musicPlaying: false))
        block.activeWhen = .musicPlaying
        #expect(block.isActive(frontApp: nil, musicPlaying: true) && !block.isActive(frontApp: nil, musicPlaying: false))
        block.activeWhen = .never
        #expect(!block.isActive(frontApp: nil, musicPlaying: true))
    }

    @Test func theLibraryIsStoredAndMerged() {
        let name = "test.builtblocks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(BuiltBlockLibrary.load(from: defaults).isEmpty)
        var other = Self.build; other.id = "b-other"; other.label = "Run"
        BuiltBlockLibrary.save([Self.build, other], to: defaults)
        #expect(BuiltBlockLibrary.load(from: defaults) == [Self.build, other])
        BuiltBlockLibrary.save([], to: defaults)
        #expect(defaults.object(forKey: BuiltBlockLibrary.key) == nil)

        // Merging an imported file: the same block is not added twice; a different block with a taken id gets a new id.
        var clash = Self.build; clash.label = "Build all"
        let merged = BuiltBlockLibrary.merge([Self.build, clash, other], into: [Self.build])
        #expect(merged.library.count == 3)
        #expect(merged.library[0] == Self.build && merged.library[2] == other)
        #expect(merged.library[1].label == "Build all" && merged.library[1].id != "b-build")
        #expect(merged.renamed == ["b-build": merged.library[1].id])
    }
}
