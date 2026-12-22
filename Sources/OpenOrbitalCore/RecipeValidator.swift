import Foundation

// The one gate every recipe passes (docs/history/PLAN-open-platform.md, "Stage A contract" and its rulings). Checks, in order:
// size, UTF-8, nesting depth (on the raw text, before the parser sees it), JSON object, header, then every value.

public enum RecipeValidator {
    public static let formatName = "openorbital.recipe"
    /// The newest format version of any kind (`newestVersion(ofKind:)` for one kind): only `app` has a version 2.
    public static let currentVersion = 2
    public static let fileExtension = "openorbital-recipe"
    public static let maxBytes = 2 * 1024 * 1024
    public static let maxDepth = 16
    /// Ids starting with this are the app's own recipes.
    public static let reservedPrefix = "openorbital."
    /// The providers built into this app (the Kit's `BuiltInProvider`; a test keeps the two equal).
    public static let builtInProviders: Set<String> = ["claude", "music", "solidcraft"]
    /// Kinds of the contract that this version can't read yet.
    static let laterKinds: Set<String> = []

    static let idPattern = "[a-z0-9][a-z0-9.-]{0,63}"
    /// The form of a recipe kind (`app`, `device`, `icons`, `language`, and any later one).
    static let kindPattern = "[a-z][a-z0-9-]{0,23}"
    /// True when `id` can be a recipe's id, of any kind: the one check for every place that takes a stored or imported id
    /// (a language file's holds its tag and the id it translates, so capitals and up to 80 characters). Safe in a file
    /// name: letters, digits, dots and hyphens only.
    static func isRecipeID(_ id: String) -> Bool { matches(id, idPattern) || matches(id, languageIDPattern) }
    static let bundlePattern = "[A-Za-z0-9.-]{1,155}"
    static let modulePattern = "[a-z][a-z0-9]{0,23}"
    /// Module names no recipe may have: the block kinds that belong to no recipe (`Block.reservedKinds`: a module named
    /// `action` would make every plain key look like its block).
    public static let reservedModules: Set<String> = Block.reservedKinds
    /// Module names a user's recipe may not have either: the app's own name and the built-in providers' modules.
    public static let reservedUserModules: Set<String> = reservedModules.union(["openorbital"]).union(builtInProviders)

    /// True when `module` may name a module (the pattern, and not a reserved name; for a user's recipe, not one of the
    /// app's own either).
    public static func isUsableModule(_ module: String, source: RecipeSource) -> Bool {
        matches(module, modulePattern) && !(source == .user ? reservedUserModules : reservedModules).contains(module)
    }
    static let commandPattern = "[A-Za-z0-9.]{1,64}"
    static let symbolPattern = "[a-z0-9.]{1,80}"
    /// A command's `icon` and a built block's `line:` name: a built-in icon (never a dot), or `<prefix>.<name>` of an
    /// icon set (widened 2026-12-13 for stage B; every name valid before stays valid).
    static let iconPattern = "([a-z][a-z0-9]{0,23}\\.)?[a-z0-9-]{1,60}"
    static let layerPattern = "[A-Za-z0-9.-]{1,64}"
    static let screenKeys: Set<String> = ["V1", "V2", "V3"]
    static let blockSizes: Set<Int> = [1, 2, 3, 6]
    static let maxCommands = 200
    static let maxBlocks = 50
    static let maxRun = 200

    /// Reads and checks a recipe. Throws the first problem found.
    public static func read(_ data: Data, source: RecipeSource) throws -> ValidatedRecipe {
        guard data.count <= maxBytes else { throw RecipeError.tooBig(bytes: data.count) }
        guard isUTF8Text(data) else { throw RecipeError.notUTF8 }
        guard depth(of: data) <= maxDepth else { throw RecipeError.tooDeep }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RecipeError.notJSON }
        try checkKeys(data)
        let top = Fields(root, path: "")

        guard (root["format"] as? String) == formatName else { throw RecipeError.notARecipe }
        let formatVersion = try top.int("formatVersion")
        guard formatVersion >= 1 else { throw RecipeError.badValue("formatVersion", String(formatVersion)) }
        guard formatVersion <= newestVersion(ofKind: root["kind"] as? String) else { throw RecipeError.newerVersion(formatVersion) }
        let kind = try top.string("kind")
        guard ["app", "device", "icons", "language"].contains(kind) else { throw RecipeError.unknownKind(kind) }

        let id = try top.string("id")
        guard kind == "language" ? isRecipeID(id) : matches(id, idPattern) else { throw RecipeError.badID(id) }
        // A language file's id is its own: another kind with one (in any case: the approved copies are files on a disk
        // that does not tell `pt-BR` from `pt-br`) would take its place.
        if kind != "language", id.range(of: "\\A(?:" + languageIDPattern + ")\\z", options: [.regularExpression, .caseInsensitive]) != nil {
            throw RecipeError.reservedID(id)
        }
        if source == .user && id.hasPrefix(reservedPrefix) { throw RecipeError.reservedID(id) }
        let header = RecipeHeader(kind: kind, formatVersion: formatVersion, id: id,
                                  name: try top.text("name", min: 1, max: 80),
                                  version: try top.optionalText("version", max: 80),
                                  author: try top.optionalText("author", max: 80),
                                  license: try top.optionalText("license", max: 80))
        if kind == "language" {
            let language = try readLanguage(top, header: header, source: source)
            return ValidatedRecipe(recipe: .language(language), source: source,
                                   sensitivePoints: source == .user ? languagePoints(language) : [])
        }
        if kind == "icons" {
            return ValidatedRecipe(recipe: .icons(try readIcons(top, header: header, source: source)), source: source, sensitivePoints: [])
        }
        if kind == "device" {
            let (device, points) = try readDevice(top, header: header)
            return ValidatedRecipe(recipe: .device(device), source: source, sensitivePoints: points)
        }
        let (app, found) = try readApp(top, header: header)
        // A reserved module name: a block kind of no recipe always; the app's own and the built-in providers' for a user.
        if !isUsableModule(app.module, source: source) { throw RecipeError.badValue("module", app.module) }
        var points = found
        // First on the sheet among the ordinary points (`RecipeReview.readsDeviceFirst`).
        if let replaces = app.replaces { points.insert(.replacesBuiltIn(recipe: replaces, app: app.app), at: 0) }
        if source == .user, let provider = app.provider, builtInProviders.contains(provider) {
            points.append(.usesBuiltInPart(provider: provider))
        }
        return ValidatedRecipe(recipe: .app(app), source: source, sensitivePoints: points)
    }

    static func readApp(_ top: Fields, header: RecipeHeader) throws -> (AppRecipe, [SensitivePoint]) {
        let app = try top.string("app")
        guard matches(app, bundlePattern) else { throw RecipeError.badValue("app", app) }
        let module = try top.string("module")
        guard matches(module, modulePattern) else { throw RecipeError.badValue("module", module) }
        let summary = try top.optionalText("summary", max: 120) ?? ""
        let detail = try top.optionalText("detail", max: 120) ?? ""
        let provider = try top.optionalString("provider")
        if let provider, !matches(provider, modulePattern) { throw RecipeError.badValue("provider", provider) }
        let callsForUser = try top.optionalBool("callsForUser")
        if callsForUser != nil && provider == nil { throw RecipeError.needsProvider(at: "callsForUser") }
        // A recipe that replaces one of the app's own (owner's decision, 2026-12-20): it names that recipe's id, and it
        // brings its own commands, never a built-in provider. Whether the id is a built-in app recipe is the registry's.
        let replaces = try top.optionalString("replaces")
        if let replaces {
            guard matches(replaces, idPattern), replaces.hasPrefix(reservedPrefix) else { throw RecipeError.unknownReplacement(replaces) }
            if let provider, builtInProviders.contains(provider) { throw RecipeError.replacementUsesProvider(provider) }
        }

        var screen: AppRecipe.Screen?
        if let fields = try top.optionalObject("screen") {
            let layer = try fields.string("layer"), key = try fields.string("key")
            guard matches(layer, layerPattern) else { throw RecipeError.badValue("screen.layer", layer) }
            guard screenKeys.contains(key) else { throw RecipeError.badValue("screen.key", key) }
            screen = AppRecipe.Screen(layer: layer, key: key)
        }

        let (motion, contexts, team) = try readStreamFields(top, header: header)

        func ownID(_ id: String, _ field: String) throws {
            guard matches(id, commandPattern) else { throw RecipeError.badValue(field, id) }
            guard id.hasPrefix(module + "."), id.count > module.count + 1 else { throw RecipeError.outsideModule(id, module: module, at: field) }
        }

        let commandList = try top.optionalArray("commands") ?? []
        guard commandList.count <= maxCommands else { throw RecipeError.tooMany("commands", max: maxCommands) }
        var commands: [AppRecipe.Command] = []
        var points = SensitivePointCollector(ownApp: app, homeApp: app)
        var seen = Set<String>()
        for (index, item) in commandList.enumerated() {
            let fields = try top.object(item, "commands[\(index)]")
            let id = try fields.string("id")
            try ownID(id, fields.path("id"))
            guard seen.insert(id).inserted else { throw RecipeError.duplicate(id, at: fields.path("id")) }
            let label = try fields.text("label", min: 1, max: 40)
            let symbol = try fields.string("symbol")
            guard matches(symbol, symbolPattern) else { throw RecipeError.badValue(fields.path("symbol"), symbol) }
            let icon = try fields.optionalString("icon")
            if let icon, !matches(icon, iconPattern) { throw RecipeError.badValue(fields.path("icon"), icon) }
            let hint = try fields.optionalText("hint", min: 1, max: 6)
            let runText = try fields.string("run")
            let run = try streamRun(runText, field: fields.path("run"), header: header, motion: motion)
                ?? parseRun(runText, field: fields.path("run"), hasProvider: provider != nil)
            if case .action(let action) = run { points.add(action, command: id) }
            commands.append(.init(id: id, label: label, symbol: symbol, icon: icon, hint: hint, run: run,
                                  appCommands: try readAppCommands(fields, header: header)))
        }

        let blockList = try top.optionalArray("blocks") ?? []
        guard blockList.count <= maxBlocks else { throw RecipeError.tooMany("blocks", max: maxBlocks) }
        var blocks: [AppRecipe.Block] = []
        var seenKinds = Set<String>()
        for (index, item) in blockList.enumerated() {
            let fields = try top.object(item, "blocks[\(index)]")
            let kind = try fields.string("kind")
            try ownID(kind, fields.path("kind"))
            guard seenKinds.insert(kind).inserted else { throw RecipeError.duplicate(kind, at: fields.path("kind")) }
            let label = try fields.text("label", min: 1, max: 40)
            let symbol = try fields.string("symbol")
            guard matches(symbol, symbolPattern) else { throw RecipeError.badValue(fields.path("symbol"), symbol) }
            let sizeList = try fields.array("sizes")
            var sizes: [Int] = []
            for (n, value) in sizeList.enumerated() {
                guard let size = Fields.int(value) else { throw RecipeError.wrongType(fields.path("sizes[\(n)]")) }
                guard blockSizes.contains(size), !sizes.contains(size) else {
                    throw RecipeError.badValue(fields.path("sizes"), String(size))
                }
                sizes.append(size)
            }
            guard !sizes.isEmpty else { throw RecipeError.badBlockKeys(at: fields.path("sizes"), reason: tr("error.recipe.block.noSize", "a block has at least one size")) }
            let live = try readLive(fields, header: header)
            var keys: [Int: [String]]?
            if let keyFields = try fields.optionalObject("keys") {
                var map: [Int: [String]] = [:]
                for (name, value) in keyFields.dictionary {
                    guard let size = Int(name), sizes.contains(size) else {
                        throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.recipe.block.notItsSize", "{name} is not one of the block's sizes", ["name": RecipeText.quote(name)]))
                    }
                    guard let ids = value as? [Any] else { throw RecipeError.wrongType(keyFields.path(name)) }
                    let names = try ids.enumerated().map { n, id in
                        guard let id = id as? String else { throw RecipeError.wrongType(keyFields.path("\(name)[\(n)]")) }
                        return id
                    }
                    guard names.count == size else {
                        throw RecipeError.badBlockKeys(at: keyFields.path(name), reason: trPlural("error.recipe.block.wrongCount", count: names.count, one: "size {size} names 1 command, not {size}",
                                                                                                   other: "size {size} names {count} commands, not {size}", ["size": String(size)]))
                    }
                    for id in names where !seen.contains(id) {
                        throw RecipeError.badBlockKeys(at: keyFields.path(name), reason: tr("error.recipe.block.notACommand", "{id} is not a command of this recipe", ["id": RecipeText.quote(id)]))
                    }
                    map[size] = names
                }
                // Stricter than the schema: every size the block offers says what its keys do.
                for size in sizes where map[size] == nil {
                    throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.recipe.block.noKeys", "it has no keys for size {size}", ["size": String(size)]))
                }
                keys = map
            } else if provider == nil && !live {
                throw RecipeError.needsProvider(at: fields.prefix)
            }
            blocks.append(.init(kind: kind, label: label, symbol: symbol, sizes: sizes, keys: keys, live: live))
        }

        var recipe = AppRecipe(header: header, app: app, module: module, summary: summary, detail: detail, provider: provider,
                               callsForUser: callsForUser ?? false, screen: screen, commands: commands, blocks: blocks,
                               motion: motion, contexts: contexts, team: team)
        recipe.replaces = replaces
        recipe.translations = try readTranslations(top, recipe: .app(recipe)) { .badLanguage($0, .notTranslatable) }
        return (recipe, points.points() + (motion?.background == true ? [.receivesMotionInBackground(app: app)] : []))
    }

    /// `provider`, `provider:<verb>`, or an action in the layouts' stored form except `builtin`, `none`, `command:` and
    /// `layer:`.
    static func parseRun(_ text: String, field: String, hasProvider: Bool) throws -> AppRecipe.Run {
        try checkActionText(text, field: field)
        if text == "provider" || text.hasPrefix("provider:") {
            guard hasProvider else { throw RecipeError.needsProvider(at: field) }
            if text == "provider" { return .provider(verb: nil) }
            let verb = String(text.dropFirst("provider:".count))
            guard matches(verb, commandPattern) else { throw RecipeError.badRun(text, at: field) }
            return .provider(verb: verb)
        }
        return .action(try parseAction(text, field: field, rules: .recipe))
    }

    /// An action's text: at most `maxRun` characters, under the text rule.
    static func checkActionText(_ text: String, field: String) throws {
        guard text.unicodeScalars.count <= maxRun else { throw RecipeError.textLength(field, min: 1, max: maxRun) }
        guard !hasBadCharacter(text) else { throw RecipeError.badCharacter(field) }
    }

    /// An action's text checked whole: length, the text rule, then `parseAction`.
    static func readAction(_ text: String, field: String, rules: ActionRules) throws -> Action {
        try checkActionText(text, field: field)
        return try parseAction(text, field: field, rules: rules)
    }

    /// Which actions a place in a file may hold. One parser for recipes and layouts (`LayoutValidator`), so an action is
    /// checked the same way wherever it comes from.
    struct ActionRules {
        /// `builtin`, `none` and `command:<id>` (a layout's own actions).
        var ownActions: Bool
        /// `layer:<id>`.
        var layers: Bool
        /// The link schemes `open:` takes besides a bundle id.
        var linkSchemes: Set<String>

        /// An app recipe's `run`: never `builtin`, `none`, `command:` or `layer:`; `open:` an https link or a bundle id.
        static let recipe = ActionRules(ownActions: false, layers: false, linkSchemes: ["https"])
        /// A layout's action (docs/history/DESIGN-stage-B.md 11.2): its own actions and `layer:` too; `open:` also takes `http`
        /// and `mailto` links, which the settings' link field has always accepted.
        static let layout = ActionRules(ownActions: true, layers: true, linkSchemes: ["https", "http", "mailto"])
    }

    /// An action in the layouts' stored form, checked by `rules`. Throws `badRun` for an action that is not allowed or not
    /// well formed, `badOpen` for an `open:` of something else than an allowed link or a bundle id. Length and the text
    /// rule are the caller's.
    static func parseAction(_ text: String, field: String, rules: ActionRules) throws -> Action {
        guard let action = Action(text: text) else { throw RecipeError.badRun(text, at: field) }
        switch action {
        case .builtIn, .nothing:
            guard rules.ownActions else { throw RecipeError.badRun(text, at: field) }
        case .command(let id):
            guard rules.ownActions, matches(id, commandPattern) else { throw RecipeError.badRun(text, at: field) }
        case .showLayer(let id):
            guard rules.layers, matches(id, layerPattern) else { throw RecipeError.badRun(text, at: field) }
        case .keystroke(let keys, let target):
            // One shortcut in lower case, with key names `KeyShortcut` knows; the target is `front` or a bundle id.
            guard keys == keys.lowercased(), KeyShortcut(keys) != nil, !text.hasSuffix("@") else {
                throw RecipeError.badRun(text, at: field)
            }
            if case .app(let app) = target, !matches(app, bundlePattern) { throw RecipeError.badRun(text, at: field) }
        case .open(let thing):
            guard isLink(thing, schemes: rules.linkSchemes) || matches(thing, bundlePattern) else {
                throw RecipeError.badOpen(thing, at: field)
            }
        case .media, .system:
            break
        }
        return action
    }

    /// A link of one of `schemes` (see `parseLink`).
    static func isLink(_ text: String, schemes: Set<String>) -> Bool { parseLink(text, schemes: schemes) != nil }

    /// A link of one of `schemes`, parsed once for the check and for the review sheet. The scheme in lower case, then
    /// printable ASCII only (U+0021–U+007E; an international name is written `xn--…`), no backslash. `http` and `https`:
    /// `scheme://` and a host, no user information before it (`https://example.com@evil.example` is refused). `mailto`:
    /// exactly one address, no `?`, `&`, `,` or `;`.
    static func parseLink(_ text: String, schemes: Set<String>) -> Link? {
        guard text.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }), !text.contains("\\"),
              let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = String(text[..<colon])
        guard schemes.contains(scheme) else { return nil }
        switch scheme {
        case "https", "http":
            guard text.hasPrefix(scheme + "://") else { return nil }
            let rest = text.dropFirst(scheme.count + 3)
            let authority = rest.prefix { !"/?#".contains($0) }
            guard !authority.isEmpty, !authority.contains("@"), let url = URL(string: text), url.scheme == scheme,
                  url.user == nil, url.password == nil, let host = url.host, !host.isEmpty else { return nil }
            return Link(text: text, place: .web(host: host, encrypted: scheme == "https"))
        case "mailto":
            let address = String(text.dropFirst("mailto:".count))
            let parts = address.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !address.contains(where: { "?&,;/".contains($0) }) else { return nil }
            return Link(text: text, place: .email(address: address))
        default:
            return nil
        }
    }

    static func isHTTPSLink(_ text: String) -> Bool { isLink(text, schemes: ["https"]) }

    /// The ordinary sensitive point of one action, from a recipe or a layout (`SensitivePointCollector` adds the risky
    /// targets and orders them). `ownApp`: the recipe's own app (a keystroke to it is not sensitive); nil for a device
    /// recipe and a layout, which have none.
    static func sensitivePoint(_ action: Action, command: String, ownApp: String?) -> SensitivePoint? {
        switch action {
        case .keystroke(let keys, .app(let target)) where target != ownApp:
            .keystrokeToOtherApp(command: command, keys: keys, target: target)
        case .open(let thing):
            switch parseLink(thing, schemes: ActionRules.layout.linkSchemes)?.place {
            case .web(let host, let encrypted): .opensLink(command: command, link: thing, host: host, encrypted: encrypted)
            case .email(let address): .startsEmail(command: command, address: address)
            case nil: .opens(command: command, thing: thing)
            }
        case .system(let system): .systemAction(command: command, action: system)
        default: nil
        }
    }

    // MARK: Checks

    /// UTF-8 without a NUL byte. JSON has none, and UTF-16 or UTF-32 text full of them is valid UTF-8: the parser would
    /// recognise and read it, while `depth` counted the wrong bytes.
    static func isUTF8Text(_ data: Data) -> Bool { !data.contains(0) && String(data: data, encoding: .utf8) != nil }

    /// The deepest nesting of objects and arrays, counted on the raw text (strings skipped), so a parser never sees a
    /// file nested deeper than the limit. Stops counting past the limit.
    static func depth(of data: Data) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in data {
            if inString {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7B, 0x5B:
                depth += 1
                deepest = max(deepest, depth)
                if deepest > maxDepth { return deepest }
            case 0x7D, 0x5D: depth -= 1
            default: break
            }
        }
        return deepest
    }

    /// After the parser accepted `data` as an object: refuses a key named twice in one object (`duplicate-key`, with the
    /// path of the second), as a backup does. JSONSerialization keeps the first value and Python and jq the last, so the
    /// app, the GitHub check and a reviewer's tools could each read another `run`. A text the scan can't account for byte
    /// by byte is `not-json`. Recipes of every kind and screen files of every version pass here.
    static func checkKeys(_ data: Data) throws {
        var scanner = BackupScanner(data)
        do { try scanner.scan() } catch BackupScanner.Failure.duplicate(let path) {
            throw RecipeError.duplicateKey(RecipeText.excerpt(path, limit: 200))
        } catch { throw RecipeError.notJSON }
    }

    /// The text rule (`RecipeText.isRefused`): control, format, line and paragraph separators, except U+200C and U+200D.
    static func hasBadCharacter(_ text: String) -> Bool { RecipeText.breaksRule(text) }

    /// The whole text matches the pattern.
    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }

    /// One JSON object being read, and where it is in the recipe.
    struct Fields {
        let dictionary: [String: Any]
        let prefix: String

        init(_ dictionary: [String: Any], path: String) { self.dictionary = dictionary; prefix = path }

        /// The path of a field. A key the file chose (a `keys` size, a translation key) is cut and cleaned.
        func path(_ key: String) -> String {
            let key = RecipeText.excerpt(key)
            return prefix.isEmpty ? key : prefix + "." + key
        }

        func value(_ key: String) throws -> Any {
            guard let value = dictionary[key], !(value is NSNull) else { throw RecipeError.missing(path(key)) }
            return value
        }

        func string(_ key: String) throws -> String {
            guard let text = try value(key) as? String else { throw RecipeError.wrongType(path(key)) }
            return text
        }

        func optionalString(_ key: String) throws -> String? {
            dictionary[key] == nil || dictionary[key] is NSNull ? nil : try string(key)
        }

        /// Text under the text rule: no control or direction characters, length in Unicode scalars, refused not cut.
        func text(_ key: String, min: Int = 0, max: Int) throws -> String {
            let text = try string(key)
            guard !RecipeValidator.hasBadCharacter(text) else { throw RecipeError.badCharacter(path(key)) }
            guard (min...max).contains(text.unicodeScalars.count) else { throw RecipeError.textLength(path(key), min: min, max: max) }
            return text
        }

        func optionalText(_ key: String, min: Int = 0, max: Int) throws -> String? {
            dictionary[key] == nil || dictionary[key] is NSNull ? nil : try text(key, min: min, max: max)
        }

        static func int(_ value: Any) -> Int? {
            // Integers only, as written (A2 review, V4): the parser hands `10.0` and `6.4e2` over as floating point, so
            // they are refused even when their value is whole.
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  !CFNumberIsFloatType(number as CFNumber) else { return nil }
            let double = number.doubleValue
            guard double.rounded() == double, abs(double) < 1e9 else { return nil }
            return number.intValue
        }

        func int(_ key: String) throws -> Int {
            guard let number = Self.int(try value(key)) else { throw RecipeError.wrongType(path(key)) }
            return number
        }

        func optionalBool(_ key: String) throws -> Bool? {
            guard dictionary[key] != nil, !(dictionary[key] is NSNull) else { return nil }
            guard let number = dictionary[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw RecipeError.wrongType(path(key))
            }
            return number.boolValue
        }

        func array(_ key: String) throws -> [Any] {
            guard let list = try value(key) as? [Any] else { throw RecipeError.wrongType(path(key)) }
            return list
        }

        func optionalArray(_ key: String) throws -> [Any]? {
            dictionary[key] == nil || dictionary[key] is NSNull ? nil : try array(key)
        }

        func optionalObject(_ key: String) throws -> Fields? {
            guard dictionary[key] != nil, !(dictionary[key] is NSNull) else { return nil }
            guard let object = dictionary[key] as? [String: Any] else { throw RecipeError.wrongType(path(key)) }
            return Fields(object, path: path(key))
        }

        /// An item of a list that must be an object.
        func object(_ value: Any, _ itemPath: String) throws -> Fields {
            guard let object = value as? [String: Any] else { throw RecipeError.wrongType(itemPath) }
            return Fields(object, path: itemPath)
        }
    }
}
