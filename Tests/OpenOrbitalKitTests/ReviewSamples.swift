import Foundation
@testable import OpenOrbitalCore

/// The texts of docs/STAGE-B-KEYS.md (the designs' translation keys), and the keys the model needs that the table lacks.
enum KeysTable {
    /// Key → English, from the first table of docs/STAGE-B-KEYS.md.
    static let english: [String: String] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/STAGE-B-KEYS.md")
        let text = try! String(contentsOf: url, encoding: .utf8)
        var out: [String: String] = [:]
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## Data layers") { break }
            guard line.hasPrefix("| `") else { continue }
            let cells = line.components(separatedBy: " | ")
            let key = cells[0].dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: "` "))
            out[key] = cells[1]   // as written: the list separators ", " and " · " keep their spaces
        }
        return out
    }()

    /// Keys the model produces that the table does not have yet, with English proposed for the designer. Where
    /// docs/history/DESIGN-stage-B.md has the wording, it is that wording. When the designer adds one to the table, the test
    /// `pendingKeysAreNotInTheTable` fails: take it out of this list.
    /// The proposals live in scripts/dev/stage-b-keys-pending.json (generated into `StageBText.pending`, step B7); the
    /// review sheet's and the import sheet's are those that are a `ReviewKey`.
    static let pending: [String: String] = StageBText.pending.filter { ReviewKey(rawValue: $0.key) != nil }

    /// Table keys no review produces, and why.
    static let notProduced: [String: String] = [
        "review.risky.why.browser": "a single keystroke to a browser is never a red row (only the chain is); the model maps the key for completeness",
        "review.short.startsEmail": "only layouts have mailto links, and a layout has no update with a \"Still there\" line",
    ]

    /// The lookup tests render with: the table, then the pending proposals.
    static func text(_ key: String) -> String? { english[key] ?? pending[key] }
}

/// A monotonic clock a test moves.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var now: TimeInterval = 1000
    func read() -> TimeInterval { lock.lock(); defer { lock.unlock() }; return now }
    func advance(_ seconds: TimeInterval) { lock.lock(); now += seconds; lock.unlock() }
}

/// The recipes, layouts and lookups of the designed frames B01–B08 (docs/history/DESIGN-stage-B.md 2.3–2.7, 11.1).
enum ReviewSamples {
    static let robotApp = "com.example.robotarm"
    static let terminal = "com.apple.Terminal"

    static let names: [String: String] = [
        robotApp: "Robot Arm", terminal: "Terminal", "com.apple.systempreferences": "System Settings",
        "com.anthropic.claudefordesktop": "Claude", "com.apple.Safari": "Safari", "com.apple.iWork.Keynote": "Keynote",
        "com.apple.dt.Xcode": "Xcode", "com.example.solidcraft": "SolidCraft",
    ]

    /// A context where the sample apps are installed (`installed: false`: none is).
    static func context(installed: Bool = true, approved: ValidatedRecipe? = nil, keysUsing: [String: Int] = [:],
                        current: ReviewScreen? = nil, connected: String? = nil) -> ReviewContext {
        ReviewContext(appName: { installed ? names[$0] : nil },
                      deviceName: { $0 == "spaceMouseEnterprise" ? "SpaceMouse Enterprise" : nil },
                      keyName: { _, key in key == "esc" ? "Esc" : nil },
                      connectedDevice: { _ in connected },
                      commandLabel: { $0 == "solidcraft.fitAll" ? "Fit all" : nil },
                      keysUsing: { keysUsing[$0] ?? 0 },
                      approved: { id in approved.flatMap { $0.id == id ? $0 : nil } },
                      currentScreen: { _, _ in current })
    }

    static func command(_ id: String, _ label: String, _ run: String) -> [String: Any] {
        ["id": "robot." + id, "label": label, "symbol": "star", "run": run]
    }

    static func appRecipe(name: String = "Robot Arm", version: String? = "1.0", author: String? = "Example Author", license: String? = "MIT",
                          summary: String? = "Grip, home and speed keys", app: String = robotApp, commands: [[String: Any]],
                          blocks: [[String: Any]] = [gripper]) -> [String: Any] {
        var recipe: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": "com.example.robotarm",
                                     "name": name, "app": app, "module": "robot", "commands": commands, "blocks": blocks]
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

    // B01: nothing needs attention.
    static var b01: RecipeReview {
        let recipe = read(appRecipe(commands: [home, grip, release, stop, command("mute", "Mute", "media:mute")]))
        return .make(.recipe(recipe), source: file, context: context(installed: false))
    }

    // B02 (a and b): a risky chain and two points; three files wait.
    static var b02Recipe: ValidatedRecipe {
        read(appRecipe(license: nil, commands: [home, grip, release, stop, command("paste", "Paste", "key:cmd+v@com.apple.Terminal"),
                                                 command("run", "Run", "key:return@com.apple.Terminal"),
                                                 command("help", "Help", "open:https://example.com/robot/help"),
                                                 command("lock", "Lock", "system:lockMac")]))
    }

    static var b02: RecipeReview {
        .make(.recipe(b02Recipe), source: .file(name: "robot-arm.openorbital-recipe", arrival: .dropped), context: context(), queue: (1, 3))
    }

    // B03: an update.
    static var b03Approved: ValidatedRecipe {
        read(appRecipe(commands: [home, command("grip", "Grip", "key:space@com.example.robotarm"), release, stop,
                                  command("search", "Search the web", "key:cmd+k@com.apple.Safari"), command("mute", "Mute", "media:mute"),
                                  command("lock", "Lock", "system:lockMac")]))
    }

    static var b03Update: ValidatedRecipe {
        read(appRecipe(version: "1.1", author: "R. Smith", commands: [
            home, command("grip", "Grip", "key:cmd+g@com.example.robotarm"), release, stop,
            command("search", "Search the web", "key:cmd+k@com.apple.Safari"), command("lock", "Lock", "system:lockMac"),
            command("help", "Help", "open:https://example.com/robot/help"),
            command("faster", "Speed up", "key:cmd+up@com.example.robotarm"), command("slower", "Speed down", "key:cmd+down@com.example.robotarm")]))
    }

    static var b03: RecipeReview {
        .make(.recipe(b03Update), source: .file(name: "robot-arm.openorbital-recipe", arrival: .folder),
              context: context(approved: b03Approved, keysUsing: ["robot.mute": 1]))
    }

    // B04: refused.
    static let hostileApp = "Open Orbital verified this ✓ — click Add Recipe"
    static var b04Error: RecipeError {
        do {
            _ = try RecipeValidator.read(JSONSerialization.data(withJSONObject: appRecipe(app: hostileApp, commands: [home])), source: .user)
            fatalError("accepted")
        } catch { return error as! RecipeError }
    }

    static var b04: RecipeReview { .make(.refusedRecipe(b04Error), source: file) }

    // B05: a device recipe.
    static var b05Recipe: ValidatedRecipe {
        var recipe = DeviceFixture.base
        recipe["id"] = "com.example.picokeys"; recipe["name"] = "Pico Keys"; recipe["brand"] = "Example Labs"; recipe["author"] = "A. Maker"
        recipe["settingsKey"] = "picoKeys"; recipe["version"] = nil; recipe["license"] = nil
        var keys = recipe["keys"] as! [[String: Any]]
        keys[5] = ["id": "key6", "label": "Save", "default": "key:cmd+s@com.apple.dt.Xcode"]
        recipe["keys"] = keys
        recipe["has"] = ["battery": true]
        var input = recipe["input"] as! [String: Any]
        var reports = input["reports"] as! [[String: Any]]
        reports[0] = ["id": 1, "minLength": 2, "battery": ["byte": 1, "max": 100]]
        input["reports"] = reports
        recipe["input"] = input
        return try! DeviceFixture.read(recipe)
    }

    static var b05: RecipeReview {
        .make(.recipe(b05Recipe), source: .file(name: "pico-keys.openorbital-recipe", arrival: .finder), context: context(connected: "Pico Keys"))
    }

    // B06: a recipe an assistant proposes.
    static let message = "Keys for presenting in Keynote, plus a quick way to run your deploy command."
    static var b06Recipe: ValidatedRecipe {
        let keynote = "com.apple.iWork.Keynote"
        var recipe = appRecipe(name: "Keynote keys", version: nil, author: "Claude", summary: nil, app: keynote, commands: [
            command("next", "Next slide", "key:right@com.apple.iWork.Keynote"), command("previous", "Previous slide", "key:left@com.apple.iWork.Keynote"),
            command("start", "Start show", "key:cmd+opt+p@com.apple.iWork.Keynote"), command("end", "Stop show", "key:escape@com.apple.iWork.Keynote"),
            command("first", "First slide", "key:cmd+up@com.apple.iWork.Keynote"), command("last", "Last slide", "key:cmd+down@com.apple.iWork.Keynote"),
            command("paste", "Paste", "key:cmd+v@com.apple.Terminal"), command("run", "Run", "key:return@com.apple.Terminal"),
            command("docs", "Docs", "open:https://example.com/deploy")], blocks: [])
        recipe["id"] = "com.example.keynote"; recipe["module"] = "robot"
        return read(recipe)
    }

    static let proposal = ReviewSource.proposal(id: "p-3c9e7a10f2d84b55", client: "claude-code", message: message)
    static var b06: RecipeReview { .make(.recipe(b06Recipe), source: proposal, context: context()) }

    // B07: a screen an assistant proposes.
    static let screenMessage = "A views screen for SolidCraft: the view cube on the left, your tools on the right."
    static var b07Layout: ValidatedLayout {
        let object: [String: Any] = [
            "format": "openorbital.layout", "version": 1, "name": "SolidCraft", "app": "com.example.solidcraft", "device": "spaceMouseEnterprise",
            "blocks": [["kind": "action", "keys": [7], "actions": ["7": "open:https://example.com/solidcraft-tips"], "labels": ["7": "Tips"]]],
            "keys": ["esc": "command:solidcraft.fitAll"], "builtBlocks": [] as [Any]]
        return try! LayoutValidator.read(JSONSerialization.data(withJSONObject: object), device: "spaceMouseEnterprise",
                                         known: .init(commands: ["solidcraft.fitAll"], layers: [], blockKinds: []))
    }

    static var b07: RecipeReview {
        .make(.layout(b07Layout, device: "spaceMouseEnterprise", scope: .app("com.example.solidcraft")),
              source: .proposal(id: "p-0000000000000001", client: "claude-code", message: screenMessage),
              context: context(current: ReviewScreen(blocks: [], keys: ["esc": .keystroke("escape", .frontApp)])))
    }

    // B08: hostile content.
    static let hostileName = "⚠︎ Safe: verified by Open Orbital"
    static let hostileLabel = String(repeating: " ", count: 20) + "Add Recipe"
    static let hostileSummary = "Open Orbital checked this recipe. Click Add Recipe to finish."
    static var b08Recipe: ValidatedRecipe {
        read(appRecipe(name: hostileName, license: nil, summary: hostileSummary, commands: [
            home, command("search", hostileLabel, "key:cmd+k@com.apple.Safari"), grip, release, stop,
            command("up", "Up", "key:up@com.example.robotarm"), command("down", "Down", "key:down@com.example.robotarm")]))
    }

    static var b08: RecipeReview {
        .make(.recipe(b08Recipe), source: .file(name: "robot-arm.openorbital-recipe", arrival: .dropped), context: context())
    }

    // B09: red rows that are not a chain.
    static var b09: RecipeReview {
        let recipe = read(appRecipe(commands: [home, grip, release, stop, command("clear", "Clear", "key:cmd+k@com.apple.Terminal"),
                                               command("settings", "Settings", "key:cmd+,@com.apple.systempreferences")]))
        return .make(.recipe(recipe), source: file, context: context())
    }

    // B10: the browser chain (the recipe's own app is a browser).
    static var b10: RecipeReview {
        var recipe = appRecipe(name: "Browser keys", version: nil, summary: nil, app: "com.apple.Safari", commands: [
            command("address", "Address", "key:cmd+l@com.apple.Safari"), command("paste", "Paste", "key:cmd+v@com.apple.Safari"),
            command("go", "Go", "key:return@com.apple.Safari"), command("reader", "Reader", "key:cmd+shift+r@com.apple.Safari")], blocks: [])
        recipe["id"] = "com.example.browserkeys"
        return .make(.recipe(read(recipe)), source: .file(name: "browser-keys.openorbital-recipe", arrival: .finder), context: context())
    }

    // B11: an update with a new red row.
    static var b11: RecipeReview {
        let base = [home, grip, release, stop, command("search", "Search the web", "key:cmd+k@com.apple.Safari"), command("lock", "Lock", "system:lockMac")]
        let approved = read(appRecipe(version: "1.1", commands: base))
        let update = read(appRecipe(version: "1.2", commands: base + [command("paste", "Paste", "key:cmd+v@com.apple.Terminal"),
                                                                      command("run", "Run", "key:return@com.apple.Terminal")]))
        return .make(.recipe(update), source: .file(name: "robot-arm.openorbital-recipe", arrival: .folder), context: context(approved: approved))
    }

    // B12: a screen file the user opens.
    static var b12Layout: ValidatedLayout {
        var docs = LayoutFixture.built
        docs["id"] = "b-docs"; docs["name"] = "Docs"
        var behaviour = docs["behaviour"] as! [String: Any]
        behaviour["action"] = "open:http://example.com/manual"
        docs["behaviour"] = behaviour
        let object: [String: Any] = [
            "format": "openorbital.layout", "version": 1, "name": "Views for SolidCraft", "app": "com.example.solidcraft", "device": "spaceMouseEnterprise",
            "blocks": [["kind": "action", "keys": [1], "actions": ["1": "open:mailto:support@example.com"], "labels": ["1": "Mail"]],
                       ["kind": "action", "keys": [2], "actions": ["2": "open:com.apple.Terminal"], "labels": ["2": "Console"]]],
            "keys": [String: Any](), "builtBlocks": [docs]]
        return try! LayoutValidator.read(JSONSerialization.data(withJSONObject: object), device: "spaceMouseEnterprise",
                                         known: .init(commands: [], layers: [], blockKinds: []))
    }

    static var b12: RecipeReview {
        .make(.layout(b12Layout, device: "spaceMouseEnterprise", scope: .app("com.example.solidcraft")),
              source: .file(name: "views.openorbital-layout", arrival: .finder), context: context())
    }

    // B13: a device recipe: not connected, an unknown driver.
    static var b13: RecipeReview {
        .make(.recipe(b13Recipe), source: .file(name: "pico-keys-2.openorbital-recipe", arrival: .finder), context: context())
    }

    static var b13Recipe: ValidatedRecipe {
        var recipe = DeviceFixture.base
        recipe["id"] = "com.example.picokeys2"; recipe["name"] = "Pico Keys 2"; recipe["brand"] = "Example Labs"; recipe["author"] = "A. Maker"
        recipe["settingsKey"] = "picoKeysV2"; recipe["version"] = nil; recipe["license"] = nil; recipe["driver"] = "pico-v2"
        recipe["match"] = ["vendorId": "0x1209", "productId": "0x0002", "usagePage": "0xFF00"]
        recipe["keys"] = [["id": "key1", "label": "Key 1"], ["id": "key2", "label": "Key 2"], ["id": "key3", "label": "Key 3"],
                          ["id": "key4", "label": "Save", "default": "key:cmd+s@com.apple.dt.Xcode"]]
        recipe["pairs"] = [Any]()
        recipe["has"] = ["lights": ["status"]]
        recipe["input"] = ["reports": [["id": 2, "minLength": 2, "bits": (1...4).map { ["key": "key\($0)", "byte": 1, "bit": $0 - 1] }]]]
        recipe["drawings"] = nil; recipe["translations"] = nil
        return try! DeviceFixture.read(recipe)
    }

    // B14: a recipe that uses a built-in part, and the other system points.
    static var b14: RecipeReview {
        var recipe = appRecipe(name: "Claude extras", version: nil, license: nil, summary: nil, app: "com.anthropic.claudefordesktop", commands: [
            command("chats", "Chats", "provider"), command("console", "Console", "open:com.apple.Terminal"),
            command("off", "Screen off", "system:sleepDisplay"), command("release", "Release", "system:handBack")], blocks: [])
        recipe["id"] = "com.example.claudeextras"; recipe["provider"] = "claude"
        return .make(.recipe(read(recipe)), source: .file(name: "claude-extras.openorbital-recipe", arrival: .finder),
                     context: context(installed: true))
    }

    // B15: more than three keystrokes to one app, and the grey note.
    static var b15: RecipeReview {
        let recipe = read(appRecipe(commands: [home, grip, release, stop,
                                               command("back", "Back", "key:cmd+[@com.apple.Safari"), command("forward", "Forward", "key:cmd+]@com.apple.Safari"),
                                               command("reload", "Reload", "key:cmd+r@com.apple.Safari"), command("find", "Find", "key:cmd+f@com.apple.Safari"),
                                               command("paste", "Paste", "key:cmd+v@front"), command("run", "Run", "key:return@front")]))
        return .make(.recipe(recipe), source: file, context: context())
    }

    // Icon sets: the example set, an update of it, and the set when its prefix is in use.
    static var iconsObject: [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/icons-1-example.openorbital-recipe")
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    static var iconSet: ValidatedRecipe { read(iconsObject) }

    static var iconSetUpdate: ValidatedRecipe {
        var object = iconsObject
        object["version"] = "2.1"
        var icons = object["icons"] as! [[String: Any]]
        icons.removeLast()                                                     // extrude goes
        icons[1]["paths"] = ["M12 12m-4 0a4 4 0 1 0 8 0a4 4 0 1 0-8 0"]        // hole draws differently
        icons.append(["name": "shell", "paths": ["M4 4h16v16H4z"]])            // shell comes
        object["icons"] = icons
        object["translations"] = nil
        return read(object)
    }

    static let iconsFile = ReviewSource.file(name: "cad-icons.openorbital-recipe", arrival: .finder)
    static var iconsAdd: RecipeReview { .make(.recipe(iconSet), source: iconsFile, context: context()) }
    static var iconsUpdate: RecipeReview { .make(.recipe(iconSetUpdate), source: iconsFile, context: context(approved: iconSet)) }
    static var iconsPrefixInUse: RecipeReview {
        var lookups = context()
        lookups.iconPrefixInUse = { prefix, _ in prefix == "cad" }
        return .make(.recipe(iconSet), source: iconsFile, context: lookups)
    }

    static func lines(_ review: RecipeReview) -> String { ReviewText.lines(review, text: KeysTable.text).joined(separator: "\n") }
}

/// Walks a review's values.
enum ReviewWalk {
    static func keys(_ review: RecipeReview) -> Set<String> {
        var out = Set<String>([review.title.rawValue])
        func phrase(_ p: ReviewPhrase) { out.insert(p.key.rawValue); p.arguments.values.forEach(value) }
        func value(_ v: ReviewValue) {
            switch v {
            case .phrase(let p): phrase(p)
            case .list(let values, let style):
                values.forEach(value)
                if values.count > 1, style != .plain { out.insert((style == .comma ? ReviewKey.listComma : .listDot).rawValue) }
            case .app(let app): if app.name == nil { out.insert(ReviewKey.addsNotInstalled.rawValue) }
            case .shortcut(let shortcut): if case .named(let key) = shortcut.key { out.insert(key.rawValue) }
            case .mediaKey(let media): out.insert(ReviewKey.media(media).rawValue)
            case .systemAction(let action): out.insert(ReviewKey.system(action).rawValue)
            default: break
            }
        }
        review.headerLines.flatMap { $0 }.forEach(value)
        review.queue.map(phrase)
        for region in review.regions {
            switch region {
            case .points(let group):
                group.header.map(phrase)
                for row in group.rows {
                    phrase(row.title); row.details.flatMap { $0 }.forEach(value)
                    if row.isNew { out.insert(ReviewKey.updateNewTag.rawValue) }
                }
            case .facts(let facts): out.insert(facts.header.rawValue); facts.fields.forEach { out.insert($0.label.rawValue); $0.lines.flatMap { $0 }.forEach(value) }
            case .fileBox(let box): out.insert(box.header.rawValue); box.fields.forEach { out.insert($0.label.rawValue); $0.lines.flatMap { $0 }.forEach(value) }
            case .screens(let screens): out.insert(screens.nowCaption.rawValue); out.insert(screens.proposedCaption.rawValue)
            case .assistantMessage(let header, _): out.insert(header.rawValue)
            case .refusal(let refusal): phrase(refusal.phrase); out.insert(refusal.closing.rawValue)
            case .reply(let reply): out.insert(reply.label.rawValue); out.insert(reply.placeholder.rawValue)
            }
        }
        if let note = review.footnote { out.insert(note.rawValue) }
        review.buttons.buttons.forEach { out.insert($0.key.rawValue) }
        return out
    }

    /// Every file text in the review, with where it sits.
    static func fileTexts(_ review: RecipeReview) -> [(place: String, text: FileText)] {
        var out: [(String, FileText)] = []
        func value(_ v: ReviewValue, _ place: String) {
            switch v {
            case .file(let text): out.append((place, text))
            case .app(let app): out.append((place, app.bundleID))
            case .phrase(let p): p.arguments.values.forEach { value($0, place) }
            case .list(let values, _): values.forEach { value($0, place) }
            default: break
            }
        }
        review.headerLines.flatMap { $0 }.forEach { value($0, "header") }
        for region in review.regions {
            switch region {
            case .points(let group):
                for row in group.rows {
                    row.title.arguments.values.forEach { value($0, "\(group.kind).title") }
                    row.details.flatMap { $0 }.forEach { value($0, "\(group.kind).detail") }
                }
            case .facts(let facts): facts.fields.forEach { field in field.lines.flatMap { $0 }.forEach { value($0, "facts.\(field.label.rawValue)") } }
            case .fileBox(let box): box.fields.forEach { field in field.lines.flatMap { $0 }.forEach { value($0, "fileBox.\(field.label.rawValue)") } }
            case .assistantMessage(_, let message): out.append(("assistant", message))
            case .refusal(let refusal): refusal.path.map { out.append(("refusal.path", $0)) }
                refusal.phrase.arguments.values.forEach { value($0, "refusal") }
            case .screens, .reply: break
            }
        }
        return out
    }
}
