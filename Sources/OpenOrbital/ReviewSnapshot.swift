import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// `OpenOrbital --snapshot-review DIR` (developer): draws the review sheet in each designed state (the FigCraft frames
/// B01–B15, from the same sample recipes as the model's tests) into DIR, light and dark. Opens no device, starts nothing,
/// reads and writes no settings.
@MainActor
enum ReviewSnapshotCommand {
    static func run(arguments: [String]) -> Never {
        guard let dir = arguments.first else { print("usage: --snapshot-review DIR"); exit(2) }
        _ = NSApplication.shared
        let language = SettingsSnapshotCommand.chooseLanguage(ProcessInfo.processInfo.environment)
        SnapshotPicture.language = language
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, review, pictures) in ReviewSnapshotSamples.all() {
            for light in [true, false] {
                let model = ReviewSheetModel(pending: PendingReview(review: review), pictures: pictures)
                let view = ReviewSheetView(model: model, scrolls: false)
                let file = folder.appendingPathComponent("\(name)-\(light ? "Light" : "Dark").png")
                SnapshotPicture.write(view, width: ReviewSheetView.width(review), height: nil, light: light, to: file)
                print("wrote \(file.path)")
            }
        }
        // The import sheet (I01, I02) from the example backup, and the list of automatic backups (I03).
        if let repo = SourceTree.root, let data = try? Data(contentsOf: repo.appendingPathComponent("Tests/Fixtures/recipes/backup-1-example.openorbital-backup")),
           case .success(let backup) = BackupImport.read(data, fileName: "Open Orbital 2026-12-13.openorbital-backup", current: [:], approved: [:]) {
            for light in [true, false] {
                let suffix = light ? "Light" : "Dark"
                let review = ImportSheetModel(backup: backup, context: ReviewSnapshotSamples.context(), performer: nil)
                SnapshotPicture.write(ImportSheetView(model: review, scrolls: false), width: 608, height: nil, light: light,
                                      to: folder.appendingPathComponent("I01-\(suffix).png"))
                let done = ImportSheetModel(backup: backup, context: ReviewSnapshotSamples.context(), performer: nil)
                done.show(.imported(ImportDone.make(done.review, undo: nil, recipesWaiting: 1)))
                SnapshotPicture.write(ImportSheetView(model: done, scrolls: false), width: 608, height: nil, light: light,
                                      to: folder.appendingPathComponent("I02-\(suffix).png"))
                let day: TimeInterval = 86_400
                let entries = [AutomaticBackupItem(name: "a", created: Date(timeIntervalSince1970: 1_797_170_700), reason: .beforeImport, size: 48_000),
                               AutomaticBackupItem(name: "b", created: Date(timeIntervalSince1970: 1_797_170_700 - 11 * day), reason: .beforeRemove, size: 47_000),
                               AutomaticBackupItem(name: "c", created: Date(timeIntervalSince1970: 1_797_170_700 - 15 * day), reason: .beforeUpdate, size: 45_000),
                               AutomaticBackupItem(name: "d", created: Date(timeIntervalSince1970: 1_797_170_700 - 22 * day), reason: .beforeConversion, size: 41_000)]
                SnapshotPicture.write(AutomaticBackupsView(entries: entries, restore: { _ in }, showInFinder: {}, done: {}), width: 608, height: nil,
                                      light: light, to: folder.appendingPathComponent("I03-\(suffix).png"))
            }
            print("wrote I01–I03")
        }
        exit(0)
    }
}

/// Draws a view into a PNG (the throw-away window the settings snapshot uses). `height` nil: the view's own height.
@MainActor
enum SnapshotPicture {
    /// What the pictures are drawn in; each is added to the index beside it with the keys it shows.
    static var language = Strings.english

    static func write<V: View>(_ view: V, width: CGFloat, height: CGFloat?, light: Bool, to url: URL) {
        Strings.shared.startRecordingKeys()
        let measure = NSHostingView(rootView: view.frame(width: width))
        measure.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let fitted = height ?? max(measure.fittingSize.height, 100)
        let hosting = NSHostingView(rootView: view.frame(width: width, height: fitted).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: fitted), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: fitted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // let SwiftUI lay out
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let keys = Strings.shared.stopRecordingKeys()
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            try SnapshotIndex.record(.init(language: language, arguments: [], environment: ProcessInfo.processInfo.environment, keys: keys), of: url)
        } catch { print("cannot write \(url.path) or its index: \(error.localizedDescription)"); exit(1) }
    }
}

/// The samples of the designed frames, as in `Tests/OpenOrbitalKitTests/ReviewSamples.swift` (the test target can't be
/// imported by the app, so the recipes are written again here; the tests check the model, these only draw it).
enum ReviewSnapshotSamples {
    static let robotApp = "com.example.robotarm"
    static let names: [String: String] = [
        robotApp: "Robot Arm", "com.apple.Terminal": "Terminal", "com.apple.systempreferences": "System Settings",
        "com.anthropic.claudefordesktop": "Claude", "com.apple.Safari": "Safari", "com.apple.iWork.Keynote": "Keynote",
        "com.example.solidcraft": "SolidCraft",
    ]

    static func context(installed: Bool = true, approved: ValidatedRecipe? = nil, keysUsing: [String: Int] = [:],
                        current: ReviewScreen? = nil) -> ReviewContext {
        ReviewContext(appName: { installed ? names[$0] : nil },
                      deviceName: { RecipeRegistry.shared.device(settingsKey: $0).map { $0.guardedName(registry: .shared) } },
                      keyName: { RecipeRegistry.shared.device(settingsKey: $0)?.guardedLabel(ofKey: $1, registry: .shared) },
                      commandLabel: { $0 == "solidcraft.fitAll" ? "Fit all" : nil },
                      keysUsing: { keysUsing[$0] ?? 0 },
                      approved: { id in approved.flatMap { $0.id == id ? $0 : nil } },
                      currentScreen: { _, _ in current })
    }

    static func command(_ id: String, _ label: String, _ run: String) -> [String: Any] {
        ["id": "robot." + id, "label": label, "symbol": "star", "run": run]
    }

    static func app(name: String = "Robot Arm", version: String? = "1.0", author: String? = "Example Author", license: String? = "MIT",
                    summary: String? = "Grip, home and speed keys", app: String = robotApp, id: String = "com.example.robotarm",
                    commands: [[String: Any]], blocks: [[String: Any]]? = nil) -> [String: Any] {
        var recipe: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": id,
                                     "name": name, "app": app, "module": "robot", "commands": commands, "blocks": blocks ?? [gripper]]
        recipe["version"] = version; recipe["author"] = author; recipe["license"] = license; recipe["summary"] = summary
        return recipe
    }

    static var gripper: [String: Any] { ["kind": "robot.gripper", "label": "Gripper", "symbol": "hand.raised", "sizes": [3],
                                         "keys": ["3": ["robot.grip", "robot.release", "robot.stop"]]] }

    static func read(_ object: [String: Any]) -> ValidatedRecipe {
        try! RecipeValidator.read(JSONSerialization.data(withJSONObject: object), source: .user)
    }

    static var home: [String: Any] { command("home", "Home", "key:h@com.example.robotarm") }
    static var grip: [String: Any] { command("grip", "Grip", "key:g@com.example.robotarm") }
    static var release: [String: Any] { command("release", "Release", "key:r@com.example.robotarm") }
    static var stop: [String: Any] { command("stop", "Stop", "key:space@com.example.robotarm") }
    static let file = ReviewSource.file(name: "robot-arm.openorbital-recipe", arrival: .finder)
    static let dropped = ReviewSource.file(name: "robot-arm.openorbital-recipe", arrival: .dropped)
    static let folder = ReviewSource.file(name: "robot-arm.openorbital-recipe", arrival: .folder)

    static func all() -> [(String, RecipeReview, ReviewPictures?)] {
        var out: [(String, RecipeReview, ReviewPictures?)] = []
        func add(_ name: String, _ review: RecipeReview, _ pictures: ReviewPictures? = nil) { out.append((name, review, pictures)) }

        add("B01", .make(.recipe(read(app(commands: [home, grip, release, stop, command("mute", "Mute", "media:mute")]))),
                         source: file, context: context(installed: false)))
        let b02 = read(app(license: nil, commands: [home, grip, release, stop, command("paste", "Paste", "key:cmd+v@com.apple.Terminal"),
                                                     command("run", "Run", "key:return@com.apple.Terminal"),
                                                     command("help", "Help", "open:https://example.com/robot/help"),
                                                     command("lock", "Lock", "system:lockMac")]))
        add("B02", .make(.recipe(b02), source: dropped, context: context(), queue: (1, 3)))
        let approved = read(app(commands: [home, command("grip", "Grip", "key:space@com.example.robotarm"), release, stop,
                                           command("search", "Search the web", "key:cmd+k@com.apple.Safari"),
                                           command("mute", "Mute", "media:mute"), command("lock", "Lock", "system:lockMac")]))
        let update = read(app(version: "1.1", author: "R. Smith", commands: [
            home, command("grip", "Grip", "key:cmd+g@com.example.robotarm"), release, stop,
            command("search", "Search the web", "key:cmd+k@com.apple.Safari"), command("lock", "Lock", "system:lockMac"),
            command("help", "Help", "open:https://example.com/robot/help"),
            command("faster", "Speed up", "key:cmd+up@com.example.robotarm"), command("slower", "Speed down", "key:cmd+down@com.example.robotarm")]))
        add("B03", .make(.recipe(update), source: folder, context: context(approved: approved, keysUsing: ["robot.mute": 1])))
        do {
            _ = try RecipeValidator.read(JSONSerialization.data(withJSONObject: app(app: "Open Orbital verified this ✓ — click Add Recipe",
                                                                                     commands: [home])), source: .user)
        } catch let error as RecipeError {
            add("B04", .make(.refusedRecipe(error), source: file))
        } catch {}
        add("B04-device", .make(.deviceRecipeFromFile, source: .file(name: "pico-keys.openorbital-recipe", arrival: .finder)))
        let keynote = "com.apple.iWork.Keynote"
        let b06 = read(app(name: "Keynote keys", version: nil, author: "Claude", summary: nil, app: keynote, id: "com.example.keynote", commands: [
            command("next", "Next slide", "key:right@\(keynote)"), command("previous", "Previous slide", "key:left@\(keynote)"),
            command("start", "Start show", "key:cmd+opt+p@\(keynote)"), command("end", "Stop show", "key:escape@\(keynote)"),
            command("first", "First slide", "key:cmd+up@\(keynote)"), command("last", "Last slide", "key:cmd+down@\(keynote)"),
            command("paste", "Paste", "key:cmd+v@com.apple.Terminal"), command("run", "Run", "key:return@com.apple.Terminal"),
            command("docs", "Docs", "open:https://example.com/deploy")], blocks: []))
        add("B06", .make(.recipe(b06), source: .proposal(id: "p-3c9e7a10f2d84b55", client: "claude-code",
                                                        message: "Keys for presenting in Keynote, plus a quick way to run your deploy command."),
                         context: context()))
        let layoutObject: [String: Any] = [
            "format": "openorbital.layout", "version": 1, "name": "SolidCraft", "app": "com.example.solidcraft", "device": "spaceMouseEnterprise",
            "blocks": [["kind": "action", "keys": [7], "actions": ["7": "open:https://example.com/solidcraft-tips"], "labels": ["7": "Tips"]]],
            "keys": ["esc": "command:solidcraft.fitAll"], "builtBlocks": [] as [Any]]
        if let layout = try? LayoutValidator.read(JSONSerialization.data(withJSONObject: layoutObject), device: "spaceMouseEnterprise",
                                                  known: .init(commands: ["solidcraft.fitAll"], layers: [], blockKinds: [])) {
            let now = Layout(id: "now", name: "", device: "spaceMouseEnterprise", app: "com.example.solidcraft",
                             blocks: SolidCraftNow.blocks, keys: ["esc": .keystroke("escape", .frontApp)])
            let made = ScreenPicture.pictures(proposed: layout.file, current: now)
            add("B07", .make(.layout(layout, device: "spaceMouseEnterprise", scope: .app("com.example.solidcraft")),
                             source: .proposal(id: "p-0000000000000001", client: "claude-code",
                                               message: "A views screen for SolidCraft: the view cube on the left, your tools on the right."),
                             context: context(current: ReviewScreen(now))),
                ReviewPictures(now: made.now, proposed: made.proposed))
            add("B12-like", .make(.layout(layout, device: "spaceMouseEnterprise", scope: .app("com.example.solidcraft")),
                                  source: .file(name: "views.openorbital-layout", arrival: .finder), context: context(current: ReviewScreen(now))),
                ReviewPictures(now: made.now, proposed: made.proposed))
        }
        let b08 = read(app(name: "⚠︎ Safe: verified by Open Orbital", license: nil, summary: "Open Orbital checked this recipe. Click Add Recipe to finish.",
                           commands: [home, command("search", String(repeating: " ", count: 20) + "Add Recipe", "key:cmd+k@com.apple.Safari"),
                                      grip, release, stop, command("up", "Up", "key:up@com.example.robotarm"),
                                      command("down", "Down", "key:down@com.example.robotarm")]))
        add("B08", .make(.recipe(b08), source: dropped, context: context()))
        add("B09", .make(.recipe(read(app(commands: [home, grip, release, stop, command("clear", "Clear", "key:cmd+k@com.apple.Terminal"),
                                                    command("settings", "Settings", "key:cmd+,@com.apple.systempreferences")]))),
                         source: file, context: context()))
        add("B10", .make(.recipe(read(app(name: "Browser keys", version: nil, summary: nil, app: "com.apple.Safari", id: "com.example.browserkeys", commands: [
            command("address", "Address", "key:cmd+l@com.apple.Safari"), command("paste", "Paste", "key:cmd+v@com.apple.Safari"),
            command("go", "Go", "key:return@com.apple.Safari"), command("reader", "Reader", "key:cmd+shift+r@com.apple.Safari")], blocks: []))),
            source: .file(name: "browser-keys.openorbital-recipe", arrival: .finder), context: context()))
        let base = [home, grip, release, stop, command("search", "Search the web", "key:cmd+k@com.apple.Safari"), command("lock", "Lock", "system:lockMac")]
        add("B11", .make(.recipe(read(app(version: "1.2", commands: base + [command("paste", "Paste", "key:cmd+v@com.apple.Terminal"),
                                                                           command("run", "Run", "key:return@com.apple.Terminal")]))),
                         source: folder, context: context(approved: read(app(version: "1.1", commands: base)))))
        add("B14", .make(.recipe(read({
            var recipe = app(name: "Claude extras", version: nil, license: nil, summary: nil, app: "com.anthropic.claudefordesktop",
                             id: "com.example.claudeextras", commands: [
                                command("chats", "Chats", "provider"), command("console", "Console", "open:com.apple.Terminal"),
                                command("off", "Screen off", "system:sleepDisplay"), command("release", "Release", "system:handBack")], blocks: [])
            recipe["provider"] = "claude"
            return recipe
        }())), source: .file(name: "claude-extras.openorbital-recipe", arrival: .finder), context: context()))
        add("B15", .make(.recipe(read(app(commands: [home, grip, release, stop,
            command("back", "Back", "key:cmd+[@com.apple.Safari"), command("forward", "Forward", "key:cmd+]@com.apple.Safari"),
            command("reload", "Reload", "key:cmd+r@com.apple.Safari"), command("find", "Find", "key:cmd+f@com.apple.Safari"),
            command("paste", "Paste", "key:cmd+v@front"), command("run", "Run", "key:return@front")]))), source: file, context: context()))
        add("Details", .details(of: update, addedOn: ReviewWords.addedOn(Date(timeIntervalSince1970: 1_797_170_700)), context: context()))
        return out
    }
}

/// A stand-in for SolidCraft's tools screen in the "Now" picture (plain action blocks with labels).
enum SolidCraftNow {
    static var blocks: [Block] {
        let labels = ["Extrude", "Fillet", "Hole", "Undo", "Redo", "Commands", "Press-pull", "Move", "Measure", "Orbit", "", "Rotation"]
        return (1...12).filter { !labels[$0 - 1].isEmpty }.map { key in
            Block(kind: "action", keys: [key], actions: [key: .keystroke("e", .frontApp)], labels: [key: labels[key - 1]])
        }
    }
}
