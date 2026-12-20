import CryptoKit
import Foundation

// The backup file, format version 1 (docs/history/PLAN-open-platform.md, "Stage B contract", "The backup file, format version 1",
// and its rulings 10 to 16; docs/history/DESIGN-stage-B.md section 6). "Export Everything…" writes one, and the app writes one
// before every import and format conversion. A backup can come from a stranger: `Backup.read` checks it as strictly as a
// recipe, and nothing in it reaches a setting without passing `StoredKeys` and the value checks of `Backup+Settings.swift`.
// The field names are in users' files: never rename one.

/// A backup: the user's settings (only keys `StoredKeys` names), the added recipes as their exact text, and the user's
/// Claude shortcut changes. Built by `make`, written by `encoded`, read and checked by `read`.
public struct Backup: Equatable, Sendable {
    public static let formatName = "openorbital.backup"
    public static let currentVersion = 1
    public static let fileExtension = "openorbital-backup"
    public static let maxBytes = 32 * 1024 * 1024
    public static let maxDepth = 32
    public static let maxSettings = 5_000
    public static let maxRecipes = 64
    public static let maxRecipeBytes = RecipeValidator.maxBytes
    public static let maxShortcutsBytes = 64 * 1024
    /// The one name `files` knows in version 1.
    public static let shortcutsFile = "shortcuts.json"
    /// The newest format of the stored settings this app knows (`settings.formatVersion`).
    public static let settingsFormat = 1
    /// The newest layout format this app knows (a stored layout's `version`).
    public static let layoutFormat = Layout.currentVersion

    /// Why a backup was made.
    public enum Reason: String, CaseIterable, Sendable {
        case export, beforeImport, beforeConversion, beforeRemove, beforeUpdate
    }

    /// The newest version of each format that the writer knew.
    public struct Formats: Equatable, Sendable {
        public var backup: Int
        public var recipe: Int
        public var layout: Int
        public var settings: Int

        public init(backup: Int, recipe: Int, layout: Int, settings: Int) {
            self.backup = backup; self.recipe = recipe; self.layout = layout; self.settings = settings
        }

        /// This app's.
        public static let current = Formats(backup: Backup.currentVersion, recipe: RecipeValidator.currentVersion,
                                            layout: Backup.layoutFormat, settings: Backup.settingsFormat)
    }

    /// An added recipe: its file's exact text, the SHA-256 of that text's UTF-8 bytes, and when the user approved it.
    public struct AddedRecipe: Equatable, Sendable {
        public var id: String
        public var text: String
        /// 64 lower-case hex characters.
        public var sha256: String
        /// Whole seconds (the file keeps no fraction).
        public var approved: Date

        /// A recipe with the hash of its text.
        public init(id: String, text: String, approved: Date) {
            self.init(id: id, text: text, sha256: Backup.sha256(Data(text.utf8)), approved: approved)
        }

        public init(id: String, text: String, sha256: String, approved: Date) {
            self.id = id; self.text = text; self.sha256 = sha256; self.approved = Backup.wholeSeconds(approved)
        }
    }

    /// Whole seconds, in UTC.
    public var created: Date
    public var reason: Reason
    public var appVersion: String
    public var appBuild: String
    public var formats: Formats
    /// Stored key → value. Only keys `StoredKeys` names; `recipes.approved` never.
    public var settings: [String: BackupValue]
    /// Sorted by id.
    public var recipes: [AddedRecipe]
    /// `files["shortcuts.json"]`: the text of `ShortcutMap.overridesURL`, when the user has one.
    public var shortcuts: String?

    public init(created: Date, reason: Reason, appVersion: String, appBuild: String, formats: Formats = .current,
                settings: [String: BackupValue] = [:], recipes: [AddedRecipe] = [], shortcuts: String? = nil) {
        self.created = Self.wholeSeconds(created); self.reason = reason; self.appVersion = appVersion; self.appBuild = appBuild
        self.formats = formats; self.settings = settings; self.recipes = recipes.sorted { $0.id < $1.id }; self.shortcuts = shortcuts
    }

    // MARK: Making a backup

    /// A backup of the stored settings in `values` (a defaults domain, `UserDefaults.persistentDomain(forName:)`), the added
    /// recipes and the files. Only keys `StoredKeys` calls stored and whose value has the table's type go in, never one of
    /// group `.recipes` (`recipes.approved`: the import's review approves again). Each value passes the same checks as an
    /// import and goes in as they rebuild it, so `read` takes every backup `make` writes, whole. Of `files`, only
    /// `shortcuts.json` that `ShortcutMap` reads.
    public static func make(from values: [String: Any], recipes: [AddedRecipe], files: [String: String] = [:],
                            appVersion: String, appBuild: String, reason: Reason = .export, created: Date = Date()) -> Backup {
        export(from: values, recipes: recipes, files: files, appVersion: appVersion, appBuild: appBuild, reason: reason,
               created: created).backup
    }

    /// `make`, and what it left out: a stored value the checks refuse (a JSON value written by a newer version, or one that
    /// is not UTF-8), and fields of a value this version does not know.
    public static func export(from values: [String: Any], recipes: [AddedRecipe], files: [String: String] = [:],
                              appVersion: String, appBuild: String, reason: Reason = .export,
                              created: Date = Date()) -> (backup: Backup, leftOut: [LeftOut]) {
        var settings: [String: BackupValue] = [:]
        var leftOut: [LeftOut] = []
        for key in values.keys.sorted(by: utf8Less) where key.utf8.count <= StoredKeys.maxKeyLength {
            let value = values[key]!
            guard case .ok(let entry, let group) = StoredKeys.check(key, value), group != .recipes,
                  !StoredKeys.isNeverInBackup(key) else { continue }
            let path = "settings." + RecipeText.excerpt(key, limit: pathLimit)
            let json: Any?
            switch entry.type {
            case .json: json = (value as? Data).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            case .dictionary: json = BackupJSON.jsonObject(fromPropertyList: value)
            default: json = value
            }
            do {
                guard let json else { throw BackupSettingCheck.Problem(code: "not-json", sentence: tr("error.backup.setting.notJSON", "The setting {key} is not JSON Open Orbital can read.",
                                                                             ["key": RecipeText.quote(key)])) }
                let normalized = try BackupSettingCheck.normalize(key: key, entry: entry, group: group, json: json)
                settings[key] = normalized.value
                leftOut += normalized.dropped.map { LeftOut.unknownField(key: key, field: $0) }
            } catch let problem as BackupSettingCheck.Problem {
                leftOut.append(LeftOut(reason: .badValue, path: path, code: problem.code, sentence: problem.sentence))
            } catch {
                leftOut.append(LeftOut(reason: .badValue, path: path, code: "bad-value", sentence: tr("error.backup.setting.unreadable", "The setting {key} can't be read.", ["key": RecipeText.quote(key)])))
            }
        }
        let shortcuts = files[shortcutsFile].flatMap { BackupSettingCheck.shortcuts($0) != nil ? $0 : nil }
        let backup = Backup(created: created, reason: reason, appVersion: appVersion, appBuild: appBuild, settings: settings,
                            recipes: recipes, shortcuts: shortcuts)
        return (backup, leftOut)
    }

    /// The same from a defaults object: its whole domain as `dictionaryRepresentation` shows it (the caller that knows the
    /// domain's name should pass `persistentDomain(forName:)` to `make(from:…)` instead, so no other domain is read).
    public static func make(from defaults: UserDefaults, recipes: [AddedRecipe], files: [String: String] = [:],
                            appVersion: String, appBuild: String, reason: Reason = .export, created: Date = Date()) -> Backup {
        make(from: defaults.dictionaryRepresentation(), recipes: recipes, files: files, appVersion: appVersion,
             appBuild: appBuild, reason: reason, created: created)
    }

    /// `Open Orbital <YYYY-MM-DD>.openorbital-backup`, the export's default name (the Mac's local day).
    public static func defaultFileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone; formatter.dateFormat = "yyyy-MM-dd"
        return "Open Orbital \(formatter.string(from: date)).\(fileExtension)"
    }

    // MARK: Writing

    /// The file's bytes: UTF-8 JSON, every object's keys sorted, one setting per line, and the JSON values of settings as
    /// they are stored. The same backup always gives the same bytes, so two backups can be compared and kept under version
    /// control.
    public func encoded() -> Data {
        var out = "{\n"
        var top: [(String, String)] = [
            ("app", "{\"build\": \(Self.quoted(appBuild)), \"version\": \(Self.quoted(appVersion))}"),
            ("created", Self.quoted(Self.dateText(created))),
            ("format", Self.quoted(Self.formatName)),
            ("formatVersion", String(Self.currentVersion)),
            ("formats", "{\"backup\": \(formats.backup), \"layout\": \(formats.layout), \"recipe\": \(formats.recipe), "
                + "\"settings\": \(formats.settings)}"),
            ("reason", Self.quoted(reason.rawValue)),
        ]
        if let shortcuts { top.append(("files", "{\(Self.quoted(Self.shortcutsFile)): \(Self.quoted(shortcuts))}")) }
        let recipeLines = recipes.sorted { Self.utf8Less($0.id, $1.id) }.map {
            "    {\"approved\": \(Self.quoted(Self.dateText($0.approved))), \"id\": \(Self.quoted($0.id)), "
                + "\"sha256\": \(Self.quoted($0.sha256)), \"text\": \(Self.quoted($0.text))}"
        }
        top.append(("recipes", recipeLines.isEmpty ? "[]" : "[\n" + recipeLines.joined(separator: ",\n") + "\n  ]"))
        let settingLines = settings.keys.sorted(by: Self.utf8Less).map { "    \(Self.quoted($0)): \(settings[$0]!.jsonText)" }
        top.append(("settings", settingLines.isEmpty ? "{}" : "{\n" + settingLines.joined(separator: ",\n") + "\n  }"))
        out += top.sorted { Self.utf8Less($0.0, $1.0) }.map { "  \(Self.quoted($0.0)): \($0.1)" }.joined(separator: ",\n")
        out += "\n}\n"
        return Data(out.utf8)
    }

    // MARK: Helpers

    /// Lower-case hex SHA-256.
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func wholeSeconds(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }

    /// `2026-12-13T14:05:22Z`: the date's whole seconds in UTC (proleptic Gregorian calendar, years 0001 to 9999).
    public static func dateText(_ date: Date) -> String {
        let seconds = Int64(date.timeIntervalSince1970.rounded(.down))
        let days = seconds >= 0 ? seconds / 86_400 : (seconds - 86_399) / 86_400
        let time = seconds - days * 86_400
        let (year, month, day) = civil(fromDays: days)
        return String(format: "%04lld-%02lld-%02lldT%02lld:%02lld:%02lldZ", year, month, day, time / 3_600, time / 60 % 60, time % 60)
    }

    /// A date in the form of `created`; nil for any other text, and for a date or time that does not exist
    /// (`2026-02-30…`, `…T24:00:00Z`). No formatter: the same answer on every Mac, whatever its calendar and locale.
    public static func date(fromText text: String) -> Date? {
        let bytes = Array(text.utf8)
        guard bytes.count == 20, bytes[4] == 0x2D, bytes[7] == 0x2D, bytes[10] == 0x54, bytes[13] == 0x3A, bytes[16] == 0x3A,
              bytes[19] == 0x5A else { return nil }
        func number(_ range: Range<Int>) -> Int64? {
            var value: Int64 = 0
            for index in range {
                guard (0x30...0x39).contains(bytes[index]) else { return nil }
                value = value * 10 + Int64(bytes[index] - 0x30)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10), let hour = number(11..<13),
              let minute = number(14..<16), let second = number(17..<19), year >= 1, (1...12).contains(month), day >= 1,
              hour < 24, minute < 60, second < 60 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths: [Int64] = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[Int(month) - 1] else { return nil }
        let seconds = days(fromCivil: year, month, day) * 86_400 + hour * 3_600 + minute * 60 + second
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Days since 1970-01-01 of a date of the proleptic Gregorian calendar (H. Hinnant's `days_from_civil`).
    static func days(fromCivil year: Int64, _ month: Int64, _ day: Int64) -> Int64 {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The other way (`civil_from_days`).
    static func civil(fromDays days: Int64) -> (Int64, Int64, Int64) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// Byte order of the UTF-8 text: the same on every Mac and in every language.
    static func utf8Less(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    /// A JSON string: `"` and `\` escaped, control characters as `\n`, `\t`… or `\u00XX`, everything else as itself.
    static func quoted(_ text: String) -> String {
        var out = "\""
        out.reserveCapacity(text.utf8.count + 2)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x2028 || scalar.value == 0x2029:
                out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

/// A setting's value in a backup, in the type `StoredKeys` gives its key.
public enum BackupValue: Equatable, Sendable {
    case bool(Bool)
    case integer(Int)
    /// Finite.
    case double(Double)
    case string(String)
    case stringList([String])
    /// The stored JSON itself (a layout, blocks, axes), as compact UTF-8 bytes: written into the backup as it is and back
    /// into the defaults as it is, so its bytes survive (a `BridgeAxes` table is a list that alternates names and settings,
    /// and stays one).
    case json(Data)
    /// A property-list dictionary (`recipes.removed`), as compact JSON with its dates as text (`2026-12-13T14:05:22Z`).
    case dictionary(Data)

    /// The value as the defaults keep it, for a key of `type`; nil when it can't go into a backup (a number that is not
    /// finite, a dictionary that holds something JSON can't).
    init?(stored value: Any, type: StoredValueType) {
        switch type {
        case .bool: guard let number = value as? NSNumber else { return nil }; self = .bool(number.boolValue)
        case .integer: guard let number = value as? NSNumber else { return nil }; self = .integer(number.intValue)
        case .double:
            guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
            self = .double(number.doubleValue)
        case .string: guard let text = value as? String else { return nil }; self = .string(text)
        case .stringList: guard let list = value as? [String] else { return nil }; self = .stringList(list)
        case .json:
            guard let data = value as? Data else { return nil }
            self = .json(BackupJSON.compact(data))
        case .dictionary:
            guard let dictionary = value as? [String: Any], let json = BackupJSON.jsonObject(fromPropertyList: dictionary),
                  JSONSerialization.isValidJSONObject(json),
                  let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return nil }
            self = .dictionary(data)
        case .date: return nil
        }
    }

    /// The value to write into the defaults.
    public var storedValue: Any {
        switch self {
        case .bool(let value): value
        case .integer(let value): value
        case .double(let value): value
        case .string(let value): value
        case .stringList(let value): value
        case .json(let data): data
        case .dictionary(let data):
            (try? JSONSerialization.jsonObject(with: data)).flatMap(BackupJSON.propertyList(fromJSON:)) ?? [String: Any]()
        }
    }

    /// The value as JSON text in the backup.
    var jsonText: String {
        switch self {
        case .bool(let value): value ? "true" : "false"
        case .integer(let value): String(value)
        case .double(let value): value.isFinite ? "\(value)" : "0"
        case .string(let value): Backup.quoted(value)
        case .stringList(let list): "[" + list.map(Backup.quoted).joined(separator: ", ") + "]"
        case .json(let data), .dictionary(let data): String(decoding: data, as: UTF8.self)
        }
    }

    /// True when the two hold the same value; JSON compared by what it means, so key order and spacing don't count.
    func sameValue(as other: BackupValue) -> Bool {
        switch (self, other) {
        case (.json(let a), .json(let b)), (.dictionary(let a), .dictionary(let b)):
            if a == b { return true }
            guard let x = try? JSONSerialization.jsonObject(with: a, options: .fragmentsAllowed),
                  let y = try? JSONSerialization.jsonObject(with: b, options: .fragmentsAllowed) else { return false }
            return (x as AnyObject).isEqual(y)
        default: return self == other
        }
    }
}

/// Small JSON helpers for backups.
enum BackupJSON {
    /// A JSON value as compact text, every object's keys sorted, "/" not escaped: the one form a backup keeps.
    static func canonical(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data()
    }

    /// The JSON text without white space outside strings. The text is otherwise kept byte for byte.
    static func compact(_ data: Data) -> Data {
        var out = Data(); out.reserveCapacity(data.count)
        var inString = false, escaped = false
        for byte in data {
            if inString {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { inString = false }
                out.append(byte)
                continue
            }
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D: continue
            case 0x22: inString = true; out.append(byte)
            default: out.append(byte)
            }
        }
        return out
    }

    /// A property list as JSON: every `Date` as text in the form of `created`. Nil for a value JSON can't hold.
    static func jsonObject(fromPropertyList value: Any) -> Any? {
        switch value {
        case let date as Date: return Backup.dateText(date)
        case let dictionary as [String: Any]:
            var out: [String: Any] = [:]
            for (key, item) in dictionary { guard let json = jsonObject(fromPropertyList: item) else { return nil }; out[key] = json }
            return out
        case let list as [Any]:
            var out: [Any] = []
            for item in list { guard let json = jsonObject(fromPropertyList: item) else { return nil }; out.append(json) }
            return out
        case is String, is NSNumber: return value
        default: return nil
        }
    }

    /// The other way, for `recipes.removed`: an entry's `date` text becomes a `Date`.
    static func propertyList(fromJSON value: Any) -> [String: Any]? {
        guard let entries = value as? [String: Any] else { return nil }
        var out: [String: Any] = [:]
        for (id, entry) in entries {
            guard var fields = entry as? [String: Any] else { return nil }
            if let text = fields["date"] as? String, let date = Backup.date(fromText: text) { fields["date"] = date }
            out[id] = fields
        }
        return out
    }
}
