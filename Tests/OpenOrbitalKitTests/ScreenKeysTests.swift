import Testing
import Foundation
import OpenOrbitalProviders
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Stage A task A3: V1–V3 show the screen the user assigns; by default each recipe's `screen.key`.
struct ScreenKeysTests {
    /// A recipe with a screen of its own and no provider (it starts with an empty layer).
    static func robot(key: String = "V3", layer: String = "robot") -> ValidatedRecipe {
        var recipe = RecipeFixture.base
        recipe["screen"] = ["layer": layer, "key": key]
        recipe.removeValue(forKey: "provider"); recipe["blocks"] = []; recipe["commands"] = []
        return try! RecipeFixture.read(recipe)
    }

    @Test func theDefaultsComeFromTheRecipesAndTheFirstLoadedWins() throws {
        #expect(ScreenKeys.defaults(Recipes.registry().modules) == ["V1": "claude", "V2": "music"])
        let clash = try RecipeRegistry(Recipes.builtIn + [Self.robot(key: "V1")])
        #expect(ScreenKeys.defaults(clash.modules) == ["V1": "claude", "V2": "music"])        // robot starts unassigned
        let free = try RecipeRegistry(Recipes.builtIn + [Self.robot()])
        #expect(ScreenKeys.defaults(free.modules) == ["V1": "claude", "V2": "music", "V3": "robot"])
        #expect(ScreenKeys.defaults(Recipes.registry(off: ["openorbital.claude"]).modules) == ["V2": "music"])
    }

    @Test func aChoiceWinsAndEmptyMeansNothing() {
        let modules = Recipes.registry().modules
        var keys = ScreenKeys()
        keys.set("V3", to: "claude"); keys.set("V1", to: "")
        #expect(keys.layer(for: "V1", modules: modules) == nil)
        #expect(keys.layer(for: "V2", modules: modules) == "music")
        #expect(keys.layer(for: "V3", modules: modules) == "claude")
        #expect(keys.key(showing: "claude", modules: modules) == "V3")
        keys.set("V1", to: nil)                                     // back to the default
        #expect(keys.layer(for: "V1", modules: modules) == "claude" && keys.key(showing: "claude", modules: modules) == "V1")
        keys.set("V9", to: "claude")
        #expect(keys.chosen["V9"] == nil)
    }

    @Test func theyAreStoredAsJSONUnderTheLayouts() {
        let defaults = Recipes.defaults()
        ScreenKeys(chosen: ["V1": "music", "V2": ""]).save(to: defaults, device: "spaceMouseEnterprise")
        let data = defaults.data(forKey: "layout.spaceMouseEnterprise._screenKeys")
        #expect(data.map { String(decoding: $0, as: UTF8.self) } == #"{"V1":"music","V2":""}"#)
        #expect(ScreenKeys.load(from: defaults, device: "spaceMouseEnterprise").chosen == ["V1": "music", "V2": ""])
        // Not a layout: the layouts don't see it.
        #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise").isEmpty)
        ScreenKeys().save(to: defaults, device: "spaceMouseEnterprise")
        #expect(defaults.object(forKey: "layout.spaceMouseEnterprise._screenKeys") == nil)
    }
}

@MainActor
struct ScreenKeysControllerTests {
    func make(_ registry: RecipeRegistry = Recipes.registry()) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                             media: FakeMediaPlayer(), settings: Recipes.defaults(), registry: registry)
    }

    func press(_ c: StandaloneController, _ code: Int) { c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false)) }

    @Test func byDefaultV1IsClaudeAndV2IsMusic() {
        let c = make()
        c.start()
        #expect(c.screenState.page == "claude" && c.screenState.defaultScreen == ClaudeScreen.layout(showSessions: false))
        press(c, 104)
        #expect(c.screenState.page == "music" && c.displayFocus == .layer("music"))
        press(c, 103)
        #expect(c.screenState.page == "claude")
        let before = c.screenState
        press(c, 105)                                              // V3 has nothing: nothing happens
        #expect(c.screenState.page == before.page && c.displayFocus == .layer("claude"))
    }

    /// A3 review (A): settings are applied again on every change; a layer the user left with a V key stays left.
    @Test func aLayerLeftWithAVKeyStaysLeftWhenTheSettingsAreAppliedAgain() {
        let c = make()
        c.start()
        c.frontmostChanged(bundleID: "com.example.app", pid: 7)
        press(c, 103)
        #expect(c.screenState.page == "claude" && c.displayFocus == .layer("claude"))
        press(c, 103)                                              // V1 again: the screen follows the apps
        #expect(c.displayFocus == .app(HelperConfiguration.default.targetBundleID))     // from the layer's own app on
        let left = c.displayFocus
        let same = c.screenKeys; c.screenKeys = same               // `OwnRoute.applySettings`, nothing changed
        #expect(c.displayFocus == left)
        var changed = c.screenKeys; changed.set("V3", to: "music")  // a real change that leaves V1 alone
        c.screenKeys = changed
        #expect(c.displayFocus == left)
    }

    @Test func theUserCanSwapAndClearKeys() {
        let c = make()
        c.screenKeys = ScreenKeys(chosen: ["V1": "", "V3": "claude", "V2": "music"])
        c.start()
        #expect(c.screenState.page == "music")                      // the first key with a screen: V2
        press(c, 105)
        #expect(c.screenState.page == "claude")
        let before = c.displayFocus
        press(c, 103)                                              // V1 shows nothing now
        #expect(c.displayFocus == before && c.screenState.page == "claude")
    }

    @Test func aRecipeScreenWithoutAProviderStartsEmptyAndShowsTheStoredOne() throws {
        let registry = try RecipeRegistry(Recipes.builtIn + [ScreenKeysTests.robot()])
        let c = make(registry)
        c.start()
        press(c, 105)
        #expect(c.screenState.page == "robot" && c.screenState.defaultScreen == nil && c.screenState.screenLayout.blocks.isEmpty)
        let stored = Layout(id: "robot", name: "Robot", device: "spaceMouseEnterprise", isLayer: true, blocks: [.action(.media(.mute), key: 1)])
        c.layouts = [stored]
        #expect(c.screenState.layout == stored)
        // A layer of a switched-off recipe is not shown: the key does nothing.
        registry.setSwitchedOff([ScreenKeysTests.robot().id])
        #expect(c.screenState.page != "robot")
        press(c, 105)
        #expect(c.screenState.page != "robot")
    }

    @Test func showLayerActionsUseTheRecipesLayers() {
        let c = make(Recipes.registry(off: ["openorbital.music"]))
        c.layouts = [Layout(id: "any", name: "Any", device: "spaceMouseEnterprise", keys: ["esc": .showLayer("music"), "tab": .showLayer("nope")])]
        c.start()
        press(c, 23)                                               // Esc
        #expect(c.screenState.note == "Needs the Music recipe")
        press(c, 175)                                              // Tab
        #expect(c.screenState.note == "No screen nope")
    }
}

/// Nothing in the core names Claude or Music any more (stage A3).
struct CoreNamesNoAppTests {
    @Test func coreSourcesDoNotNameClaudeOrMusic() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenOrbitalCore")
        for name in ["StandaloneController.swift", "DeviceLayouts.swift", "ModuleCatalog.swift", "ScreenKeys.swift"] {
            let base = name == "StandaloneController.swift" ? folder.deletingLastPathComponent().appendingPathComponent("OpenOrbitalKit") : folder
            let text = try String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for word in ["claudefordesktop", "com.apple.Music", "\"claude\"", "\"music\"", "claudeApp", "musicApp"] {
                #expect(!code.contains(word), "\(name) names \(word)")
            }
        }
    }
}

@MainActor
struct ScreenKeysSettingsTests {
    @Test func theSettingsStoreStoresAKeysScreenAndNamesTheKey() {
        let defaults = Recipes.defaults()
        let store = SettingsStore(defaults: defaults, registry: Recipes.registry(), linked: false)
        RecipeRegistry.$override.withValue(store.registry) {
            #expect(store.screenKey(showing: "music") == "V2")
            store.setScreenKey("V3", to: "music")
            store.setScreenKey("V2", to: "")
            #expect(ScreenKeys.load(from: defaults, device: "spaceMouseEnterprise").chosen == ["V3": "music", "V2": ""])
            #expect(store.screenKey(showing: "music") == "V3")
            // The settings show the providers' default screens.
            #expect(store.layouts.screen(.app(AppleMusicPlayer.bundleID)) == MusicScreen.layout())
        }
    }
}
