import Foundation

// Reading a backup (docs/history/PLAN-open-platform.md, "Reading an import", and rulings 10 to 14). In order of cost: the size
// before anything is parsed, UTF-8, the depth on the raw text, JSON, no key twice in any object, the header, the format
// numbers; then every part. A broken top level refuses the whole file (`BackupError`); a part this version can't use is
// left out and counted (`Backup.LeftOut`). Call it off the main thread: a backup may be 32 MB.

/// Why a whole backup was refused. Each error has a stable `code`, the field `path` it is about, and a sentence that quotes
/// at most `RecipeText.quoteLimit` cleaned characters of the file's own text.
public enum BackupError: Error, Equatable, CustomStringConvertible {
    case tooBig(bytes: Int)
    case notUTF8
    case tooDeep
    case notJSON
    /// A UTF-8 byte order mark before the JSON (two readers of the file could disagree about it).
    case byteOrderMark
    /// One object names a key twice. Two parsers could then disagree about which value is meant.
    case duplicateKey(String)
    case notABackup
    case newerVersion(Int)
    case missing(String)
    case wrongType(String)
    case badValue(String, String)
    case textLength(String, min: Int, max: Int)
    case badCharacter(String)
    case tooMany(String, max: Int)
    /// A recipe's text over 2 MB as UTF-8 bytes.
    case recipeTooBig(String)
    /// A recipe's `sha256` is not the hash of its text (ruling 10).
    case hashMismatch(String)
    /// A recipe's `id` is not the id inside its text (ruling 10).
    case idMismatch(String, inside: String)
    /// Two recipes with one id (ruling 10).
    case duplicateRecipe(String, at: String)
    /// A recipe the validator refuses for what it is, not for being newer than this app.
    case recipeRefused(String, RecipeError)

    /// Stable: callers key on it.
    public var code: String {
        switch self {
        case .tooBig, .recipeTooBig: "too-big"
        case .notUTF8: "not-utf8"
        case .tooDeep: "too-deep"
        case .notJSON: "not-json"
        case .byteOrderMark: "byte-order-mark"
        case .duplicateKey: "duplicate-key"
        case .notABackup: "not-a-backup"
        case .newerVersion: "newer-version"
        case .missing: "missing"
        case .wrongType: "wrong-type"
        case .badValue: "bad-value"
        case .textLength: "text-length"
        case .badCharacter: "bad-character"
        case .tooMany: "too-many"
        case .hashMismatch: "hash-mismatch"
        case .idMismatch: "id-mismatch"
        case .duplicateRecipe: "duplicate-recipe"
        case .recipeRefused: "recipe-refused"
        }
    }

    /// The field the error is about; nil for the whole file.
    public var path: String? {
        switch self {
        case .tooBig, .notUTF8, .tooDeep, .notJSON, .byteOrderMark, .notABackup: nil
        case .newerVersion: "formatVersion"
        case .duplicateKey(let path), .missing(let path), .wrongType(let path), .badValue(let path, _), .textLength(let path, _, _),
             .badCharacter(let path), .tooMany(let path, _), .recipeTooBig(let path), .hashMismatch(let path),
             .idMismatch(let path, _), .duplicateRecipe(_, let path), .recipeRefused(let path, _):
            path
        }
    }

    public var description: String {
        let q = { (text: String) in RecipeText.quote(text) }
        let sentence: String = switch self {
        case .tooBig(let bytes):
            tr("error.backup.read.tooBig", "This backup is {mb} MB; a backup may be at most 32 MB.", ["mb": String(bytes / (1024 * 1024))])
        case .notUTF8: tr("error.backup.read.notUTF8", "This backup is not UTF-8 text.")
        case .tooDeep:
            tr("error.backup.read.tooDeep", "This backup is nested more than {max} levels deep.", ["max": String(Backup.maxDepth)])
        case .notJSON: tr("error.backup.read.notJSON", "This backup is not a JSON object.")
        case .byteOrderMark:
            tr("error.backup.read.byteOrderMark", "This backup starts with a byte order mark; a backup is plain UTF-8 JSON.")
        case .duplicateKey(let path): tr("error.backup.read.duplicateKey", "The backup names {path} twice in one object.", ["path": path])
        case .notABackup: tr("error.backup.read.notABackup", "This file is not an Open Orbital backup.")
        case .newerVersion(let version):
            tr("error.backup.read.newerVersion",
               "This backup was made by a newer Open Orbital (backup format {version}). Update Open Orbital to import it.",
               ["version": String(version)])
        case .missing(let path): tr("error.backup.read.missing", "The backup has no {path}.", ["path": path])
        case .wrongType(let path): tr("error.backup.read.wrongType", "The backup's {path} has the wrong type.", ["path": path])
        case .badValue(let path, let value):
            tr("error.backup.read.badValue", "The backup's {path} {value} is not allowed there.", ["path": path, "value": q(value)])
        case .textLength(let path, let min, let max):
            tr("error.backup.read.textLength", "The backup's {path} must be {min} to {max} characters long.",
               ["path": path, "min": String(min), "max": String(max)])
        case .badCharacter(let path):
            tr("error.backup.read.badCharacter", "The backup's {path} holds a control, format, line-break or direction character.",
               ["path": path])
        case .tooMany(let path, let max):
            tr("error.backup.read.tooMany", "The backup's {path} has more than {max} entries.", ["path": path, "max": String(max)])
        case .recipeTooBig(let path): tr("error.backup.read.recipeTooBig", "The backup's {path} is more than 2 MB.", ["path": path])
        case .hashMismatch(let path):
            tr("error.backup.read.hashMismatch",
               "The backup's {path} is not the hash of its recipe: the backup was changed after it was made.", ["path": path])
        case .idMismatch(let path, let inside):
            tr("error.backup.read.idMismatch", "The backup's {path} is not the id inside its recipe, {inside}.",
               ["path": path, "inside": q(inside)])
        case .duplicateRecipe(let id, _):
            tr("error.backup.read.duplicateRecipe", "The backup holds the recipe {id} twice.", ["id": q(id)])
        case .recipeRefused(let path, let error):
            tr("error.backup.read.recipeRefused", "The backup's {path} is refused: {reason}", ["path": path, "reason": error.description])
        }
        return RecipeText.cleaned(sentence)
    }
}

public extension Backup {
    /// Why a part of a backup was left out of an import.
    enum LeftOutReason: String, CaseIterable, Comparable, Sendable {
        /// A settings key `StoredKeys` does not know (a newer version's, or not Open Orbital's): never imported.
        case unknownSetting
        /// A key that is never in a backup: `status.*`, `ui.*`, `setupShown`, `debugKeys`, AppKit's, `recipes.approved`.
        case notBackedUp
        /// A stored key whose value has another type than the table's.
        case wrongType
        /// The right type, and a value the app's checks refuse (a layout the layout validator refuses, a speed out of range,
        /// more keys of one kind for one device than an import takes).
        case badValue
        /// A field inside a setting this version does not know: the setting imports without it.
        case unknownField
        /// Every setting, when the backup's settings format is newer than this app's (ruling 12).
        case newerSettings
        /// A recipe of a newer recipe format, or of a kind this version can't read.
        case newerRecipe
        /// A device recipe while `RecipeInbox.acceptsDeviceRecipes` is off.
        case deviceRecipe
        /// A `files` entry other than `shortcuts.json` (ruling 11).
        case unknownFile
        /// `shortcuts.json` that is not a list of shortcuts the app knows.
        case badFile

        public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
    }

    /// One part left out, with where it was and why.
    struct LeftOut: Equatable, Sendable, CustomStringConvertible {
        public var reason: LeftOutReason
        /// `settings.<key>`, `recipes[2]`, `files.<name>`: the file's own names cut and cleaned.
        public var path: String
        /// Stable: `unknown-setting`, `wrong-type`, a refusal code of the recipe or layout validator, …
        public var code: String
        /// For the user; quotes at most 40 cleaned characters of the file.
        public var sentence: String

        public var description: String { "\(path): \(code): \(sentence)" }

        static func unknownField(key: String, field: String) -> LeftOut {
            LeftOut(reason: .unknownField, path: Backup.pathText("settings." + key + "." + field), code: "unknown-field",
                    sentence: tr("backup.leftOut.unknownField",
                                 "The setting {key} has a field this version of Open Orbital does not know, {field}; it was left out.",
                                 ["key": RecipeText.quote(key), "field": RecipeText.quote(field)]))
        }
    }

    /// A sensitive point of a backup, and what in the backup has it.
    struct Point: Hashable, Sendable, CustomStringConvertible {
        public enum Subject: Hashable, Sendable {
            /// An added recipe, by id.
            case recipe(String)
            /// A setting: a layout, the pinned blocks, the built blocks, a special action.
            case setting(String)
            /// The actions of one device's settings, collected together (layouts, pinned blocks, side keys, buttons, special
            /// actions), so a chain over several settings is found.
            case device(String)
            /// A changed shortcut of Claude's, by command id (`shortcuts.json`).
            case claudeShortcut(String)
        }

        public var subject: Subject
        public var point: SensitivePoint
        public var severity: SensitivePoint.Severity { point.severity }

        public var description: String {
            let what: String
            switch subject {
            case .recipe(let id): what = tr("backup.point.recipe", "recipe {id}", ["id": id])
            case .setting(let key): what = key
            case .device(let device): what = tr("backup.point.device", "device {device}", ["device": device])
            case .claudeShortcut(let command):
                if case .keystrokeToOtherApp(_, let keys, _) = point {
                    return tr("backup.point.claudeShortcut", "Changes what Claude's {command} key sends: {keys}.",
                              ["command": RecipeText.quote(command),
                               "keys": RecipeText.isolated(RecipeText.excerpt(KeyShortcut.symbols(keys)))])
                }
                return point.description
            }
            return tr("backup.point.line", "{what}: {point}", ["what": RecipeText.isolated(RecipeText.excerpt(what)), "point": point.description])
        }
    }

    /// A backup that passed `read`: what it holds that this app can import, what was left out, and what the user should know.
    struct Checked: Sendable {
        /// Only what passed: settings left out are not in `backup.settings`, recipes left out not in `backup.recipes`.
        public var backup: Backup
        /// The validated recipes, in the order of `backup.recipes`.
        public var validatedRecipes: [ValidatedRecipe]
        public var leftOut: [LeftOut]
        /// Of every recipe and every setting, risky ones first, then ordinary ones, then notes; within a severity in the
        /// order the recipes and the settings (by key) come.
        public var sensitivePoints: [Point]
        /// The backup's settings format is newer than this app's: every setting was left out.
        public var newerSettings: Bool

        /// How many parts were left out, by reason.
        public var counts: [LeftOutReason: Int] { leftOut.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 } }
        public var risky: [Point] { sensitivePoints.filter { $0.severity == .risky } }
    }

    /// The longest key a left-out part's `path` repeats, cleaned, in Unicode scalars: long enough for a stored key (a layout
    /// key holds a bundle id); a sentence still quotes at most `RecipeText.quoteLimit`.
    static let pathLimit = 160
    /// The longest settings key, in UTF-8 bytes, that can be a stored key (`StoredKeys.maxKeyLength`); a longer one is
    /// unknown without being matched.
    static var maxKeyLength: Int { StoredKeys.maxKeyLength }

    /// A path as a left-out part shows it: cut, cleaned, and every right-to-left letter replaced, so it can't reorder what
    /// follows it.
    static func pathText(_ text: String) -> String {
        String(String.UnicodeScalarView(RecipeText.excerpt(text, limit: pathLimit).unicodeScalars.map {
            RecipeText.isRightToLeft($0) ? "\u{FFFD}" : $0
        }))
    }

    /// Reads and checks a backup file. Throws `BackupError` when the whole file is refused.
    static func read(_ data: Data) throws -> Checked {
        guard data.count <= maxBytes else { throw BackupError.tooBig(bytes: data.count) }
        guard !data.starts(with: [0xEF, 0xBB, 0xBF]) else { throw BackupError.byteOrderMark }
        guard RecipeValidator.isUTF8Text(data) else { throw BackupError.notUTF8 }
        guard BackupScanner.depth(of: data, limit: maxDepth) <= maxDepth else { throw BackupError.tooDeep }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw BackupError.notJSON }
        var scanner = BackupScanner(data)
        do { try scanner.scan() } catch BackupScanner.Failure.duplicate(let path) { throw BackupError.duplicateKey(RecipeText.quote(path)) }
        catch { throw BackupError.notJSON }

        guard (root["format"] as? String) == formatName else { throw BackupError.notABackup }
        let version = try int(root, "formatVersion", "formatVersion")
        guard version >= 1 else { throw BackupError.badValue("formatVersion", String(version)) }
        guard version <= currentVersion else { throw BackupError.newerVersion(version) }

        let created = try date(root, "created", "created")
        guard let reason = Reason(rawValue: try string(root, "reason", "reason")) else {
            throw BackupError.badValue("reason", root["reason"] as? String ?? "")
        }
        let app = try object(root, "app", "app")
        let appVersion = try text(app, "version", "app.version", max: 20), appBuild = try text(app, "build", "app.build", max: 20)
        let formatFields = try object(root, "formats", "formats")
        func format(_ name: String) throws -> Int {
            let value = try int(formatFields, name, "formats." + name)
            guard value >= 1 else { throw BackupError.badValue("formats." + name, String(value)) }
            return value
        }
        let formats = Formats(backup: try format("backup"), recipe: try format("recipe"), layout: try format("layout"),
                              settings: try format("settings"))
        let settingValues = try object(root, "settings", "settings")
        guard settingValues.count <= maxSettings else { throw BackupError.tooMany("settings", max: maxSettings) }
        guard let recipeList = root["recipes"] else { throw BackupError.missing("recipes") }
        guard let recipeItems = recipeList as? [Any] else { throw BackupError.wrongType("recipes") }
        guard recipeItems.count <= maxRecipes else { throw BackupError.tooMany("recipes", max: maxRecipes) }
        var files: [String: Any] = [:]
        if let value = root["files"] {
            guard let object = value as? [String: Any] else { throw BackupError.wrongType("files") }
            files = object
        }

        var leftOut: [LeftOut] = []
        var points: [Point] = []

        // Recipes first: a broken one refuses the whole file, before any setting is looked at.
        var recipes: [AddedRecipe] = []
        var validated: [ValidatedRecipe] = []
        var seen = Set<String>()
        for (index, item) in recipeItems.enumerated() {
            let path = "recipes[\(index)]"
            guard let fields = item as? [String: Any] else { throw BackupError.wrongType(path) }
            let id = try string(fields, "id", path + ".id")
            guard RecipeValidator.isRecipeID(id) else { throw BackupError.badValue(path + ".id", id) }
            let text = try string(fields, "text", path + ".text")
            let hash = try string(fields, "sha256", path + ".sha256")
            guard RecipeValidator.matches(hash, "[0-9a-f]{64}") else { throw BackupError.badValue(path + ".sha256", hash) }
            let approved = try date(fields, "approved", path + ".approved")
            let bytes = Data(text.utf8)
            guard bytes.count <= maxRecipeBytes else { throw BackupError.recipeTooBig(path + ".text") }
            guard sha256(bytes) == hash else { throw BackupError.hashMismatch(path + ".sha256") }
            guard seen.insert(id).inserted else { throw BackupError.duplicateRecipe(id, at: path + ".id") }
            do {
                let recipe = try RecipeValidator.read(bytes, source: .user)
                guard recipe.id == id else { throw BackupError.idMismatch(path + ".id", inside: recipe.id) }
                if recipe.device != nil && !RecipeInbox.acceptsDeviceRecipes {
                    leftOut.append(LeftOut(reason: .deviceRecipe, path: path, code: "device-recipe",
                                           sentence: tr("backup.leftOut.deviceRecipe",
                                                        "Device recipes from a backup come with a later version of Open Orbital.")))
                    continue
                }
                recipes.append(AddedRecipe(id: id, text: text, sha256: hash, approved: approved))
                validated.append(recipe)
                points += recipe.sensitivePoints.map { Point(subject: .recipe(id), point: $0) }
            } catch let error as RecipeError {
                switch error {
                case .newerVersion, .unknownKind:
                    // Newer than this app: left out. Its id must still be the one in the list (ruling 10).
                    let inside = (try? JSONSerialization.jsonObject(with: bytes)).flatMap { ($0 as? [String: Any])?["id"] as? String }
                    guard inside == id else { throw BackupError.idMismatch(path + ".id", inside: inside ?? "") }
                    leftOut.append(LeftOut(reason: .newerRecipe, path: path, code: error.code, sentence: error.description))
                default:
                    throw BackupError.recipeRefused(path, error)
                }
            }
        }

        // Settings.
        var settings: [String: BackupValue] = [:]
        let newerSettings = formats.settings > settingsFormat
        var deviceSites: [String: [BackupSettingCheck.Site]] = [:]
        var librarySites: [BackupSettingCheck.Site] = []
        var perPattern: [String: Int] = [:]
        for key in settingValues.keys.sorted(by: utf8Less) {
            let path = pathText("settings." + key)
            func leave(_ reason: LeftOutReason, _ code: String, _ sentence: String) {
                leftOut.append(LeftOut(reason: reason, path: path, code: code, sentence: RecipeText.cleaned(sentence)))
            }
            if newerSettings {
                leave(.newerSettings, "newer-settings",
                      tr("backup.leftOut.newerSettings",
                         "The settings in this backup were saved by a newer Open Orbital (settings format {format}).",
                         ["format": String(formats.settings)]))
                continue
            }
            let raw = settingValues[key]!
            // No stored key is this long; a longer one is never matched.
            switch key.utf8.count <= maxKeyLength ? StoredKeys.kind(of: key) : .unknown {
            case .unknown:
                leave(.unknownSetting, "unknown-setting", tr("backup.leftOut.unknownSetting", "This version of Open Orbital does not know the setting {key}.",
                                      ["key": RecipeText.quote(key)]))
            case .notStored:
                leave(.notBackedUp, "not-backed-up", tr("backup.leftOut.notBackedUp", "The setting {key} is never imported.", ["key": RecipeText.quote(key)]))
            case .setting(_, let kind) where kind == .recipes || StoredKeys.isNeverInBackup(key):
                leave(.notBackedUp, "not-backed-up", tr("backup.leftOut.notBackedUp", "The setting {key} is never imported.", ["key": RecipeText.quote(key)]))
            case .setting(let entry, let group):
                guard BackupValue(json: raw, type: entry.type) != nil else {
                    leave(.wrongType, "wrong-type", tr("backup.leftOut.wrongType", "The setting {key} has the wrong type.", ["key": RecipeText.quote(key)]))
                    continue
                }
                if case .device(let device) = group {
                    let count = perPattern[entry.pattern + " " + device, default: 0] + 1
                    perPattern[entry.pattern + " " + device] = count
                    guard count <= BackupSettingCheck.perPatternLimit else {
                        leave(.badValue, "too-many", tr("backup.leftOut.tooManyForDevice",
                                 "The backup holds more than {max} settings like {key} for one device; the rest were left out.",
                                 ["max": String(BackupSettingCheck.perPatternLimit), "key": RecipeText.quote(key)]))
                        continue
                    }
                }
                do {
                    let found = try BackupSettingCheck.normalize(key: key, entry: entry, group: group, json: raw,
                                                                 size: scanner.settingsSizes[key])
                    settings[key] = found.value
                    leftOut += found.dropped.map { LeftOut.unknownField(key: key, field: $0) }
                    switch group {
                    case .device(let device): deviceSites[device, default: []] += found.sites
                    default: librarySites += found.sites
                    }
                } catch let problem as BackupSettingCheck.Problem {
                    leave(.badValue, problem.code, problem.sentence)
                }
            }
        }
        points += BackupSettingCheck.points(devices: deviceSites, library: librarySites)

        // Files (ruling 11).
        var shortcuts: String?
        for name in files.keys.sorted(by: utf8Less) {
            let path = pathText("files." + name)
            guard name == shortcutsFile else {
                leftOut.append(LeftOut(reason: .unknownFile, path: path, code: "unknown-file",
                                       sentence: tr("backup.leftOut.unknownFile", "This version of Open Orbital does not know the file {name}.",
                                                    ["name": RecipeText.quote(name)])))
                continue
            }
            if let text = files[name] as? String, let map = BackupSettingCheck.shortcuts(text) {
                shortcuts = text
                for command in map.keys.sorted(by: utf8Less) {
                    points.append(Point(subject: .claudeShortcut(command),
                                        point: .keystrokeToOtherApp(command: command, keys: map[command]!, target: "Claude")))
                }
            }
            else {
                leftOut.append(LeftOut(reason: .badFile, path: path, code: "bad-file",
                                       sentence: tr("backup.leftOut.badFile",
                                                    "The backup's shortcuts.json is not a list of shortcuts Open Orbital knows.")))
            }
        }

        let backup = Backup(created: created, reason: reason, appVersion: appVersion, appBuild: appBuild, formats: formats,
                            settings: settings, recipes: recipes, shortcuts: shortcuts)
        // Risky first, then ordinary, then notes; the order within a severity is kept.
        let ordered = points.enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
        return Checked(backup: backup, validatedRecipes: validated, leftOut: leftOut, sensitivePoints: ordered, newerSettings: newerSettings)
    }

    // MARK: Fields of the top level

    private static func value(_ fields: [String: Any], _ key: String, _ path: String) throws -> Any {
        guard let value = fields[key], !(value is NSNull) else { throw BackupError.missing(path) }
        return value
    }

    private static func string(_ fields: [String: Any], _ key: String, _ path: String) throws -> String {
        guard let text = try value(fields, key, path) as? String else { throw BackupError.wrongType(path) }
        return text
    }

    private static func text(_ fields: [String: Any], _ key: String, _ path: String, max: Int) throws -> String {
        let text = try string(fields, key, path)
        guard !RecipeText.breaksRule(text) else { throw BackupError.badCharacter(path) }
        guard (1...max).contains(text.unicodeScalars.count) else { throw BackupError.textLength(path, min: 1, max: max) }
        return text
    }

    private static func int(_ fields: [String: Any], _ key: String, _ path: String) throws -> Int {
        guard let number = RecipeValidator.Fields.int(try value(fields, key, path)) else { throw BackupError.wrongType(path) }
        return number
    }

    private static func object(_ fields: [String: Any], _ key: String, _ path: String) throws -> [String: Any] {
        guard let object = try value(fields, key, path) as? [String: Any] else { throw BackupError.wrongType(path) }
        return object
    }

    private static func date(_ fields: [String: Any], _ key: String, _ path: String) throws -> Date {
        let text = try string(fields, key, path)
        guard let date = Backup.date(fromText: text) else { throw BackupError.badValue(path, text) }
        return date
    }
}

extension BackupValue {
    /// A value from a backup for a key of `type`; nil when it has another type. A JSON setting (`json`, `dictionary`) must be
    /// the JSON itself (an object or a list, never a string holding JSON); its value here is empty until the checks rebuild it.
    init?(json value: Any, type: StoredValueType) {
        let number = value as? NSNumber
        let isBool = number.map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        switch type {
        case .bool: guard isBool, let number else { return nil }; self = .bool(number.boolValue)
        case .integer: guard let int = RecipeValidator.Fields.int(value) else { return nil }; self = .integer(int)
        case .double:
            guard !isBool, let number, number.doubleValue.isFinite else { return nil }
            self = .double(number.doubleValue)
        case .string: guard let text = value as? String else { return nil }; self = .string(text)
        case .stringList:
            guard let list = value as? [Any], list.allSatisfy({ $0 is String }) else { return nil }
            self = .stringList(list.map { $0 as! String })
        case .json: guard value is [String: Any] || value is [Any] else { return nil }; self = .json(Data())
        case .dictionary: guard value is [String: Any] else { return nil }; self = .dictionary(Data())
        case .date: return nil
        }
    }
}

/// Walks a file's raw text: the nesting depth before parsing, then (after JSONSerialization accepted it) every byte, with
/// every object checked for a key named twice. The walk must account for every byte: one top-level value, white space
/// before and after it, nothing else. When it can't, the file is refused, so the scanner and the parser always read the
/// same document. Every format the app reads from outside goes through it: backups, recipes of every kind (language files
/// and icon sets too), screen files and the motion stream's lines (`RecipeValidator.checkKeys`).
struct BackupScanner {
    /// `duplicate`: the path of the key named twice (`commands[0].run`), each key cut and cleaned (`RecipeText.excerpt`).
    enum Failure: Error { case duplicate(String), malformed }

    private let bytes: [UInt8]
    private var index = 0
    /// The size in bytes, as written in the file, of each value of the top level's `settings`.
    private(set) var settingsSizes: [String: Int] = [:]

    init(_ data: Data) { bytes = [UInt8](data) }

    /// The deepest nesting of objects and lists, counted on the raw text (strings skipped). Stops counting past `limit`.
    static func depth(of data: Data, limit: Int) -> Int {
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
                if deepest > limit { return deepest }
            case 0x7D, 0x5D: depth -= 1
            default: break
            }
        }
        return deepest
    }

    /// The top-level object, and nothing after it but white space.
    mutating func scan() throws {
        skipSpace()
        guard current == 0x7B else { throw Failure.malformed }
        try value(path: "", top: true)
        skipSpace()
        guard index == bytes.count else { throw Failure.malformed }
    }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }

    private mutating func skipSpace() {
        while let byte = current, Self.isSpace(byte) { index += 1 }
    }

    private mutating func value(path: String, top: Bool = false, sizes: Bool = false) throws {
        skipSpace()
        switch current {
        case 0x7B: try object(path: path, top: top, sizes: sizes)
        case 0x5B:
            index += 1; skipSpace()
            if current == 0x5D { index += 1; return }
            var item = 0
            while true {
                try value(path: path + "[\(item)]")
                item += 1
                skipSpace()
                switch current {
                case 0x2C: index += 1
                case 0x5D: index += 1; return
                default: throw Failure.malformed
                }
            }
        case 0x22: _ = try string()
        case nil: throw Failure.malformed
        default:
            // A number or a literal, and nothing else.
            let start = index
            while let byte = current, byte != 0x2C, byte != 0x5D, byte != 0x7D, !Self.isSpace(byte) { index += 1 }
            let token = bytes[start..<index]
            let literal = token.elementsEqual("true".utf8) || token.elementsEqual("false".utf8) || token.elementsEqual("null".utf8)
            guard !token.isEmpty, literal || token.allSatisfy({ (0x30...0x39).contains($0) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains($0) }) else {
                throw Failure.malformed
            }
        }
    }

    /// `top`: the top-level object. `sizes`: the top level's `settings`, whose values' sizes are kept.
    private mutating func object(path: String, top: Bool, sizes: Bool) throws {
        index += 1; skipSpace()
        if current == 0x7D { index += 1; return }
        var seen = Set<String>()
        while true {
            skipSpace()
            guard current == 0x22 else { throw Failure.malformed }
            let key = try string()
            let shown = RecipeText.excerpt(key)
            let child = path.isEmpty ? shown : path + "." + shown
            guard seen.insert(key).inserted else { throw Failure.duplicate(child) }
            skipSpace()
            guard current == 0x3A else { throw Failure.malformed }
            index += 1
            skipSpace()
            let start = index
            try value(path: child, sizes: top && key == "settings")
            if sizes { settingsSizes[key] = index - start }
            skipSpace()
            switch current {
            case 0x2C: index += 1
            case 0x7D: index += 1; return
            default: throw Failure.malformed
            }
        }
    }

    /// A string at `index`, decoded.
    private mutating func string() throws -> String {
        let start = index
        index += 1
        var hasEscape = false
        while true {
            guard let byte = current else { throw Failure.malformed }
            index += 1
            if byte == 0x5C { hasEscape = true; index += 1 } else if byte == 0x22 { break }
        }
        guard index <= bytes.count else { throw Failure.malformed }
        if !hasEscape { return String(decoding: bytes[(start + 1)..<(index - 1)], as: UTF8.self) }
        guard let text = try? JSONSerialization.jsonObject(with: Data(bytes[start..<index]), options: .fragmentsAllowed) as? String else {
            throw Failure.malformed
        }
        return text
    }
}
