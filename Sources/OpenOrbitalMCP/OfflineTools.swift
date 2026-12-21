import Foundation
import OpenOrbitalCore

// The tools that answer without the app (docs/history/DESIGN-mcp.md, 1.4 and 3.1, 3.5, 3.7, 3.8). They read only the files
// loaded at start and check the text the AI sent. Nothing here changes anything, starts anything or reaches the app.

/// What a tool handler gives back: a structured result, or a tool error the model can act on.
public enum ToolOutcome: Sendable, Equatable {
    case result(JSONValue)
    /// A result with a PNG picture (base64), which goes in an image block of its own.
    case picture(JSONValue, png: String)
    case error(code: String, sentence: String)
    /// An error with what the app said about it, as data (a validator's code, path and sentence).
    case refusal(code: String, sentence: String, data: JSONValue)
}

public enum OfflineTools {
    // MARK: get_status

    /// Without the app; with it, and what comes in a later version.
    public static let canDo = ["formats", "validate", "icons"]
    public static let needsApp = ["devices", "apps", "layouts", "preview", "propose", "watch", "menus", "diagnostics"]
    public static let comesLater: [String] = []
    public static let cannotDo = ["install", "change settings", "press keys", "run actions", "read keyboards or mice",
                                  "start Open Orbital"]

    static func status(_ content: MCPContent, app: JSONObject = ["reachable": false, "reason": "noAppLink"], canDo: [String] = canDo,
                       needsApp: [String] = needsApp, waiting: Int? = nil, watchRequest: Bool? = nil, learning: String? = nil,
                       menuRequests: Int? = nil) -> ToolOutcome {
        func list(_ words: [String]) -> JSONValue { .array(words.map { .string($0) }) }
        var status: JSONObject = [
            "helper": ["name": "openorbital-mcp", "version": .string(content.version), "build": .string(content.build)],
            "app": .object(app),
            "canDo": list(canDo), "needsApp": list(needsApp), "comesLater": list(comesLater), "cannotDo": list(cannotDo),
        ]
        if let waiting {
            var object: JSONObject = ["proposals": .int(waiting)]
            if let watchRequest { object["watchRequest"] = .bool(watchRequest) }
            if let menuRequests { object["menuRequests"] = .int(menuRequests) }
            status["waitingForUser"] = .object(object)
        }
        // Only the app's own words: none, requested or watching.
        if let learning, ["none", "requested", "watching"].contains(learning) { status["learning"] = ["state": .string(learning)] }
        return .result(.object(status))
    }

    // MARK: get_recipe_format

    static func recipeFormat(_ arguments: JSONObject, _ content: MCPContent) -> ToolOutcome {
        let kind = arguments["kind"]?.stringValue ?? ""
        let part = arguments["part"]?.stringValue ?? "all"
        let versions = ResourceCatalog.versions(ofKind: kind)
        // Version 1 unless asked: older versions of Open Orbital read it, and only an app that speaks the motion stream
        // needs 2. `formatVersions` says what there is, and the guide documents both.
        let version = arguments["formatVersion"]?.intValue ?? 1
        guard versions.contains(version) else { return .error(code: "badArguments", sentence: ServerText.noSuchFormatVersion) }
        let files = ResourceCatalog.files(forKind: kind, version: version)
        var result = JSONObject()
        result["kind"] = .string(kind)
        result["formatVersion"] = .int(version)
        result["formatVersions"] = .array(versions.map { .int($0) })
        if part == "guide" || part == "all" {
            guard let guide = content.resource(uri: files.guide)?.text else { return .error(code: "missingFile", sentence: ServerText.resourceMissing) }
            result["guide"] = .string(guide)
        }
        if part == "schema" || part == "all" {
            guard let text = content.resource(uri: files.schema)?.text, let value = try? JSONParser.parse(text, maxDepth: 64),
                  value.objectValue != nil else {
                return .error(code: "missingFile", sentence: ServerText.resourceMissing)
            }
            result["schema"] = value
        }
        if part == "example" || part == "all" {
            // The example is a file like any other: its whole text is one untrusted value (a new example is reviewed like code).
            guard let example = content.resource(uri: files.example)?.value?.serialized() else {
                return .error(code: "missingFile", sentence: ServerText.resourceMissing)
            }
            result["example"] = UntrustedText.wrap(example, limit: MCPContent.maxFileBytes)
        }
        result["resources"] = .array([files.guide, files.schema, files.example].map { .string($0) })
        return .result(.object(result))
    }

    // MARK: validate_recipe

    /// The device a layout is checked for when the call names none (design 3.12: the default device).
    public static let defaultLayoutDevice = "spaceMouseEnterprise"

    /// The sensitive points exactly as Core's collector produces them, in its order (risky first), each with its severity.
    static func sensitivePoints(_ points: [SensitivePoint]) -> [JSONValue] { points.map(point) }

    static func validateRecipe(_ arguments: JSONObject) -> ToolOutcome {
        let data: Data
        let value = arguments["recipe"] ?? .null
        switch value {
        case .string(let text): data = Data(text.utf8)
        // Numbers keep the literal their author wrote, so the validator sees the file as written.
        default: data = value.serializedData()
        }
        guard data.count <= RecipeValidator.maxBytes else { return .error(code: "tooBig", sentence: ServerText.tooBig) }
        let parsed = value.objectValue.map(JSONValue.object) ?? (try? JSONParser.parse(data, maxDepth: 64))
        let isLayout = parsed?["format"]?.stringValue == LayoutFile.formatName
        let device = arguments["device"]?.stringValue ?? defaultLayoutDevice
        // The validators run against an empty registry: the helper never loads the app's recipes (they would be found
        // through Foundation's main bundle, which the environment can move). Nothing the result says depends on them.
        return RecipeRegistry.$override.withValue(RecipeRegistry()) {
            isLayout ? checkLayout(data, device: device) : checkRecipe(data)
        }
    }

    static func checkRecipe(_ data: Data) -> ToolOutcome {
        do {
            let validated = try RecipeValidator.read(data, source: .user)
            var result = JSONObject()
            result["valid"] = true
            result["kind"] = .string(validated.recipe.header.kind)
            result["id"] = .string(validated.id)
            result["name"] = UntrustedText.wrap(validated.recipe.header.name, limit: UntrustedText.recipeNameLimit)
            result["checkedAgainstInstalled"] = false
            result["sensitivePoints"] = .array(sensitivePoints(validated.sensitivePoints))
            var note = ServerText.validNote
            if validated.device?.input != nil { note += ServerText.deviceInputNote }
            result["note"] = .string(note)
            return .result(.object(result))
        } catch let error as RecipeError {
            return refusal(code: error.code, path: error.path, sentence: error.description)
        } catch {
            return refusal(code: "not-json", path: nil, sentence: "This recipe could not be read.")
        }
    }

    static func checkLayout(_ data: Data, device: String) -> ToolOutcome {
        do {
            // Offline the installed recipes are unknown, so no command, screen or block kind is "unavailable": that list
            // is left out rather than filled with every name.
            let known = LayoutValidator.KnownNames(commands: [], layers: [], blockKinds: [])
            let validated = try LayoutValidator.readFile(data, device: device, known: known)
            var result = JSONObject()
            result["valid"] = true
            result["kind"] = "layout"
            result["device"] = .string(device)
            result["name"] = UntrustedText.wrap(validated.name, limit: UntrustedText.recipeNameLimit)
            result["checkedAgainstInstalled"] = false
            switch validated {
            case .one(let layout):
                result["formatVersion"] = .int(LayoutFile.currentVersion)
                result["sensitivePoints"] = .array(sensitivePoints(layout.sensitivePoints))
            case .set(let set):
                // Version 2: the points of the whole file, each once (a chain can span screens), each saying the screens it
                // sits on by their mode's id (null for the app's own screen); a point of library blocks no screen runs says none.
                result["formatVersion"] = .int(ScreenSetFile.version)
                let screens: [JSONValue] = set.screens.map { ["context": $0.file.context.map { .string($0) } ?? .null] }
                result["screens"] = .array(screens)
                result["sensitivePoints"] = .array(set.points.compactMap { placed -> JSONValue? in
                    guard var object = self.point(placed.point).objectValue else { return nil }
                    let contexts: [JSONValue] = placed.screens.map { set.file.screens[$0].context.map { .string($0) } ?? .null }
                    if contexts.count == 1 { object["screen"] = contexts[0] }
                    if contexts.count > 1 { object["screens"] = .array(contexts) }
                    return .object(object)
                })
            }
            result["note"] = .string(ServerText.validLayoutNote)
            return .result(.object(result))
        } catch let error as LayoutFile.ReadError {
            return refusal(code: error.code, path: error.path, sentence: error.description, kind: "layout")
        } catch let error as RecipeError {
            return refusal(code: error.code, path: error.path, sentence: error.description(for: .layout), kind: "layout")
        } catch {
            return refusal(code: "not-json", path: nil, sentence: "This layout could not be read.", kind: "layout")
        }
    }

    /// A refusal: Core's code as is, the path plain when it holds only field names, the sentence as untrusted text.
    static func refusal(code: String, path: String?, sentence: String, kind: String? = nil) -> ToolOutcome {
        var problem = JSONObject()
        problem["code"] = .string(code)
        problem["path"] = path.map { plain($0, pattern: pathPattern) ?? UntrustedText.wrap($0, limit: 200) } ?? .null
        problem["message"] = UntrustedText.wrap(sentence, limit: UntrustedText.errorSentenceLimit)
        var result: JSONObject = ["valid": false]
        if let kind { result["kind"] = .string(kind) }
        result["checkedAgainstInstalled"] = false
        result["error"] = .object(problem)
        result["note"] = .string(ServerText.invalidNote)
        return .result(.object(result))
    }

    /// A field path is plain server-safe text only when it is made of field names, indexes and dots.
    static let pathPattern = "^[A-Za-z0-9_.\\[\\]-]{1,200}$"
    /// What the server may write into its own sentences: ids, bundle ids, stored shortcuts, hex matches.
    static let idPattern = "^[A-Za-z0-9.+:_ -]{1,160}$"

    static func plain(_ text: String, pattern: String = idPattern) -> JSONValue? {
        SchemaCheck.matches(text, pattern) ? .string(text) : nil
    }

    static func severity(_ point: SensitivePoint) -> String {
        switch point.severity {
        case .risky: "risky"
        case .ordinary: "ordinary"
        case .note: "note"
        }
    }

    /// A sensitive point as data: Core's case as `kind`, its `severity`, the ids it names, and a sentence the server builds
    /// only from enum values and pattern-checked ids. A link, its host and an email address are never put in a sentence:
    /// they are separate untrusted values.
    static func point(_ point: SensitivePoint) -> JSONValue {
        var object = JSONObject()
        func safe(_ text: String) -> String? { SchemaCheck.matches(text, idPattern) ? text : nil }
        func fallback(_ kind: String) -> JSONValue {
            ["kind": .string(kind), "severity": .string(severity(point)),
             "text": "A part of this file is sensitive; Open Orbital's review shows which."]
        }
        func steps(_ list: [SensitivePoint.KeystrokeStep]) -> [(String, String)]? {
            let pairs = list.compactMap { step in safe(step.command).flatMap { c in safe(step.keys).map { (c, $0) } } }
            return pairs.count == list.count ? pairs : nil
        }
        switch point {
        case .keystrokeToOtherApp(let command, let keys, let target), .typesIntoRiskyApp(let command, let keys, let target):
            let kind = if case .typesIntoRiskyApp = point { "typesIntoRiskyApp" } else { "keystrokeToOtherApp" }
            object["kind"] = .string(kind)
            object["severity"] = .string(severity(point))
            guard let command = safe(command), let keys = safe(keys), let target = safe(target) else { return fallback(kind) }
            object["where"] = .string(command)
            object["keys"] = .string(keys)
            object["target"] = .string(target)
            object["text"] = .string("\(command) sends \(KeyShortcut.symbols(keys)) to \(target)"
                + (kind == "typesIntoRiskyApp" ? ", where keys can run commands, change security settings or delete files." : "."))
        case .canPasteAndRun(let target, let list):
            object["kind"] = "canPasteAndRun"
            object["severity"] = .string(severity(point))
            guard let target = safe(target), let pairs = steps(list) else { return fallback("canPasteAndRun") }
            object["target"] = .string(target)
            object["steps"] = .array(pairs.map { ["where": .string($0.0), "keys": .string($0.1)] })
            let what = RiskyTargets.app(target)?.category == .browser
                ? "can open whatever address is on the clipboard in \(target)" : "can paste and run commands in \(target)"
            object["text"] = .string("Together these keys \(what): "
                + pairs.map { "\($0.0) sends \(KeyShortcut.symbols($0.1))" }.joined(separator: ", ") + ".")
        case .pasteAndRunInFront(let list):
            object["kind"] = "pasteAndRunInFront"
            object["severity"] = .string(severity(point))
            guard let pairs = steps(list) else { return fallback("pasteAndRunInFront") }
            object["steps"] = .array(pairs.map { ["where": .string($0.0), "keys": .string($0.1)] })
            object["text"] = .string("Two of these keys paste and press Return in whatever app is in front: "
                + pairs.map(\.0).joined(separator: ", ") + ".")
        case .opens(let command, let thing):
            object["kind"] = "opens"
            object["severity"] = .string(severity(point))
            guard let command = safe(command) else { return fallback("opens") }
            object["where"] = .string(command)
            if SchemaCheck.matches(thing, "^keep-[0-9a-f]{16}$") {
                object["text"] = .string("\(command) keeps what one of the user's own keys opens.")
                break
            }
            object["thing"] = UntrustedText.wrap(thing, limit: UntrustedText.linkLimit)
            object["text"] = .string(safe(thing).map { "\(command) opens the app \($0)." } ?? "\(command) opens something (in thing).")
        case .opensLink(let command, let link, let host, let encrypted):
            object["kind"] = "opensLink"
            object["severity"] = .string(severity(point))
            guard let command = safe(command) else { return fallback("opensLink") }
            object["where"] = .string(command)
            object["link"] = UntrustedText.wrap(link, limit: UntrustedText.linkLimit)
            object["host"] = UntrustedText.wrap(host, limit: UntrustedText.linkLimit)
            object["encrypted"] = .bool(encrypted)
            object["text"] = .string("\(command) opens a web page (its host is in host)" + (encrypted ? "." : ", without encryption."))
        case .startsEmail(let command, let address):
            object["kind"] = "startsEmail"
            object["severity"] = .string(severity(point))
            guard let command = safe(command) else { return fallback("startsEmail") }
            object["where"] = .string(command)
            object["address"] = UntrustedText.wrap(address, limit: UntrustedText.linkLimit)
            object["text"] = .string("\(command) starts an email (the address is in address).")
        case .systemAction(let command, let action):
            object["kind"] = "systemAction"
            object["severity"] = .string(severity(point))
            guard let command = safe(command) else { return fallback("systemAction") }
            object["where"] = .string(command)
            object["text"] = .string("\(command) runs “\(action.label)”.")
        case .readsDevice(let match):
            object["kind"] = "readsDevice"
            object["severity"] = .string(severity(point))
            guard let match = safe(match) else { return fallback("readsDevice") }
            object["text"] = .string("It reads the device \(match).")
        case .unknownDriver(let name):
            object["kind"] = "unknownDriver"
            object["severity"] = .string(severity(point))
            guard let name = safe(name) else { return fallback("unknownDriver") }
            object["text"] = .string("It names the driver \(name), which this version of Open Orbital does not have.")
        case .usesBuiltInPart(let provider):
            object["kind"] = "usesBuiltInPart"
            object["severity"] = .string(severity(point))
            guard let provider = safe(provider) else { return fallback("usesBuiltInPart") }
            object["provider"] = .string(provider)
            object["text"] = .string("It uses Open Orbital's built-in \(provider) part.")
        case .replacesBuiltIn(let recipe, let app):
            object["kind"] = "replacesBuiltIn"
            object["severity"] = .string(severity(point))
            guard let recipe = safe(recipe), let app = safe(app) else { return fallback("replacesBuiltIn") }
            object["target"] = .string(recipe)
            object["text"] = .string("It asks to replace Open Orbital's own recipe \(recipe) for \(app). Open Orbital accepts that only when \(recipe) is its own recipe for that same app; then its keys and screen take the place of the built-in ones until the user switches it off.")
        case .changesBuiltInTexts(let recipe):
            object["kind"] = "changesBuiltInTexts"
            object["severity"] = .string(severity(point))
            guard let recipe = safe(recipe) else { return fallback("changesBuiltInTexts") }
            object["target"] = .string(recipe)
            object["text"] = .string("It changes the words of Open Orbital's built-in recipe \(recipe).")
        case .changesAppTexts(let language):
            object["kind"] = "changesAppTexts"
            object["severity"] = .string(severity(point))
            guard let language = safe(language) else { return fallback("changesAppTexts") }
            object["language"] = .string(language)
            object["text"] = .string("It changes the words of Open Orbital's own menus and settings in \(language).")
        case .receivesMotionInBackground(let app):
            object["kind"] = "receivesMotionInBackground"
            object["severity"] = .string(severity(point))
            guard let app = safe(app) else { return fallback("receivesMotionInBackground") }
            object["target"] = .string(app)
            object["text"] = .string("\(app) receives the cap's movement also while another app is in front.")
        case .takesIconPrefix(let prefix):
            object["kind"] = "takesIconPrefix"
            object["severity"] = .string(severity(point))
            guard let prefix = safe(prefix) else { return fallback("takesIconPrefix") }
            object["prefix"] = .string(prefix)
            object["text"] = .string("Its icons take the place of icons named \(prefix).… that your blocks or recipes already use.")
        }
        return .object(object)
    }

    // MARK: search_icons

    static func searchIcons(_ arguments: JSONObject, _ content: MCPContent) -> ToolOutcome {
        guard let index = content.icons else { return .error(code: "missingFile", sentence: ServerText.iconsMissing) }
        let query = arguments["query"]?.stringValue ?? ""
        let limit = arguments["limit"]?.intValue ?? 20
        let found = index.search(query)
        let icons: [JSONValue] = found.prefix(limit).map { icon in
            [
                "name": .string(icon.name),
                "categories": .array(icon.categories.map { .string($0) }),
                "tags": .array(icon.tags.map { .string($0) }),
                "aliases": .array(icon.aliases.map { .string($0) }),
            ]
        }
        return .result(["icons": .array(icons), "matched": .int(found.count), "total": .int(index.icons.count)])
    }
}
