import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalProviders
import OpenOrbitalSettingsUI

/// `OpenOrbital --snapshot-settings FILE.png cadMouse|enterprise|wireless TAB [KEY] [own|official]` (developer): draws the settings
/// screen into a picture with throw-away settings, so a screen can be looked at without the device or the window, and writes
/// which text keys it shows into `index.json` beside the picture (`SnapshotIndex`, for translators).
///
/// It touches no device, no 3DxWare helper and none of the user's settings: `main.swift` runs it and exits before the app's
/// controller exists, its views come from the settings module, which has no device code, its store is not linked to the
/// running app, and everything it stores is in its own settings suite, removed again at the end.
/// `scripts/dev/snapshot-all.py` runs it in a sandbox that enforces this.
@MainActor
enum SettingsSnapshotCommand {
    /// Chooses `SNAP_LANGUAGE` (English without it). With `SNAP_LANGUAGE_FILE`, that language file is read through the
    /// validator first, so a translator sees a file before it is added.
    static func chooseLanguage(_ environment: [String: String]) -> String {
        do {
            if let path = environment["SNAP_LANGUAGE_FILE"] {
                let recipe = try RecipeValidator.read(Data(contentsOf: URL(fileURLWithPath: path)), source: .user)
                guard let language = recipe.language else { print("SNAP_LANGUAGE_FILE is not a language file"); exit(2) }
                // Drawn as if it came with the app, the guarded texts too: pictures approve nothing.
                let extra = try language.isCore ? RecipeValidator.checkLanguage(language, english: RecipeRegistry.shared.appTexts) : []
                Strings.shared.install(language.table(origin: .builtIn, dropping: extra))
            }
            let english = RecipeRegistry.shared.appTexts
            return try SnapshotLanguage.choose(environment["SNAP_LANGUAGE"], in: .shared, english: english)
        } catch { print("cannot use this language: \(error)"); exit(2) }
    }

    static func run(arguments: [String]) -> Never {
        guard arguments.count >= 3 else { print("usage: --snapshot-settings FILE.png cadMouse|enterprise|wireless TAB [KEY] [own|official]"); exit(2) }
        let suite = "com.kdrtt.openorbital.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { print("no throw-away settings"); exit(1) }   // never the user's
        defaults.removePersistentDomain(forName: suite)
        // "added" is the sample added device (`GeneralSample.addedDevice`): its page, with a tab of the device's own.
        let deviceKey = arguments[1] == "added" ? GeneralSample.addedDeviceKey : arguments[1]
        defaults.set(deviceKey, forKey: "ui.device")
        defaults.set(arguments[2], forKey: ["cadMouse": "ui.cadMouseTab", "wireless": "ui.wirelessTab", "enterprise": "ui.enterpriseTab"][arguments[1]] ?? "ui.tab." + deviceKey)
        if arguments[1] == "added" { RecipeRegistry.shared.setUserRecipes([GeneralSample.addedDevice()], problems: []) }
        let settings = AppSettings(defaults: defaults)
        settings.mode = arguments.count > 4 && arguments[4] == "official" ? .official : .own
        // Stage 4 (environment, all optional): SNAP_SAMPLE=1 fills in sample apps, keys and pairs; SNAP_CONFIGURE (a bundle id
        // or "any"), SNAP_APP (an app's page), SNAP_SCREENKEY (a display key), SNAP_WIDTH (620 = the pane), SNAP_LIGHT=1.
        let environment = ProcessInfo.processInfo.environment
        // The store hands this choice to the lookup, so the pictures do not follow the Mac's language.
        let language = chooseLanguage(environment)
        settings.language = language
        do { for (key, value) in try environment["SNAP_STATUS"].map(SnapshotStatus.read) ?? [:] { defaults.set(value, forKey: key) } }
        catch { print("SNAP_STATUS: not a status value: \(error)"); exit(2) }
        if environment["SNAP_SAMPLE"] == "1" { fillSample(defaults) }
        // Stage E and F: the AI assistants section (SNAP_ASSISTANTS = off, on, waiting, elsewhere, failed; SNAP_ASSISTANT_SETUP = an
        // assistant's id) and the programs the user let in (SNAP_STREAM=1). Made-up programs and calls.
        let assistants = environment["SNAP_ASSISTANTS"].map(sampleAssistants)
        if environment["SNAP_ASSISTANTS"].map({ $0 != "off" }) == true { settings.assistantsEnabled = true }
        if let setup = environment["SNAP_ASSISTANT_SETUP"].flatMap(AssistantSetup.init(rawValue:)) { AssistantSetup.initial = setup }
        if environment["SNAP_STREAM"] == "1" { fillStream(defaults) }
        if environment["SNAP_MODES"] == "1" { fillModes(defaults) }
        if let configure = environment["SNAP_CONFIGURE"] { defaults.set(configure, forKey: "ui.configure") }
        // The app bar (docs/history/PLAN-app-layouts.md): SNAP_APPBAR=1 gives apps their own parts (SolidCraft's keys, pairs and cap,
        // Robot Arm's speed), SNAP_STREAMAPP=1 adds Robot Arm as an app that receives the cap's movement, SNAP_APPTAB a
        // segment (Overview, Screen, Keys, Special, Cap) with SNAP_APP the page ("any": Any Application), SNAP_CAPAPP the
        // SpaceMouse Wireless's Cap pop-up, SNAP_RECIPEOFF a recipe switched off.
        if environment["SNAP_STREAMAPP"] == "1" { RecipeRegistry.shared.setUserRecipes([streamSample()], problems: []) }
        if environment["SNAP_APPBAR"] == "1" { fillAppBar(defaults) }
        if let part = environment["SNAP_APPTAB"] {
            let settingsKey = ["cadMouse": "cadMouseProWireless", "enterprise": "spaceMouseEnterprise", "wireless": "spaceMouseWireless"][deviceKey] ?? deviceKey
            defaults.set(part, forKey: "ui.appTab." + settingsKey)
        }
        if let off = environment["SNAP_RECIPEOFF"] { settings.recipesOff = [off]; RecipeRegistry.shared.setSwitchedOff([off]) }
        let width = CGFloat(Double(environment["SNAP_WIDTH"] ?? "") ?? 700)
        let height = CGFloat(Double(environment["SNAP_HEIGHT"] ?? "") ?? 820)
        // Stage B: the General page ("general") draws sample recipes (one waiting, three added, one set aside, two problems);
        // SNAP_PANE=1 draws it as the pane does.
        let registry = arguments[1] == "general" ? GeneralSample.registry() : RecipeRegistry.shared
        let store = SettingsStore(defaults: defaults, registry: registry, linked: false,
                                  isAppRunning: { defaults.object(forKey: SettingsLink.appRunningKey) as? Bool ?? true })
        let pane = environment["SNAP_PANE"] == "1"
        // The app's window shows "Open a Screen File…" (it hands the file to the review sheet); the pane does not.
        if !pane { store.screenFileReceiver = { _, _ in }; store.readyScreensReceiver = { _ in } }
        let general = GeneralStore(settings: store, manager: nil, backup: pane ? nil : BackupActionsStandIn(),
                                   startAtLogin: pane ? nil : StartAtLogin(isOn: { true }, set: { $0 }), approvals: nil,
                                   assistants: assistants,
                                   assistantHelper: assistants == nil ? nil : URL(fileURLWithPath: "/Applications/Open Orbital.app/Contents/Helpers/openorbital-mcp"))
        if arguments[1] == "general" { general.setWaiting(GeneralSample.waiting) }
        let key = arguments.count > 3 && arguments[3] != "-" ? arguments[3] : nil
        _ = NSApplication.shared
        // Stage 4b: SNAP_BLOCKEDITOR=1 opens the block editor on the sample "Build" block, SNAP_ICONPICKER=1 its icon
        // picker (with SNAP_ICONSEARCH typed in); the device "about" draws the About window.
        let editing = environment["SNAP_BLOCKEDITOR"] == "1" || environment["SNAP_ICONPICKER"] == "1" ? sampleBlock : nil
        Strings.shared.startRecordingKeys()
        let root: AnyView = arguments[1] == "about"
            ? AnyView(AboutView())
            : AnyView(DeviceSettingsView(store: store, general: general, selectedKey: key, openedApp: environment["SNAP_APP"], capApp: environment["SNAP_CAPAPP"],
                                         screenKey: environment["SNAP_SCREENKEY"].flatMap(Int.init), editingBlock: editing,
                                         pickingIcon: environment["SNAP_ICONPICKER"] == "1", iconSearch: environment["SNAP_ICONSEARCH"]))
        let hosting = NSHostingView(rootView: root.frame(width: width, height: height))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: environment["SNAP_LIGHT"] == "1" ? .aqua : .darkAqua)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // let SwiftUI lay out
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { print("no bitmap"); exit(1) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let keys = Strings.shared.stopRecordingKeys()
        defaults.removePersistentDomain(forName: suite)
        let file = URL(fileURLWithPath: arguments[0])
        do {
            guard let png = rep.representation(using: .png, properties: [:]) else { print("no PNG"); exit(1) }
            try png.write(to: file)
            try SnapshotIndex.record(.init(language: language, arguments: Array(arguments.dropFirst()), environment: environment, keys: keys), of: file)
        } catch { print("cannot write \(arguments[0]) or its index: \(error.localizedDescription)"); exit(1) }
        print("wrote \(arguments[0])")
        exit(0)
    }

    /// Sample settings for pictures of the stage-4 screens: Xcode added (Build and Run on keys 1–2, on request), Play / Pause
    /// pinned on key 11, Esc stops Claude, Claude jumps when a chat waits, Hold Alt then V2 mutes.
    /// The sample block of the stage-4b pictures (screen 11's "Build" for Xcode).
    static let sampleBlock = BuiltBlock(id: "b-sample1", name: "Build", app: "com.apple.dt.Xcode", icon: .line("hammer"),
                                        label: "Build", background: .tileBlue, outline: 2, outlineColour: .blue,
                                        action: .keystroke("cmd+b", .app("com.apple.dt.Xcode")), activeWhen: .appInFront)

    /// SNAP_MODES=1: SolidCraft has its own screens for Model (a copy of its screen) and Sketch (a copy with the Hole key cleared),
    /// none for Sheet Metal; choose a mode with SNAP_CONFIGURE=io.tangencylabs.solidcraft@sheetmetal.
    static func fillModes(_ defaults: UserDefaults) {
        let device = DeviceKind.spaceMouseEnterprise.settingsKey
        var layouts = DeviceLayouts.load(from: defaults, device: device, defaultScreens: ProviderScreens.all(device: device, showSessions: true))
        let app = ModuleCatalog.solidCraftApp
        for (key, name, shortcut) in [(1, "Extrude", "e"), (2, "Fillet", "f"), (3, "Hole", "h"), (4, "Undo", "cmd+z"), (5, "Redo", "cmd+y"),
                                      (7, "Press-pull", "q"), (8, "Move", "m"), (9, "Measure", "i")] {
            layouts.setDisplayKey(key, to: .keystroke(shortcut, .frontApp), label: name, in: .app(app))
        }
        _ = layouts.addMode("model", forApp: app)
        _ = layouts.addMode("sketch", forApp: app)
        layouts.clearDisplayKey(3, in: .appContext(app, context: "sketch"))
        layouts.save(to: defaults)
    }

    /// SNAP_APPBAR=1: SolidCraft has two side keys, one of Any Application's pairs off and one of its own, and its own cap
    /// speed (1.5×); Robot Arm its own speed (0.75×) and a reversed axis; Claude follows Any Application.
    static func fillAppBar(_ defaults: UserDefaults) {
        let device = DeviceKind.spaceMouseEnterprise
        var layouts = DeviceLayouts.load(from: defaults, device: device.settingsKey, defaultScreens: ProviderScreens.all(device: device.settingsKey, showSessions: true))
        let solidCraft = ModuleCatalog.solidCraftApp
        layouts.setSideKey("esc", to: .keystroke("escape", .frontApp), in: .app(solidCraft))
        layouts.setSideKey("tab", to: .keystroke("cmd+z", .frontApp), in: .app(solidCraft))
        layouts.save(to: defaults)
        if let recipe = RecipeRegistry.shared.device(settingsKey: device.settingsKey) {
            var pairs = DevicePairs.load(from: defaults, recipe: recipe)
            pairs.setApp(.nothing, for: KeyPair("fit", "lock"), app: solidCraft)
            pairs.setApp(.keystroke("r", .frontApp), for: KeyPair("shift", "fit"), app: solidCraft)
            pairs.save(to: defaults)
        }
        let settings = AppSettings(defaults: defaults)
        settings.setAppCap(AppCap(speed: 1.5), of: device, app: solidCraft)
        settings.setAppCap(AppCap(speed: 0.75), of: device, app: ReviewSnapshotSamples.robotApp)
        settings.setAppCap(AppCap(speed: 1.5), of: .spaceMouseWireless, app: solidCraft)
        var axes = StreamAxes.defaults
        axes.settings[.y] = StreamAxisSetting(source: .y, invert: true)
        axes.settings[.rz] = StreamAxisSetting(source: .rz, speed: 0.5)
        axes.save(to: defaults, kind: device, app: ReviewSnapshotSamples.robotApp)
    }

    /// An app recipe that asks for the cap's movement (six axes) and has two modes: the stream app of the pictures.
    static func streamSample() -> ValidatedRecipe {
        var recipe = ReviewSnapshotSamples.app(summary: "A screen per mode, and the cap's movement",
                                               commands: [ReviewSnapshotSamples.command("grip", "Grip", "stream")], blocks: [])
        recipe["formatVersion"] = 2
        recipe["motion"] = ["axes": ["x", "y", "z", "rx", "ry", "rz"]]
        recipe["contexts"] = [["id": "dig", "label": "Dig"], ["id": "drive", "label": "Drive"]]
        return ReviewSnapshotSamples.read(recipe)
    }

    /// What the app would tell the AI assistants section: not serving, serving with calls, waiting proposals, or a problem.
    static func sampleAssistants(_ state: String) -> AssistantsModel {
        let model = AssistantsModel()
        switch state {
        case "elsewhere": model.state = .servedElsewhere
        case "failed": model.state = .failed
        case "off": model.state = .off
        default: model.state = .serving
        }
        AssistantsModel.activityOpen = state == "on" || state == "waiting"
        if state == "on" || state == "waiting" {
            let now = Date(timeIntervalSince1970: 1_797_170_700)
            model.called(tool: "list_devices", client: "Example Assistant", at: now.addingTimeInterval(-300))
            model.called(tool: "propose_screen", client: "Example Assistant", at: now.addingTimeInterval(-120))
        }
        if state == "waiting" {
            model.proposals = [(id: "p1", title: "Example Assistant proposes the recipe \"Robot Arm\""),
                               (id: "p2", title: "Example Assistant proposes a screen for Xcode on the SpaceMouse Enterprise")]
        }
        return model
    }

    /// Two programs without a recipe that the user let in: one by its code, one by its developer team.
    static func fillStream(_ defaults: UserDefaults) {
        let date = Date(timeIntervalSince1970: 1_797_170_700)
        defaults.set([
            "abc1": ["hash": String(repeating: "ab", count: 20), "path": "/Users/example/bin/cap-tool", "date": date],
            "team:ABCDE12345 com.example.robotarm": ["hash": String(repeating: "cd", count: 20), "path": "/Applications/Robot Arm.app/Contents/MacOS/RobotArm",
                                                     "date": date.addingTimeInterval(-86_400 * 3), "team": "ABCDE12345", "identifier": "com.example.robotarm"],
        ] as [String: Any], forKey: "stream.approved")
    }

    static func fillSample(_ defaults: UserDefaults) {
        let device = DeviceKind.spaceMouseEnterprise.settingsKey
        var layouts = DeviceLayouts.load(from: defaults, device: device, defaultScreens: ProviderScreens.all(device: device, showSessions: true))
        let xcode = "com.apple.dt.Xcode", claude = HelperConfiguration.default.targetBundleID
        layouts.addApp(xcode, name: "Xcode")
        layouts.addApp("com.apple.Safari", name: "Safari")
        layouts.setDisplayKey(5, to: .keystroke("cmd+c", .frontApp), label: "Copy", in: .anyApp)
        layouts.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), label: "Build", in: .app(xcode))
        layouts.setDisplayKey(2, to: .keystroke("cmd+r", .frontApp), label: "Run", in: .app(xcode))
        layouts.setSideKey("esc", to: .keystroke("cmd+.", .frontApp), in: .app(xcode))
        layouts.setDisplayKey(11, to: .command("music.playpause"), in: .app(claude))
        layouts.pin(11, from: .app(claude))
        // Stage 4b: built blocks in the library, two of them on Xcode's screen.
        var run = sampleBlock; run.id = "b-sample2"; run.name = "Run"; run.label = "Run"; run.icon = .line("play")
        run.iconColour = .green; run.background = .tileGreen; run.outline = 0; run.size = 2; run.textPlace = .beside
        run.action = .keystroke("cmd+r", .app(xcode))
        var note = BuiltBlock(id: "b-sample3", name: "Notes", icon: .line("notebook-pen"), iconColour: .yellow, label: "Notes",
                              background: .tileYellow, action: .open("com.apple.Notes"))
        note.textBold = false
        BuiltBlockLibrary.save([sampleBlock, run, note], to: defaults)
        layouts.placeBuilt(sampleBlock, at: 3, in: .app(xcode))
        layouts.placeBuilt(run, at: 7, in: .app(xcode))
        layouts.setSideKey("esc", to: .command("claude.stop"), in: .app(claude))
        layouts.save(to: defaults)
        var focus = FocusSettings()
        focus.apps[claude] = AppFocus(behaviour: .magnetic, attentionSnap: true)
        focus.apps[xcode] = AppFocus(behaviour: .onRequest)
        focus.keep(.cap, on: ModuleCatalog.solidCraftApp, true)
        focus.save(to: defaults, device: device)
        var special = SpecialActions()
        special.set(.media(.mute), for: SpecialPair(.alt, .v2))
        special.save(to: defaults, device: device)
    }
}

/// The General page's sample: the built-in recipes, and added ones as frame G01 shows them.
@MainActor
enum GeneralSample {
    static func registry() -> RecipeRegistry {
        let registry = RecipeRegistry(loader: { RecipeRegistry.builtInRecipes() }, strings: .shared)
        let robot = ReviewSnapshotSamples.read(ReviewSnapshotSamples.app(version: "1.1", commands: [
            ReviewSnapshotSamples.home, ReviewSnapshotSamples.grip, ReviewSnapshotSamples.release, ReviewSnapshotSamples.stop,
            ReviewSnapshotSamples.command("search", "Search the web", "key:cmd+k@com.apple.Safari"),
            ReviewSnapshotSamples.command("help", "Help", "open:https://example.com/robot/help"),
            ReviewSnapshotSamples.command("lock", "Lock", "system:lockMac")]))
        var icons: [String: Any] = ["format": "openorbital.recipe", "kind": "icons", "formatVersion": 1, "id": "com.example.cad-icons",
                                    "name": "CAD Icons", "version": "2.0", "license": "ISC", "prefix": "cad"]
        icons["icons"] = (1...214).map { ["name": "icon-\($0)", "paths": ["M4 4h16v16H4z"]] }
        var clash = ReviewSnapshotSamples.app(name: "SolidCraft Keys", app: ModuleCatalog.solidCraftApp, id: "com.example.solidcraftkeys",
                                              commands: [["id": "sckeys.fit", "label": "Fit", "symbol": "star", "run": "key:f@front"]], blocks: [])
        clash["module"] = "sckeys"
        registry.setUserRecipes([robot, ReviewSnapshotSamples.read(icons), ReviewSnapshotSamples.read(clash)],
                                problems: [.unreadable(file: "old.openorbital-recipe", code: "missing", sentence: "The recipe has no module.")])
        return registry
    }

    static let addedDeviceKey = "exampleSixKeys"

    /// The added device the pictures draw: the six-key pad of the device tests, with its pairs and its drawing.
    static func addedDevice() -> ValidatedRecipe {
        func key(_ n: Int) -> [String: Any] { ["id": "key\(n)", "label": "Key \(n)", "does": "Does nothing yet.", "canHold": n <= 2] }
        let recipe: [String: Any] = [
            "format": "openorbital.recipe", "kind": "device", "formatVersion": 1, "id": "com.example.sixkeys", "name": "Six Keys",
            "version": "1.0", "author": "Example Author", "license": "MIT", "brand": "Example", "settingsKey": addedDeviceKey,
            "match": ["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00"],
            "has": ["cap": ["axes": ["x", "y", "z", "pitch", "roll", "yaw"]]],
            "keys": (1...6).map(key),
            "pairs": [["first": "key1", "second": "key2", "run": "media:mute"]],
            "input": ["reports": [
                ["id": 1, "minLength": 13, "axes": ["x", "y", "z", "pitch", "roll", "yaw"].enumerated().map { n, axis in
                    ["axis": axis, "byte": 1 + 2 * n, "size": 2, "signed": true, "order": "little", "full": 350] as [String: Any] }],
                ["id": 2, "minLength": 2, "bits": (0..<6).map { ["key": "key\($0 + 1)", "byte": 1, "bit": $0] as [String: Any] }],
            ]],
            "drawings": [["id": "top", "width": 300, "height": 240, "outline": ["rect": [10, 10, 280, 220], "radius": 24],
                          "details": [["ellipse": [100, 25, 100, 100], "style": "accent"], ["ellipse": [115, 40, 70, 70], "style": "line"]],
                          "keys": (0..<6).map { n in ["key": "key\(n + 1)", "rect": [30 + 85 * (n % 3), 150 + 40 * (n / 3), 70, 30], "radius": 6, "text": "\(n + 1)"] as [String: Any] }]],
        ]
        return ReviewSnapshotSamples.read(recipe)
    }

    static let waiting = [RecipeFolderScan.Result.File(name: "robot-arm 2.openorbital-recipe", state: .waitingUpdate, id: "com.example.robotarm")]
}

/// `OpenOrbital --snapshot-screen DIR` (developer): draws the device's screen in made-up states (`ScreenSamples`) with the
/// device's own renderer into DIR, 640 × 150, in `SNAP_LANGUAGE`, and adds each with its text keys to DIR's index. Opens
/// no device: the renderer makes a bitmap and nothing sends it.
@MainActor
enum ScreenSnapshotCommand {
    static func run(arguments: [String]) -> Never {
        guard let dir = arguments.first else { print("usage: --snapshot-screen DIR"); exit(2) }
        let environment = ProcessInfo.processInfo.environment
        let language = SettingsSnapshotCommand.chooseLanguage(environment)
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        let labels = StandaloneController.providerLabels(in: .shared)   // as the controller keeps them
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, sample) in ScreenSamples.all {
                var state = sample
                state.providerLabels = labels
                Strings.shared.startRecordingKeys()
                let rep = ScreenPicture.bitmap(state: state)
                let keys = Strings.shared.stopRecordingKeys()
                let file = folder.appendingPathComponent("device-\(name).png")
                try rep.representation(using: .png, properties: [:])?.write(to: file)
                try SnapshotIndex.record(.init(language: language, arguments: [name], environment: environment, keys: keys), of: file)
                print("wrote \(file.path)")
            }
        } catch { print("cannot write into \(dir): \(error.localizedDescription)"); exit(1) }
        exit(0)
    }
}
