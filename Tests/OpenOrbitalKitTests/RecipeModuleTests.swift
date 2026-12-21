import Testing
import AppKit
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// Step B5: the generic recipe module. An app recipe someone adds, with no provider, runs and draws on the device.
enum RecipeModuleFixture {
    static let robotArmApp = "com.example.robotarm"
    static let demoApp = "com.kdrtt.robotarm-demo"

    static func file(_ path: String) -> Data {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try! Data(contentsOf: repo.appendingPathComponent(path))
    }

    /// `Tests/Fixtures/recipes/app-1-robotarm.openorbital-recipe`, as a user recipe.
    static var robotArm: ValidatedRecipe {
        try! RecipeValidator.read(file("Tests/Fixtures/recipes/app-1-robotarm.openorbital-recipe"), source: .user)
    }

    /// A stream app's recipe with commands that run over the motion stream (`Tests/Fixtures/modules/`).
    static var demo: ValidatedRecipe { try! RecipeValidator.read(file("Tests/Fixtures/modules/stream-demo.openorbital-recipe"), source: .user) }

    /// A recipe from a JSON object (the validator reads it, as every way in does).
    static func recipe(_ object: [String: Any]) -> ValidatedRecipe {
        try! RecipeValidator.read(try! JSONSerialization.data(withJSONObject: object), source: .user)
    }

    static func app(id: String, app: String, module: String, provider: String? = nil, commands: [[String: Any]] = [],
                    blocks: [[String: Any]] = []) -> ValidatedRecipe {
        var object: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": id, "name": module.capitalized,
                                     "app": app, "module": module, "commands": commands, "blocks": blocks]
        if let provider { object["provider"] = provider }
        return recipe(object)
    }

    /// A second added recipe: lights, with a one-key command and a two-key block.
    static var lights: ValidatedRecipe {
        app(id: "com.example.lights-recipe", app: "com.example.lights", module: "lights",
            commands: [["id": "lights.on", "label": "On", "symbol": "lightbulb", "icon": "lightbulb", "run": "key:o@com.example.lights"],
                       ["id": "lights.off", "label": "Off", "symbol": "lightbulb.slash", "hint": "⌥F", "run": "key:alt+f@com.example.lights"]],
            blocks: [["kind": "lights.switch", "label": "Switch", "symbol": "lightbulb", "sizes": [2],
                      "keys": ["2": ["lights.on", "lights.off"]]]])
    }
}

@MainActor
struct RecipeModuleTests {
    final class Spy { var sent: [(String, pid_t)] = []; var media: [MediaKey] = []; var opened: [String] = [] }

    /// A controller with the built-in modules and these recipes (`front`: the app in front, pid 9).
    func make(_ registry: RecipeRegistry, spy: Spy, front: String? = "com.example.other") -> StandaloneController {
        let pids = [RecipeModuleFixture.robotArmApp: pid_t(55), "com.example.lights": 66, RecipeModuleFixture.demoApp: 77]
        let c = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 },
            pid: { pids[$0] }, media: { spy.media.append($0); return true }, open: { spy.opened.append($0); return true }),
            settings: Recipes.defaults(), registry: registry)
        c.start()
        if let front { c.frontmostChanged(bundleID: front, pid: 9) }
        return c
    }

    /// The Any Application screen with these blocks (no recipe here has a screen of its own, so it shows).
    static func any(_ blocks: [Block]) -> Layout { Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise", blocks: blocks) }

    static func code(_ key: Int) -> Int { EnterpriseKeyCodes.display.first { $0.key == key }!.code }

    func press(_ c: StandaloneController, key: Int) {
        c.handle(.key(code: Self.code(key), down: true)); c.handle(.key(code: 0, down: false))
    }

    static func shortcut(_ text: String) -> String { KeyShortcut(text)!.description }

    @Test func moduleInfoKeepsWhatTheRecipeSays() throws {
        let info = ModuleInfo(try #require(RecipeModuleFixture.robotArm.app))
        let home = try #require(info.commands.first { $0.id == "robotarm.home" })
        #expect(home.run == .action(.keystroke("cmd+h", .app(RecipeModuleFixture.robotArmApp))) && home.hint == "Home" && home.icon == nil)
        #expect(info.commands.first { $0.id == "robotarm.stop" }?.icon == "stop")
        #expect(info.commands.first { $0.id == "robotarm.mute" }?.run == .action(.media(.mute)))
        #expect(info.blocks.first?.keys == [3: ["robotarm.grip", "robotarm.release", "robotarm.stop"]])
        #expect(info.provider == nil)
    }

    @Test func eachCommandOnASingleKeyRunsItsAction() {
        let spy = Spy()
        let c = make(try! RecipeRegistry([RecipeModuleFixture.robotArm]), spy: spy)
        #expect(c.modules.contains { $0 is RecipeModule })
        let ids = ["robotarm.home", "robotarm.grip", "robotarm.release", "robotarm.stop", "robotarm.mute"]
        c.layouts = [Self.any(ids.enumerated().map { .action(.command($1), key: $0 + 1) })]
        #expect(c.screenState.screenLayout.blocks.count == 5)
        for key in 1...5 { press(c, key: key) }
        // The keystrokes go to the named app (pid 55), not to the app in front (pid 9); Mute is a media key.
        #expect(spy.sent.map(\.0) == ["cmd+h", "space", "shift+space", "escape"].map(Self.shortcut))
        #expect(spy.sent.allSatisfy { $0.1 == 55 })
        #expect(spy.media == [.mute])
        #expect(c.screenState.note != "Unknown command")
        c.stop()
    }

    @Test func aThreeKeyBlockDrawsThreeTilesAndEachKeyRunsItsCommand() {
        let spy = Spy()
        let c = make(try! RecipeRegistry([RecipeModuleFixture.robotArm]), spy: spy)
        let block = Block(kind: "robotarm.grip", keys: [4, 5, 6])
        c.layouts = [Self.any([block])]
        c.redrawIfNeeded()
        let frame = ScreenRenderer.render(c.screenState)
        let empty = ScreenRenderer.render(ScreenState())
        // Each of the three keys is drawn, and each as its own command's key.
        var tiles: [[UInt16]] = []
        for key in [4, 5, 6] {
            let rect = ScreenLayout.cell(forKey: key)!
            let tile = BuiltBlockRenderTests.deviceCrop(frame, rect)
            #expect(tile != BuiltBlockRenderTests.deviceCrop(empty, rect), "key \(key) is empty")
            tiles.append(tile)
        }
        #expect(Set(tiles).count == 3)
        for key in [4, 5, 6] { press(c, key: key) }
        #expect(spy.sent.map(\.0) == ["space", "shift+space", "escape"].map(Self.shortcut) && spy.sent.allSatisfy { $0.1 == 55 })
        // A size the recipe has no keys for draws nothing and runs nothing.
        c.layouts = [Self.any([Block(kind: "robotarm.grip", keys: [1, 2])])]
        press(c, key: 1)
        #expect(spy.sent.count == 3)
        c.stop()
    }

    @Test func theDemosRecipeRunsItsBlocks() {
        let spy = Spy()
        let c = make(try! RecipeRegistry([RecipeModuleFixture.demo]), spy: spy)
        c.layouts = [Self.any([Block(kind: "robotarm.arm", keys: [1, 2]), Block(kind: "robotarm.grip", keys: [7, 8, 9])])]
        press(c, key: 1)
        #expect(c.state.note == "Robot Arm is not connected")
        // Its keys go over the motion stream, to the demo alone, and never as keystrokes.
        let hub = StreamHub(settings: AppSettings(defaults: Recipes.defaults()), registry: c.registry, now: { 0 })
        c.stream = hub
        let pipe = FakePipe()
        // The demo's recipe names no team: its program is asked about, and allowed.
        let program = StreamStage.program(RecipeModuleFixture.demoApp, pid: 77)
        let client = StreamClient(id: 1, program: program, pipe: pipe)
        hub.ask = { _ in }
        hub.add(client)
        hub.received(client.receive(Data(StreamStage.hello().utf8), now: 0)[0], from: 1)
        hub.decide(program, allow: true)
        _ = pipe.take()
        for key in [1, 2, 7, 8, 9] { press(c, key: key) }
        #expect(pipe.take() == ["home", "stop", "grip", "release", "stop"].flatMap { id in
            [true, false].map { #"{"t":"key","id":"robotarm.\#(id)","down":\#($0)}"# } })
        #expect(spy.sent.isEmpty)
        // Every icon the demo names is one the device has ("grab" is an old name of "hand-grab").
        for command in RecipeModuleFixture.demo.app!.commands {
            #expect(c.screenState.recipeKeys[command.id]?.face.icon == .line(command.icon!), "\(command.id)")
        }
        c.stop()
    }

    @Test func aKeystrokeToAnAppThatIsNotRunningSaysSo() {
        let spy = Spy()
        let c = make(try! RecipeRegistry([RecipeModuleFixture.robotArm]), spy: spy)
        c.layouts = [Self.any([.action(.command("robotarm.grip"), key: 1)])]
        // Not running: the same note as for a keystroke the user aimed at an app, with the recipe's name for it.
        let stopped = StandaloneController(device: FakeDevice(), hooks: .init(send: { spy.sent.append(($0.description, $1)); return true },
                                                                            scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                           settings: Recipes.defaults(), registry: c.registry)
        stopped.start()
        stopped.layouts = c.layouts
        press(stopped, key: 1)
        #expect(spy.sent.isEmpty && stopped.screenState.note == "Robot Arm isn't running")
        stopped.stop(); c.stop()
    }

    @Test func aRecipeWithNoCommandsChangesNothing() {
        let spy = Spy()
        let bare = RecipeModuleFixture.app(id: "com.example.empty-recipe", app: "com.example.empty", module: "empty")
        let c = make(try! RecipeRegistry([bare]), spy: spy)
        #expect(c.screenState.recipeKeys.isEmpty && c.screenState.recipeBlocks.isEmpty)
        c.layouts = [Self.any([.action(.command("empty.nothing"), key: 1), Block(kind: "empty.block", keys: [4, 5, 6])])]
        press(c, key: 1); press(c, key: 4)
        c.redrawIfNeeded()
        #expect(spy.sent.isEmpty && c.screenState.note == "Unknown command")
        #expect(!ScreenRenderer.render(c.screenState).isEmpty)
        c.stop()
    }

    @Test func switchingTheRecipeOffAndOnAtRunTime() {
        let spy = Spy()
        let recipe = RecipeModuleFixture.robotArm
        let registry = try! RecipeRegistry([recipe])
        let c = make(registry, spy: spy)
        let layout = Self.any([.action(.command("robotarm.home"), key: 1), Block(kind: "robotarm.grip", keys: [4, 5, 6])])
        c.layouts = [layout]
        c.redrawIfNeeded()
        let on = ScreenRenderer.render(c.screenState)
        registry.setSwitchedOff([recipe.id])
        // The module goes with the last recipe it served; the keys say which recipe they need, and stay stored.
        #expect(!c.modules.contains { $0 is RecipeModule } && c.screenState.recipeKeys.isEmpty)
        #expect(c.screenState.unavailable == ["robotarm": "Robot Arm"])
        press(c, key: 1)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
        press(c, key: 5)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
        c.redrawIfNeeded()
        let off = ScreenRenderer.render(c.screenState)
        #expect(off != on && c.layouts == [layout])
        // On again: the keys work and look as before.
        registry.setSwitchedOff([])
        c.state.note = ""      // the last press's note shows in a strip on this screen for a few seconds (NoteBannerTests)
        c.redrawIfNeeded()
        #expect(ScreenRenderer.render(c.screenState) == on)
        press(c, key: 1); press(c, key: 5)
        #expect(spy.sent.map(\.0) == ["cmd+h", "shift+space"].map(Self.shortcut))
        c.stop()
    }

    @Test func removingTheRecipeWhileItsKeysAreShown() {
        let spy = Spy()
        let recipe = RecipeModuleFixture.robotArm
        let registry = try! RecipeRegistry([RecipeModuleFixture.lights, recipe])
        let c = make(registry, spy: spy)
        let layout = Self.any([.action(.command("robotarm.home"), key: 1), Block(kind: "robotarm.grip", keys: [4, 5, 6]),
                               .action(.command("lights.on"), key: 2)])
        c.layouts = [layout]
        c.redrawIfNeeded()
        let before = ScreenRenderer.render(c.screenState)
        #expect(registry.remove(id: recipe.id))
        // At once: its keys are no longer drawn as its commands and do nothing; the other recipe's key still works; the
        // layout is untouched. (Step B4 adds the removed recipe's name to the "unavailable" keys.)
        #expect(c.screenState.recipeKeys["robotarm.home"] == nil && c.screenState.recipeBlocks["robotarm.grip"] == nil)
        press(c, key: 1); press(c, key: 4)
        #expect(spy.sent.isEmpty)
        c.redrawIfNeeded()
        #expect(ScreenRenderer.render(c.screenState) != before && c.layouts == [layout])
        press(c, key: 2)
        #expect(spy.sent.map(\.1) == [66])
        // Added again (a replaced recipe), it takes over at once.
        try! registry.add(recipe)
        press(c, key: 6)
        #expect(spy.sent.last.map { $0.0 == Self.shortcut("escape") && $0.1 == 55 } == true)
        c.stop()
    }

    @Test func anIconThatDoesNotExistDrawsTheHintOrTheLabel() throws {
        let robot = try #require(RecipeModuleFixture.robotArm.app)
        // "stop" is not an icon of this version and the command has no hint: the label alone.
        let stop = RecipeKey.make(try #require(robot.commands.first { $0.id == "robotarm.stop" }))
        #expect(stop.face.icon == .none && stop.face.textPlace == .textOnly && stop.face.label == "Stop" && stop.hint == nil)
        // No icon, a hint: the hint in the icon's place, the label below.
        let home = RecipeKey.make(try #require(robot.commands.first { $0.id == "robotarm.home" }))
        #expect(home.face.icon == .letters("Home") && home.face.textPlace == .below && home.hint == nil)
        // A missing icon with a hint, and a label longer than a built block's.
        let odd = RecipeModuleFixture.app(id: "com.example.odd-recipe", app: "com.example.odd", module: "odd",
                                          commands: [["id": "odd.go", "label": String(repeating: "Long label ", count: 3) + "end",
                                                      "symbol": "star", "icon": "no-such-icon", "hint": "⇧⌘⌥G", "run": "key:g@front"]])
        let go = RecipeKey.make(odd.app!.commands[0])
        #expect(go.face.icon == .letters("⇧⌘⌥G") && go.face.label.count == 36)
        // Drawn without a crash, inside its key.
        let spy = Spy()
        let c = make(try! RecipeRegistry([odd, RecipeModuleFixture.robotArm]), spy: spy)
        c.layouts = [Self.any([.action(.command("odd.go"), key: 1), .action(.command("robotarm.stop"), key: 2)])]
        c.redrawIfNeeded()
        let frame = ScreenRenderer.render(c.screenState), empty = ScreenRenderer.render(ScreenState())
        for key in [1, 2] {
            let rect = ScreenLayout.cell(forKey: key)!
            #expect(BuiltBlockRenderTests.deviceCrop(frame, rect) != BuiltBlockRenderTests.deviceCrop(empty, rect))
        }
        press(c, key: 1)
        #expect(spy.sent.map(\.1) == [9])                     // `front`: the app in front
        c.stop()
    }

    @Test func twoAddedRecipesAtOnce() {
        let spy = Spy()
        let registry = try! RecipeRegistry(Recipes.builtIn + [RecipeModuleFixture.robotArm, RecipeModuleFixture.lights])
        let c = make(registry, spy: spy)
        // One recipe module for both, after the providers' modules (which keep their own commands).
        #expect(c.modules.filter { $0 is RecipeModule }.count == 1 && c.modules.last is RecipeModule)
        #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude", "music"])
        #expect(Set(c.screenState.recipeKeys.keys).subtracting(ShippedSolidCraft.keys.map(\.id))
                == ["robotarm.home", "robotarm.grip", "robotarm.release", "robotarm.stop", "robotarm.mute", "lights.on", "lights.off"])
        var layout = Self.any([Block(kind: "lights.switch", keys: [1, 2]), .action(.command("robotarm.grip"), key: 3)])
        layout.app = "com.example.other"; layout.id = "com.example.other"
        c.layouts = [layout]
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))   // leave the V1 layer: the app's screen
        #expect(c.screenState.layout?.id == "com.example.other")
        spy.sent = []
        for key in [1, 2, 3] { press(c, key: key) }
        #expect(spy.sent.map(\.0) == ["o", "alt+f", "space"].map(Self.shortcut) && spy.sent.map(\.1) == [66, 66, 55])
        // Switching one off leaves the other.
        registry.setSwitchedOff([RecipeModuleFixture.lights.id])
        spy.sent = []
        for key in [1, 3] { press(c, key: key) }
        #expect(spy.sent.map(\.1) == [55] && c.screenState.unavailable == ["lights": "Lights"])
        c.stop()
    }

    @Test func aProviderCommandWhoseProviderThisVersionLacksRunsNothing() {
        let spy = Spy()
        let laser = RecipeModuleFixture.app(id: "com.example.laser-recipe", app: "com.example.laser", module: "laser", provider: "laser",
                                            commands: [["id": "laser.fire", "label": "Fire", "symbol": "bolt", "run": "provider:fire"],
                                                       ["id": "laser.ping", "label": "Ping", "symbol": "dot.radiowaves.left.and.right", "run": "key:p@front"]],
                                            blocks: [["kind": "laser.both", "label": "Both", "symbol": "bolt", "sizes": [2],
                                                      "keys": ["2": ["laser.fire", "laser.ping"]]],
                                                     ["kind": "laser.live", "label": "Live", "symbol": "bolt", "sizes": [3]]])
        let c = make(try! RecipeRegistry(Recipes.builtIn + [laser]), spy: spy)
        #expect(c.modules.compactMap(\.provider) == ["solidcraft", "claude", "music"])
        var layout = Self.any([.action(.command("laser.fire"), key: 1), Block(kind: "laser.both", keys: [4, 5]),
                               Block(kind: "laser.live", keys: [7, 8, 9])])
        layout.app = "com.example.other"; layout.id = "com.example.other"
        c.layouts = [layout]
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))
        press(c, key: 1)
        #expect(spy.sent.isEmpty && c.screenState.note == "Unknown command")
        press(c, key: 4)
        #expect(spy.sent.isEmpty)
        press(c, key: 7)                                          // a block its provider would draw: nothing
        #expect(spy.sent.isEmpty)
        press(c, key: 5)                                          // the recipe's own action still runs
        #expect(spy.sent.map(\.1) == [9])
        c.redrawIfNeeded()
        #expect(!ScreenRenderer.render(c.screenState).isEmpty)
        c.stop()
    }

    @Test func theBuiltInRecipesUseTheRecipeModuleOnlyForSolidCraft() {
        // Claude and Music draw and run their commands through their providers; SolidCraft leaves its keys to the recipe.
        let c = make(Recipes.registry(), spy: Spy())
        #expect(c.modules.last is RecipeModule)
        #expect(Set(c.screenState.recipeKeys.keys) == Set(ShippedSolidCraft.keys.map(\.id)))
        #expect(Set(c.screenState.recipeBlocks.keys) == Set(ShippedSolidCraft.blocks.map(\.block.kind)))
        // Without SolidCraft's recipe there is nothing left for it.
        c.registry.setSwitchedOff(["openorbital.solidcraft"])
        #expect(!c.modules.contains { $0 is RecipeModule } && c.screenState.recipeKeys.isEmpty)
        c.stop()
    }

    // MARK: The look

    /// Draws a hand-built face the way the device draws a key: the screen's background, `BlockArtist`, 16-bit colour.
    static func handDrawn(_ face: BuiltBlock, key: Int, hint: String?, pressed: Bool = false) -> [UInt16] {
        let width = ScreenLayout.width, height = ScreenLayout.height
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedWhite: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)).fill()
        let cell = ScreenLayout.cell(forKey: key)!
        BlockArtist.draw(face, in: NSRect(x: cell.minX, y: CGFloat(height) - cell.maxY, width: cell.width, height: cell.height),
                         pressed: pressed, active: false, hint: hint)
        NSGraphicsContext.restoreGraphicsState()
        let frame = PixelFormat.bgr565(rgba: UnsafeBufferPointer(start: rep.bitmapData!, count: width * height * 4),
                                       correction: ColorCorrection(red: 1, green: 1, blue: 1))
        return BuiltBlockRenderTests.deviceCrop(frame, cell)
    }

    @Test func aRecipeKeyLooksExactlyLikeTheSameLookBuiltByHand() {
        let identity = ColorCorrection(red: 1, green: 1, blue: 1)
        let c = make(try! RecipeRegistry([RecipeModuleFixture.demo]), spy: Spy())
        c.layouts = [Self.any([.action(.command("robotarm.home"), key: 1), Block(kind: "robotarm.grip", keys: [4, 5, 6])])]
        c.redrawIfNeeded()
        func hand(_ icon: String, _ label: String, _ id: String) -> BuiltBlock {
            BuiltBlock(id: id, name: label, size: 1, icon: .line(icon), iconWeight: .regular, iconSize: 22, iconColour: .orange,
                       label: label, textSize: .medium, textBold: true, textPlace: .below, textColour: .white, background: .tileGrey,
                       outline: 0, outlineColour: .orange, corners: 8, action: .command(id), pressedLook: .fill)
        }
        let expected: [(key: Int, face: BuiltBlock, hint: String)] = [
            (1, hand("house", "Home", "robotarm.home"), "Home"), (4, hand("grab", "Grip", "robotarm.grip"), "Grip"),
            (5, hand("hand", "Release", "robotarm.release"), "Open"), (6, hand("octagon-x", "Stop", "robotarm.stop"), "Stop")]
        for pressed in [false, true] {
            var state = c.screenState
            state.pressed = pressed ? [1, 4, 5, 6] : []
            let frame = ScreenRenderer.render(state, correction: identity)
            for item in expected {
                let device = BuiltBlockRenderTests.deviceCrop(frame, ScreenLayout.cell(forKey: item.key)!)
                #expect(device == Self.handDrawn(item.face, key: item.key, hint: item.hint, pressed: pressed),
                        "key \(item.key) pressed \(pressed)")
            }
        }
    }

    // MARK: The settings

    @Test func theSettingsOfferAnAddedRecipesCommandsAndBlocks() {
        let registry = try! RecipeRegistry(Recipes.builtIn + [RecipeModuleFixture.robotArm])
        RecipeRegistry.$override.withValue(registry) {
            let module = ModuleCatalog.module(forApp: RecipeModuleFixture.robotArmApp)
            #expect(module?.name == "Robot Arm" && module?.commands.count == 5 && module?.blocks.map(\.kind) == ["robotarm.grip"])
            #expect(ModuleCatalog.all.map(\.id) == ["claude", "music", "solidcraft", "robotarm"])
            #expect(DeviceSettingsView.libraryFilters.map(\.id).contains("robotarm"))
            #expect(ActionText.describe(.command("robotarm.grip")) == "Robot Arm › Grip")
            #expect(ActionText.short(.command("robotarm.grip")) == "Grip")
            var layouts = DeviceLayouts(device: "spaceMouseEnterprise")
            #expect(layouts.placeBlock("robotarm.grip", size: 3, at: 4, in: .anyApp) == [4, 5, 6])
            #expect(layouts.placeBlock("robotarm.grip", size: 2, at: 1, in: .anyApp) == nil)
            // Switched off, its keys say which recipe they need.
            registry.setSwitchedOff([RecipeModuleFixture.robotArm.id])
            #expect(ActionText.describe(.command("robotarm.grip")) == "Robot Arm › Grip (needs the Robot Arm recipe)")
            #expect(ModuleCatalog.switchedOffBlock("robotarm.grip")! == ("Robot Arm", "Gripper"))
        }
    }
}

/// The review of step B5 (commits 4c488d3, 9162cb9): F1 providers named by added recipes, F2 every recipe's actions and
/// blocks with `keys`, F3 a key runs what it shows; and the looks the pixel tests did not cover.
@MainActor
struct RecipeModuleReviewTests {
    typealias Spy = RecipeModuleTests.Spy

    static func commands(_ module: String, verbs: [String]) -> [[String: Any]] {
        verbs.enumerated().map { ["id": "\(module).c\($0.offset)", "label": "C\($0.offset)", "symbol": "star", "run": "provider:" + $0.element] }
    }

    // MARK: F1

    @Test func anAddedRecipeThatNamesABuiltInProviderSaysSo() {
        #expect(RecipeValidator.builtInProviders == Set(BuiltInProvider.allCases.map(\.rawValue)))
        for provider in ["solidcraft", "claude", "music"] {
            let recipe = RecipeModuleFixture.app(id: "com.example.p-recipe", app: "com.example.p", module: "p", provider: provider,
                                                 commands: [["id": "p.a", "label": "A", "symbol": "star", "run": "provider:x"],
                                                            ["id": "p.b", "label": "B", "symbol": "star", "run": "provider:y"]])
            // One point per recipe, however many commands use it.
            #expect(recipe.sensitivePoints == [.usesBuiltInPart(provider: provider)], "\(provider)")
            #expect(recipe.sensitivePoints[0].description == "It uses Open Orbital's built-in \(provider) part.")
        }
        // A provider this app does not have, or none: no such point.
        #expect(RecipeModuleFixture.app(id: "com.example.q-recipe", app: "com.example.q", module: "q", provider: "laser").sensitivePoints.isEmpty)
        #expect(RecipeModuleFixture.robotArm.sensitivePoints.isEmpty)
        // The built-in recipes name their own providers and get none.
        #expect(Recipes.builtIn.allSatisfy { !$0.sensitivePoints.contains { if case .usesBuiltInPart = $0 { true } else { false } } })
    }

    /// Which `provider:` verbs each built-in provider runs for a recipe that is not its own. Widening this is a decision:
    /// change the expected lists on purpose.
    @Test func theVerbsEachBuiltInProviderAcceptsFromAnotherRecipe() {
        let candidates = ["view.top", "view.front", "view.right", "view.bottom", "view.back", "view.left", "view.iso", "view.fit",
                          "rotationlock", "view.evil", "view", "rotationLock", "extrude", "newchat", "sidebar", "search", "send",
                          "accept", "stop", "next", "previous", "playpause", "volumeup", "volumedown", "open", "chats", "nowPlaying"]
        let foreign = [("solidcraft", "fsc"), ("claude", "fcl"), ("music", "fmu")].map { provider, module in
            RecipeModuleFixture.app(id: "com.example.\(module)-recipe", app: "com.example.\(module)", module: module, provider: provider,
                                    commands: Self.commands(module, verbs: candidates))
        }
        let c = RecipeModuleTests().make(try! RecipeRegistry(Recipes.builtIn + foreign), spy: Spy())
        c.solidCraft?.navBridge = FakeBridge()
        func accepted(_ provider: String, _ module: String) -> [String] {
            let owner = c.modules.first { $0.provider == provider }!
            return candidates.enumerated().filter { owner.run(command: "\(module).c\($0.offset)") }.map(\.element)
        }
        #expect(accepted("solidcraft", "fsc") == ["view.top", "view.front", "view.right", "view.bottom", "view.back", "view.left",
                                                  "view.iso", "view.fit", "rotationlock"])
        #expect(accepted("claude", "fcl").isEmpty)
        #expect(accepted("music", "fmu").isEmpty)
        // Nor do their live blocks answer another recipe's block kinds.
        for (provider, module) in [("claude", "fcl"), ("music", "fmu"), ("solidcraft", "fsc")] {
            let owner = c.modules.first { $0.provider == provider }!
            #expect(!owner.blockKeyPressed(Block(kind: "\(module).chats", keys: [1, 2, 3]), key: 1), "\(provider)")
        }
        c.stop()
    }

    // MARK: F2

    @Test func aRecipeThatNamesMusicGetsItsActionsAndBlocksAndMusicIsUntouched() {
        let spy = Spy()
        let tunes = RecipeModuleFixture.app(
            id: "com.example.tunes-recipe", app: "com.example.lights", module: "tunes", provider: "music",
            commands: [["id": "tunes.mute", "label": "Mute", "symbol": "speaker.slash", "run": "media:mute"],
                       ["id": "tunes.dim", "label": "Dim", "symbol": "sun.min", "hint": "D", "run": "key:d@com.example.lights"],
                       ["id": "tunes.next", "label": "Next", "symbol": "forward.end", "run": "provider:next"]],
            blocks: [["kind": "tunes.pair", "label": "Pair", "symbol": "speaker", "sizes": [2], "keys": ["2": ["tunes.dim", "tunes.mute"]]],
                     ["kind": "tunes.live", "label": "Live", "symbol": "music.note", "sizes": [3]]])
        #expect(tunes.sensitivePoints == [.usesBuiltInPart(provider: "music")])
        let registry = try! RecipeRegistry(Recipes.builtIn + [tunes])
        let c = RecipeModuleTests().make(registry, spy: spy)
        var layout = RecipeModuleTests.any([.action(.command("tunes.mute"), key: 1), Block(kind: "tunes.pair", keys: [2, 3]),
                                            .action(.command("tunes.next"), key: 4), .action(.command("music.next"), key: 5),
                                            Block(kind: "music.nowPlaying", keys: [7, 8, 9])])
        layout.app = "com.example.other"; layout.id = "com.example.other"
        c.layouts = [layout]
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))   // leave the V1 layer: the app's screen
        // The recipe's actions and its block with keys are the recipe module's; its provider command and live block are not.
        let state = c.screenState
        #expect(Set(state.recipeKeys.keys).isSuperset(of: ["tunes.mute", "tunes.dim"]) && state.recipeKeys["tunes.next"] == nil)
        #expect(state.recipeBlocks["tunes.pair"] == [2: ["tunes.dim", "tunes.mute"]] && state.recipeBlocks["tunes.live"] == nil)
        RecipeModuleTests().press(c, key: 1)
        RecipeModuleTests().press(c, key: 2); RecipeModuleTests().press(c, key: 3)
        #expect(spy.media == [.mute, .mute] && spy.sent.map(\.0) == [RecipeModuleTests.shortcut("d")] && spy.sent.map(\.1) == [66])
        RecipeModuleTests().press(c, key: 4)                  // Music runs only its own commands
        #expect(c.screenState.note == "Unknown command")
        // Music's own commands and live block: not the recipe module's, drawn as before.
        #expect(!state.recipeKeys.keys.contains { $0.hasPrefix("music.") } && state.recipeBlocks["music.nowPlaying"] == nil)
        var without = state; without.recipeKeys = [:]; without.recipeBlocks = [:]
        let rendered = ScreenRenderer.render(state), plain = ScreenRenderer.render(without)
        for key in [5, 7, 8, 9] {
            let rect = ScreenLayout.cell(forKey: key)!
            #expect(BuiltBlockRenderTests.deviceCrop(rendered, rect) == BuiltBlockRenderTests.deviceCrop(plain, rect), "key \(key)")
        }
        c.stop()
    }

    // MARK: F3

    /// Changes the registry on another thread, as a folder watch would: the controller hears of it only on a later turn
    /// of the main run loop, so the next press still sees the screen as drawn.
    func offMain(_ change: @escaping @Sendable () -> Void) {
        let done = DispatchSemaphore(value: 0)
        Thread { change(); done.signal() }.start()
        done.wait()
    }

    @Test func aKeyRunsWhatItShowsWhenTheRegistryChangesBetweenTheDrawAndThePress() async throws {
        let spy = Spy()
        let registry = try RecipeRegistry([RecipeModuleFixture.robotArm])
        let c = RecipeModuleTests().make(registry, spy: spy)
        c.layouts = [RecipeModuleTests.any([.action(.command("robotarm.grip"), key: 1), Block(kind: "robotarm.grip", keys: [4, 5, 6])])]
        c.redrawIfNeeded()
        // Replaced by a version whose Grip sends another key: the key shows the old Grip until the screen follows, and
        // runs the old Grip.
        var changed = RecipeModuleFixture.robotArm
        if case .app(var app) = changed.recipe {
            app.commands[1].run = .action(.keystroke("g", .app(RecipeModuleFixture.robotArmApp)))
            changed.recipe = .app(app)
        }
        let replacement = changed
        offMain { registry.remove(id: replacement.id); try? registry.add(replacement) }
        #expect(c.screenState.recipeKeys["robotarm.grip"] != nil)
        RecipeModuleTests().press(c, key: 1); RecipeModuleTests().press(c, key: 4)
        #expect(spy.sent.map(\.0) == ["space", "space"].map(RecipeModuleTests.shortcut))
        // Once the main run loop turns, the new version is shown and runs.
        try await Task.sleep(for: .milliseconds(100))
        RecipeModuleTests().press(c, key: 1)
        #expect(spy.sent.last?.0 == RecipeModuleTests.shortcut("g"))
        // Removed off the main thread: until the screen follows, its keys run nothing and say which recipe they need.
        spy.sent = []
        offMain { registry.remove(id: replacement.id) }
        #expect(c.screenState.recipeKeys["robotarm.grip"] != nil)
        RecipeModuleTests().press(c, key: 1)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
        RecipeModuleTests().press(c, key: 5)
        #expect(spy.sent.isEmpty && c.screenState.note == "Needs the Robot Arm recipe")
        try await Task.sleep(for: .milliseconds(100))
        #expect(c.screenState.recipeKeys.isEmpty && !c.modules.contains { $0 is RecipeModule })
        c.stop()
    }

    // MARK: Looks

    /// Six-key blocks and labels the user gave keys look as they did before SolidCraft's keys came from its recipe: an
    /// action key's own label is drawn; a label on one key of a block is not (as before).
    @Test func sixKeyBlocksAndOwnLabelsLookAsBefore() {
        let identity = ColorCorrection(red: 1, green: 1, blue: 1)
        let c = RecipeModuleTests().make(try! RecipeRegistry(Recipes.builtIn + [RecipeModuleFixture.robotArm]), spy: Spy())
        let recipe = ShippedSolidCraft.blocks
        for (index, kind) in ["solidcraft.views", "solidcraft.modelTools", "solidcraft.sketchTools"].enumerated() {
            let keys = index == 1 ? [4, 5, 6, 10, 11, 12] : [1, 2, 3, 7, 8, 9]
            var six = Block(kind: kind, keys: keys)
            six.labels = [keys[0]: "Mine"]
            var state = c.screenState
            state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [six])
            let frame = ScreenRenderer.render(state, correction: identity)
            let ids = recipe.first { $0.block.kind == kind }!.keys[6]!
            for (key, id) in zip(keys, ids) {
                let old = ShippedSolidCraft.key(id)!
                #expect(BuiltBlockRenderTests.deviceCrop(frame, ScreenLayout.cell(forKey: key)!)
                        == RecipeModuleTests.handDrawn(ShippedSolidCraft.face(old), key: key, hint: old.hint), "\(kind) key \(key)")
            }
        }
        // An action key with its own label: SolidCraft's and an added recipe's.
        var state = c.screenState
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [
            Block(kind: "action", keys: [2], actions: [2: .command("solidcraft.extrude")], labels: [2: "Push"]),
            Block(kind: "action", keys: [3], actions: [3: .command("robotarm.grip")], labels: [3: "Hold on"])])
        let frame = ScreenRenderer.render(state, correction: identity)
        var extrude = ShippedSolidCraft.face(ShippedSolidCraft.key("solidcraft.extrude")!)
        extrude.label = "Push"
        #expect(BuiltBlockRenderTests.deviceCrop(frame, ScreenLayout.cell(forKey: 2)!) == RecipeModuleTests.handDrawn(extrude, key: 2, hint: "E"))
        var grip = c.screenState.recipeKeys["robotarm.grip"]!.face
        #expect(grip.label == "Grip" && grip.textPlace == .textOnly)
        grip.label = "Hold on"
        #expect(BuiltBlockRenderTests.deviceCrop(frame, ScreenLayout.cell(forKey: 3)!) == RecipeModuleTests.handDrawn(grip, key: 3, hint: nil))
        c.stop()
    }
}
