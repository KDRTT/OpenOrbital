import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Stage A task A4: recipes can be switched off, and the app stands without them.
enum Recipes {
    static let builtIn = RecipeRegistry.builtInRecipes().recipes
    static let ids = builtIn.map(\.id)

    /// A registry with the built-in recipes, `off` switched off.
    static func registry(off: Set<String> = []) -> RecipeRegistry { try! RecipeRegistry(builtIn, off: off) }

    /// Every case the tests run: all on, none loaded, each one off, all off.
    static var cases: [(name: String, registry: () -> RecipeRegistry)] {
        [("all on", { registry() }), ("empty", { RecipeRegistry() }), ("all off", { registry(off: Set(ids)) })]
            + ids.map { id in ("\(id) off", { registry(off: [id]) }) }
    }

    static func defaults() -> UserDefaults { UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")! }
}

struct RecipeSwitchRegistryTests {
    @Test func switchingOffHidesARecipeAndTellsTheListeners() async throws {
        let registry = Recipes.registry()
        nonisolated(unsafe) var told = 0
        let observer = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: nil) { _ in told += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        registry.setSwitchedOff(["openorbital.music"])
        #expect(told == 1)
        #expect(registry.modules.map(\.id) == ["claude", "solidcraft"])
        #expect(registry.providers == ["claude", "solidcraft"])
        #expect(registry.switchedOffApps.map(\.module) == ["music"])
        #expect(registry.allRecipes.count == 6 && registry.isSwitchedOff("openorbital.music"))
        registry.setSwitchedOff(["openorbital.music"])           // no change: nobody is told
        #expect(told == 1)
        registry.setSwitchedOff([])
        #expect(told == 2 && registry.modules.map(\.id) == ["claude", "music", "solidcraft"])
        // Remove and reload.
        let loading = RecipeRegistry(loader: { RecipeRegistry.builtInRecipes() })
        #expect(loading.remove(id: "openorbital.claude") && !loading.remove(id: "openorbital.claude"))
        #expect(loading.modules.map(\.id) == ["music", "solidcraft"])
        loading.reload()
        #expect(loading.modules.map(\.id) == ["claude", "music", "solidcraft"])
        // An id that is not loaded can be switched off (the setting keeps it).
        loading.setSwitchedOff(["com.example.later"])
        #expect(loading.modules.count == 3 && loading.switchedOff == ["com.example.later"])
    }

    @Test func theSettingIsStoredAsASortedList() {
        let settings = AppSettings(defaults: Recipes.defaults())
        #expect(settings.recipesOff.isEmpty)
        settings.recipesOff = ["openorbital.music", "openorbital.claude"]
        #expect(settings.defaults.stringArray(forKey: "recipes.off") == ["openorbital.claude", "openorbital.music"])
        settings.recipesOff = []
        #expect(settings.defaults.object(forKey: "recipes.off") == nil)
    }

    @Test func aSwitchedOffCommandIsDescribedAsUnavailable() {
        RecipeRegistry.$override.withValue(Recipes.registry(off: ["openorbital.claude"])) {
            #expect(ModuleCatalog.command("claude.newchat") == nil)
            #expect(ModuleCatalog.switchedOffCommand("claude.newchat")! == ("Claude", "New chat"))
            #expect(ModuleCatalog.switchedOffBlock("claude.chats")! == ("Claude", "Recent chats"))
            #expect(ActionText.describe(.command("claude.newchat")) == "Claude › New chat (needs the Claude recipe)")
            #expect(ActionText.short(.command("claude.newchat")) == "New chat")
            #expect(ModuleCatalog.switchedOffCommand("music.next") == nil)
        }
    }
}

@MainActor
struct RecipeSwitchControllerTests {
    final class Spy { var sent: [(String, pid_t)] = []; var media: [MediaKey] = [] }

    func make(_ registry: RecipeRegistry, spy: Spy = Spy()) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 },
            pid: { _ in 42 }, media: { spy.media.append($0); return true }),
            settings: Recipes.defaults(), registry: registry)
    }

    func press(_ c: StandaloneController, _ code: Int) {
        c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false))
    }

    /// A layout that uses every module: a Claude command, the chats block, a Music command, a SolidCraft block.
    static var mixed: Layout {
        Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise",
               blocks: [Block(kind: "claude.chats", keys: [1, 2, 3, 7, 8, 9]), .action(.command("claude.newchat"), key: 4),
                        .action(.command("music.next"), key: 5), Block(kind: "solidcraft.edit", keys: [10, 11, 12])],
               keys: ["esc": .command("claude.stop")])
    }

    @Test func theControllerRunsWithAnySetOfRecipes() {
        for item in Recipes.cases {
            let registry = item.registry()
            let c = make(registry)
            c.layouts = [Self.mixed]
            c.start()
            c.frontmostChanged(bundleID: "com.example.app", pid: 7)
            for code in [103, 104, 105] + EnterpriseKeyCodes.display.map(\.code) + [13, 27] { press(c, code) }
            c.handle(.motion(x: 0, y: 0, z: 0, pitch: 300, roll: 0, yaw: 0))
            c.redrawIfNeeded()
            #expect(Set(c.modules.compactMap(\.provider)) == registry.providers, "\(item.name)")
            #expect(!ScreenRenderer.render(c.screenState).isEmpty)
            c.stop()
        }
    }

    @Test func withoutClaudeThereIsNoClaudeModuleOrScreen() {
        let c = make(Recipes.registry(off: ["openorbital.claude"]))
        c.start()
        #expect(c.claude == nil && c.modules.compactMap(\.provider) == ["solidcraft", "music"])
        #expect(!c.modules.contains { $0.layerID == "claude" })
        // The display does not show the Claude screen.
        #expect(!c.screenState.screenLayout.blocks.contains { $0.kind.hasPrefix("claude.") })
        // V1 does nothing now.
        let before = c.screenState.page
        press(c, 103)
        #expect(c.screenState.page == before)
        // With nothing at all the screen is empty.
        let bare = make(RecipeRegistry())
        bare.start()
        #expect(bare.modules.isEmpty && bare.screenState.screenLayout.blocks.isEmpty)
    }

    @Test func keysOfASwitchedOffRecipeShowAsUnavailableAndDoNothing() {
        let spy = Spy()
        let registry = Recipes.registry(off: ["openorbital.music", "openorbital.solidcraft"])
        let c = make(registry, spy: spy)
        var own = Self.mixed
        own.id = "com.example.app"; own.app = "com.example.app"
        c.layouts = [own]
        c.start()
        c.frontmostChanged(bundleID: "com.example.app", pid: 7)
        press(c, 103)                                   // leave the V1 layer: the app's layout shows
        #expect(c.screenState.layout?.id == "com.example.app")
        #expect(c.screenState.unavailable == ["music": "Music", "solidcraft": "SolidCraft"])
        let key5 = EnterpriseKeyCodes.display.first { $0.key == 5 }!.code
        press(c, key5)
        #expect(spy.media.isEmpty && c.screenState.note == "Needs the Music recipe")
        let key10 = EnterpriseKeyCodes.display.first { $0.key == 10 }!.code
        press(c, key10)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the SolidCraft recipe")
        #expect(c.screenState.unavailableRecipe(of: Block(kind: "solidcraft.edit", keys: [10, 11, 12])) == "SolidCraft")
        #expect(c.screenState.unavailableRecipe(of: .action(.command("music.next"), key: 5)) == "Music")
        #expect(c.screenState.unavailableRecipe(of: .action(.command("claude.newchat"), key: 4)) == nil)
        // The renderer draws them differently from the working keys.
        var on = c.screenState; on.unavailable = [:]
        #expect(ScreenRenderer.render(on) != ScreenRenderer.render(c.screenState))
        // The layout itself is untouched.
        #expect(c.layouts == [own])
    }

    @Test func switchingARecipeOffAndOnAtRuntimeRestoresItsModule() {
        let registry = Recipes.registry()
        let c = make(registry)
        c.navBridge = nil
        c.setBridgeAxes(BridgeAxes.defaults, speed: 2)
        c.start()
        #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude", "music"])
        registry.setSwitchedOff(["openorbital.claude"])
        #expect(c.claude == nil && c.modules.compactMap(\.provider) == ["solidcraft", "music"])
        registry.setSwitchedOff(["openorbital.claude", "openorbital.music", "openorbital.solidcraft"])
        #expect(c.modules.isEmpty && c.screenState.unavailable.count == 3)
        registry.setSwitchedOff([])
        #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude", "music"])
        #expect(c.claude != nil && c.screenState.unavailable.isEmpty)
        #expect(c.modules.compactMap(\.layerID) == ["claude", "music"])
        // A Claude command works again.
        c.frontmostChanged(bundleID: HelperConfiguration.default.targetBundleID, pid: 9)
        c.layouts = [Layout(id: "any", name: "Any", device: "spaceMouseEnterprise", keys: ["esc": .command("claude.stop")])]
        press(c, 27)
        #expect(c.screenState.note != "Needs the Claude recipe")
    }

    /// Modules a test adds by hand (no provider) are never touched by a switch.
    @Test func modulesWithoutAProviderStay() {
        let registry = Recipes.registry()
        let c = make(registry)
        c.modules.insert(LockIntoAppTests.LockingModule(), at: 0)
        registry.setSwitchedOff(["openorbital.music"])
        // LockingModule, SolidCraft, Claude, and the recipe module (SolidCraft's keys).
        #expect(c.modules.first is LockIntoAppTests.LockingModule && c.modules.count == 4)
    }
}

@MainActor
struct RecipeSwitchSettingsTests {
    @Test func aStoredLayoutThatUsesASwitchedOffModuleSurvivesALoadAndASave() {
        let defaults = Recipes.defaults()
        var layouts = DeviceLayouts(device: "spaceMouseEnterprise", layouts: [RecipeSwitchControllerTests.mixed,
            Layout(id: "claude", name: "Claude", device: "spaceMouseEnterprise", isLayer: true,
                   blocks: [Block(kind: "claude.voice", keys: [6])])],
            pinned: [.action(.command("music.playpause"), key: 12)])
        layouts.save(to: defaults)
        // Compared as decoded values: JSON dictionaries have no fixed key order.
        let before = LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise")
        let pinnedBefore = LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise")
        #expect(before.count == 2)
        for item in Recipes.cases {
            RecipeRegistry.$override.withValue(item.registry()) {
                var loaded = DeviceLayouts.load(from: defaults, device: "spaceMouseEnterprise")
                #expect(loaded.layouts.count == 2 && loaded.pinned.count == 1, "\(item.name)")
                _ = loaded.apps; _ = loaded.screen(.anyApp); _ = loaded.sizes(ofBlockAt: 1, .anyApp)
                loaded.save(to: defaults)
                #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise") == before, "\(item.name)")
                #expect(LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise") == pinnedBefore, "\(item.name)")
            }
        }
    }

    @Test func theSettingsStoreRunsWithAnySetOfRecipes() {
        for item in Recipes.cases {
            let registry = item.registry()
            RecipeRegistry.$override.withValue(registry) {
                let defaults = Recipes.defaults()
                let store = SettingsStore(defaults: defaults, registry: registry, linked: false)
                store.editLayouts { $0.setDisplayKey(4, to: .command("claude.newchat"), in: .anyApp) }
                _ = store.layouts.apps.map { ModuleCatalog.module(forApp: $0)?.name }
                _ = ActionText.describe(.command("claude.newchat"))
                #expect(store.layouts.screen(.anyApp).action(forKey: 4) == .command("claude.newchat"), "\(item.name)")
                #expect(store.builtInRecipes.count == registry.allRecipes.filter { $0.app != nil }.count)
            }
        }
    }

    /// Stage A2, step 8: each device page has a switch for its recipe, stored with the app recipes' in `recipes.off`.
    @Test func aDeviceRecipeHasASwitchInTheSettings() {
        let registry = Recipes.registry()
        let defaults = Recipes.defaults()
        let store = SettingsStore(defaults: defaults, registry: registry, linked: false)
        #expect(store.deviceRecipe(.spaceMouseEnterprise)! == ("openorbital.spacemouse-enterprise", "SpaceMouse Enterprise", true))
        #expect(store.deviceRecipe(.cadMouseProWireless)?.on == true && store.deviceRecipe(.spaceMouseWireless)?.on == true)
        store.setRecipe("openorbital.spacemouse-wireless", on: false)
        #expect(AppSettings(defaults: defaults).recipesOff == ["openorbital.spacemouse-wireless"])
        #expect(store.deviceRecipe(.spaceMouseWireless)?.on == false && registry.devices(driver: "tdx-receiver").isEmpty)
        #expect(registry.modules.count == 3)                       // the apps are untouched
        store.setRecipe("openorbital.spacemouse-wireless", on: true)
        #expect(store.deviceRecipe(.spaceMouseWireless)?.on == true && AppSettings(defaults: defaults).recipesOff.isEmpty)
        // Not loaded: no switch.
        let bare = SettingsStore(defaults: Recipes.defaults(), registry: RecipeRegistry(), linked: false)
        #expect(bare.deviceRecipe(.spaceMouseEnterprise) == nil)
    }

    @Test func theSettingsSwitchStoresAndAppliesAtOnce() {
        let registry = Recipes.registry()
        let defaults = Recipes.defaults()
        let store = SettingsStore(defaults: defaults, registry: registry, linked: false)
        #expect(store.builtInRecipes.map(\.name) == ["Claude", "Music", "SolidCraft"] && store.builtInRecipes.allSatisfy(\.on))
        store.setRecipe("openorbital.music", on: false)
        #expect(AppSettings(defaults: defaults).recipesOff == ["openorbital.music"])
        #expect(registry.modules.map(\.id) == ["claude", "solidcraft"])
        #expect(store.builtInRecipes.first { $0.id == "openorbital.music" }?.on == false)
        store.setRecipe("openorbital.music", on: true)
        #expect(registry.modules.count == 3 && AppSettings(defaults: defaults).recipesOff.isEmpty)
        // A store opened later reads the setting and applies it to its registry.
        AppSettings(defaults: defaults).recipesOff = ["openorbital.claude"]
        let other = Recipes.registry()
        _ = SettingsStore(defaults: defaults, registry: other, linked: false)
        #expect(other.isSwitchedOff("openorbital.claude"))
    }

    @Test func setupLeavesOutClaudeWithoutItsRecipe() {
        struct Probe: SystemProbe {
            var driverInstalled = true, deviceConnected = true, accessibilityGranted = true, claudeInstalled = false
            var profileAdded = true, statusLineInstalled = false, usageAge: TimeInterval? = nil, hooksInstalled = false
        }
        let ids = SetupChecks.items(for: Probe(), mode: .own, claude: false).map(\.id)
        #expect(!ids.contains("claude") && !ids.contains("usage") && !ids.contains("hooks"))
        #expect(SetupChecks.isReady(Probe(), mode: .own, claude: false))
        #expect(!SetupChecks.isReady(Probe(), mode: .own))
    }
}

/// The review of A4 (commit 4599e21): what a switch or a stop must leave behind.
@MainActor
struct RecipeSwitchReviewTests {
    final class TrackedUsage: UsageSource, @unchecked Sendable {
        var window = UsageWindow.fiveHour
        func currentPercent() -> Int? { 10 }
    }

    func make(_ registry: RecipeRegistry, parts: (() -> ClaudeParts)? = nil) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                             settings: Recipes.defaults(), registry: registry, claudeParts: parts)
    }

    /// F2: nothing of Claude's stays alive once its recipe is off (its usage source polls the Claude app).
    @Test func switchingClaudeOffReleasesItsParts() {
        let registry = Recipes.registry()
        weak var released: TrackedUsage?
        let c = make(registry) {
            let usage = TrackedUsage()
            released = usage
            return ClaudeParts(hooks: ClaudeHooks(), usage: usage, sessions: nil, setUsageWindow: { usage.window = $0 })
        }
        c.start()
        #expect(released != nil && c.claude != nil)
        c.setUsageWindow(.weekly)
        #expect(released?.window == .weekly)
        registry.setSwitchedOff(["openorbital.claude"])
        #expect(c.claude == nil && released == nil && c.usageWindowSetters.isEmpty)
        c.stop()
    }

    /// F3: a stopped controller follows no recipe switch, and goes away.
    @Test func aStoppedControllerNoLongerFollowsTheRecipesAndIsReleased() {
        let registry = Recipes.registry(off: ["openorbital.music"])
        weak var gone: StandaloneController?
        do {
            let c = make(registry)
            gone = c
            c.start()
            c.stop()
            registry.setSwitchedOff([])
            #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude"])
        }
        #expect(gone == nil)
    }

    /// F4: SolidCraft's rotation lock goes with its recipe (the screen and the lock LED follow).
    @Test func switchingSolidCraftOffDropsItsRotationLock() {
        let registry = Recipes.registry()
        let c = make(registry)
        var lockEvents: [Bool] = []
        c.onLockChanged = { lockEvents.append($0) }
        c.solidCraft?.navBridge = FakeBridge()
        c.start()
        c.frontmostChanged(bundleID: ModuleCatalog.solidCraftApp, pid: 7)   // the rotation lock counts while SolidCraft has the cap
        let ran = c.solidCraft?.run(command: "solidcraft.rotationlock")
        #expect(ran == true)
        #expect(c.isLocked && c.screenState.rotationLocked)
        registry.setSwitchedOff(["openorbital.solidcraft"])
        #expect(!c.isLocked && !c.screenState.rotationLocked && lockEvents.last == false)
        c.stop()
    }

    /// An app whose recipe is off keeps its screen where the recipe's screen is, and is not added as a plain app.
    @Test func aSwitchedOffAppsScreenStaysOnItsRecipesLayer() {
        RecipeRegistry.$override.withValue(Recipes.registry(off: ["openorbital.claude"])) {
            let claude = HelperConfiguration.default.targetBundleID
            var model = DeviceLayouts(device: "spaceMouseEnterprise")
            #expect(model.screenLayoutID(.app(claude)) == "claude")
            let added = model.addApp(claude, name: "Claude")
            #expect(!added)
            model.setDisplayKey(1, to: .media(.mute), in: .app(claude))
            let stored = model.layouts.first { $0.id == "claude" }
            #expect(stored?.isLayer == true && stored?.app == nil && stored?.blocks.count == 1)
            model.resetScreen(.app(claude))
            #expect(model.layouts.isEmpty)
        }
    }
}
