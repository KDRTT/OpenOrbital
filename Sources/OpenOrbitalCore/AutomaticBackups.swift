import Foundation

// Automatic backups (docs/history/PLAN-open-platform.md, "Stage B contract", "Automatic backups", ruling 15; docs/history/DESIGN-stage-B.md
// 6.6; frame I03; step B11 and its review). Before an import (a restore included), a stored-format conversion, a recipe's
// removal and a recipe's update, the app writes a backup of the current state into `<AS>/Backups/`, named
// `<YYYY-MM-DD HH.MM.SS> before <import|conversion|remove|update>.openorbital-backup` in the Mac's local time.
//
// "The app's own" is a fact the app recorded, never a name (B11 review, rule 3): every automatic backup the app writes is
// entered in the stored setting `backups.own` (file name → its SHA-256, reason, a sequence number and when it was written,
// and the hash of its undo record). Only files entered there whose bytes still have the recorded hash are listed, counted
// towards the ten, pruned, offered for restore or used for undo. Every other file in `Backups/` is ignored: never listed,
// counted, deleted or opened. The ten kept are the ten highest sequence numbers, never a date (a clock put back can't make
// the newest file the first to go), and the file just written is never pruned. Call it off the main thread.

/// `backups.own`: the app's record of its own automatic backups, with the one lock every writer of the defaults domain
/// that must not lose it takes (`BackupController` holds it around an import's single `setPersistentDomain`).
public final class OwnBackups: @unchecked Sendable {
    public static let key = "backups.own"
    /// The most entries kept; the lowest sequence numbers go first (only the entries: their files are then foreign and are
    /// never touched).
    public static let limit = 64

    /// One automatic backup the app wrote.
    public struct Record: Equatable, Sendable {
        public var sha256: String
        public var reason: Backup.Reason
        /// Higher is newer: one more than the highest when it was written.
        public var sequence: Int
        /// The Mac's clock when it was written (shown in the list; never used to order).
        public var written: Date
        /// The SHA-256 of its undo record (`<stem>.openorbital-undo`), when it has one.
        public var undo: String?

        public init(sha256: String, reason: Backup.Reason, sequence: Int, written: Date, undo: String? = nil) {
            self.sha256 = sha256; self.reason = reason; self.sequence = sequence; self.written = written; self.undo = undo
        }

        init?(stored: Any) {
            guard let fields = stored as? [String: Any], let sha = fields["sha256"] as? String, Self.isHash(sha),
                  let reason = (fields["reason"] as? String).flatMap(Backup.Reason.init(rawValue:)), reason != .export,
                  let sequence = (fields["sequence"] as? NSNumber)?.intValue, let written = fields["written"] as? Date else { return nil }
            let undo = fields["undo"] as? String
            if let undo, !Self.isHash(undo) { return nil }
            self.init(sha256: sha, reason: reason, sequence: sequence, written: written, undo: undo)
        }

        var stored: [String: Any] {
            var out: [String: Any] = ["sha256": sha256, "reason": reason.rawValue, "sequence": sequence, "written": written]
            if let undo { out["undo"] = undo }
            return out
        }

        static func isHash(_ text: String) -> Bool { text.utf8.count == 64 && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) } }
    }

    public let defaults: UserDefaults
    private let lock = NSRecursiveLock()

    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// Runs `body` holding the record's lock.
    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    /// The entries that read (names of the app's form only).
    public var records: [String: Record] {
        withLock {
            (defaults.dictionary(forKey: Self.key) ?? [:]).reduce(into: [:]) { out, item in
                if AutomaticBackups.reason(ofName: item.key) != nil, let record = Record(stored: item.value) { out[item.key] = record }
            }
        }
    }

    /// Changes the entries under the lock, keeping at most `limit`.
    public func update(_ change: (inout [String: Record]) -> Void) {
        withLock {
            var all = records
            change(&all)
            if all.count > Self.limit {
                for name in all.sorted(by: { $0.value.sequence < $1.value.sequence }).prefix(all.count - Self.limit).map(\.key) { all[name] = nil }
            }
            if all.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(all.mapValues(\.stored), forKey: Self.key) }
        }
    }
}

/// The app's automatic backups in one folder.
public struct AutomaticBackups: Sendable {
    /// How many are kept.
    public static let keep = 10
    /// The extension of an undo record next to its backup.
    public static let undoExtension = "openorbital-undo"
    /// The largest undo record read.
    public static let maxUndoBytes = Backup.maxBytes

    public let folders: AppFolders
    public let own: OwnBackups
    /// The Mac's time zone, for the names (tests: a fixed one).
    public let timeZone: TimeZone
    public let now: @Sendable () -> Date

    public init(folders: AppFolders, own: OwnBackups, timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folders = folders; self.own = own; self.timeZone = timeZone; self.now = now
    }

    /// One automatic backup, for frame I03.
    public struct Entry: Hashable, Sendable {
        /// The file's name in `Backups/`.
        public var name: String
        /// When the app wrote it (its recorded time).
        public var created: Date
        public var reason: Backup.Reason
        /// Bytes on disk.
        public var size: Int
        /// Its place in the order the app wrote them (higher is newer).
        public var sequence: Int
        /// It has an undo record that is still as the app wrote it: Undo Import can use it.
        public var canUndo: Bool

        /// "Before import", "Before removing a recipe", …
        public var reasonKey: ReviewKey { AutomaticBackups.reasonKey(reason) }
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// `export` is not a reason for an automatic backup.
        case notAutomatic
        /// The folder or the file could not be made; the text is the system's.
        case cannotWrite(String)
        /// The file is not one the app recorded as its own, or its bytes changed since.
        case notOneOfOurs(String)
        /// It does not read as a backup, or its reason is not the recorded one.
        case notABackup(String)
        /// Its settings were saved by a newer Open Orbital: never restored, never undone.
        case newerSettings(Int)

        public var description: String {
            switch self {
            case .notAutomatic: tr("error.backup.automatic.notAutomatic", "An export is not an automatic backup.")
            case .cannotWrite(let why): tr("error.backup.automatic.cannotWrite", "The backup could not be written: {why}", ["why": why])
            case .notOneOfOurs(let name):
                tr("error.backup.automatic.notOneOfOurs", "{name} is not one of Open Orbital's automatic backups.",
                   ["name": RecipeText.quote(name)])
            case .notABackup(let name):
                tr("error.backup.automatic.notABackup", "{name} is not an automatic backup Open Orbital can read.",
                   ["name": RecipeText.quote(name)])
            case .newerSettings(let format):
                tr("error.backup.automatic.newerSettings", "Its settings were saved by a newer Open Orbital (settings format {format}).",
                   ["format": String(format)])
            }
        }

        /// "Open Orbital could not make a backup first, so nothing was imported.", for an import that did not start.
        public var phrase: ReviewPhrase { ReviewPhrase(.importErrorNoBackup) }
        /// "Reason: …", the system's words for what went wrong.
        public var reasonLine: ReviewLine { [.phrase(ReviewPhrase(.importErrorReason, ["reason": .system(.make(description))]))] }
    }

    // MARK: Names

    static func word(_ reason: Backup.Reason) -> String? {
        switch reason {
        case .export: nil
        case .beforeImport: "import"
        case .beforeConversion: "conversion"
        case .beforeRemove: "remove"
        case .beforeUpdate: "update"
        }
    }

    public static func reasonKey(_ reason: Backup.Reason) -> ReviewKey {
        switch reason {
        case .beforeImport, .export: .backupReasonBeforeImport
        case .beforeConversion: .backupReasonBeforeConversion
        case .beforeRemove: .backupReasonBeforeRemove
        case .beforeUpdate: .backupReasonBeforeUpdate
        }
    }

    /// `2026-12-13 14.05.22 before import.openorbital-backup`: `created` in `timeZone`. Nil for `export`.
    public static func fileName(created: Date, reason: Backup.Reason, timeZone: TimeZone) -> String? {
        guard let word = word(reason) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone; formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(formatter.string(from: created)) before \(word).\(Backup.fileExtension)"
    }

    /// The reason a name says, when the name has exactly the app's form; else nil.
    public static func reason(ofName name: String) -> Backup.Reason? {
        let bytes = Array(name.utf8)
        guard bytes.count > 27 else { return nil }
        let digits = [0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18]
        guard digits.allSatisfy({ (0x30...0x39).contains(bytes[$0]) }), bytes[4] == 0x2D, bytes[7] == 0x2D, bytes[10] == 0x20,
              bytes[13] == 0x2E, bytes[16] == 0x2E else { return nil }
        let rest = String(decoding: bytes[19...], as: UTF8.self)
        for reason in Backup.Reason.allCases {
            guard let word = word(reason) else { continue }
            if rest == " before \(word).\(Backup.fileExtension)" { return reason }
        }
        return nil
    }

    /// The undo record's name next to a backup: the same stem, `.openorbital-undo`.
    public static func undoName(_ name: String) -> String {
        String(name.dropLast(Backup.fileExtension.count)) + undoExtension
    }

    // MARK: Writing

    /// Writes `backup` (an automatic reason) and, when given, its undo record next to it, never over another file (two in
    /// one second: the next second's name), records both in `backups.own`, then prunes (never the file just written).
    /// Throws when anything could not be written; whatever was written is then taken away again and nothing is recorded.
    @discardableResult
    public func write(_ backup: Backup, undo: Data? = nil) throws -> Entry {
        guard Self.word(backup.reason) != nil else { throw Failure.notAutomatic }
        let folder: URL
        do { folder = try folders.make(.backups) } catch { throw Failure.cannotWrite(String(describing: error)) }
        var backup = backup
        for _ in 0..<60 {
            let name = Self.fileName(created: backup.created, reason: backup.reason, timeZone: timeZone)!
            let data = backup.encoded()
            do {
                try SafeFolder.write(data, to: folder, name: name, exclusive: true)
            } catch let error as POSIXError where error.code == .EEXIST {
                backup.created = backup.created.addingTimeInterval(1)
                continue
            } catch {
                throw Failure.cannotWrite(String(describing: error))
            }
            var undoHash: String?
            if let undo {
                do { try SafeFolder.write(undo, to: folder, name: Self.undoName(name), exclusive: true) } catch {
                    try? SafeFolder.delete(name, in: folder)
                    throw Failure.cannotWrite(String(describing: error))
                }
                undoHash = RecipeHash.sha256(undo)
            }
            var sequence = 0
            let written = now()
            own.update { all in
                sequence = (all.values.map(\.sequence).max() ?? 0) + 1
                all[name] = OwnBackups.Record(sha256: RecipeHash.sha256(data), reason: backup.reason, sequence: sequence, written: written, undo: undoHash)
            }
            prune(keeping: name)
            return Entry(name: name, created: written, reason: backup.reason, size: data.count, sequence: sequence, canUndo: undoHash != nil)
        }
        throw Failure.cannotWrite(tr("error.backup.automatic.noFreeName", "no free name"))
    }

    // MARK: Listing

    /// The app's own automatic backups, newest first: entries of `backups.own` whose file is there with the recorded
    /// hash. Entries whose file is gone are dropped from the record. Each file is read alone.
    public func list() -> [Entry] {
        var out: [Entry] = []
        var gone: [String] = []
        for (name, record) in own.records {
            guard let entry = SafeFolder.entry(folders.backups, name: name, limit: Backup.maxBytes) else { gone.append(name); continue }
            guard entry.kind == .file, let bytes = entry.bytes, RecipeHash.sha256(bytes) == record.sha256,
                  Self.reason(ofName: name) == record.reason else { continue }
            out.append(Entry(name: name, created: record.written, reason: record.reason, size: bytes.count, sequence: record.sequence,
                             canUndo: undoBytes(name, record) != nil))
        }
        if !gone.isEmpty { own.update { all in for name in gone { all[name] = nil } } }
        return out.sorted { $0.sequence > $1.sequence }
    }

    /// Deletes the app's own beyond `keep` by sequence, never `name` (the file just written, already on disk and recorded).
    @discardableResult
    public func prune(keeping name: String) -> [String] {
        let older = list().filter { $0.name != name }
        var deleted: [String] = []
        for entry in older.dropFirst(Self.keep - 1) {
            do {
                try SafeFolder.delete(entry.name, in: folders.backups)
                try? SafeFolder.delete(Self.undoName(entry.name), in: folders.backups)
                deleted.append(entry.name)
            } catch { continue }
        }
        if !deleted.isEmpty { own.update { all in for name in deleted { all[name] = nil } } }
        return deleted
    }

    // MARK: Reading one

    /// One of the app's own automatic backups, whole, checked: recorded, its bytes the recorded ones, its reason the
    /// recorded one, and (`refuseNewerSettings`) its settings in a format this app knows.
    public func checked(_ name: String) throws -> (checked: Backup.Checked, data: Data) {
        let data = try data(name)
        guard let checked = try? Backup.read(data), checked.backup.reason == own.records[name]?.reason else { throw Failure.notABackup(name) }
        if checked.newerSettings { throw Failure.newerSettings(checked.backup.formats.settings) }
        return (checked, data)
    }

    /// The bytes of one of the app's own automatic backups, when they are still the recorded ones.
    public func data(_ name: String) throws -> Data {
        guard let record = own.records[name], let entry = SafeFolder.entry(folders.backups, name: name, limit: Backup.maxBytes),
              entry.kind == .file, let bytes = entry.bytes, RecipeHash.sha256(bytes) == record.sha256 else { throw Failure.notOneOfOurs(name) }
        return bytes
    }

    /// The undo record of an automatic backup, when it is still as the app wrote it.
    public func undoRecord(_ name: String) throws -> ImportUndoRecord {
        guard let record = own.records[name], let bytes = undoBytes(name, record) else { throw Failure.notOneOfOurs(name) }
        guard let undo = ImportUndoRecord(data: bytes) else { throw Failure.notABackup(name) }
        if undo.settingsFormat > SettingsFormat.current { throw Failure.newerSettings(undo.settingsFormat) }
        return undo
    }

    /// Takes the undo record away (after an undo, or an import that did not take): the backup stays.
    public func dropUndo(_ name: String) {
        own.update { all in all[name]?.undo = nil }
        try? SafeFolder.delete(Self.undoName(name), in: folders.backups)
    }

    private func undoBytes(_ name: String, _ record: OwnBackups.Record) -> Data? {
        guard let hash = record.undo, let entry = SafeFolder.entry(folders.backups, name: Self.undoName(name), limit: Self.maxUndoBytes),
              entry.kind == .file, let bytes = entry.bytes, RecipeHash.sha256(bytes) == hash else { return nil }
        return bytes
    }
}

/// What one import changed, so Undo Import can put exactly that back (B11 review, rule 2): for every key the import
/// wrote, its raw value before (as stored, or absent) and the value written; and the Claude shortcuts file before and
/// after. Kept next to the "before import" automatic backup as a binary property list, so the raw values survive exactly
/// (types, dates, data), and read only by the app (its hash is in `backups.own`).
public struct ImportUndoRecord: @unchecked Sendable {
    public static let format = "openorbital.undo"
    public static let version = 1

    public struct Change: @unchecked Sendable {
        /// The raw value before; nil: the key was absent.
        public var before: Any?
        public var after: Any

        public init(before: Any?, after: Any) { self.before = before; self.after = after }
    }

    /// The settings format of the app that wrote it.
    public var settingsFormat: Int
    public var keys: [String: Change]
    /// The file existed before the import, and its bytes.
    public var shortcutsExisted: Bool
    public var shortcutsBefore: Data?
    /// The bytes the import wrote; nil when it did not write the file.
    public var shortcutsAfter: Data?

    public init(settingsFormat: Int = SettingsFormat.current, keys: [String: Change], shortcutsExisted: Bool = false,
                shortcutsBefore: Data? = nil, shortcutsAfter: Data? = nil) {
        self.settingsFormat = settingsFormat; self.keys = keys; self.shortcutsExisted = shortcutsExisted
        self.shortcutsBefore = shortcutsBefore; self.shortcutsAfter = shortcutsAfter
    }

    public func encoded() -> Data {
        var changes: [String: Any] = [:]
        for (key, change) in keys {
            var entry: [String: Any] = ["after": change.after]
            if let before = change.before { entry["before"] = before }
            changes[key] = entry
        }
        var root: [String: Any] = ["format": Self.format, "formatVersion": Self.version, "settingsFormat": settingsFormat,
                                   "keys": changes, "shortcutsExisted": shortcutsExisted]
        if let shortcutsBefore { root["shortcutsBefore"] = shortcutsBefore }
        if let shortcutsAfter { root["shortcutsAfter"] = shortcutsAfter }
        return (try? PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)) ?? Data()
    }

    /// Nil unless it is one the app writes: its format, and only keys an import can write.
    public init?(data: Data) {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["format"] as? String == Self.format, (root["formatVersion"] as? NSNumber)?.intValue == Self.version,
              let settingsFormat = (root["settingsFormat"] as? NSNumber)?.intValue, let changes = root["keys"] as? [String: Any],
              let existed = root["shortcutsExisted"] as? Bool else { return nil }
        var keys: [String: Change] = [:]
        for (key, value) in changes {
            guard BackupPlan.group(of: key) != nil, let entry = value as? [String: Any], let after = entry["after"] else { return nil }
            keys[key] = Change(before: entry["before"], after: after)
        }
        self.init(settingsFormat: settingsFormat, keys: keys, shortcutsExisted: existed,
                  shortcutsBefore: root["shortcutsBefore"] as? Data, shortcutsAfter: root["shortcutsAfter"] as? Data)
    }
}

/// The older-app rule (docs/history/DESIGN-stage-B.md 6.7; "An older app and a newer state"): stored settings whose
/// `settings.formatVersion` is higher than this app knows are read, never written.
public enum SettingsFormat {
    /// The newest stored-settings format this app writes.
    public static let current = Backup.settingsFormat

    /// True when the settings were saved by a newer Open Orbital: every settings write must be skipped.
    public static func isReadOnly(storedVersion: Int) -> Bool { storedVersion > current }

    public static func isReadOnly(_ settings: AppSettings) -> Bool { isReadOnly(storedVersion: settings.settingsFormatVersion) }

    /// "These settings were saved by a newer Open Orbital. Update Open Orbital; until then, changes here are not saved."
    public static let readOnlySentence = ReviewPhrase(.settingsNewerReadOnly)
}
