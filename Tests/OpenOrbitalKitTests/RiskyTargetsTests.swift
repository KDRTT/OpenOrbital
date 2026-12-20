import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Step B5b (docs/history/DESIGN-stage-B.md 11.3): risky targets, and how they order the sensitive points of recipes and layouts.
struct RiskyTargetsTests {
    typealias F = RecipeFixture
    typealias L = LayoutFixture
    static let terminal = "com.apple.Terminal"

    /// The sensitive points of an app recipe (for `app`, default the fixture's) whose commands run these actions.
    func recipePoints(_ runs: [String], app: String? = nil) throws -> [SensitivePoint] {
        var recipe = F.base
        if let app { recipe["app"] = app }
        recipe["commands"] = runs.enumerated().map { n, run in
            ["id": "robot.c\(n)", "label": "C\(n)", "symbol": "star", "run": run] as [String: Any]
        }
        recipe["blocks"] = []
        return try F.read(recipe).sensitivePoints
    }

    /// The sensitive points of a layout whose side keys run these actions (key names k0, k1, …).
    func layoutPoints(_ actions: [String], app: String? = nil) throws -> [SensitivePoint] {
        var layout = L.base
        layout["app"] = app
        layout["blocks"] = []
        layout["builtBlocks"] = []
        layout["keys"] = Dictionary(uniqueKeysWithValues: actions.enumerated().map { ("k\($0.offset)", $0.element) })
        return try L.read(layout).sensitivePoints
    }

    @Test func theTerminalChainIsOnePointAndComesFirst() throws {
        let points = try recipePoints(["open:https://example.com", "key:cmd+v@com.apple.Terminal", "system:lockMac",
                                       "key:return@com.apple.Terminal"])
        #expect(points == [
            .canPasteAndRun(target: Self.terminal, steps: [.init(command: "robot.c1", keys: "cmd+v"), .init(command: "robot.c3", keys: "return")]),
            .opensLink(command: "robot.c0", link: "https://example.com", host: "example.com", encrypted: true), .systemAction(command: "robot.c2", action: .lockMac)])
        #expect(points.map(\.severity) == [.risky, .ordinary, .ordinary])
        #expect(try F.read({ var r = F.base; r["blocks"] = []
            r["commands"] = [["id": "robot.p", "label": "P", "symbol": "star", "run": "key:cmd+v@com.apple.Terminal"]]; return r }()).risky.count == 1)
        #expect(points[0].description == "Together these keys can paste and run commands in com.apple.Terminal: robot.c1 sends ⌘V, robot.c3 sends ↩.")
        // The same in a layout, and another keystroke to Terminal stays a risky point of its own, after the chain.
        let layout = try layoutPoints(["key:cmd+t@com.apple.Terminal", "key:enter@com.apple.Terminal", "key:cmd+shift+v@com.apple.terminal"])
        #expect(layout == [
            .canPasteAndRun(target: Self.terminal, steps: [.init(command: "key k1", keys: "enter"), .init(command: "key k2", keys: "cmd+shift+v")]),
            .typesIntoRiskyApp(command: "key k0", keys: "cmd+t", target: Self.terminal)])
    }

    @Test func pasteAloneOrReturnAloneIsOneRiskyPointAndNoChain() throws {
        #expect(try recipePoints(["key:cmd+v@com.apple.Terminal"]) == [.typesIntoRiskyApp(command: "robot.c0", keys: "cmd+v", target: Self.terminal)])
        #expect(try recipePoints(["key:return@com.apple.Terminal"]) == [.typesIntoRiskyApp(command: "robot.c0", keys: "return", target: Self.terminal)])
        // Paste to Terminal and Return to iTerm2: two apps, two risky points, no chain.
        let two = try layoutPoints(["key:cmd+v@com.apple.Terminal", "key:return@com.googlecode.iterm2"])
        #expect(two.count == 2 && two.allSatisfy { $0.severity == .risky } && !two.contains { if case .canPasteAndRun = $0 { true } else { false } })
        // A risky point sorts before an ordinary one found earlier.
        let order = try recipePoints(["system:sleepDisplay", "key:cmd+,@com.apple.systempreferences"])
        #expect(order.map(\.severity) == [.risky, .ordinary])
    }

    @Test func theChainToTheAppInFrontIsANote() throws {
        let points = try recipePoints(["key:cmd+v@front", "media:mute", "key:return@front"])
        #expect(points == [.pasteAndRunInFront(steps: [.init(command: "robot.c0", keys: "cmd+v"), .init(command: "robot.c2", keys: "return")])])
        #expect(points[0].severity == .note)
        #expect(try layoutPoints(["key:cmd+v@front"]).isEmpty)
        #expect(try layoutPoints(["key:cmd+v@front", "key:enter@front"]).map(\.severity) == [.note])
        // A device recipe: its keys have no app of their own, so the same note.
        var recipe = D.base
        recipe["keys"] = (recipe["keys"] as! [[String: Any]]) + [
            ["id": "paste", "label": "Paste", "job": "key", "default": "key:cmd+v@front"],
            ["id": "run", "label": "Run", "job": "key", "default": "key:return@front"]]
        let device = try D.read(recipe).sensitivePoints
        #expect(device.last == .pasteAndRunInFront(steps: [.init(command: "key paste", keys: "cmd+v"), .init(command: "key run", keys: "return")]))
    }
    typealias D = DeviceFixture

    /// A recipe or layout made for a risky app: its own keys and its `front` keys go to that app (stricter than the
    /// contract's "own app is not sensitive", docs/history/DESIGN-stage-B.md 11.3: "Terminal's own font-size keys").
    @Test func aRecipeForARiskyAppIsWarnedAboutItsOwnKeys() throws {
        let own = try recipePoints(["key:cmd+v@com.apple.Terminal", "key:return@front"], app: Self.terminal)
        #expect(own == [.canPasteAndRun(target: Self.terminal, steps: [.init(command: "robot.c0", keys: "cmd+v"), .init(command: "robot.c1", keys: "return")])])
        #expect(try recipePoints(["key:cmd+=@front"], app: Self.terminal) == [.typesIntoRiskyApp(command: "robot.c0", keys: "cmd+=", target: Self.terminal)])
        #expect(try layoutPoints(["key:cmd+v@front", "key:return@front"], app: Self.terminal).map(\.severity) == [.risky])
        // An app that is not risky: its own keys stay quiet, as the contract says.
        #expect(try recipePoints(["key:cmd+v@front", "key:cmd+r@com.example.RobotArm"]).isEmpty)
    }

    @Test func browsersCountOnlyForTheAddressBarChain() throws {
        // Each key alone is an ordinary keystroke to another app; no risky point.
        let parts = try layoutPoints(["key:cmd+l@com.apple.Safari", "key:cmd+v@com.apple.Safari"])
        #expect(parts.allSatisfy { $0.severity == .ordinary } && parts.count == 2)
        // Paste and Return without the address bar: no chain.
        #expect(try layoutPoints(["key:cmd+v@com.apple.Safari", "key:return@com.apple.Safari"]).allSatisfy { $0.severity == .ordinary })
        // All three: one chain; another key to Safari stays ordinary.
        let chain = try layoutPoints(["key:cmd+k@com.apple.Safari", "key:cmd+l@com.apple.Safari", "key:cmd+v@com.apple.Safari",
                                      "key:return@com.apple.Safari"])
        #expect(chain == [.canPasteAndRun(target: "com.apple.Safari", steps: [.init(command: "key k1", keys: "cmd+l"),
                                                                              .init(command: "key k2", keys: "cmd+v"), .init(command: "key k3", keys: "return")]),
                          .keystrokeToOtherApp(command: "key k0", keys: "cmd+k", target: "com.apple.Safari")])
        #expect(chain[0].description.contains("can open whatever address is on the clipboard in com.apple.Safari"))
    }

    @Test func finderCountsOnlyItsDeleteShortcuts() throws {
        #expect(try layoutPoints(["key:cmd+q@com.apple.finder"]) == [.keystrokeToOtherApp(command: "key k0", keys: "cmd+q", target: "com.apple.finder")])
        for keys in ["cmd+delete", "cmd+opt+delete", "cmd+shift+delete"] {
            #expect(try layoutPoints(["key:\(keys)@com.apple.finder"]) == [.typesIntoRiskyApp(command: "key k0", keys: keys, target: "com.apple.finder")])
        }
        // Paste and Return in Finder are not a chain.
        #expect(try layoutPoints(["key:cmd+v@com.apple.finder", "key:return@com.apple.finder"]).allSatisfy { $0.severity == .ordinary })
    }

    @Test func keyRoles() {
        for paste in ["cmd+v", "cmd+shift+v", "cmd+opt+shift+v"] { #expect(RiskyTargets.role(of: paste) == .paste) }
        for run in ["return", "enter", "cmd+return", "shift+enter"] { #expect(RiskyTargets.role(of: run) == .run) }
        #expect(RiskyTargets.role(of: "cmd+l") == .focusAddress)
        #expect(RiskyTargets.role(of: "cmd+delete") == .delete)
        for none in ["v", "ctrl+v", "l", "delete", "cmd+k", "nonsense"] { #expect(RiskyTargets.role(of: none) == nil, "\(none)") }
    }

    @Test func everyEntryIsWellFormedAndListedOnce() {
        for app in RiskyTargets.apps {
            #expect(RecipeValidator.matches(app.bundleID, RecipeValidator.bundlePattern) && app.bundleID.contains("."), "\(app.bundleID)")
            #expect(!app.name.isEmpty && app.reason.count >= 10 && app.reason.hasSuffix("."), "\(app.bundleID)")
            #expect(RiskyTargets.app(app.bundleID.uppercased()) == app)
        }
        let ids = RiskyTargets.apps.map { $0.bundleID.lowercased() }
        #expect(Set(ids).count == ids.count)
        #expect(Set(RiskyTargets.apps.map(\.category)) == Set(RiskyTargets.Category.allCases))
        // The built-in recipes send nothing to a risky app.
        for recipe in RecipeRegistry.builtInRecipes().recipes { #expect(!recipe.sensitivePoints.contains { $0.severity == .risky }, "\(recipe.id)") }
    }

    /// The list never shrinks by accident: every id here must stay. Adding an app is free; removing one means removing it
    /// here too, with the reason in the commit message.
    @Test func theListKeepsEveryPinnedApp() {
        let pinned: Set<String> = [
            "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
            "org.alacritty", "com.github.wez.wezterm", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts",
            "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.microsoft.VSCodeInsiders", "com.vscodium", "dev.zed.Zed",
            "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.pycharm", "com.jetbrains.pycharm.ce", "com.jetbrains.WebStorm",
            "com.jetbrains.goland", "com.jetbrains.CLion", "com.jetbrains.rider", "com.jetbrains.rubymine", "com.jetbrains.PhpStorm",
            "com.google.android.studio", "co.zeit.hyper", "com.raycast.macos",
            "com.apple.systempreferences", "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop",
            "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.teamviewer.TeamViewer", "com.philandro.anydesk",
            "com.apple.finder",
            "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.brave.Browser",
        ]
        let listed = Set(RiskyTargets.apps.map(\.bundleID))
        #expect(pinned.subtracting(listed).isEmpty, "removed: \(pinned.subtracting(listed).sorted())")
        #expect(RiskyTargets.app("com.apple.Terminal")?.category == .runsCommands)
        #expect(RiskyTargets.apps.filter { $0.category == .browser }.count == 6)
    }
}
