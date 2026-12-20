import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Step B4: the registry holds built-in and added recipes; tombstones keep a removed recipe's name for its keys.
struct RegistryUserRecipesTests {
    typealias F = ScanFixture
    static var robotArm: ValidatedRecipe { RecipeModuleFixture.robotArm }
    static var lights: ValidatedRecipe { RecipeModuleFixture.lights }

    static func user(_ data: Data) -> ValidatedRecipe { try! RecipeValidator.read(data, source: .user) }

    /// Counts the registry's change notices while `body` runs.
    static func notices(_ registry: RecipeRegistry, _ body: () -> Void) -> Int {
        nonisolated(unsafe) var told = 0
        let observer = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: registry, queue: nil) { _ in told += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        body()
        return told
    }

    @Test func addedRecipesComeInOneChangeAfterTheBuiltInOnes() {
        let registry = RecipeRegistry(loader: { RecipeRegistry.builtInRecipes() })
        var problems: [RecipeProblem] = []
        // The first call also loads the built-in recipes; they still come first.
        #expect(Self.notices(registry) { problems = registry.setUserRecipes([Self.robotArm, Self.lights]) } == 1)
        #expect(problems.isEmpty && registry.problems.isEmpty)
        #expect(registry.modules.map(\.id) == ["claude", "music", "solidcraft", "robotarm", "lights"])
        #expect(registry.userRecipes.map(\.id) == [Self.robotArm.id, Self.lights.id])
        // The same again: nothing changed, nobody is told.
        #expect(Self.notices(registry) { registry.setUserRecipes([Self.robotArm, Self.lights]) } == 0)
        // Replaced in one step.
        #expect(Self.notices(registry) { registry.setUserRecipes([Self.lights]) } == 1)
        #expect(registry.modules.map(\.id) == ["claude", "music", "solidcraft", "lights"])
        // A reload of the built-in recipes keeps the added ones, after them.
        registry.reload()
        #expect(registry.modules.map(\.id) == ["claude", "music", "solidcraft", "lights"])
        // None: today's behaviour.
        registry.setUserRecipes([])
        #expect(registry.modules.map(\.id) == ["claude", "music", "solidcraft"] && registry.problems.isEmpty)
    }

    @Test func anAddedRecipeThatClashesWithABuiltInOneIsSetAside() {
        let clashes: [(Data, String)] = [
            (F.appJSON(id: "com.example.my-claude", app: "com.anthropic.claudefordesktop", module: "myclaude", name: "My Claude"),
             "a recipe for the app “com.anthropic.claudefordesktop”"),
            (F.appJSON(id: "com.example.my-music", app: "com.apple.Music", module: "mymusic", name: "My Music"), "a recipe for the app “com.apple.Music”"),
        ]
        for (data, what) in clashes {
            let registry = Recipes.registry()
            let mine = Self.user(data)
            let problems = registry.setUserRecipes([mine, Self.robotArm])
            #expect(problems.count == 1)
            guard case .setAside(let id, let name, let builtIn, let found) = problems.first else { Issue.record("\(problems)"); continue }
            #expect(id == mine.id && name == mine.recipe.header.name && found == what, "\(found)")
            #expect(["Claude", "Music"].contains(builtIn))
            #expect(problems.first?.code == "set-aside" && problems.first?.recipeID == mine.id)
            #expect(!registry.recipes.contains { $0.id == mine.id } && registry.setAsideRecipes.map(\.id) == [mine.id])
            #expect(registry.userRecipes.map(\.id) == [Self.robotArm.id])            // the others still load
            #expect(registry.problems == problems)
        }
        // A screen layer.
        let layered = RecipeModuleFixture.recipe(["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": "com.example.layer",
            "name": "Layer", "app": "com.example.layer", "module": "layer", "screen": ["layer": "claude", "key": "V3"]])
        let registry = Recipes.registry()
        guard case .setAside(_, _, "Claude", let what) = registry.setUserRecipes([layered]).first else { Issue.record("no clash"); return }
        #expect(what == "the screen layer “claude”")
        // Its keys show its name; Claude's own keys are untouched.
        #expect(registry.unavailableModules == ["layer": "Layer"])
    }

    @Test func aSwitchedOffBuiltInRecipeStillCounts() {
        let registry = Recipes.registry(off: ["openorbital.claude"])
        let mine = Self.user(F.appJSON(id: "com.example.my-claude", app: "com.anthropic.claudefordesktop", module: "myclaude"))
        #expect(registry.setUserRecipes([mine]).map(\.code) == ["set-aside"])
        // The switched-off built-in keeps its own keys' name.
        #expect(registry.unavailableModules["claude"] == "Claude" && registry.unavailableModules["myclaude"] == "Myclaude")
    }

    @Test func twoAddedRecipesThatClash() {
        let registry = Recipes.registry()
        let second = Self.user(F.appJSON(id: "com.example.arm-two", app: "com.example.robotarm", module: "armtwo", name: "Arm Two"))
        let problems = registry.setUserRecipes([Self.robotArm, second])
        #expect(problems == [.clash(id: second.id, name: "Arm Two", other: "Robot Arm", what: "a recipe for the app “com.example.robotarm”")])
        #expect(problems.first?.description == "“Arm Two” is set aside: “Robot Arm” already has a recipe for the app “com.example.robotarm”.")
        #expect(registry.userRecipes.map(\.id) == [Self.robotArm.id])
        // A switched-off added recipe still counts.
        registry.setSwitchedOff([Self.robotArm.id])
        #expect(registry.setUserRecipes([Self.robotArm, second]).map(\.code) == ["clash"])
        // One id twice: the second is dropped.
        #expect(registry.setUserRecipes([Self.lights, Self.lights]).isEmpty && registry.userRecipes.count == 1)
    }

    @Test func reloadingUsesTheLoader() {
        let registry = Recipes.registry()
        #expect(registry.reloadUserRecipes().isEmpty && registry.userRecipes.isEmpty)
        let scanProblem = RecipeProblem.unreadable(file: "x.openorbital-recipe", code: "not-json", sentence: "s")
        registry.setUserLoader { UserRecipes(recipes: [RegistryUserRecipesTests.robotArm], problems: [scanProblem]) }
        var problems: [RecipeProblem] = []
        #expect(Self.notices(registry) { problems = registry.reloadUserRecipes() } == 1)
        #expect(problems == [scanProblem] && registry.userRecipes.map(\.id) == [Self.robotArm.id] && registry.problems == [scanProblem])
    }

    @Test func builtInProblemsAreStructured() {
        let registry = RecipeRegistry(loader: { ([], ["broken.openorbital-recipe: The recipe has no module."]) })
        #expect(registry.problems == [.builtInBroken(file: "broken.openorbital-recipe", sentence: "The recipe has no module.")])
        #expect(RecipeRegistry.shared.problems.isEmpty, "\(RecipeRegistry.shared.problems.prefix(8))")
        // Every code is stable.
        let all: [RecipeProblem] = [.unreadable(file: "", code: "", sentence: ""), .setAside(id: "", name: "", builtIn: "", what: ""),
                                    .clash(id: "", name: "", other: "", what: ""), .missing(id: "", name: ""),
                                    .approvedCopyChanged(id: "", name: ""), .tooMany(count: 0), .builtInBroken(file: "", sentence: "")]
        #expect(all.map(\.code) == ["unreadable", "set-aside", "clash", "missing", "approved-copy-changed", "too-many", "built-in-broken"])
        // File text is quoted, cut and cleaned.
        let text = RecipeProblem.missing(id: "x", name: "Robot\u{2028}Arm " + String(repeating: "x", count: 50)).description
        #expect(!text.contains("\u{2028}") && text.contains("…") && text.hasPrefix("“"))
    }

    @Test func aRemovedRecipesKeysSayWhichRecipeTheyNeed() {
        let registry = Recipes.registry()
        registry.setUserRecipes([], removed: [Self.robotArm.id: RemovedRecipeRecord(name: "Robot Arm", module: "robotarm"),
                                              "com.example.icons": RemovedRecipeRecord(name: "CAD Icons", prefix: "cad"),
                                              "com.example.fake": RemovedRecipeRecord(name: "Fake Claude", module: "claude")])
        #expect(registry.unavailableModules == ["robotarm": "Robot Arm"])          // a loaded module's tombstone counts for nothing
        RecipeRegistry.$override.withValue(registry) {
            #expect(ModuleCatalog.switchedOffCommand("robotarm.grip")! == ("Robot Arm", "robotarm.grip"))
            #expect(ModuleCatalog.switchedOffBlock("robotarm.grip")! == ("Robot Arm", "robotarm.grip"))
            #expect(ActionText.describe(.command("robotarm.home")) == "Robot Arm › robotarm.home (needs the Robot Arm recipe)")
            #expect(ModuleCatalog.switchedOffCommand("claude.newchat") == nil && ModuleCatalog.switchedOffCommand("other.x") == nil)
        }
        // Added again: the tombstone no longer counts (its module is loaded).
        registry.setUserRecipes([Self.robotArm])
        #expect(registry.unavailableModules.isEmpty)
        // Switched off: the recipe's own labels.
        registry.setSwitchedOff([Self.robotArm.id])
        #expect(registry.unavailableCommand("robotarm.grip")! == ("Robot Arm", "Grip"))
    }

    @Test func aLayoutThatUsesARemovedRecipeSurvivesALoadAndASave() {
        let defaults = Recipes.defaults()
        let layout = Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise",
                            blocks: [Block(kind: "robotarm.grip", keys: [1, 2, 3]), .action(.command("robotarm.home"), key: 4)],
                            keys: ["esc": .command("robotarm.stop")])
        var layouts = DeviceLayouts(device: "spaceMouseEnterprise", layouts: [layout], pinned: [.action(.command("robotarm.mute"), key: 12)])
        layouts.save(to: defaults)
        let before = LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise")
        let pinned = LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise")
        let registry = Recipes.registry()
        for step in ["added", "removed", "nothing known"] {
            switch step {
            case "added": registry.setUserRecipes([Self.robotArm], removed: [:])
            case "removed": registry.setUserRecipes([], removed: [Self.robotArm.id: RemovedRecipeRecord(name: "Robot Arm", module: "robotarm")])
            default: registry.setUserRecipes([], removed: [:])
            }
            RecipeRegistry.$override.withValue(registry) {
                var loaded = DeviceLayouts.load(from: defaults, device: "spaceMouseEnterprise")
                _ = loaded.apps; _ = loaded.screen(.anyApp); _ = loaded.sizes(ofBlockAt: 1, .anyApp)
                loaded.save(to: defaults)
                #expect(LayoutStore.layouts(in: defaults, device: "spaceMouseEnterprise") == before, "\(step)")
                #expect(LayoutStore.pinned(in: defaults, device: "spaceMouseEnterprise") == pinned, "\(step)")
            }
        }
    }
}

/// Step B4 through the controller with the fake device: adding, updating and removing at run time.
@MainActor
struct RegistryUserRecipesControllerTests {
    typealias F = ScanFixture
    final class Spy { var sent: [(String, pid_t)] = []; var media: [MediaKey] = [] }

    func make(_ registry: RecipeRegistry, spy: Spy) -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 },
            pid: { $0 == RecipeModuleFixture.robotArmApp ? 55 : 66 }, media: { spy.media.append($0); return true }),
            settings: Recipes.defaults(), registry: registry)
    }

    func press(_ c: StandaloneController, key: Int) {
        c.handle(.key(code: RecipeModuleTests.code(key), down: true)); c.handle(.key(code: 0, down: false))
    }

    static let app = "com.example.other"

    /// The front app's own layout with these blocks.
    static func own(_ blocks: [Block]) -> Layout {
        Layout(id: app, name: "Other", device: "spaceMouseEnterprise", app: app, blocks: blocks)
    }

    /// Starts the controller with the app `com.example.other` in front, and leaves the V1 layer (Claude's screen), so
    /// that app's own layout shows.
    func start(_ c: StandaloneController) {
        c.start()
        c.frontmostChanged(bundleID: "com.example.other", pid: 9)
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))
        #expect(c.screenState.layout?.id == Self.app)
    }

    /// The recipe module serves an added recipe's keys (it also serves SolidCraft's, which are drawn from its recipe).
    func serves(_ c: StandaloneController, _ command: String) -> Bool { c.screenState.recipeKeys[command] != nil }

    static var layout: Layout {
        own([Block(kind: "robotarm.grip", keys: [1, 2, 3]), .action(.command("robotarm.home"), key: 4),
             .action(.command("lights.on"), key: 5)])
    }

    @Test func addingUpdatingAndRemovingAtRunTime() throws {
        let f = ApprovalFixture(registry: Recipes.registry())
        let spy = Spy()
        weak var released: StandaloneController?
        do {
            let c = make(f.registry, spy: spy)
            released = c
            c.layouts = [Self.layout]
            start(c)
            #expect(!serves(c, "robotarm.home"))
            press(c, key: 4)
            #expect(spy.sent.isEmpty && c.screenState.note == "Unknown command")

            // Added: its keys work at once.
            try f.approvals.approve(F.robotArm, from: .file)
            #expect(serves(c, "robotarm.home") && c.screenState.unavailable.isEmpty)
            press(c, key: 1)
            #expect(spy.sent.map(\.0) == [RecipeModuleTests.shortcut("space")] && spy.sent.map(\.1) == [55])

            // Updated: the new bytes run (a label changed, so the key's tile changed).
            let before = c.screenState.recipeKeys["robotarm.grip"]
            try f.approvals.approve(F.robotArmChanged, from: .file)
            #expect(c.screenState.recipeKeys["robotarm.grip"]?.face.label == "Grab" && c.screenState.recipeKeys["robotarm.grip"] != before)

            // Two at once: a second added recipe.
            try f.approvals.approve(F.appJSON(id: "com.example.lights-recipe", app: "com.example.lights", module: "lights",
                                              commands: [["id": "lights.on", "label": "On", "symbol": "lightbulb", "run": "media:mute"]]), from: .file)
            press(c, key: 5)
            #expect(spy.media == [.mute])
            #expect(c.modules.filter { $0 is RecipeModule }.count == 1)

            // Removed: its keys stay, show its name, and do nothing.
            try f.approvals.remove(id: F.robotArmID)
            #expect(c.screenState.unavailable == ["robotarm": "Robot Arm"])
            spy.sent = []
            press(c, key: 4)
            #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
            press(c, key: 2)
            #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
            #expect(c.layouts == [Self.layout])
            #expect(c.screenState.recipeKeys["robotarm.grip"] == nil && c.screenState.recipeBlocks["robotarm.grip"] == nil)

            // The last added recipe removed: no recipe module is left running.
            try f.approvals.remove(id: "com.example.lights-recipe")
            #expect(c.screenState.recipeKeys.keys.allSatisfy { $0.hasPrefix("solidcraft.") })
            #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude", "music"] && c.modules.count == 4)
            c.stop()
            // A stopped controller follows nothing.
            try f.approvals.approve(F.robotArm, from: .file)
            #expect(!serves(c, "robotarm.home"))
        }
        #expect(released == nil)
    }

    @Test func anAddedRecipeSwitchedOffThroughTheSetting() {
        let registry = Recipes.registry()
        registry.setUserRecipes([RecipeModuleFixture.robotArm])
        let defaults = Recipes.defaults()
        let store = SettingsStore(defaults: defaults, registry: registry, linked: false)
        let spy = Spy()
        let c = make(registry, spy: spy)
        c.layouts = [Self.layout]
        start(c)
        store.setRecipe(F.robotArmID, on: false)
        #expect(AppSettings(defaults: defaults).recipesOff == [F.robotArmID])
        #expect(c.screenState.unavailable == ["robotarm": "Robot Arm"] && !serves(c, "robotarm.home"))
        press(c, key: 4)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
        // A reload of the added recipes keeps it off.
        registry.setUserRecipes([RecipeModuleFixture.robotArm, RecipeModuleFixture.lights])
        #expect(registry.isSwitchedOff(F.robotArmID) && registry.modules.map(\.id).contains("lights") && !registry.modules.map(\.id).contains("robotarm"))
        store.setRecipe(F.robotArmID, on: true)
        press(c, key: 4)
        #expect(spy.sent.map(\.1) == [55] && c.screenState.unavailable.isEmpty)
        c.stop()
    }

    @Test func aSetAsideRecipesKeysShowItsName() {
        let registry = Recipes.registry()
        let mine = RegistryUserRecipesTests.user(F.appJSON(id: "com.example.my-music", app: "com.apple.Music", module: "mymusic", name: "My Music"))
        registry.setUserRecipes([mine])
        let c = make(registry, spy: Spy())
        c.layouts = [Self.own([.action(.command("mymusic.go"), key: 4)])]
        start(c)
        #expect(c.screenState.unavailable == ["mymusic": "My Music"])
        press(c, key: 4)
        #expect(c.screenState.note == "Needs the My Music recipe")
        c.stop()
    }

    @Test func anEmptyFolderIsTodaysBehaviour() {
        let f = ApprovalFixture(registry: Recipes.registry())
        let before = f.registry.modules
        #expect(RegistryUserRecipesTests.notices(f.registry) { f.approvals.load() } == 0)
        #expect(f.registry.modules == before && f.registry.problems.isEmpty && f.settings.recipesRemoved.isEmpty)
    }
}
