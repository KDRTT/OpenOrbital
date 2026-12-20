import Testing
import Foundation
@testable import OpenOrbitalKit
import OpenOrbitalProviders

/// Stage 4, task 1: the settings' module catalogue (in Core, for the pane) says what the Kit's modules do.
struct ModuleCatalogTests {
    @Test func claudesCommandsAreTheKitsOwnMinusThe3DxWareOnes() throws {
        let catalogue = try #require(ModuleCatalog.module(withID: "claude")).commands
        for command in catalogue {
            #expect(ClaudeCommands.command(withID: command.id)?.label == command.label, "\(command.id)")
        }
        // Lock and usage are 3DxWare-mode commands: own mode has a Lock key and a usage block for them.
        let left = Set(ClaudeCommands.all.map(\.id)).subtracting(catalogue.map(\.id))
        #expect(left == [ClaudeCommands.lockID, ClaudeCommands.usageID])
    }

    @Test func musicsCommandsAreTheMusicScreens() throws {
        #expect(Set(try #require(ModuleCatalog.module(withID: "music")).commands.map(\.id)) == Set(MusicScreen.commands.map(\.id)))
    }

    @Test func theAppsAndLayersAreTheModulesOwn() {
        #expect(ModuleCatalog.module(withID: "claude")?.app == HelperConfiguration.default.targetBundleID)
        #expect(ModuleCatalog.module(withID: "music")?.app == AppleMusicPlayer.bundleID)
        #expect(ModuleCatalog.solidCraft?.app == BridgeAxes.solidCraft)
        #expect(ModuleCatalog.module(withID: "claude")?.layerID == ClaudeScreen.layerID && ModuleCatalog.module(withID: "music")?.layerID == MusicScreen.layerID)
        // The providers' default screens are on their recipes' layers, and the settings see the same ones.
        let screens = ProviderScreens.all(showSessions: false)
        #expect(screens["claude"] == ClaudeScreen.layout(showSessions: false) && screens["music"] == MusicScreen.layout())
        #expect(screens.count == 2)
        #expect(MusicScreen.layout() == MusicScreen.layout())
    }

    /// Every live block the settings offer draws something, in every size it offers. (A recipe's block of commands is
    /// drawn from the keys the controller's recipe module puts in the screen state, so the state comes from a controller.)
    @MainActor @Test func everyCatalogueBlockIsDrawnByTheRenderer() {
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                               now: { 0 }),
                                              settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        var empty = controller.screenState; empty.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise")
        let blank = ScreenRenderer.render(empty)
        for module in ModuleCatalog.all {
            for block in module.blocks {
                for size in block.sizes {
                    let keys = size == 6 ? [1, 2, 3, 7, 8, 9] : Array([4, 5, 6].prefix(size))
                    var state = controller.screenState
                    state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [Block(kind: block.kind, keys: keys)])
                    #expect(ScreenRenderer.render(state) != blank, "\(block.kind) at \(size) keys")
                }
            }
        }
    }
}
