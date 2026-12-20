import Foundation

// Stored settings added for stage B (docs/history/DESIGN-stage-B.md, sections 1.3, 3.4 and 6.7), added on purpose to
// `StoredKeys`. The stored values and their accessors; `RecipeApprovals` (step B3) reads and writes them.

/// One approval of an added recipe, as kept in `recipes.approved` (section 1.3).
public struct RecipeApprovalRecord: Equatable, Sendable {
    /// How the recipe reached the review sheet.
    public enum Source: String, Sendable, CaseIterable {
        case file, folder, backup, assistant
    }

    /// The SHA-256 of the approved file's exact bytes, 64 lowercase hex digits.
    public var sha256: String
    public var date: Date
    public var from: Source

    public init(sha256: String, date: Date, from: Source) { self.sha256 = sha256; self.date = date; self.from = from }

    init?(stored: Any) {
        guard let fields = stored as? [String: Any], let sha256 = fields["sha256"] as? String,
              sha256.count == 64, sha256.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }),
              let date = fields["date"] as? Date, let from = (fields["from"] as? String).flatMap(Source.init(rawValue:))
        else { return nil }
        self.init(sha256: sha256, date: date, from: from)
    }

    var stored: [String: Any] { ["sha256": sha256, "date": date, "from": from.rawValue] }
}

/// A removed recipe's tombstone, as kept in `recipes.removed` (section 3.4; ruling 9 adds `kind`, `prefix` and `date`), so a
/// key or an icon that needs it can name it. Written when a recipe is removed, set aside or its file goes missing; deleted
/// when the recipe loads again. At most `limit` entries, the oldest by `date` dropped first.
public struct RemovedRecipeRecord: Equatable, Sendable {
    /// The kinds a tombstone is written for.
    public enum Kind: String, Sendable, CaseIterable {
        case app, icons
    }

    /// The most tombstones kept.
    public static let limit = 100

    /// The recipe's name, as the user saw it (1 to 80 characters).
    public var name: String
    public var kind: Kind
    /// The recipe's module id, which the user's keys name (kind `app`).
    public var module: String?
    /// The icon set's prefix, which the user's icons name (kind `icons`).
    public var prefix: String?
    /// When the tombstone was written.
    public var date: Date

    /// The tombstone of an app recipe.
    public init(name: String, module: String, date: Date = Date()) {
        self.name = name; self.kind = .app; self.module = module; self.prefix = nil; self.date = date
    }

    /// The tombstone of an icon set.
    public init(name: String, prefix: String, date: Date = Date()) {
        self.name = name; self.kind = .icons; self.module = nil; self.prefix = prefix; self.date = date
    }

    /// Reads a stored entry. An entry without a name of 1 to 80 characters, a known kind, a date, and the module (kind
    /// `app`) or prefix (kind `icons`) its kind needs, does not read.
    init?(stored: Any) {
        guard let fields = stored as? [String: Any], let name = fields["name"] as? String, (1...80).contains(name.count),
              let kind = (fields["kind"] as? String).flatMap(Kind.init(rawValue:)), let date = fields["date"] as? Date
        else { return nil }
        switch kind {
        case .app:
            guard let module = fields["module"] as? String, Self.isUsable(module) else { return nil }
            self.init(name: name, module: module, date: date)
        case .icons:
            guard let prefix = fields["prefix"] as? String, Self.isUsable(prefix) else { return nil }
            self.init(name: name, prefix: prefix, date: date)
        }
    }

    /// A module or prefix a tombstone may name: the module pattern, and none of the names reserved for a user's recipe
    /// (a tombstone for `action` would mark every plain key unavailable).
    public static func isUsable(_ name: String) -> Bool { RecipeValidator.isUsableModule(name, source: .user) }

    /// True when the record names a module or prefix a tombstone may name.
    public var isUsable: Bool { (module ?? prefix).map(Self.isUsable) ?? false }

    var stored: [String: Any] {
        var out: [String: Any] = ["name": name, "kind": kind.rawValue, "date": date]
        if let module { out["module"] = module }
        if let prefix { out["prefix"] = prefix }
        return out
    }

    /// At most `limit` tombstones: the oldest by date go first (ties: by id, so the result never depends on order).
    public static func trimmed(_ records: [String: RemovedRecipeRecord], limit: Int = limit) -> [String: RemovedRecipeRecord] {
        guard records.count > limit else { return records }
        let kept = records.sorted { $0.value.date != $1.value.date ? $0.value.date > $1.value.date : $0.key < $1.key }.prefix(limit)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
}

public extension AppSettings {
    static let formatVersionKey = "settings.formatVersion"
    static let recipesApprovedKey = "recipes.approved"
    static let recipesRemovedKey = "recipes.removed"

    /// The format the stored settings are in (section 6.7). Absent, or not a whole number, reads as 1.
    var settingsFormatVersion: Int {
        get {
            guard let value = defaults.object(forKey: Self.formatVersionKey), StoredValueType.integer.accepts(value) else { return 1 }
            return (value as? NSNumber)?.intValue ?? 1
        }
        set { defaults.set(newValue, forKey: Self.formatVersionKey) }
    }

    /// Approvals of added recipes by recipe id. An entry that doesn't read is skipped, so it costs only itself.
    var recipesApproved: [String: RecipeApprovalRecord] {
        get { (defaults.dictionary(forKey: Self.recipesApprovedKey) ?? [:]).compactMapValues(RecipeApprovalRecord.init(stored:)) }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.recipesApprovedKey) }
            else { defaults.set(newValue.mapValues(\.stored), forKey: Self.recipesApprovedKey) }
        }
    }

    /// At most `limit` approvals (the first by id), and how many are stored: a scan never reads a flood of forged records.
    func recipesApproved(limit: Int) -> (records: [String: RecipeApprovalRecord], stored: Int) {
        let raw = defaults.dictionary(forKey: Self.recipesApprovedKey) ?? [:]
        var out: [String: RecipeApprovalRecord] = [:]
        for id in raw.keys.sorted().prefix(limit) { if let record = raw[id].flatMap(RecipeApprovalRecord.init(stored:)) { out[id] = record } }
        return (out, raw.count)
    }

    /// Tombstones of removed recipes by recipe id. An entry that doesn't read is skipped. Written trimmed to
    /// `RemovedRecipeRecord.limit` entries, the oldest dropped.
    var recipesRemoved: [String: RemovedRecipeRecord] {
        get { RemovedRecipeRecord.trimmed((defaults.dictionary(forKey: Self.recipesRemovedKey) ?? [:]).compactMapValues(RemovedRecipeRecord.init(stored:))) }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.recipesRemovedKey) }
            else { defaults.set(RemovedRecipeRecord.trimmed(newValue).mapValues(\.stored), forKey: Self.recipesRemovedKey) }
        }
    }
}
