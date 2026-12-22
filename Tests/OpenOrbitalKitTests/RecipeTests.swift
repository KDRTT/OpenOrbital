import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

extension ModuleCommand {
    /// The command as the settings listed it before recipes kept `run`, `icon` and `hint` (task B5).
    var plain: ModuleCommand { ModuleCommand(id, label, symbol: symbol) }
}

extension ModuleBlock {
    /// The block as the settings listed it before recipes kept `keys` (task B5).
    var plain: ModuleBlock { ModuleBlock(kind, label, symbol: symbol, sizes: sizes) }
}

/// Stage A task A1: the recipe validator, the registry, and the three built-in app recipes.
struct BuiltInRecipeTests {
    @Test func theBuiltInRecipesLoadWithNoErrorAndNoSensitivePoint() throws {
        let (recipes, problems) = RecipeRegistry.builtInRecipes()
        #expect(problems.isEmpty, "\(problems)")
        #expect(recipes.map(\.id) == ["openorbital.cad-icons", "openorbital.cadmouse-pro-wireless", "openorbital.claude", "openorbital.music",
                                       "openorbital.solidcraft", "openorbital.spacemouse-enterprise", "openorbital.spacemouse-wireless"])
        // SolidCraft's keystrokes go to SolidCraft itself; nothing else sends, opens or runs a system action.
        for recipe in recipes where recipe.app != nil { #expect(recipe.sensitivePoints.isEmpty, "\(recipe.id): \(recipe.sensitivePoints)") }
        // The devices: two read a device, and the Enterprise's default pairs lock the Mac. Nothing else.
        #expect(recipes.filter { $0.device != nil }.map(\.sensitivePoints) == [
            [],
            [.readsDevice(match: "0x256F:0xC633 page 0x0001"), .systemAction(command: "pair shift+lock", action: .lockMac),
             .systemAction(command: "pair fit+lock", action: .lockMac)],
            [.readsDevice(match: "0x256F:0xC652 page 0xFF00")]])
        #expect(RecipeRegistry.shared.problems.isEmpty, "\(RecipeRegistry.shared.problems.prefix(8))")
        // The language files of Resources/Languages/ load beside them.
        #expect(RecipeRegistry.shared.recipes.filter { $0.language == nil }.map(\.id) == recipes.map(\.id))
    }

    /// The modules are what the Swift constants said before stage A, in the same order.
    @Test func theCatalogueIsWhatItWasBeforeRecipes() {
        func line(_ m: ModuleInfo) -> String {
            [m.id, m.name, m.app, m.summary, m.detail, m.layerID ?? "-", m.layerKey ?? "-", "\(m.callsForUser)"].joined(separator: "|")
        }
        #expect(ModuleCatalog.all.map(line) == [
            "claude|Claude|com.anthropic.claudefordesktop|Screen · side keys · tilt scrolls|Built-in module: chats, usage, voice|claude|V1|true",
            "music|Music|com.apple.Music|Screen · transport · volume|Built-in module: now playing, transport, volume|music|V2|false",
            "solidcraft|SolidCraft|io.tangencylabs.solidcraft|Cap · view keys · Lock locks rotation|Built-in module: the cap through SolidCraft's navigation bridge|-|-|false",
        ])
        #expect(ModuleCatalog.all.map(\.provider) == ["claude", "music", "solidcraft"])
        #expect(ModuleCatalog.module(withID: "claude")?.commands.map(\.plain) == [
            ModuleCommand("claude.newchat", "New chat", symbol: "square.and.pencil"),
            ModuleCommand("claude.sidebar", "Sidebar", symbol: "sidebar.left"),
            ModuleCommand("claude.search", "Search", symbol: "magnifyingglass"),
            ModuleCommand("claude.send", "Send", symbol: "paperplane"),
            ModuleCommand("claude.accept", "Accept", symbol: "checkmark"),
            ModuleCommand("claude.stop", "Stop", symbol: "stop")])
        #expect(ModuleCatalog.module(withID: "claude")?.blocks == [
            ModuleBlock("claude.chats", "Recent chats", symbol: "bubble.left.and.bubble.right", sizes: [3, 6]),
            ModuleBlock("claude.voice", "Voice", symbol: "mic", sizes: [1]),
            ModuleBlock("claude.usage", "Usage gauge", symbol: "gauge.medium", sizes: [3]),
            ModuleBlock("claude.status", "Status", symbol: "info.circle", sizes: [2]),
            ModuleBlock("claude.usageAndStatus", "Usage and status", symbol: "gauge.with.dots.needle.33percent", sizes: [2])])
        #expect(ModuleCatalog.module(withID: "music")?.commands.map(\.plain) == [
            ModuleCommand("music.playpause", "Play / Pause", symbol: "playpause"),
            ModuleCommand("music.previous", "Previous", symbol: "backward.end"),
            ModuleCommand("music.next", "Next", symbol: "forward.end"),
            ModuleCommand("music.volumedown", "Volume down", symbol: "speaker.wave.1"),
            ModuleCommand("music.volumeup", "Volume up", symbol: "speaker.wave.3"),
            ModuleCommand("music.open", "Open Music", symbol: "macwindow")])
        #expect(ModuleCatalog.module(withID: "music")?.blocks == [ModuleBlock("music.nowPlaying", "Now playing", symbol: "music.note", sizes: [3, 6])])
        #expect(ModuleCatalog.solidCraft?.commands.prefix(ShippedSolidCraft.keys.count).map(\.plain) == ShippedSolidCraft.keys.map { ModuleCommand($0.id, $0.label, symbol: $0.symbol) })
        #expect(ModuleCatalog.solidCraft?.blocks.map(\.plain) == ShippedSolidCraft.blocks.map(\.block))
        // Claude's and Music's commands are run by their providers.
        for id in ["openorbital.claude", "openorbital.music"] {
            let app = RecipeRegistry.shared.recipe(id: id)?.app
            #expect(app?.commands.allSatisfy { $0.run == .provider(verb: nil) } == true, "\(id)")
        }
    }

    /// The SolidCraft recipe is what shipped as code in stage 4b (`ShippedSolidCraft`, the frozen fixture; its icons are the
    /// app's own CAD icons since 0.9.3): since step B5
    /// the device runs and draws SolidCraft's keys from it.
    @Test func theSolidCraftRecipeIsWhatShippedAsCode() throws {
        let recipe = try #require(RecipeRegistry.shared.recipe(id: "openorbital.solidcraft")?.app)
        #expect(recipe.app == ModuleCatalog.solidCraftApp && recipe.provider == "solidcraft")
        #expect(recipe.commands.count > ShippedSolidCraft.keys.count)                 // the modes' commands came after 0.9.1
        for (command, key) in zip(recipe.commands, ShippedSolidCraft.keys) {
            #expect(command.id == key.id && command.label == key.label && command.symbol == key.symbol, "\(key.id)")
            #expect(command.icon == key.icon && command.hint == key.hint, "\(key.id)")
            let run: AppRecipe.Run = switch key.job {
            case .view(let name): .provider(verb: "view." + name)
            case .rotationLock: .provider(verb: "rotationlock")
            case .keystroke(let keys): .action(.keystroke(keys, .app(ModuleCatalog.solidCraftApp)))
            }
            #expect(command.run == run, "\(key.id)")
        }
        #expect(recipe.blocks.count == ShippedSolidCraft.blocks.count)
        for (block, entry) in zip(recipe.blocks, ShippedSolidCraft.blocks) {
            #expect(block.kind == entry.block.kind && block.label == entry.block.label && block.symbol == entry.block.symbol)
            #expect(block.sizes == entry.block.sizes && block.keys == entry.keys, "\(block.kind)")
        }
    }

    @Test func anEmptyRegistryGivesNoModulesAndNoCrash() {
        RecipeRegistry.$override.withValue(RecipeRegistry()) {
            #expect(ModuleCatalog.all.isEmpty)
            #expect(ModuleCatalog.module(withID: "claude") == nil && ModuleCatalog.module(withID: "music") == nil && ModuleCatalog.solidCraft == nil)
            #expect(ModuleCatalog.module(forApp: HelperConfiguration.default.targetBundleID) == nil)
            #expect(ModuleCatalog.module(withLayer: "claude") == nil)
            #expect(ModuleCatalog.command("claude.newchat") == nil)
            #expect(ModuleCatalog.block("music.nowPlaying") == nil)
            #expect(ActionText.describe(.command("claude.newchat")) == "claude.newchat")
            #expect(ActionText.short(.showLayer("music")) == "music")
        }
    }

    @Test func eachBuiltInRecipeCanBeMissing() throws {
        let all = RecipeRegistry.builtInRecipes().recipes
        for missing in all where missing.app != nil {
            let registry = try RecipeRegistry(all.filter { $0.id != missing.id })
            RecipeRegistry.$override.withValue(registry) {
                #expect(ModuleCatalog.all.count == 2)
                #expect(ModuleCatalog.module(withID: missing.app!.module) == nil)
            }
        }
    }
}

struct RecipeRegistryTests {
    @Test func theSecondRecipeWithATakenNameIsRefused() throws {
        let registry = try RecipeRegistry([try RecipeFixture.read(RecipeFixture.base)])
        func refused(_ change: (inout [String: Any]) -> Void) -> RecipeError? {
            var recipe = RecipeFixture.base
            recipe["id"] = "com.example.other"; recipe["module"] = "other"; recipe["commands"] = []; recipe["blocks"] = []
            recipe.removeValue(forKey: "screen"); recipe.removeValue(forKey: "app")
            change(&recipe)
            if recipe["app"] == nil { recipe["app"] = "com.example.app-" + (recipe["module"] as! String) }
            do { try registry.add(try RecipeFixture.read(recipe)); return nil } catch { return error as? RecipeError }
        }
        #expect(refused { $0["id"] = "com.example.robot" } == .alreadyLoaded("com.example.robot", at: "id"))
        #expect(refused { $0["module"] = "robot" } == .alreadyLoaded("robot", at: "module"))
        #expect(refused { $0["app"] = "com.example.RobotArm" } == .alreadyLoaded("com.example.RobotArm", at: "app"))
        #expect(refused { $0["commands"] = [["id": "other.go", "label": "Go", "symbol": "play", "run": "media:next"]]; $0["module"] = "other" } == nil)
        #expect(refused { $0["id"] = "com.example.third"; $0["module"] = "robot2"
            $0["blocks"] = [["kind": "robot2.x", "label": "X", "symbol": "x", "sizes": [1], "keys": ["1": ["robot2.y"]]]]
            $0["commands"] = [["id": "robot2.y", "label": "Y", "symbol": "y", "run": "media:mute"]] } == nil)
        #expect(refused { $0["id"] = "com.example.fourth"; $0["module"] = "robot3"; $0["provider"] = "x"
            $0["screen"] = ["layer": "robot", "key": "V3"] } == .alreadyLoaded("robot", at: "screen.layer"))
        #expect(registry.recipes.count == 3)
    }

    @Test func commandIdsAndBlockKindsAreUniqueAcrossRecipes() throws {
        let first = try RecipeFixture.read(RecipeFixture.base)
        var copy = RecipeFixture.base
        copy["id"] = "com.example.copy"
        // Same module: refused for the module first.
        #expect(throws: RecipeError.alreadyLoaded("robot", at: "module")) { _ = try RecipeRegistry([first, try RecipeFixture.read(copy)]) }
        // Command and block clashes need the same module prefix, so build two registries' worth by hand.
        let registry = RecipeRegistry()
        try registry.add(first)
        var app = try #require(first.app)
        app.header.id = "com.example.copy"; app.module = "robot2"; app.app = "com.example.Copy"; app.screen = nil; app.blocks = []
        #expect(throws: RecipeError.alreadyLoaded("robot.home", at: "commands[0].id")) {
            try registry.add(ValidatedRecipe(recipe: .app(app), source: .user, sensitivePoints: []))
        }
        app.commands = []; app.blocks = try #require(first.app).blocks
        #expect(throws: RecipeError.alreadyLoaded("robot.moves", at: "blocks[0].kind")) {
            try registry.add(ValidatedRecipe(recipe: .app(app), source: .user, sensitivePoints: []))
        }
    }

    @Test func theRegistryCanBeReadFromManyThreadsAtOnce() async {
        let registry = RecipeRegistry(loader: { RecipeRegistry.builtInRecipes() })
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<32 { group.addTask { registry.modules.count } }
            for await count in group { #expect(count == 3) }
        }
    }
}

/// A user recipe for tests, changed one field at a time.
enum RecipeFixture {
    static var base: [String: Any] { [
        "format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": "com.example.robot", "name": "Robot arm",
        "app": "com.example.RobotArm", "module": "robot", "summary": "Arm", "detail": "Moves the arm", "provider": "robot",
        "screen": ["layer": "robot", "key": "V3"],
        "commands": [
            ["id": "robot.home", "label": "Home", "symbol": "house", "icon": "house", "hint": "H", "run": "key:h@com.example.RobotArm"],
            ["id": "robot.grip", "label": "Grip", "symbol": "hand.raised", "run": "provider:grip"],
            ["id": "robot.play", "label": "Play", "symbol": "play", "run": "media:playPause"],
            ["id": "robot.copy", "label": "Copy", "symbol": "doc.on.doc", "run": "key:cmd+c@front"],
        ],
        "blocks": [
            ["kind": "robot.moves", "label": "Moves", "symbol": "arrow.up", "sizes": [1, 2], "keys": ["1": ["robot.home"], "2": ["robot.home", "robot.grip"]]],
            ["kind": "robot.live", "label": "Live", "symbol": "gauge.medium", "sizes": [3]],
        ],
    ] }

    static func data(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    static func read(_ object: [String: Any], source: RecipeSource = .user) throws -> ValidatedRecipe {
        try RecipeValidator.read(data(object), source: source)
    }

    /// The error a changed copy of `base` gives; nil when it is accepted.
    static func error(source: RecipeSource = .user, _ change: (inout [String: Any]) -> Void) -> RecipeError? {
        var recipe = base
        change(&recipe)
        do { _ = try read(recipe, source: source); return nil } catch { return error as? RecipeError }
    }

    static func command(_ fields: [String: Any]) -> (inout [String: Any]) -> Void {
        { $0["commands"] = [["id": "robot.x", "label": "X", "symbol": "x", "run": "media:mute"].merging(fields) { $1 }]; $0["blocks"] = [] }
    }

    static func block(_ fields: [String: Any]) -> (inout [String: Any]) -> Void {
        { $0["blocks"] = [["kind": "robot.b", "label": "B", "symbol": "b", "sizes": [3]].merging(fields) { $1 }]
          $0["commands"] = [["id": "robot.x", "label": "X", "symbol": "x", "run": "media:mute"]] }
    }
}

/// One refusal per rule of the contract and its rulings.
struct RecipeValidatorTests {
    typealias F = RecipeFixture

    @Test func theFixtureIsAcceptedWithWhatItDoes() throws {
        let recipe = try F.read(F.base)
        let app = try #require(recipe.app)
        #expect(app.commands.map(\.run.text) == ["key:h@com.example.RobotArm", "provider:grip", "media:playPause", "key:cmd+c@front"])
        #expect(app.blocks[0].keys?[2] == ["robot.home", "robot.grip"] && app.blocks[1].keys == nil)
        // A keystroke to its own app or to the app in front is not a sensitive point.
        #expect(recipe.sensitivePoints.isEmpty)
        #expect(app.callsForUser == false && app.screen == .init(layer: "robot", key: "V3"))
    }

    @Test func onlyAppAndModuleAreRequired() throws {
        let minimal: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": "com.example.min",
                                      "name": "Min", "app": "com.example.Min", "module": "min"]
        let app = try #require(try F.read(minimal).app)
        #expect(app.summary == "" && app.detail == "" && app.commands.isEmpty && app.blocks.isEmpty && app.provider == nil)
        #expect(F.error { $0.removeValue(forKey: "app") } == .missing("app"))
        #expect(F.error { $0.removeValue(forKey: "module") } == .missing("module"))
        #expect(F.error { $0.removeValue(forKey: "name") } == .missing("name"))
        #expect(F.error { $0["commands"] = "none" } == .wrongType("commands"))
        // Unknown fields are ignored.
        #expect(F.error { $0["colour"] = "red" } == nil)
    }

    @Test func fileRules() {
        var big = F.base
        big["detail"] = String(repeating: "x", count: RecipeValidator.maxBytes)
        #expect(throws: RecipeError.tooBig(bytes: F.data(big).count)) { try RecipeValidator.read(F.data(big), source: .user) }

        var deep: Any = ["x": 1]
        for _ in 0..<16 { deep = ["x": deep] }
        var tooDeep = F.base; tooDeep["extra"] = deep
        #expect(throws: RecipeError.tooDeep) { try F.read(tooDeep) }
        // Brackets inside text don't count.
        #expect(F.error { $0["detail"] = String(repeating: "[{", count: 50) } == nil)

        #expect(throws: RecipeError.notJSON) { try RecipeValidator.read(Data("[1, 2]".utf8), source: .user) }
        #expect(throws: RecipeError.notJSON) { try RecipeValidator.read(Data("{nope".utf8), source: .user) }
        #expect(throws: RecipeError.notUTF8) { try RecipeValidator.read(Data([0x7B, 0xFF, 0xFE, 0x7D]), source: .user) }
    }

    @Test func headerRules() {
        #expect(F.error { $0["format"] = "openorbital.layout" } == .notARecipe)
        #expect(F.error { $0.removeValue(forKey: "format") } == .notARecipe)
        #expect(F.error { $0["formatVersion"] = 3 } == .newerVersion(3))
        #expect(F.error { $0["formatVersion"] = 0 } == .badValue("formatVersion", "0"))
        #expect(F.error { $0["formatVersion"] = "1" } == .wrongType("formatVersion"))
        #expect(F.error { $0["kind"] = "plugin" } == .unknownKind("plugin"))
        #expect(F.error { $0["kind"] = "script" } == .unknownKind("script"))
        #expect(F.error { $0["id"] = "Com.Example" } == .badID("Com.Example"))
        #expect(F.error { $0["id"] = "-robot" } == .badID("-robot"))
        #expect(F.error { $0["id"] = String(repeating: "a", count: 65) } == .badID(String(repeating: "a", count: 65)))
        #expect(F.error { $0["id"] = "robot\n" } == .badID("robot\n"))
        #expect(F.error { $0["id"] = "openorbital.robot" } == .reservedID("openorbital.robot"))
        #expect(F.error(source: .builtIn) { $0["id"] = "openorbital.robot" } == nil)
        #expect(F.error { $0["name"] = "" } == .textLength("name", min: 1, max: 80))
        #expect(F.error { $0["version"] = String(repeating: "1", count: 81) } == .textLength("version", min: 0, max: 80))
        #expect(F.error { $0["author"] = "A\u{0007}" } == .badCharacter("author"))
    }

    @Test func textRule() {
        #expect(F.error { $0["name"] = "Robot\u{0000}arm" } == .badCharacter("name"))
        #expect(F.error { $0["name"] = "Robot\narm" } == .badCharacter("name"))
        #expect(F.error { $0["name"] = "Robot\u{0085}" } == .badCharacter("name"))
        for override in ["\u{200E}", "\u{200F}", "\u{202A}", "\u{202E}", "\u{2066}", "\u{2069}"] {
            #expect(F.error { $0["name"] = "Robot" + override + "arm" } == .badCharacter("name"))
        }
        #expect(F.error { $0["name"] = String(repeating: "é", count: 80) } == nil)
        #expect(F.error { $0["name"] = String(repeating: "x", count: 81) } == .textLength("name", min: 1, max: 80))
        #expect(F.error { $0["summary"] = String(repeating: "x", count: 121) } == .textLength("summary", min: 0, max: 120))
        #expect(F.error { $0["detail"] = String(repeating: "x", count: 121) } == .textLength("detail", min: 0, max: 120))
        #expect(F.error(F.command(["label": String(repeating: "x", count: 41)])) == .textLength("commands[0].label", min: 1, max: 40))
        #expect(F.error(F.command(["hint": "1234567"])) == .textLength("commands[0].hint", min: 1, max: 6))
        #expect(F.error(F.block(["label": String(repeating: "x", count: 41), "keys": ["3": ["robot.x", "robot.x", "robot.x"]]]))
                == .textLength("blocks[0].label", min: 1, max: 40))
    }

    @Test func appFieldRules() {
        #expect(F.error { $0["app"] = "com.example/robot" } == .badValue("app", "com.example/robot"))
        #expect(F.error { $0["app"] = String(repeating: "a", count: 156) } == .badValue("app", String(repeating: "a", count: 156)))
        #expect(F.error { $0["module"] = "Robot" } == .badValue("module", "Robot"))
        #expect(F.error { $0["module"] = "1robot" } == .badValue("module", "1robot"))
        #expect(F.error { $0["provider"] = "Bad Provider" } == .badValue("provider", "Bad Provider"))
        #expect(F.error { $0["provider"] = "unknown" } == nil)
        #expect(F.error { $0.removeValue(forKey: "provider"); $0["blocks"] = []; $0["commands"] = []; $0["callsForUser"] = false }
                == .needsProvider(at: "callsForUser"))
        #expect(F.error { $0["callsForUser"] = "yes" } == .wrongType("callsForUser"))
        #expect(F.error { $0["screen"] = ["layer": "robot arm", "key": "V1"] } == .badValue("screen.layer", "robot arm"))
        #expect(F.error { $0["screen"] = ["layer": "Robot.Arm-1", "key": "V1"] } == nil)
        #expect(F.error { $0["screen"] = ["layer": "robot", "key": "V4"] } == .badValue("screen.key", "V4"))
        #expect(F.error { $0["screen"] = ["layer": "robot"] } == .missing("screen.key"))
    }

    @Test func commandRules() {
        #expect(F.error(F.command(["id": "claude.newchat"])) == .outsideModule("claude.newchat", module: "robot", at: "commands[0].id"))
        #expect(F.error(F.command(["id": "robot."])) == .outsideModule("robot.", module: "robot", at: "commands[0].id"))
        #expect(F.error(F.command(["id": "robot.new-chat"])) == .badValue("commands[0].id", "robot.new-chat"))
        #expect(F.error(F.command(["id": "robot.newChat"])) == nil)   // released ids contain capitals
        #expect(F.error(F.command(["symbol": "Square"])) == .badValue("commands[0].symbol", "Square"))
        #expect(F.error(F.command(["icon": "Arrow_up"])) == .badValue("commands[0].icon", "Arrow_up"))
        #expect(F.error(F.command(["label": ""])) == .textLength("commands[0].label", min: 1, max: 40))
        #expect(F.error { $0["commands"] = [["id": "robot.a", "label": "A", "symbol": "a", "run": "media:mute"],
                                            ["id": "robot.a", "label": "B", "symbol": "b", "run": "media:next"]] } == .duplicate("robot.a", at: "commands[1].id"))
        #expect(F.error { $0["commands"] = Array(repeating: ["id": "robot.a"], count: 201) } == .tooMany("commands", max: 200))
        #expect(F.error { $0["commands"] = ["robot.a"] } == .wrongType("commands[0]"))
    }

    @Test func runRules() {
        func run(_ text: String) -> RecipeError? { F.error(F.command(["run": text])) }
        #expect(run("builtin") == .badRun("builtin", at: "commands[0].run"))
        #expect(run("none") == .badRun("none", at: "commands[0].run"))
        #expect(run("command:claude.newchat") == .badRun("command:claude.newchat", at: "commands[0].run"))
        #expect(run("layer:claude") == .badRun("layer:claude", at: "commands[0].run"))
        #expect(run("shell:rm -rf") == .badRun("shell:rm -rf", at: "commands[0].run"))
        #expect(run("provider:") == .badRun("provider:", at: "commands[0].run"))
        #expect(run("provider:do it") == .badRun("provider:do it", at: "commands[0].run"))
        #expect(run("provider:view.top") == nil)
        #expect(run("key:CMD+K") == .badRun("key:CMD+K", at: "commands[0].run"))
        #expect(run("key:hello") == .badRun("key:hello", at: "commands[0].run"))
        #expect(run("key:cmd+k@") == .badRun("key:cmd+k@", at: "commands[0].run"))
        #expect(run("key:cmd+k@com/example") == .badRun("key:cmd+k@com/example", at: "commands[0].run"))
        #expect(run("key:cmd+shift+k@front") == nil && run("key:return") == nil)
        #expect(run("media:louder") == .badRun("media:louder", at: "commands[0].run"))
        #expect(run("system:reboot") == .badRun("system:reboot", at: "commands[0].run"))
        #expect(run("open:http://example.com") == .badOpen("http://example.com", at: "commands[0].run"))
        #expect(run("open:file:///etc/passwd") == .badOpen("file:///etc/passwd", at: "commands[0].run"))
        #expect(run("open:robot://go") == .badOpen("robot://go", at: "commands[0].run"))
        #expect(run("open:https://") == .badOpen("https://", at: "commands[0].run"))
        #expect(run("open:https://example.com/a b") == .badOpen("https://example.com/a b", at: "commands[0].run"))
        #expect(run("open:https://example.com/robot") == nil && run("open:com.apple.Music") == nil)
        #expect(run("open:https://example.com/" + String(repeating: "a", count: 200))
                == .textLength("commands[0].run", min: 1, max: 200))
        #expect(run("open:https://example.com/\u{202E}") == .badCharacter("commands[0].run"))
        // A provider command needs a provider.
        #expect(F.error { $0.removeValue(forKey: "provider"); $0["blocks"] = []; F.command(["run": "provider"])(&$0) }
                == .needsProvider(at: "commands[0].run"))
    }

    @Test func sensitivePoints() throws {
        func points(_ run: String) throws -> [SensitivePoint] {
            var recipe = F.base
            F.command(["run": run])(&recipe)
            return try F.read(recipe).sensitivePoints
        }
        #expect(try points("key:cmd+q@com.apple.finder") == [.keystrokeToOtherApp(command: "robot.x", keys: "cmd+q", target: "com.apple.finder")])
        #expect(try points("key:cmd+q@com.example.RobotArm").isEmpty)
        #expect(try points("key:cmd+q@front").isEmpty)
        #expect(try points("open:https://example.com") == [.opensLink(command: "robot.x", link: "https://example.com", host: "example.com", encrypted: true)])
        #expect(try points("open:com.apple.Music") == [.opens(command: "robot.x", thing: "com.apple.Music")])
        #expect(try points("system:lockMac") == [.systemAction(command: "robot.x", action: .lockMac)])
        #expect(try points("media:mute").isEmpty && points("provider").isEmpty)
        #expect(SensitivePoint.systemAction(command: "robot.x", action: .lockMac).description == "robot.x runs “Lock the Mac”.")
    }

    @Test func blockRules() {
        let three = ["robot.x", "robot.x", "robot.x"]
        #expect(F.error(F.block(["kind": "music.b"])) == .outsideModule("music.b", module: "robot", at: "blocks[0].kind"))
        #expect(F.error(F.block(["symbol": "B"])) == .badValue("blocks[0].symbol", "B"))
        #expect(F.error(F.block(["label": ""])) == .textLength("blocks[0].label", min: 1, max: 40))
        #expect(F.error(F.block(["sizes": [4]])) == .badValue("blocks[0].sizes", "4"))
        #expect(F.error(F.block(["sizes": [3, 3]])) == .badValue("blocks[0].sizes", "3"))
        #expect(F.error(F.block(["sizes": []])) == .badBlockKeys(at: "blocks[0].sizes", reason: "a block has at least one size"))
        #expect(F.error(F.block(["keys": ["3": ["robot.x", "robot.x"]]]))
                == .badBlockKeys(at: "blocks[0].keys.3", reason: "size 3 names 2 commands, not 3"))
        #expect(F.error(F.block(["keys": ["3": three, "6": three + three]]))
                == .badBlockKeys(at: "blocks[0].keys", reason: "“6” is not one of the block's sizes"))
        #expect(F.error(F.block(["sizes": [3, 6], "keys": ["3": three]]))
                == .badBlockKeys(at: "blocks[0].keys", reason: "it has no keys for size 6"))
        #expect(F.error(F.block(["keys": ["3": ["robot.x", "robot.x", "claude.newchat"]]]))
                == .badBlockKeys(at: "blocks[0].keys.3", reason: "“claude.newchat” is not a command of this recipe"))
        #expect(F.error { F.command([:])(&$0); F.block(["keys": ["3": three]])(&$0) } == nil)
        // Without keys the provider draws it: a recipe without a provider can't have one.
        #expect(F.error { $0.removeValue(forKey: "provider"); F.block([:])(&$0); $0["commands"] = [] }
                == .needsProvider(at: "blocks[0]"))
        #expect(F.error { $0["blocks"] = [["kind": "robot.a", "label": "A", "symbol": "a", "sizes": [1]],
                                          ["kind": "robot.a", "label": "A", "symbol": "a", "sizes": [1]]] } == .duplicate("robot.a", at: "blocks[1].kind"))
        #expect(F.error { $0["blocks"] = Array(repeating: ["kind": "robot.a"], count: 51) } == .tooMany("blocks", max: 50))
    }

    @Test func everyErrorHasASentence() {
        let errors: [RecipeError] = [.tooBig(bytes: 3_000_000), .newerVersion(2), .reservedID("openorbital.x"),
                                     .badOpen("ftp://x", at: "commands[0].run"), .alreadyLoaded("x", at: "id")]
        for error in errors { #expect(error.description.hasSuffix(".") && error.description.count > 20, "\(error)") }
        #expect(RecipeError.newerVersion(2).description.contains("Update Open Orbital"))
    }
}

/// Real recipes and layout files of every released format version (`Tests/Fixtures/recipes/`): each must keep loading as a
/// user's file, through the validator its extension names.
struct RecipeFixtureFileTests {
    @Test func everyFixtureLoadsAsAUserRecipe() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { [RecipeValidator.fileExtension, LayoutFile.fileExtension].contains($0.pathExtension) }
        #expect(files.contains { $0.pathExtension == RecipeValidator.fileExtension })
        #expect(files.contains { $0.pathExtension == LayoutFile.fileExtension })
        for file in files {
            do {
                let data = try Data(contentsOf: file)
                if file.pathExtension == LayoutFile.fileExtension {
                    // An example may name a recipe that is not loaded: those keys load as unavailable.
                    _ = try LayoutValidator.readFile(data, device: DeviceKind.spaceMouseEnterprise.settingsKey)
                } else {
                    _ = try RecipeValidator.read(data, source: .user)
                }
            } catch { Issue.record("\(file.lastPathComponent): \(error)") }
        }
    }
}
