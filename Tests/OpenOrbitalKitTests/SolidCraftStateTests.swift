import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// SolidCraft says over its navigation bridge where the user is and which commands can't start (its change #32045): the
/// device shows that mode's screen and draws those keys grey.
@MainActor
@Suite(.serialized) struct SolidCraftStateTests {
    static let app = ModuleCatalog.solidCraftApp
    typealias Wire = NavBridgeServerTests

    /// With SolidCraft's recipe alone.
    private func controller() -> StandaloneController {
        StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }), settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!,
                             registry: try! RecipeRegistry(Recipes.builtIn.filter { $0.app?.provider == "solidcraft" }))
    }

    @Test func onlySolidCraftIsAskedAndOnlySolidCraftIsHeard() async throws {
        let wire = Wire(), server = try await wire.server()
        defer { server.stop() }
        var contexts: [[String]] = [], unavailable: [[String]] = []
        server.onContext = { contexts.append($0) }; server.onUnavailable = { unavailable.append($0) }
        let demo = try LoopbackClient(port: server.listeningPort!)
        demo.send(#"{"t":"hello","client":"Robot Arm demo"}"# + "\n" + #"{"t":"context","ids":["sketch"]}"# + "\n")
        try await wire.until { demo.poll(); return demo.lines.count >= 1 }
        #expect(demo.lines == [NavBridgeServer.hello] && !NavBridgeServer.hello.contains("state"))      // as ever
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        solidCraft.send(Wire.solidCraftHello)
        try await wire.until { solidCraft.poll(); return solidCraft.lines.count >= 1 }
        let hello = try #require(JSONSerialization.jsonObject(with: Data(solidCraft.lines[0].utf8)) as? [String: Any])
        #expect(hello["state"] as? Int == 1 && hello["t"] as? String == "hello" && hello["device"] as? String == "SpaceMouse Enterprise" && hello.count == 4)
        // The lines as SolidCraft writes them; one that breaks the rules is passed over and closes nothing.
        solidCraft.send(#"{"ids":["Sketch!"],"t":"context"}"# + "\n" + #"{"ids":["sketch","sheetmetal","design"],"t":"context"}"# + "\n"
                        + #"{"commands":["solid.extrude","solid.fillet"],"more":true,"t":"unavailable"}"# + "\n")
        try await wire.until { !contexts.isEmpty && !unavailable.isEmpty }
        #expect(contexts == [["sketch", "sheetmetal", "design"]] && unavailable == [["solid.extrude", "solid.fillet"]])
        // A burst: the last state always comes.
        for n in 0..<20 { solidCraft.send(#"{"ids":["m\#(n)"],"t":"context"}"# + "\n") }
        try await wire.until { contexts.last == ["m19"] }
        #expect(contexts.last == ["m19"] && !contexts.contains(["sketch"]))
        // SolidCraft goes: its mode and its grey keys go with it. The demo is still there.
        shutdown(solidCraft.fd, SHUT_RDWR)
        try await wire.until { contexts.last == [] && unavailable.last == [] }
        #expect(contexts.last == [] && unavailable.last == [] && server.clientCount == 1)
    }

    @Test func theModeChoosesTheScreenAndTheKeysGoGreyOverTheOldPort() async throws {
        let wire = Wire(), server = try await wire.server(), c = controller()
        defer { server.stop(); c.stop() }
        c.follow(server); c.start()
        let sketch = Layout(id: Self.app + "@sketch", name: "Sketch", device: "spaceMouseEnterprise", app: Self.app, context: "sketch",
                            blocks: [.action(.command("solidcraft.line"), key: 1), .action(.command("solidcraft.move"), key: 2)])
        let own = Layout(id: Self.app, name: "SolidCraft", device: "spaceMouseEnterprise", app: Self.app,
                         blocks: [Block(kind: "solidcraft.modelTools", keys: [1, 2, 3]), .action(.command("solidcraft.line"), key: 4)])
        c.layouts = [own]; c.contextLayouts = [sketch]
        c.frontmostChanged(bundleID: Self.app, pid: 7)
        #expect(c.state.layout == own)
        let before = ScreenRenderer.render(c.state)
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        solidCraft.send(Wire.solidCraftHello + #"{"ids":["model","design"],"t":"context"}"# + "\n" + #"{"commands":["sketch.line","sketch.move"],"t":"unavailable"}"# + "\n")
        try await wire.until { !c.state.greyCommands.isEmpty }
        // Move starts in a model too, so its key stays; only Line can't start anything.
        #expect(c.state.layout == own && c.state.greyCommands == ["solidcraft.line"])
        let grey = ScreenRenderer.render(c.state)
        #expect(grey != before)
        var pressed = c.state; pressed.pressed = [4]
        var same = pressed; same.greyCommands = []
        #expect(ScreenRenderer.render(pressed) == ScreenRenderer.render(same))                          // it still works, and shows the press
        solidCraft.send(#"{"ids":["sketch","model","design"],"t":"context"}"# + "\n" + #"{"commands":["solid.extrude","solid.move"],"t":"unavailable"}"# + "\n")
        try await wire.until { c.state.layout == sketch && c.state.greyCommands == ["solidcraft.extrude"] }
        #expect(c.state.layout == sketch && c.state.greyCommands == ["solidcraft.extrude"])
        server.stop()                                                                                  // the port's setting goes off
        #expect(c.state.layout == own && c.state.greyCommands.isEmpty && ScreenRenderer.render(c.state) == before)
    }

    /// SolidCraft is asked about its own ids for the commands its recipe offers (`watch`, SolidCraft #32045 after its
    /// review): right after the hello, and again when the recipes change. Other clients never hear it.
    @Test func solidCraftIsAskedAboutTheCommandsItsRecipeOffers() async throws {
        let wire = Wire(), server = try await wire.server(), c = controller()
        defer { server.stop(); c.stop() }
        c.follow(server)
        let offered = c.appCommands(of: Self.app)
        #expect(offered.contains("sketch.line") && offered.contains("solid.move") && offered.contains("sketch.move"))
        #expect(Set(offered).count == offered.count && c.appCommands(of: "com.example.none").isEmpty)
        let demo = try LoopbackClient(port: server.listeningPort!)
        demo.send(#"{"t":"hello","client":"Robot Arm demo"}"# + "\n")
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        solidCraft.send(Wire.solidCraftHello)
        try await wire.until { solidCraft.poll(); return solidCraft.lines.count >= 2 }
        let watch = try #require(JSONSerialization.jsonObject(with: Data(solidCraft.lines[1].utf8)) as? [String: Any])
        #expect(watch["t"] as? String == "watch" && watch["commands"] as? [String] == offered)
        server.watchedCommands = { ["solid.extrude"] }
        server.watchChanged()
        try await wire.until { solidCraft.poll(); return solidCraft.lines.count >= 3 }
        #expect(solidCraft.lines[2] == #"{"t":"watch","commands":["solid.extrude"]}"#)
        demo.poll()
        #expect(demo.lines == [NavBridgeServer.hello])
    }

    /// The line names each id once, in order, and stays under SolidCraft's 4,096 bytes however many there are.
    @Test func theWatchLineFitsSolidCraftsLine() throws {
        #expect(NavBridgeServer.watchLine(["sketch.line", "solid.move", "sketch.line"]) == #"{"t":"watch","commands":["sketch.line","solid.move"]}"#)
        #expect(NavBridgeServer.watchLine([]) == #"{"t":"watch","commands":[]}"#)
        let many = (0..<400).map { "family\($0 % 7).command.\($0)" }
        let line = NavBridgeServer.watchLine(many)
        #expect(line.utf8.count < 4_000)
        let read = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let kept = try #require(read["commands"] as? [String])
        #expect(!kept.isEmpty && kept == Array(many.prefix(kept.count)))
    }

    /// SolidCraft up to 0.69 (its change #32045 came after) knows no state: it passes over `"state"` and `watch` and says nothing
    /// after its hello (checked against the real 0.69.1, 2026-12-22). It stays connected and usable: its own screen, no grey
    /// keys, also when the recipes change; and an update or a step back while Open Orbital runs just changes what it says.
    @Test func anOlderSolidCraftThatReportsNothingKeepsItsOwnScreen() async throws {
        let wire = Wire(), server = try await wire.server(), c = controller()
        defer { server.stop(); c.stop() }
        c.follow(server); c.start()
        let own = Layout(id: Self.app, name: "SolidCraft", device: "spaceMouseEnterprise", app: Self.app, blocks: [.action(.command("solidcraft.line"), key: 4)])
        let sketch = Layout(id: Self.app + "@sketch", name: "Sketch", device: "spaceMouseEnterprise", app: Self.app, context: "sketch",
                            blocks: [.action(.command("solidcraft.move"), key: 1)])
        c.layouts = [own]; c.contextLayouts = [sketch]
        c.frontmostChanged(bundleID: Self.app, pid: 7)
        let old = try LoopbackClient(port: server.listeningPort!)
        old.send(#"{"app":"solidcraft","t":"hello","version":"0.69.1"}"# + "\n")
        try await wire.until { old.poll(); return old.lines.count >= 2 }
        server.watchChanged()
        server.send([#"{"t":"rest"}"#])
        try await wire.until { old.poll(); return old.lines.count >= 4 }
        #expect(old.lines.last == #"{"t":"rest"}"# && server.clientCount == 1)                          // the cap's lines still go
        #expect(c.state.layout == own && c.state.greyCommands.isEmpty && c.context(ofApp: Self.app).isEmpty)
        // A newer one takes its place, then the old one is back.
        shutdown(old.fd, SHUT_RDWR)
        let new = try LoopbackClient(port: server.listeningPort!)
        new.send(#"{"app":"solidcraft","t":"hello","version":"0.70.0"}"# + "\n" + #"{"ids":["sketch","model","design"],"t":"context"}"# + "\n")
        try await wire.until { c.state.layout == sketch }
        #expect(c.state.layout == sketch)
        shutdown(new.fd, SHUT_RDWR)
        try await wire.until { c.state.layout == own && server.clientCount == 0 }
        let again = try LoopbackClient(port: server.listeningPort!)
        again.send(#"{"app":"solidcraft","t":"hello","version":"0.69.1"}"# + "\n")
        try await wire.until { server.clientCount == 1 }
        #expect(c.state.layout == own && c.context(ofApp: Self.app).isEmpty)
    }

    /// Every place SolidCraft's protocol names for a ribbon tab, a mode or a workspace can get a screen without typing its id.
    /// Left out: `design` (SolidCraft's own screen is it).
    @Test func theRecipeOffersSolidCraftsPlaces() throws {
        let places = ["sketch", "model", "surface", "assemble", "insert", "inspect", "annotate", "manage", "view", "sheetmetal", "weldments",
                      "assemblemode", "form", "drawing", "render", "drawinglayout", "drawingannotate", "drawingparts", "drawingreview"]
        let recipe = try #require(Recipes.registry().apps.first { $0.app == Self.app })
        #expect(Set(recipe.contexts.map(\.id)) == Set(places) && recipe.contexts.count == places.count)
    }

    /// The commands added for the modes: each says which of SolidCraft's commands it starts (so it can turn grey), no two use
    /// the same keystroke, and all of them fit in one `watch` line.
    @Test func theModesCommandsAreWatchedAndHaveTheirOwnKeystrokes() throws {
        let recipe = try #require(Recipes.registry().apps.first { $0.app == Self.app })
        let added = recipe.commands.dropFirst(ShippedSolidCraft.keys.count)
        #expect(added.allSatisfy { $0.appCommands.count == 1 && $0.icon != nil })
        let runs = added.map { "\($0.run)" }
        #expect(Set(runs).count == runs.count)
        let c = controller(), watched = c.appCommands(of: Self.app)
        let line = try #require(JSONSerialization.jsonObject(with: Data(NavBridgeServer.watchLine(watched).utf8)) as? [String: Any])
        #expect((line["commands"] as? [String]) == watched)
    }

    /// The shortcuts file SolidCraft imports gives each of these commands the keystroke the recipe sends.
    @Test func theShortcutsFileMatchesTheRecipe() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../docs/solidcraft-shortcuts.json")
        let file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let shortcuts = try #require(file["shortcuts"] as? [String: String])
        #expect(file["format"] as? String == "solidcraft-shortcuts/1" && Set(shortcuts.values).count == shortcuts.count)
        let recipe = try #require(Recipes.registry().apps.first { $0.app == Self.app })
        var found = 0
        for command in recipe.commands.dropFirst(ShippedSolidCraft.keys.count) {
            guard case .action(.keystroke(let keys, _)) = command.run, let id = command.appCommands.first, let text = shortcuts[id] else { continue }
            // SolidCraft writes Command as "Ctrl", and as "Cmd" only next to a real Control.
            var parts = text.lowercased().split(separator: "+").map(String.init)
            if parts.contains("cmd") { parts = parts.map { $0 == "ctrl" ? "control" : $0 } } else { parts = parts.map { $0 == "ctrl" ? "cmd" : $0 } }
            let theirs = try #require(KeyShortcut(parts.joined(separator: "+"))), ours = try #require(KeyShortcut(keys))
            #expect(theirs.keyCode == ours.keyCode && theirs.modifiers == ours.modifiers, "\(command.id)")
            found += 1
        }
        #expect(found == shortcuts.count)
    }

    /// Two copies of SolidCraft run: a key goes to the one in front.
    @Test func aKeyGoesToTheCopyInFront() {
        var sent: [pid_t] = []
        let c = StandaloneController(device: FakeDevice(), hooks: .init(send: { sent.append($1); return true }, scroll: { _, _ in }, handBack: {}, now: { 0 }, pid: { _ in 1 }),
                                     settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!, registry: try! RecipeRegistry(Recipes.builtIn.filter { $0.app?.provider == "solidcraft" }))
        c.frontmostChanged(bundleID: Self.app, pid: 2)
        c.perform(.command("solidcraft.undo"))
        c.frontmostChanged(bundleID: "com.apple.finder", pid: 3)
        c.perform(.command("solidcraft.undo"))
        #expect(sent == [2, 1])
    }

    @Test func overTheStreamToo() {
        let s = StreamStage()
        var heard: [String] = []
        s.hub.onUnavailable = { heard.append($1 + ":" + $0.joined(separator: ",")) }
        let robot = s.connect(StreamStage.program(StreamStage.robot, pid: 7))
        s.say(#"{"t":"unavailable","commands":["arm.home"]}"#, robot.id)
        s.hub.gone(robot.id)
        #expect(heard == [StreamStage.robot + ":arm.home", StreamStage.robot + ":"])
    }

    @Test func theRecipeNamesTheAppsOwnCommands() throws {
        let solidCraft = try #require(Recipes.registry().apps.first { $0.app == Self.app })
        #expect(solidCraft.commands.first { $0.id == "solidcraft.move" }?.appCommands == ["solid.move", "sketch.move"])
        #expect(solidCraft.commands.first { $0.id == "solidcraft.save" }?.appCommands == [])
        func read(_ names: Any, version: Int = 2) throws -> [String]? {
            let json: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": version, "id": "com.example.x", "name": "X", "app": "com.example.x", "module": "x",
                                       "commands": [["id": "x.a", "label": "A", "symbol": "a", "run": "key:a@front", "appCommands": names] as [String: Any]]]
            return try RecipeValidator.read(JSONSerialization.data(withJSONObject: json), source: .user).app?.commands[0].appCommands
        }
        #expect(try read(["a.b", "plugin:x/y"]) == ["a.b", "plugin:x/y"])
        #expect(try read(["a b"], version: 1) == [])                                                    // unknown in version 1, as before
        for bad in [["a b"], [""], ["a", "a"], [1], Array(repeating: "a", count: 9), "a"] as [Any] { #expect(throws: RecipeError.self) { try read(bad) } }
    }
}
