import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// The screens Open Orbital brings for SolidCraft's modes (`Resources/Screens/`): an offer that never replaces a screen.
@MainActor
struct ReadyScreensTests {
    static let app = "io.tangencylabs.solidcraft"
    static var file: Data { RecipeModuleFixture.file("Resources/Screens/openorbital.solidcraft.openorbital-layout") }

    @Test func theFileFitsTheRecipe() throws {
        guard case .set(let set) = try LayoutValidator.readFile(Self.file, device: SettingsStore.layoutDevice) else { Issue.record("not a set"); return }
        let recipe = try #require(Recipes.registry().apps.first { $0.app == Self.app })
        #expect(set.file.app == Self.app && set.risky.isEmpty && set.file.builtBlocks.isEmpty)
        // The app's own screen (which Model shows) and one for every other mode.
        #expect(set.file.screens.map(\.context) == [nil] + recipe.contexts.map(\.id).filter { $0 != "model" })
        let commands = Set(recipe.commands.map(\.id))
        for screen in set.file.screens {
            #expect(screen.blocks.flatMap(\.keys).sorted() == Array(1...12), "\(screen.context ?? "own")")
            var shown: [String] = []
            for block in screen.blocks {
                if let kind = recipe.blocks.first(where: { $0.kind == block.kind }) { shown += kind.keys?[block.keys.count] ?? [] }
                for key in block.keys { if case .command(let id) = block.action(for: key) { shown.append(id) } }
            }
            // Twelve different commands the recipe has: no key twice.
            #expect(shown.count == 12 && Set(shown).count == 12 && commands.isSuperset(of: shown), "\(screen.context ?? "own"): \(shown)")
        }
    }

    @Test func theyGoThroughTheSheetAndAreAdded() async throws {
        let g = GeneralFixture()
        #expect(g.store.readyScreens(forApp: Self.app) == 0)         // the pane: no receiver
        g.store.readyScreensReceiver = { _ in }
        #expect(g.store.readyScreens(forApp: Self.app) == 19 && g.store.readyScreens(forApp: "com.apple.Music") == 0)
        let before = StageCScreenFileTests.stored(g)
        g.answer = .cancel
        await g.arrivals.receiveReadyScreens(forApp: Self.app)
        #expect(StageCScreenFileTests.stored(g).isEqual(to: before) && g.presented.count == 1)
        g.answer = .confirm
        await g.arrivals.receiveReadyScreens(forApp: Self.app)
        let review = try #require(g.presented.last)
        #expect(review.title == .titleOpenScreens && review.buttons.buttons.map(\.key) == [.cancel, .addScreens])
        let sheet = ReviewText.lines(review, text: StageBText.english).joined(separator: "\n")
        #expect(!sheet.contains("replaces yours") && sheet.contains("comes with Open Orbital"))
        #expect(g.store.layouts.modeHasScreen("surface", forApp: Self.app) && g.store.layouts.hasScreen(.app(Self.app)))
        // Nothing left to add: no row and no sheet.
        #expect(g.store.readyScreens(forApp: Self.app) == 0)
        await g.arrivals.receiveReadyScreens(forApp: Self.app)
        #expect(g.presented.count == 2)
    }

    @Test func whatTheUserMadeStays() async {
        let g = GeneralFixture()
        g.store.readyScreensReceiver = { _ in }
        let mine = LayoutFile(name: "", app: Self.app, device: SettingsStore.layoutDevice, blocks: [Block.action(.media(.mute), key: 5)], keys: [:], builtBlocks: [])
        g.store.editLayouts {
            var library: [BuiltBlock] = []
            $0.importFile(mine, into: .app(Self.app), library: &library)
            $0.importFile(mine, into: .appContext(Self.app, context: "sketch"), library: &library)
            $0.setSideKey("esc", to: .media(.mute), in: .appContext(Self.app, context: "form"))   // only a side key
        }
        let own = g.store.layouts.screen(.app(Self.app)), sketch = g.store.layouts.screen(.appContext(Self.app, context: "sketch"))
        #expect(g.store.readyScreens(forApp: Self.app) == 16)
        await g.arrivals.receiveReadyScreens(forApp: Self.app)
        #expect(g.store.layouts.screen(.app(Self.app)) == own && g.store.layouts.screen(.appContext(Self.app, context: "sketch")) == sketch)
        #expect(g.store.layouts.sideKey("esc", in: .appContext(Self.app, context: "form")) == .media(.mute))
        #expect(g.store.layouts.modeHasScreen("render", forApp: Self.app) && !g.store.layouts.modeHasScreen("form", forApp: Self.app))
    }

    /// Review of 0.9.3: the settings stay usable while the sheet is open.
    @Test func aScreenMadeWhileTheSheetIsOpenStays() async {
        let g = GeneralFixture()
        g.store.readyScreensReceiver = { _ in }
        let mine = LayoutFile(name: "", app: Self.app, device: SettingsStore.layoutDevice, blocks: [Block.action(.media(.mute), key: 5)], keys: [:], builtBlocks: [])
        let sketch = LayoutScope.appContext(Self.app, context: "sketch")
        g.whileOpen = { [unowned g] in
            g.store.editLayouts {
                var library: [BuiltBlock] = []
                $0.importFile(mine, into: sketch, library: &library)
            }
        }
        await g.arrivals.receiveReadyScreens(forApp: Self.app)
        let blocks = g.store.layouts.screen(sketch).blocks
        #expect(blocks.count == 1 && blocks.first?.keys == [5])
        #expect(g.store.layouts.modeHasScreen("surface", forApp: Self.app))
    }

    @Test func theShortcutsFileIsFound() throws {
        let url = try #require(ReadyScreens.shortcutsFile(forApp: Self.app))
        #expect(try Data(contentsOf: url) == RecipeModuleFixture.file("docs/solidcraft-shortcuts.json"))
        #expect(ReadyScreens.shortcutsFile(forApp: "com.apple.Music") == nil)
    }
}
