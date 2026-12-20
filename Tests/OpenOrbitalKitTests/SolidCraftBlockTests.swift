import Testing
import AppKit
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// SolidCraft's keys and blocks as they shipped in stage 4b (the FigCraft spec), when they were Swift constants
/// (`SolidCraftBlocks`). Since step B5 they come from SolidCraft's recipe and the recipe module runs and draws them; this
/// frozen copy is the fixture the recipe is checked against. Change it only on purpose.
enum ShippedSolidCraft {
    enum Job: Equatable { case view(String), rotationLock, keystroke(String) }
    struct Key { var id, label, icon, symbol: String; var hint: String?; var job: Job }

    static func view(_ name: String, _ label: String, _ icon: String, _ symbol: String) -> Key {
        Key(id: "solidcraft.view." + name, label: label, icon: icon, symbol: symbol, hint: nil, job: .view(name))
    }

    static func tool(_ id: String, _ label: String, _ keys: String, hint: String, _ icon: String, _ symbol: String) -> Key {
        Key(id: "solidcraft." + id, label: label, icon: icon, symbol: symbol, hint: hint, job: .keystroke(keys))
    }

    static let keys: [Key] = [
        view("top", "Top", "panel-top", "square.topthird.inset.filled"),
        view("front", "Front", "square", "square"),
        view("right", "Right", "panel-right", "square.rightthird.inset.filled"),
        view("bottom", "Bottom", "panel-bottom", "square.bottomthird.inset.filled"),
        view("back", "Back", "square-dashed", "square.dashed"),
        view("left", "Left", "panel-left", "square.leftthird.inset.filled"),
        view("iso", "Iso", "box", "cube"),
        view("fit", "Fit", "scan", "viewfinder"),
        Key(id: "solidcraft.rotationlock", label: "Lock rotation", icon: "lock", symbol: "lock.rotation", hint: nil, job: .rotationLock),
        tool("extrude", "Extrude", "e", hint: "E", "arrow-up-from-line", "arrow.up.to.line"),
        tool("fillet", "Fillet", "f", hint: "F", "radius", "square.on.circle"),
        tool("hole", "Hole", "h", hint: "H", "circle-dot", "smallcircle.filled.circle"),
        tool("presspull", "Press-pull", "q", hint: "Q", "move-vertical", "arrow.up.and.down"),
        tool("move", "Move", "m", hint: "M", "move", "arrow.up.and.down.and.arrow.left.and.right"),
        tool("measure", "Measure", "i", hint: "I", "ruler-dimension-line", "ruler"),
        tool("material", "Material", "a", hint: "A", "palette", "paintpalette"),
        tool("line", "Line", "l", hint: "L", "slash", "line.diagonal"),
        tool("rectangle", "Rectangle", "r", hint: "R", "rectangle-horizontal", "rectangle"),
        tool("circle", "Circle", "c", hint: "C", "circle", "circle"),
        tool("dimension", "Dimension", "d", hint: "D", "ruler", "ruler"),
        tool("trim", "Trim", "t", hint: "T", "scissors", "scissors"),
        tool("offset", "Offset", "o", hint: "O", "copy", "square.on.square"),
        tool("undo", "Undo", "cmd+z", hint: "⌘Z", "undo-2", "arrow.uturn.backward"),
        tool("redo", "Redo", "cmd+y", hint: "⌘Y", "redo-2", "arrow.uturn.forward"),
        tool("repeat", "Repeat", "shift+r", hint: "⇧R", "repeat", "repeat"),
        tool("hide", "Hide/show", "v", hint: "V", "eye-off", "eye.slash"),
        tool("isolate", "Isolate", "cmd+i", hint: "⌘I", "focus", "scope"),
        tool("showall", "Show all", "cmd+shift+i", hint: "⇧⌘I", "eye", "eye"),
        tool("commands", "Commands", "s", hint: "S", "command", "command"),
        tool("save", "Save", "cmd+s", hint: "⌘S", "save", "square.and.arrow.down"),
    ]

    static func key(_ id: String) -> Key? { keys.first { $0.id == id } }

    static let blocks: [(block: ModuleBlock, keys: [Int: [String]])] = [
        (ModuleBlock("solidcraft.views", "Standard views", symbol: "cube", sizes: [3, 6]),
         [3: ["front", "top", "iso"], 6: ["top", "front", "right", "bottom", "back", "left"]].mapValues { $0.map { "solidcraft.view." + $0 } }),
        (ModuleBlock("solidcraft.modelTools", "Model tools", symbol: "hammer", sizes: [3, 6]),
         [3: ["extrude", "fillet", "hole"], 6: ["extrude", "fillet", "hole", "presspull", "move", "measure"]].mapValues { $0.map { "solidcraft." + $0 } }),
        (ModuleBlock("solidcraft.sketchTools", "Sketch tools", symbol: "pencil.and.ruler", sizes: [3, 6]),
         [3: ["line", "rectangle", "circle"], 6: ["line", "rectangle", "circle", "dimension", "trim", "offset"]].mapValues { $0.map { "solidcraft." + $0 } }),
        (ModuleBlock("solidcraft.edit", "Edit", symbol: "arrow.uturn.backward", sizes: [3]),
         [3: ["undo", "redo", "repeat"]].mapValues { $0.map { "solidcraft." + $0 } }),
        (ModuleBlock("solidcraft.visibility", "Visibility", symbol: "eye", sizes: [3]),
         [3: ["hide", "isolate", "showall"]].mapValues { $0.map { "solidcraft." + $0 } }),
    ]

    /// The colours the device drew SolidCraft's keys in.
    static let green = BlockColour(hex: "#5BBFA8")!
    static let tint = BlockColour(hex: "#1D3A34")!

    /// A SolidCraft key as the device drew it in stage 4b (`SolidCraftBlocks.face`), built by hand.
    static func face(_ key: Key, active: Bool = false) -> BuiltBlock {
        var icon = key.icon
        if key.job == .rotationLock && !active { icon = "lock-open" }
        return BuiltBlock(id: key.id, name: key.label, size: 1, icon: .line(icon), iconWeight: .regular, iconSize: 22,
                          iconColour: green, label: active && key.job == .rotationLock ? "Locked" : key.label,
                          textSize: .medium, textBold: true, textPlace: .below, textColour: .white,
                          background: active ? tint : .tileGrey, outline: active ? 2 : 0, outlineColour: green, corners: 8,
                          action: .command(key.id), pressedLook: .fill)
    }

    static var recipe: AppRecipe { RecipeRegistry.shared.recipe(id: "openorbital.solidcraft")!.app! }
}

/// Stage 4b task 7: SolidCraft's keys and blocks, as module commands and blocks in the library; since step B5 from its
/// recipe, through the recipe module.
struct SolidCraftBlockTests {
    @Test func solidCraftIdentifiersNeverChange() {
        // Stored in users' layouts. Update only on purpose.
        #expect(ShippedSolidCraft.recipe.commands.map(\.id) == [
            "solidcraft.view.top", "solidcraft.view.front", "solidcraft.view.right", "solidcraft.view.bottom",
            "solidcraft.view.back", "solidcraft.view.left", "solidcraft.view.iso", "solidcraft.view.fit",
            "solidcraft.rotationlock",
            "solidcraft.extrude", "solidcraft.fillet", "solidcraft.hole", "solidcraft.presspull", "solidcraft.move",
            "solidcraft.measure", "solidcraft.material",
            "solidcraft.line", "solidcraft.rectangle", "solidcraft.circle", "solidcraft.dimension", "solidcraft.trim",
            "solidcraft.offset",
            "solidcraft.undo", "solidcraft.redo", "solidcraft.repeat", "solidcraft.hide", "solidcraft.isolate",
            "solidcraft.showall", "solidcraft.commands", "solidcraft.save",
        ])
        #expect(ShippedSolidCraft.recipe.blocks.map(\.kind) == ["solidcraft.views", "solidcraft.modelTools", "solidcraft.sketchTools",
                                                                "solidcraft.edit", "solidcraft.visibility"])
    }

    @Test func everyKeyHasAnIconAKeystrokeThatParsesAndAPlaceInTheCatalogue() {
        let recipe = ShippedSolidCraft.recipe
        #expect(ModuleCatalog.solidCraft?.commands.map(\.id) == recipe.commands.map(\.id))
        for command in recipe.commands {
            #expect(command.icon.flatMap(IconSet.lucide.icon(named:)) != nil, "\(command.id): no icon \(command.icon ?? "-")")
            if case .action(let action) = command.run {
                guard case .keystroke(let text, .app(ModuleCatalog.solidCraftApp)) = action else { Issue.record("\(command.id)"); continue }
                #expect(KeyShortcut(text) != nil, "\(command.id): \(text)")
            }
        }
        #expect(IconSet.lucide.icon(named: "lock-open") != nil)
        // ⌘ for the catalog's Ctrl, Redo is ⌘Y in SolidCraft.
        #expect(recipe.commands.first { $0.id == "solidcraft.redo" }?.run == .action(.keystroke("cmd+y", .app(ModuleCatalog.solidCraftApp))))
        // Each block size names one command per key, every command known.
        for block in recipe.blocks {
            for size in block.sizes {
                let ids = try! #require(block.keys?[size])
                #expect(ids.count == size && ids.allSatisfy { id in recipe.commands.contains { $0.id == id } }, "\(block.kind) \(size)")
            }
        }
        let six = Block(kind: "solidcraft.views", keys: [4, 5, 6, 10, 11, 12])
        #expect(six.commands(from: recipe.blocks[0].keys!)?[10] == "solidcraft.view.bottom")
        #expect(Block(kind: "solidcraft.views", keys: [1, 2]).commands(from: recipe.blocks[0].keys!) == nil)
    }

    @MainActor @Test func keysSendTheirShortcutToSolidCraftAlsoWhenItIsBehind() {
        let spy = StandaloneControllerTests.Spy()
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 },
            pid: { $0 == ModuleCatalog.solidCraftApp ? 77 : nil }),
            settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        controller.layouts = [Layout(id: "com.example.cad", name: "CAD", device: "spaceMouseEnterprise", app: "com.example.cad",
                                     blocks: [.action(.command("solidcraft.undo"), key: 1),
                                              Block(kind: "solidcraft.sketchTools", keys: [4, 5, 6])])]
        controller.handle(.key(code: 103, down: true)); controller.handle(.key(code: 0, down: false))   // leave the V1 layer
        controller.handle(.key(code: 13, down: true)); controller.handle(.key(code: 0, down: false))    // key 1: Undo
        #expect(spy.sent.count == 1 && spy.sent[0].0 == "cmd+z" && spy.sent[0].1 == 77)
        // Keys 4–6 of the sketch block: Line, Rectangle, Circle.
        let sketch = ShippedSolidCraft.blocks[2].keys[3]!
        for (code, expected) in EnterpriseKeyCodes.display.filter({ [4, 5, 6].contains($0.key) }).map({ ($0.code, $0.key) }) {
            controller.handle(.key(code: code, down: true)); controller.handle(.key(code: 0, down: false))
            guard case .keystroke(let text) = ShippedSolidCraft.key(sketch[expected - 4])!.job else { Issue.record("not a keystroke"); continue }
            #expect(spy.sent.last?.0 == KeyShortcut(text)!.description && spy.sent.last?.1 == 77)
        }
        // A view needs the bridge: without a SolidCraft client nothing is sent and the screen says why.
        controller.layouts[0].blocks.append(.action(.command("solidcraft.view.top"), key: 2))
        let before = spy.sent.count
        controller.handle(.key(code: 14, down: true)); controller.handle(.key(code: 0, down: false))
        #expect(spy.sent.count == before && controller.screenState.note == "SolidCraft is not connected")
        // SolidCraft not running: the screen says so, by its name.
        let stopped = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                            now: { 0 }),
                                           settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        stopped.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        stopped.layouts = controller.layouts
        stopped.handle(.key(code: 103, down: true)); stopped.handle(.key(code: 0, down: false))
        stopped.handle(.key(code: 13, down: true)); stopped.handle(.key(code: 0, down: false))
        #expect(stopped.screenState.note == "SolidCraft isn't running")
    }

    @MainActor @Test func theViewKeysAndTheRotationLockRunThroughTheBridge() {
        let bridge = FakeBridge()
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                               now: { 0 }),
                                              settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.navBridge = nil
        controller.solidCraft?.navBridge = bridge
        controller.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        controller.layouts = [Layout(id: "com.example.cad", name: "CAD", device: "spaceMouseEnterprise", app: "com.example.cad",
                                     blocks: [Block(kind: "solidcraft.views", keys: [1, 2, 3]), .action(.command("solidcraft.rotationlock"), key: 4)])]
        controller.handle(.key(code: 103, down: true)); controller.handle(.key(code: 0, down: false))
        for key in [1, 2, 3, 4] {
            let code = EnterpriseKeyCodes.display.first { $0.key == key }!.code
            controller.handle(.key(code: code, down: true)); controller.handle(.key(code: 0, down: false))
        }
        #expect(bridge.views == ["front", "top", "iso"])
        #expect(controller.rotationLocked && controller.screenState.rotationLocked && controller.screenState.note == "Rotation locked")
        // Its keystroke commands are the recipe module's.
        #expect(controller.solidCraft?.run(command: "solidcraft.extrude") == false)
    }

    /// A recipe someone adds may name the SolidCraft provider: it cannot ask the bridge for a view the bridge does not know.
    @MainActor @Test func anAddedRecipeCannotAskTheBridgeForAnUnknownView() {
        let other = RecipeModuleFixture.app(id: "com.example.fake-recipe", app: "com.example.fake", module: "fake", provider: "solidcraft",
                                            commands: [["id": "fake.view", "label": "View", "symbol": "cube", "run": "provider:view.evil"],
                                                       ["id": "fake.top", "label": "Top", "symbol": "cube", "run": "provider:view.top"]])
        let bridge = FakeBridge()
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                               now: { 0 }),
                                              settings: Recipes.defaults(), registry: try! RecipeRegistry(Recipes.builtIn + [other]))
        controller.solidCraft?.navBridge = bridge
        #expect(controller.solidCraft?.run(command: "fake.view") == false && bridge.lines.isEmpty)
        #expect(controller.solidCraft?.run(command: "fake.top") == true && bridge.views == ["top"])
    }

    @MainActor @Test func theRotationLockKeyShowsTheLock() {
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                               now: { 0 }),
                                              settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.solidCraft?.navBridge = FakeBridge()
        var state = controller.screenState
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [.action(.command("solidcraft.rotationlock"), key: 4)])
        let free = ScreenRenderer.render(state)
        #expect(controller.solidCraft?.run(command: "solidcraft.rotationlock") == true)
        state = controller.screenState
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [.action(.command("solidcraft.rotationlock"), key: 4)])
        #expect(ScreenRenderer.render(state) != free)
        // And the key is drawn as its built-block face (the code the editor's preview uses).
        #expect(controller.screenState.recipeKeys["solidcraft.rotationlock"]?.face.label == "Locked")
    }

    /// SolidCraft's keys look on the device exactly as they did before they came from the recipe (pixel for pixel).
    @MainActor @Test func solidCraftKeysLookAsTheyDidBeforeRecipes() {
        let identity = ColorCorrection(red: 1, green: 1, blue: 1)
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {},
                                                                               now: { 0 }),
                                              settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.solidCraft?.navBridge = FakeBridge()
        let blocks: [Block] = [.action(.command("solidcraft.extrude"), key: 1), .action(.command("solidcraft.view.top"), key: 2),
                               .action(.command("solidcraft.rotationlock"), key: 3), Block(kind: "solidcraft.sketchTools", keys: [4, 5, 6]),
                               Block(kind: "solidcraft.edit", keys: [10, 11, 12])]
        let expected = [1: "solidcraft.extrude", 2: "solidcraft.view.top", 3: "solidcraft.rotationlock", 4: "solidcraft.line",
                        5: "solidcraft.rectangle", 6: "solidcraft.circle", 10: "solidcraft.undo", 11: "solidcraft.redo", 12: "solidcraft.repeat"]
        for locked in [false, true] {
            if locked { _ = controller.solidCraft?.run(command: "solidcraft.rotationlock") }
            for pressed in [false, true] {
                var state = controller.screenState
                state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: blocks)
                state.pressed = pressed ? Set(expected.keys) : []
                let frame = ScreenRenderer.render(state, correction: identity)
                for (key, id) in expected {
                    let old = ShippedSolidCraft.key(id)!
                    let device = BuiltBlockRenderTests.deviceCrop(frame, ScreenLayout.cell(forKey: key)!)
                    let hand = RecipeModuleTests.handDrawn(ShippedSolidCraft.face(old, active: locked && old.job == .rotationLock), key: key, hint: old.hint, pressed: pressed)
                    #expect(device == hand, "key \(key) \(id) locked \(locked) pressed \(pressed)")
                }
            }
        }
    }
}

/// The display keys' codes in report 28 (`docs/enterprise-keymap.json`), for tests.
enum EnterpriseKeyCodes {
    static let display: [(code: Int, key: Int)] = (0...255).compactMap { code in
        if case .display(let key)? = EnterpriseKey(code: code) { return (code, key) } else { return nil }
    }
}
