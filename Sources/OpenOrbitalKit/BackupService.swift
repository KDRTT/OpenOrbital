import Foundation
import OpenOrbitalCore

// The calls the settings screens make for Export Everything…, Import…, Automatic Backups… and Restore… (docs/history/DESIGN-stage-B.md
// 6; frames I01–I03; step B11 and its review). No UI: every call is async and returns a plain value the screens draw.
// File access only to the app's own folders (`AppFolders`) and the URL the caller got from a save panel; no network.
//
// Threads (review rule 7): reading, checking, hashing and writing files run on one serial queue off the main thread. The
// stale check and the single `setPersistentDomain` of an import or an undo run on the main thread, where the app's own
// setters write, holding the lock of `backups.own`, so neither a setter nor the record of an automatic backup can land
// between them. The order of an import: (1, work queue) the older-app rule, the undo record from the current raw values,
// the "before import" automatic backup with that undo record next to it (none: nothing is imported), then the Claude
// shortcuts file; (2, main) the stale check over the planned keys' raw values and the plan, and the settings in one step;
// (3, work queue) when (2) did not write, the shortcuts file is put back, but only while it still holds the bytes this
// import wrote (a stale-checked roll-back); then the settings-changed notice, after the write; then the recipes, to the
// review sheet one by one: an import never approves a recipe. The shortcuts file is written first because its roll-back
// can be checked, while the settings write can't be undone once another setter has written after it.
//
// No path removes a setting because a backup lacks it (review rule 1). Undo Import writes back only the keys that import
// wrote, from its undo record (rule 2).

/// What the screens call. Results are plain values; nothing here shows a window.
public protocol BackupService: Sendable {
    /// Export Everything…: writes a backup of everything to `url` (from a save panel; replaced when it exists).
    func exportEverything(to url: URL) async -> BackupExportResult
    /// Import…, step 1: reads a backup from the bytes the caller read once. The review, or why it can't be imported.
    func openBackup(_ data: Data, fileName: String?) async -> BackupOpenResult
    /// Import (the sheet's button), for an opened file or an automatic backup: imports the ticked groups.
    func importBackup(_ backup: BackupImport, choosing groups: Set<BackupPlan.Group>) async -> BackupImportResult
    /// Undo Import (frame I02; also after a restart with `ImportDone.undoing(entry)`): puts back what that import wrote.
    func undoImport(_ done: ImportDone) async -> BackupImportResult
    /// Automatic Backups… (frame I03): the app's own, newest first.
    func automaticBackups() async -> [AutomaticBackups.Entry]
    /// Restore…: opens one of the app's own automatic backups for the import sheet (import it with `importBackup`).
    func openAutomaticBackup(_ entry: AutomaticBackups.Entry) async -> BackupOpenResult
}

public enum BackupExportResult: Hashable, Sendable {
    /// The file was written: its size, and how many stored values were left out (a value the checks refuse).
    case written(bytes: Int, leftOut: Int)
    /// Nothing was written; the line says why (the system's words).
    case failed(ReviewPhrase, ReviewLine)
}

public enum BackupOpenResult: Sendable {
    /// Show the import sheet: `backup.review(choosing:context:)` makes it, again for every change of the ticks.
    case review(BackupImport)
    /// The whole file is refused.
    case refused(ImportRefusal)
}

public enum BackupImportResult: Hashable, Sendable {
    /// Frame I02.
    case imported(ImportDone)
    /// Undo Import put back what the import wrote.
    case undone(ImportUndone)
    /// Nothing changed: no backup could be made first (with the reason), the settings changed since the sheet opened, the
    /// settings are read-only (saved by a newer Open Orbital), nothing was ticked, or there is no undo record.
    case notStarted(ReviewPhrase, ReviewLine?)
    /// The write did not take; the settings were put back as they were.
    case failed(ReviewPhrase)
}

/// The app's implementation. Everything it touches is injected, so tests use a scratch defaults suite and a temporary
/// folder.
public final class BackupController: BackupService, @unchecked Sendable {
    /// The notice the settings pane posts after a change (`SettingsLink.settingsChanged`); the app applies the settings.
    public static let settingsChangedNotice = Notification.Name("com.kdrtt.openorbital.settingsChanged")

    /// Shows the chosen recipes on the review sheet one by one. Returns a cancel: it takes off the sheets not yet
    /// answered and says how many.
    public typealias RecipeHandOff = @Sendable (_ recipes: [BackupImport.RecipeToReview], _ source: ReviewSource) -> RecipeHandOffCancel
    public typealias RecipeHandOffCancel = @Sendable () -> Int

    public struct Environment: @unchecked Sendable {
        public var defaults: UserDefaults
        /// The defaults domain `apply` replaces (the app's bundle id; tests: the scratch suite's name).
        public var domain: String
        public var folders: AppFolders
        public var appVersion: String
        public var appBuild: String
        public var timeZone: TimeZone
        public var now: @Sendable () -> Date
        /// The names the sheets show (app, device and key names from macOS and the app's recipes).
        public var context: @Sendable () -> ReviewContext
        public var notifySettingsChanged: @Sendable () -> Void
        public var handOffRecipes: RecipeHandOff

        public init(defaults: UserDefaults, domain: String, folders: AppFolders, appVersion: String, appBuild: String,
                    timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() },
                    context: @escaping @Sendable () -> ReviewContext = { ReviewContext() },
                    notifySettingsChanged: @escaping @Sendable () -> Void = BackupController.postSettingsChanged,
                    handOffRecipes: @escaping RecipeHandOff = { _, _ in { 0 } }) {
            self.defaults = defaults; self.domain = domain; self.folders = folders; self.appVersion = appVersion
            self.appBuild = appBuild; self.timeZone = timeZone; self.now = now; self.context = context
            self.notifySettingsChanged = notifySettingsChanged; self.handOffRecipes = handOffRecipes
        }
    }

    public let environment: Environment
    public let own: OwnBackups
    public let automatic: AutomaticBackups
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.backup", qos: .userInitiated)
    private static let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSLock()
    /// The recipe sheets of each import still waiting, by the import's automatic backup (this session).
    private var waitingRecipes: [String: RecipeHandOffCancel] = [:]

    public init(_ environment: Environment) {
        self.environment = environment
        own = OwnBackups(defaults: environment.defaults)
        automatic = AutomaticBackups(folders: environment.folders, own: own, timeZone: environment.timeZone, now: environment.now)
        queue.setSpecific(key: Self.queueKey, value: true)
    }

    /// Posts the settings-changed notice to every process of the user (the app, the pane).
    public static func postSettingsChanged() {
        DistributedNotificationCenter.default().postNotificationName(settingsChangedNotice, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// True on the controller's work queue (tests).
    static var isOnWorkQueue: Bool { DispatchQueue.getSpecific(key: queueKey) == true }

    private func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: body()) } }
    }

    // MARK: The current state

    private var values: [String: Any] { environment.defaults.persistentDomain(forName: environment.domain) ?? [:] }
    private var settings: AppSettings { AppSettings(defaults: environment.defaults) }
    private var approvedHashes: [String: String] { settings.recipesApproved.mapValues(\.sha256) }

    /// The added recipes as approved: the exact bytes of `Approved/<id>…` whose hash is the approval's and that the
    /// validator still reads under that id.
    private func addedRecipes() -> [Backup.AddedRecipe] {
        settings.recipesApproved.keys.sorted().compactMap { id in
            guard let record = settings.recipesApproved[id], !id.hasPrefix("."),
                  let entry = SafeFolder.entry(environment.folders.approved, name: AppFolders.approvedName(id), limit: RecipeValidator.maxBytes),
                  entry.kind == .file, let bytes = entry.bytes, RecipeHash.sha256(bytes) == record.sha256,
                  let text = String(data: bytes, encoding: .utf8), (try? RecipeValidator.read(bytes, source: .user))?.id == id else { return nil }
            return Backup.AddedRecipe(id: id, text: text, sha256: record.sha256, approved: record.date)
        }
    }

    /// The shortcuts file: whether there is one, and its bytes (up to 1 MB; a larger one can't be put back, so an import
    /// that would replace it does not start).
    private func shortcutsFile() -> (exists: Bool, bytes: Data?) {
        guard let entry = SafeFolder.entry(environment.folders.root, name: Backup.shortcutsFile, limit: 1024 * 1024) else { return (false, nil) }
        return (true, entry.kind == .file ? entry.bytes : nil)
    }

    private func current(_ reason: Backup.Reason) -> (backup: Backup, leftOut: [Backup.LeftOut]) {
        let text = shortcutsFile().bytes.flatMap { $0.count <= Backup.maxShortcutsBytes ? String(data: $0, encoding: .utf8) : nil }
        return Backup.export(from: values, recipes: addedRecipes(), files: text.map { [Backup.shortcutsFile: $0] } ?? [:],
                             appVersion: environment.appVersion, appBuild: environment.appBuild, reason: reason, created: environment.now())
    }

    /// An automatic backup of the current state, now, on the caller's thread (the hook of `RecipeApprovals` before an
    /// update or a removal, and a start that converts stored formats). Throwing means: make no change.
    @discardableResult
    public func backupNow(_ reason: Backup.Reason) throws -> AutomaticBackups.Entry {
        try automatic.write(current(reason).backup)
    }

    /// The hook `RecipeApprovals(backup:)` takes.
    public var approvalsBackupHook: @Sendable (RecipeApprovals.BackupReason, String) throws -> Void {
        { [self] reason, _ in try backupNow(reason == .beforeUpdate ? .beforeUpdate : .beforeRemove) }
    }

    // MARK: Export

    public func exportEverything(to url: URL) async -> BackupExportResult {
        await run { [self] in
            let (backup, leftOut) = current(.export)
            let data = backup.encoded()
            do {
                try SafeFolder.write(data, to: url.deletingLastPathComponent(), name: url.lastPathComponent)
                return .written(bytes: data.count, leftOut: leftOut.count)
            } catch {
                return .failed(ReviewPhrase(.exportFailed), AutomaticBackups.Failure.cannotWrite(String(describing: error)).reasonLine)
            }
        }
    }

    // MARK: Import

    public func openBackup(_ data: Data, fileName: String?) async -> BackupOpenResult {
        await run { [self] in
            switch BackupImport.read(data, fileName: fileName, current: values, approved: approvedHashes) {
            case .success(let backup): .review(backup)
            case .failure(let refusal): .refused(refusal)
            }
        }
    }

    /// What the work queue prepared for the main thread's write.
    private enum Prepared: Sendable {
        case ready(AutomaticBackups.Entry, ImportUndoRecord)
        case stopped(BackupImportResult)
    }

    public func importBackup(_ backup: BackupImport, choosing groups: Set<BackupPlan.Group>) async -> BackupImportResult {
        let plan = backup.plan(choosing: groups)
        guard plan.groups.contains(where: \.chosen) else { return .notStarted(ReviewPhrase(.importErrorNothingChosen), nil) }
        // 1. Off the main thread: the checks, the undo record, the automatic backup, the shortcuts file.
        let prepared = await run { [self] in prepare(backup, plan) }
        guard case .ready(let entry, let undo) = prepared else {
            if case .stopped(let result) = prepared { return result }
            return .notStarted(ReviewPhrase(.importErrorNotWritten), nil)
        }
        // 2. On the main thread: the stale check and the one write.
        let failure: BackupImportResult? = await MainActor.run { [self] in writeImport(plan, undo: undo) }
        // 3. Off the main thread again: the roll-back of the shortcuts file, or the notice and the recipes.
        return await run { [self] in
            if let failure {
                if let after = undo.shortcutsAfter, shortcutsFile().bytes == after { putBackShortcuts(undo) }
                automatic.dropUndo(entry.name)
                return failure
            }
            environment.notifySettingsChanged()
            let recipes = backup.recipesToReview(plan)
            if !recipes.isEmpty {
                let cancel = environment.handOffRecipes(recipes, backup.reviewSource)
                lock.lock(); waitingRecipes[entry.name] = cancel; lock.unlock()
            }
            return .imported(ImportDone.make(backup.review(choosing: groups, context: environment.context()), undo: entry,
                                             recipesWaiting: recipes.count))
        }
    }

    private func prepare(_ backup: BackupImport, _ plan: BackupPlan) -> Prepared {
        dispatchPrecondition(condition: .onQueue(queue))
        if SettingsFormat.isReadOnly(settings) { return .stopped(.notStarted(SettingsFormat.readOnlySentence, nil)) }
        if backup.mode == .restoreAutomaticBackup, backup.checked.newerSettings {
            return .stopped(.notStarted(ReviewPhrase(.importRefusedNewerSettings), nil))
        }
        // The undo record: each key the plan writes, its raw value now.
        let now = values
        var keys: [String: ImportUndoRecord.Change] = [:]
        for (key, value) in plan.writes {
            keys[key] = ImportUndoRecord.Change(before: now[key], after: value.storedValue)
        }
        let file = shortcutsFile()
        let shortcutsAfter = plan.shortcuts.map { Data($0.utf8) }
        if shortcutsAfter != nil, file.exists, file.bytes == nil {
            return .stopped(.notStarted(ReviewPhrase(.importErrorShortcuts), nil))
        }
        let undo = ImportUndoRecord(keys: keys, shortcutsExisted: file.exists, shortcutsBefore: file.bytes, shortcutsAfter: shortcutsAfter)
        let entry: AutomaticBackups.Entry
        do {
            entry = try automatic.write(current(.beforeImport).backup, undo: undo.encoded())
        } catch let failure as AutomaticBackups.Failure {
            return .stopped(.notStarted(failure.phrase, failure.reasonLine))
        } catch {
            let failure = AutomaticBackups.Failure.cannotWrite(String(describing: error))
            return .stopped(.notStarted(failure.phrase, failure.reasonLine))
        }
        if let shortcutsAfter {
            do { try SafeFolder.write(shortcutsAfter, to: environment.folders.root, name: Backup.shortcutsFile) } catch {
                automatic.dropUndo(entry.name)
                return .stopped(.failed(ReviewPhrase(.importErrorShortcuts)))
            }
        }
        return .ready(entry, undo)
    }

    /// On the main thread, holding the record's lock: every planned key still has the raw value the undo record holds,
    /// then the plan (its own stale check, one write, read back). Nil when it wrote.
    @MainActor
    private func writeImport(_ plan: BackupPlan, undo: ImportUndoRecord) -> BackupImportResult? {
        own.withLock {
            let now = values
            for (key, change) in undo.keys where !Self.same(now[key], change.before) {
                return .notStarted(ReviewPhrase(.importErrorStale), nil)
            }
            do {
                try plan.apply(to: environment.defaults, domain: environment.domain)
                return nil
            } catch BackupPlan.ApplyError.stale {
                return .notStarted(ReviewPhrase(.importErrorStale), nil)
            } catch {
                return .failed(ReviewPhrase(.importErrorNotWritten))
            }
        }
    }

    private func putBackShortcuts(_ undo: ImportUndoRecord) {
        if undo.shortcutsExisted, let before = undo.shortcutsBefore {
            try? SafeFolder.write(before, to: environment.folders.root, name: Backup.shortcutsFile)
        } else if !undo.shortcutsExisted {
            try? SafeFolder.delete(Backup.shortcutsFile, in: environment.folders.root)
        }
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): (a as AnyObject).isEqual(b)
        default: false
        }
    }

    // MARK: Undo

    public func undoImport(_ done: ImportDone) async -> BackupImportResult {
        guard let entry = done.undo else { return .notStarted(ReviewPhrase(.importErrorUndoGone), nil) }
        let loaded: Result<ImportUndoRecord, UndoStop> = await run { [self] in
            if SettingsFormat.isReadOnly(settings) { return .failure(UndoStop(phrase: SettingsFormat.readOnlySentence)) }
            do { return .success(try automatic.undoRecord(entry.name)) }
            catch AutomaticBackups.Failure.newerSettings { return .failure(UndoStop(phrase: ReviewPhrase(.importRefusedNewerSettings))) }
            catch { return .failure(UndoStop(phrase: ReviewPhrase(.importErrorUndoGone))) }
        }
        let undo: ImportUndoRecord
        switch loaded {
        case .success(let record): undo = record
        case .failure(let stop): return .notStarted(stop.phrase, nil)
        }
        // On the main thread: the previous values of exactly those keys, in one write.
        let written: Int? = await MainActor.run { [self] in writeUndo(undo) }
        guard let changedSettings = written else { return .failed(ReviewPhrase(.importErrorNotWritten)) }
        return await run { [self] in
            var changed = changedSettings
            var shortcuts = false
            if let after = undo.shortcutsAfter {
                if shortcutsFile().bytes != after { changed += 1 }
                putBackShortcuts(undo)
                shortcuts = true
            }
            lock.lock(); let cancel = waitingRecipes.removeValue(forKey: entry.name); lock.unlock()
            let cancelled = cancel?() ?? 0
            automatic.dropUndo(entry.name)
            environment.notifySettingsChanged()
            return .undone(ImportUndone.make(restored: undo.keys.count, changedSince: changed, shortcuts: shortcuts, cancelledRecipes: cancelled))
        }
    }

    private struct UndoStop: Error { var phrase: ReviewPhrase }

    /// Writes back the previous raw values of the record's keys (removing a key that was absent), every other key as it
    /// is, in one `setPersistentDomain`, read back. Returns how many of those keys the user had changed since the import;
    /// nil when the write did not take (the settings were put back).
    @MainActor
    private func writeUndo(_ undo: ImportUndoRecord) -> Int? {
        own.withLock {
            let defaults = environment.defaults, domain = environment.domain
            let old = values
            var new = old
            var changed = 0
            for (key, change) in undo.keys {
                if !Self.same(old[key], change.after) { changed += 1 }
                new[key] = change.before
            }
            defaults.setPersistentDomain(new, forName: domain)
            let back = values
            guard undo.keys.keys.allSatisfy({ Self.same(back[$0], new[$0]) }) else {
                defaults.setPersistentDomain(old, forName: domain)
                return nil
            }
            return changed
        }
    }

    // MARK: Automatic backups

    public func automaticBackups() async -> [AutomaticBackups.Entry] {
        await run { [self] in automatic.list() }
    }

    public func openAutomaticBackup(_ entry: AutomaticBackups.Entry) async -> BackupOpenResult {
        await run { [self] in
            do {
                let (checked, data) = try automatic.checked(entry.name)
                return .review(BackupImport.make(checked, data: data, fileName: entry.name, current: values, approved: approvedHashes,
                                                 mode: .restoreAutomaticBackup))
            } catch AutomaticBackups.Failure.newerSettings {
                return .refused(ImportRefusal(code: "newer-settings", phrase: ReviewPhrase(.importRefusedNewerSettings)))
            } catch {
                return .refused(ImportRefusal(code: "not-a-backup", phrase: ReviewPhrase(.refusedGenericWhole, ["code": .file(.identifier("not-a-backup"))])))
            }
        }
    }
}

public extension BackupController {
    /// The app's hand-off: each recipe on the review sheet in turn ("1 of 3"); an approved one is added with
    /// `"from": "backup"`. The cancel (Undo Import) shows no further sheet, and an answer that comes after it adds
    /// nothing; it returns how many sheets were still unanswered.
    static func handOffToInbox(_ inbox: RecipeInbox, approvals: RecipeApprovals) -> RecipeHandOff {
        { recipes, source in
            let state = HandOffState()
            let task = Task {
                for (index, item) in recipes.enumerated() {
                    if state.isCancelled { return }
                    let answer = try? await inbox.review(.recipe(item.recipe), source: source, queue: (index + 1, recipes.count))
                    guard state.answer() else { return }
                    if answer == .approved { _ = try? approvals.approve(item.bytes, from: .backup) }
                }
            }
            return { let left = state.cancel(total: recipes.count); task.cancel(); return left }
        }
    }
}

/// Which sheets of a hand-off were answered, and whether it was cancelled.
final class HandOffState: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var answered = 0

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// One sheet answered; false when the hand-off was cancelled meanwhile (the answer then does nothing).
    func answer() -> Bool { lock.lock(); defer { lock.unlock() }; guard !cancelled else { return false }; answered += 1; return true }

    func cancel(total: Int) -> Int { lock.lock(); defer { lock.unlock() }; cancelled = true; return max(0, total - answered) }
}
