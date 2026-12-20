import Testing
import Foundation
@testable import OpenOrbitalKit

/// Stage 4b tasks 5 and 6: placing, changing and resizing blocks on a screen, and a screen saved to a file and opened.
struct BlockEditingTests {
    static let device = "spaceMouseEnterprise"
    static let xcode = "com.apple.dt.Xcode", pages = "com.apple.iWork.Pages"
    static let build = BuiltBlockTests.build

    func fresh() -> DeviceLayouts {
        var layouts = DeviceLayouts(device: Self.device)
        layouts.addApp(Self.xcode, name: "Xcode")
        return layouts
    }

    @Test func aBuiltBlockIsPlacedInItsSizeAndReplacesWhatItCovers() {
        var layouts = fresh()
        layouts.setDisplayKey(5, to: .keystroke("cmd+c", .frontApp), in: .app(Self.xcode))
        layouts.setDisplayKey(6, to: .keystroke("cmd+v", .frontApp), in: .app(Self.xcode))
        var wide = Self.build; wide.size = 2
        #expect(layouts.placeBuilt(wide, at: 6, in: .app(Self.xcode)) == [5, 6])            // moved left to fit
        let screen = layouts.screen(.app(Self.xcode))
        #expect(screen.blocks.count == 1 && screen.blocks[0].kind == "built" && screen.blocks[0].keys == [5, 6])
        #expect(screen.action(forKey: 5) == Self.build.action && screen.action(forKey: 6) == Self.build.action)
        #expect(screen.problems.isEmpty)
        // A pinned block it overlaps goes, whole.
        layouts.setDisplayKey(10, to: .media(.mute), in: .app(Self.xcode))
        layouts.pin(10, from: .app(Self.xcode))
        var three = Self.build; three.size = 3
        #expect(layouts.placeBuilt(three, at: 10, in: .app(Self.xcode)) == [10, 11, 12])
        #expect(layouts.pinned.isEmpty)
        // Only 1, 2 or 3 keys.
        var six = Self.build; six.size = 6
        #expect(layouts.placeBuilt(six, at: 1, in: .app(Self.xcode)) == nil)
    }

    @Test func aChangeInTheLibraryReachesEveryCopyAndKeepsTheirSizes() {
        var layouts = fresh()
        layouts.placeBuilt(Self.build, at: 1, in: .app(Self.xcode))
        var wide = Self.build; wide.size = 2
        layouts.placeBuilt(wide, at: 4, in: .anyApp)
        layouts.pin(4, from: .anyApp)
        var changed = Self.build; changed.label = "Build all"; changed.iconColour = .green
        #expect(layouts.updateBuilt(changed) == 2)
        #expect(layouts.screen(.app(Self.xcode)).blocks[0].built?.label == "Build all")
        #expect(layouts.pinned[0].built?.label == "Build all" && layouts.pinned[0].built?.size == 2 && layouts.pinned[0].keys == [4, 5])
        #expect(layouts.updateBuilt(changed) == 0)                                          // nothing left to change
        var other = Self.build; other.id = "b-other"
        #expect(layouts.updateBuilt(other) == 0)
    }

    @Test func blocksAreResizedInTheSizesTheyCome() {
        var layouts = fresh()
        layouts.placeBuilt(Self.build, at: 8, in: .app(Self.xcode))
        layouts.setDisplayKey(9, to: .media(.mute), in: .app(Self.xcode))
        #expect(layouts.sizes(ofBlockAt: 8, .app(Self.xcode)) == [1, 2, 3])
        #expect(layouts.resizeBlock(at: 8, to: 2, in: .app(Self.xcode)) == [8, 9])
        let screen = layouts.screen(.app(Self.xcode))
        #expect(screen.blocks.count == 1 && screen.blocks[0].built?.size == 2)              // key 9's action went
        #expect(layouts.resizeBlock(at: 9, to: 3, in: .app(Self.xcode)) == [7, 8, 9])       // starts at its first key, moved left
        // A module's block: only its sizes.
        layouts.placeBlock("music.nowPlaying", size: 3, at: 4, in: .app(Self.xcode))
        #expect(layouts.sizes(ofBlockAt: 5, .app(Self.xcode)) == [3, 6])
        #expect(layouts.resizeBlock(at: 5, to: 2, in: .app(Self.xcode)) == nil)
        #expect(layouts.resizeBlock(at: 5, to: 6, in: .app(Self.xcode)) == [4, 5, 6, 10, 11, 12])
        // A one-key action has one size.
        layouts.setDisplayKey(1, to: .media(.mute), in: .app(Self.xcode))
        #expect(layouts.sizes(ofBlockAt: 1, .app(Self.xcode)) == [1])
        #expect(layouts.sizes(ofBlockAt: 2, .app(Self.xcode)).isEmpty)
    }

    @Test func aScreenSurvivesExportAndImport() throws {
        var layouts = fresh()
        var wide = Self.build; wide.size = 2
        layouts.placeBuilt(wide, at: 1, in: .app(Self.xcode))
        layouts.placeBlock("music.nowPlaying", size: 3, at: 10, in: .app(Self.xcode))
        layouts.setDisplayKey(4, to: .keystroke("cmd+r", .frontApp), label: "Run", in: .app(Self.xcode))
        layouts.setSideKey("esc", to: .keystroke("cmd+.", .frontApp), in: .app(Self.xcode))
        let file = layouts.exportFile(.app(Self.xcode), name: "Xcode")
        #expect(file.builtBlocks == [wide])
        let data = try file.encoded()
        let read = try LayoutFile.read(data, device: Self.device)
        #expect(read == file)

        // Opened on another Mac, for another app: the same screen, side keys and library.
        var other = DeviceLayouts(device: Self.device)
        other.addApp(Self.pages, name: "Pages")
        other.setSideKey("tab", to: .nothing, in: .app(Self.pages))                     // replaced by the file's keys
        var library: [BuiltBlock] = []
        #expect(other.importFile(read, into: .app(Self.pages), library: &library) == 0)
        #expect(other.screen(.app(Self.pages)).blocks == layouts.screen(.app(Self.xcode)).blocks)
        #expect(other.sideKey("esc", in: .app(Self.pages)) == .keystroke("cmd+.", .frontApp))
        #expect(other.sideKey("tab", in: .app(Self.pages)) == .builtIn)
        #expect(library == [wide])
        // And exported again from there, it is the same file but for its name and app.
        var again = other.exportFile(.app(Self.pages), name: "Xcode")
        again.app = Self.xcode
        #expect(again == file)
    }

    @Test func importKeepsTheLibrarysOwnBlocksApart() throws {
        var mine = Self.build; mine.label = "My build"                                      // the same id, another block
        var layouts = fresh()
        layouts.placeBuilt(Self.build, at: 1, in: .app(Self.xcode))
        let file = layouts.exportFile(.app(Self.xcode), name: "Xcode")
        var library = [mine]
        var other = DeviceLayouts(device: Self.device)
        other.importFile(file, into: .anyApp, library: &library)
        #expect(library.count == 2 && library[0] == mine)
        let placed = try #require(other.screen(.anyApp).blocks.first?.built)
        #expect(placed.id == library[1].id && placed.id != mine.id && placed.label == "Build")
        // Importing the same file again adds nothing new.
        other.importFile(file, into: .anyApp, library: &library)
        #expect(library.count == 2)
    }

    @Test func importLeavesOutWhatDoesNotFit() throws {
        let file = LayoutFile(name: "Odd", app: nil, device: Self.device,
                              blocks: [Block.action(.media(.mute), key: 1), Block.action(.media(.next), key: 1),
                                       Block(kind: "action", keys: [3, 4]), Block(kind: "built", keys: [5]),
                                       Block.built(Self.build, keys: [6])],
                              keys: [:], builtBlocks: [])
        var layouts = DeviceLayouts(device: Self.device)
        var library: [BuiltBlock] = []
        #expect(layouts.importFile(file, into: .anyApp, library: &library) == 3)
        #expect(layouts.screen(.anyApp).blocks.map(\.keys) == [[1], [6]])
        #expect(library == [Self.build])                                                   // known from its copy on the screen
    }

    @Test func readRefusesWhatIsNotALayoutForThisDevice() throws {
        #expect(throws: LayoutFile.ReadError.notALayout) { try LayoutFile.read(Data("{}".utf8), device: Self.device) }
        #expect(throws: LayoutFile.ReadError.notALayout) { try LayoutFile.read(Data(#"{"format":"x","version":1,"device":"spaceMouseEnterprise"}"#.utf8), device: Self.device) }
        var newer = LayoutFile(name: "", app: nil, device: Self.device, blocks: [], keys: [:], builtBlocks: [])
        newer.version = 3
        #expect(throws: LayoutFile.ReadError.newerVersion(3)) { try LayoutFile.read(try newer.encoded(), device: Self.device) }
        let cad = LayoutFile(name: "", app: nil, device: "cadMouseProWireless", blocks: [], keys: [:], builtBlocks: [])
        #expect(throws: LayoutFile.ReadError.otherDevice("cadMouseProWireless")) { try LayoutFile.read(try cad.encoded(), device: Self.device) }
        // The stored names of the file. Users keep these files: never rename a field.
        let json = try #require(try JSONSerialization.jsonObject(with: cad.encoded()) as? [String: Any])
        #expect(Set(json.keys) == ["format", "version", "name", "device", "blocks", "keys", "builtBlocks"])
        #expect(json["format"] as? String == "openorbital.layout" && LayoutFile.fileExtension == "openorbital-layout")
    }
}
