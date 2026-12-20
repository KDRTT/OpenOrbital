import Foundation

// What an import of a checked backup will do (docs/history/PLAN-open-platform.md, "Partial import: the groups"), as data for the
// import sheet, and `apply`, which writes exactly that to the defaults.
//
// Groups: General settings and each device: the settings the backup has replace the current ones, and the ones it lacks
// are KEPT. No mode ever removes a setting because a backup lacks it (B11 review): the restore of one of the app's own
// automatic backups (`Mode.restoreAutomaticBackup`) is an import of the app's own file that also restores `recipes.off`;
// undoing an import is not a plan at all but the import's own undo record (`ImportUndoRecord`). Blocks you built are merged (`BuiltBlockLibrary.merge`); each recipe and the Claude shortcuts are listed for the
// caller, which approves the recipes and writes the file (they are not defaults). `recipes.off` is never changed by an
// import (a stranger's file must not switch recipes on or off), only by a restore. A key outside `StoredKeys` is never
// written, `settings.formatVersion` is never imported (ruling 13), and `recipes.approved` and `backups.own` are never
// touched here.
//
// What an import does, per key (`KeyPlan.Action`), for the sheet:
//
// | The key is…                                   | Import (default)     | Restore of an automatic backup |
// |-----------------------------------------------|----------------------|--------------------------------|
// | in the backup, not in the settings            | added                | added                          |
// | in both, other value                          | replaced             | replaced                       |
// | in both, same value                           | kept (same)          | kept (same)                    |
// | in the settings, not in the backup            | kept                 | kept                           |
// | `recipes.off`, in the backup                  | kept (from outside)  | replaced / added               |
// | `blocks.built`                                | merged               | merged                         |
// | a group only in the settings                  | (not shown) kept     | (not shown) kept               |
// | a group not chosen                            | kept                 | kept                           |

public struct BackupPlan: Sendable {
    /// One tick box of the import sheet.
    public enum Group: Hashable, Sendable, Comparable, CustomStringConvertible {
        case general
        /// A device, by its `settingsKey`.
        case device(String)
        case blocks
        /// An added recipe, by id.
        case recipe(String)
        case shortcuts

        var rank: Int {
            switch self {
            case .general: 0
            case .device: 1
            case .blocks: 2
            case .recipe: 3
            case .shortcuts: 4
            }
        }

        var name: String {
            switch self {
            case .device(let device): device
            case .recipe(let id): id
            default: ""
            }
        }

        public static func < (a: Group, b: Group) -> Bool { (a.rank, a.name) < (b.rank, b.name) }

        public var description: String {
            switch self {
            case .general: tr("backup.group.general", "general")
            case .device(let device): tr("backup.group.device", "device {device}", ["device": device])
            case .blocks: tr("backup.group.blocks", "blocks")
            case .recipe(let id): tr("backup.group.recipe", "recipe {id}", ["id": id])
            case .shortcuts: tr("backup.group.shortcuts", "shortcuts")
            }
        }
    }

    /// Import (the default), or restore one of the app's own automatic backups exactly.
    public enum Mode: Sendable {
        /// Replaces what the backup has, keeps what it lacks, never changes `recipes.off`.
        case importBackup
        /// The same, and also restores `recipes.off`. Only for the app's own automatic backups (`backups.own`).
        case restoreAutomaticBackup
    }

    /// What happens to one stored key.
    public struct KeyPlan: Equatable, Sendable {
        public enum Action: String, Equatable, Sendable {
            case added, replaced
            /// The backup has the same value.
            case same
            /// The backup lacks it, or its group is not chosen: kept as it is.
            case kept
            /// `recipes.off` from a backup that came from outside: never changed by an import.
            case keptFromOutside
            /// `blocks.built`: the backup's blocks added to the library.
            case merged
        }
        public var key: String
        public var action: Action
    }

    /// What importing one group does, compared with the current settings.
    public struct GroupPlan: Equatable, Sendable {
        public var group: Group
        public var chosen: Bool
        /// Every key of the group, in the backup or in the settings, with what happens to it.
        public var keys: [KeyPlan] = []
        /// Keys the backup has and the current settings don't.
        public var added: [String] = []
        /// Keys whose value changes.
        public var replaced: [String] = []
        /// Keys whose value stays as it is: the same in the backup, or (a group not chosen) every current key of the group.
        public var leftAlone: [String] = []
        /// Blocks you built: the ids the merge adds, and the incoming ids that come in under another id.
        public var blocksAdded: [String] = []
        public var blocksRenamed: [String: String] = [:]
        /// A recipe: whether it is new, an update of an approved one, or the same file as the approved one.
        public var recipe: RecipeChange?
    }

    public enum RecipeChange: String, Equatable, Sendable {
        case new, update, same
    }

    public enum ApplyError: Error, Equatable, CustomStringConvertible {
        /// The settings changed since the plan was made: make a new plan.
        case stale(String)
        /// A write the plan should never hold (a key outside `StoredKeys`, a value of the wrong type, `settings.formatVersion`).
        case notAllowed(String)
        /// What was read back is not what was written; the settings were put back as they were.
        case notWritten(String)

        public var description: String {
            switch self {
            case .stale(let key):
                tr("error.backup.apply.stale", "The setting {key} changed since the import was prepared; nothing was imported.",
                   ["key": RecipeText.quote(key)])
            case .notAllowed(let key):
                tr("error.backup.apply.notAllowed", "The setting {key} can't be imported; nothing was imported.", ["key": RecipeText.quote(key)])
            case .notWritten(let key):
                tr("error.backup.apply.notWritten", "The setting {key} could not be written; the settings were put back.",
                   ["key": RecipeText.quote(key)])
            }
        }
    }

    /// What `apply` did.
    public struct Applied: Equatable, Sendable {
        public var written: [String]
        public var blocksRenamed: [String: String]
    }

    /// Every group present in the backup, sorted, with what it would do.
    public private(set) var groups: [GroupPlan]
    /// The values written by `apply`, by key.
    public private(set) var writes: [String: BackupValue]
    /// The chosen recipes, for the caller to approve (`"from": "backup"`); not written by `apply`.
    public private(set) var recipesToApprove: [Backup.AddedRecipe]
    /// The chosen `shortcuts.json` text, for the caller to write; nil when not chosen or not in the backup.
    public private(set) var shortcuts: String?

    private let checked: Backup.Checked
    private let current: [String: BackupValue]
    private let approvedHashes: [String: String]
    public let mode: Mode
    /// What `apply` expects to find for every stored key: the current value's text form, so a change in between is seen.
    private let fingerprint: [String: String]

    /// The plan for `checked` against the current stored settings (`values`, a defaults domain) and the current approvals
    /// (recipe id → hash). `chosen`: the groups to import; nil for every group present.
    public init(_ checked: Backup.Checked, current values: [String: Any], approved: [String: String] = [:], chosen: Set<Group>? = nil,
                mode: Mode = .importBackup) {
        self.checked = checked
        self.mode = mode
        approvedHashes = approved
        var current: [String: BackupValue] = [:]
        var fingerprint: [String: String] = [:]
        for (key, value) in values where key.utf8.count <= Backup.maxKeyLength && !StoredKeys.isNeverInBackup(key) {
            guard case .ok(let entry, _) = StoredKeys.check(key, value), let stored = BackupValue(stored: value, type: entry.type) else { continue }
            current[key] = stored
            fingerprint[key] = stored.jsonText
        }
        self.current = current
        self.fingerprint = fingerprint
        groups = []; writes = [:]; recipesToApprove = []; shortcuts = nil
        build(chosen: chosen)
    }

    /// The same plan with other groups chosen.
    public func choosing(_ chosen: Set<Group>) -> BackupPlan {
        var plan = self
        plan.build(chosen: chosen)
        return plan
    }

    /// The groups present in the backup.
    public var presentGroups: [Group] { groups.map(\.group) }

    /// The group of a stored key, or nil for one that is never imported (`settings.formatVersion`, `recipes.approved`,
    /// `backups.own`).
    public static func group(of key: String) -> Group? {
        guard key != AppSettings.formatVersionKey, !StoredKeys.isNeverInBackup(key), key.utf8.count <= Backup.maxKeyLength,
              case .setting(_, let group) = StoredKeys.kind(of: key) else { return nil }
        switch group {
        case .general: return .general
        case .device(let device): return .device(device)
        case .blocks: return .blocks
        case .recipes: return nil
        }
    }

    private mutating func build(chosen requested: Set<Group>?) {
        let backup = checked.backup
        var byGroup: [Group: [String]] = [:]
        for key in backup.settings.keys { if let group = Self.group(of: key) { byGroup[group, default: []].append(key) } }
        var currentByGroup: [Group: [String]] = [:]
        for key in current.keys { if let group = Self.group(of: key) { currentByGroup[group, default: []].append(key) } }

        var present = Set(byGroup.keys)
        for recipe in backup.recipes { present.insert(.recipe(recipe.id)) }
        if backup.shortcuts != nil { present.insert(.shortcuts) }
        let chosen = requested.map { $0.intersection(present) } ?? present

        var plans: [GroupPlan] = []
        var writes: [String: BackupValue] = [:]
        for group in present.sorted() {
            var plan = GroupPlan(group: group, chosen: chosen.contains(group))
            let mine = (byGroup[group] ?? []).sorted(by: Backup.utf8Less)
            let theirs = (currentByGroup[group] ?? []).sorted(by: Backup.utf8Less)
            switch group {
            case .general, .device:
                guard plan.chosen else {
                    plan.leftAlone = theirs
                    plan.keys = theirs.map { KeyPlan(key: $0, action: .kept) }
                    break
                }
                var actions: [String: KeyPlan.Action] = [:]
                for key in mine {
                    let value = backup.settings[key]!
                    if key == AppSettings.recipesOffKey && mode == .importBackup {
                        actions[key] = .keptFromOutside
                    } else if let old = current[key] {
                        if old.sameValue(as: value) { actions[key] = .same } else { actions[key] = .replaced; writes[key] = value }
                    } else { actions[key] = .added; writes[key] = value }
                }
                for key in theirs where backup.settings[key] == nil { actions[key] = .kept }
                plan.keys = actions.keys.sorted(by: Backup.utf8Less).map { KeyPlan(key: $0, action: actions[$0]!) }
                plan.added = plan.keys.filter { $0.action == .added }.map(\.key)
                plan.replaced = plan.keys.filter { $0.action == .replaced }.map(\.key)
                plan.leftAlone = plan.keys.filter { [.same, .kept, .keptFromOutside].contains($0.action) }.map(\.key)
            case .blocks:
                guard plan.chosen else {
                    plan.leftAlone = theirs
                    plan.keys = theirs.map { KeyPlan(key: $0, action: .kept) }
                    break
                }
                let key = BuiltBlockLibrary.key
                plan.keys = [KeyPlan(key: BuiltBlockLibrary.key, action: .merged)]
                guard case .json(let data)? = backup.settings[key],
                      let incoming = try? JSONDecoder().decode([BuiltBlock].self, from: data) else { break }
                let library: [BuiltBlock]
                if case .json(let old)? = current[key] { library = (try? JSONDecoder().decode([BuiltBlock].self, from: old)) ?? [] }
                else { library = [] }
                let merged = BuiltBlockLibrary.merge(incoming, into: library)
                plan.blocksRenamed = merged.renamed
                plan.blocksAdded = merged.library.dropFirst(library.count).map(\.id)
                if merged.library == library { plan.leftAlone = [key]; break }
                if library.isEmpty, merged.library == incoming {
                    writes[key] = .json(data)                             // the checked value, as `read` rebuilt it
                } else {
                    guard let encoded = try? BackupSettingCheck.encode(merged.library) else { break }
                    writes[key] = .json(encoded)
                }
                if current[key] == nil { plan.added = [key] } else { plan.replaced = [key] }
            case .recipe(let id):
                let hash = backup.recipes.first { $0.id == id }!.sha256
                plan.recipe = approvedHashes[id].map { $0 == hash ? .same : .update } ?? .new
            case .shortcuts:
                break
            }
            plans.append(plan)
        }
        groups = plans
        self.writes = writes
        recipesToApprove = backup.recipes.filter { chosen.contains(.recipe($0.id)) }
        shortcuts = chosen.contains(.shortcuts) ? backup.shortcuts : nil
    }

    // MARK: Applying

    /// Writes exactly the plan into the defaults domain `domain` of `defaults`, in one step:
    ///
    /// 1. The domain is read whole, and every stored key is compared with what the plan was made from: a change in between
    ///    throws `.stale` and writes nothing.
    /// 2. The new domain is built in memory: the plan's writes (it never removes a key); every other key (`status.*`, `ui.*`, AppKit's,
    ///    keys of a newer version) is kept as it is. Every key that changes is checked once more against `StoredKeys` and
    ///    its type, and `settings.formatVersion`, `recipes.approved` and `backups.own` must be untouched: otherwise `.notAllowed`, nothing
    ///    written.
    /// 3. The whole domain is replaced with one `setPersistentDomain`, so no half-written mixture of old and new settings
    ///    can be left by a failure in between.
    /// 4. It is read back; if any planned key is not as planned, the old domain is put back and `.notWritten` thrown.
    ///
    /// Call it on the main thread (`BackupController` does): the app's own setters write there, so none of them can land
    /// between step 1 and step 3. What remains possible: a key another process (the settings pane) writes between step 1
    /// and step 3 is lost. The disk write itself is `cfprefsd`'s.
    @discardableResult
    public func apply(to defaults: UserDefaults, domain: String) throws -> Applied {
        let old = defaults.persistentDomain(forName: domain) ?? [:]
        // 1. Nothing changed since the plan.
        var now: [String: String] = [:]
        for (key, value) in old where key.utf8.count <= Backup.maxKeyLength && !StoredKeys.isNeverInBackup(key) {
            guard case .ok(let entry, _) = StoredKeys.check(key, value), let stored = BackupValue(stored: value, type: entry.type) else { continue }
            now[key] = stored.jsonText
        }
        if let key = Set(now.keys).union(fingerprint.keys).sorted(by: Backup.utf8Less).first(where: { now[$0] != fingerprint[$0] }) {
            throw ApplyError.stale(key)
        }
        // 2. The new domain, checked.
        var new = old
        for (key, value) in writes { new[key] = value.storedValue }
        // Only property-list values, at any depth: a null or any other value macOS can't store would stop the process.
        if let key = new.keys.sorted(by: Backup.utf8Less).first(where: { !Self.isPropertyList(new[$0]!) }) {
            throw ApplyError.notAllowed(key)
        }
        for key in Set(old.keys).union(new.keys) where !Self.same(old[key], new[key]) {
            guard key != AppSettings.formatVersionKey, key != AppSettings.recipesApprovedKey, !StoredKeys.isNeverInBackup(key) else {
                throw ApplyError.notAllowed(key)
            }
            if let value = new[key] {
                guard case .ok(_, let group) = StoredKeys.check(key, value), group != .recipes else { throw ApplyError.notAllowed(key) }
            } else {
                guard case .setting = StoredKeys.kind(of: key) else { throw ApplyError.notAllowed(key) }
            }
        }
        // 3. One step.
        defaults.setPersistentDomain(new, forName: domain)
        // 4. Read back.
        let back = defaults.persistentDomain(forName: domain) ?? [:]
        let wrong = writes.keys.sorted(by: Backup.utf8Less).first { !Self.same(back[$0], new[$0]) }
        if let wrong {
            defaults.setPersistentDomain(old, forName: domain)
            throw ApplyError.notWritten(wrong)
        }
        let renamed = groups.first { $0.group == .blocks && $0.chosen }?.blocksRenamed ?? [:]
        return Applied(written: writes.keys.sorted(by: Backup.utf8Less), blocksRenamed: renamed)
    }

    /// True for a value `UserDefaults` can store: text, a number, a date, data, and lists and dictionaries (text keys) of
    /// these, to any depth. Never a null.
    static func isPropertyList(_ value: Any) -> Bool {
        switch value {
        case is NSNull: return false
        case is String, is NSNumber, is Date, is Data: return true
        case let list as [Any]: return list.allSatisfy(isPropertyList)
        case let dictionary as NSDictionary:
            return dictionary.allSatisfy { $0.key is String && isPropertyList($0.value) }
        default: return false
        }
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): (a as AnyObject).isEqual(b)
        default: false
        }
    }
}
