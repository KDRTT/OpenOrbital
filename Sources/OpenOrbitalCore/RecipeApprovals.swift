import Foundation

/// The approvals of added recipes (docs/history/PLAN-open-platform.md, "Stage B contract", "Approval"; docs/history/DESIGN-stage-B.md,
/// sections 1.3, 3.3, 3.4 and 4.2): approving copies the exact bytes into `Approved/` and records their SHA-256 under
/// `recipes.approved`; only such a copy, with a matching hash, ever loads. Removing leaves a tombstone. Only the app
/// writes; the pane reads (`read`, with nothing written).
///
/// What it protects against, and what not (for `SECURITY.md`): a program that can only write files into the Recipes
/// folder cannot make a recipe load, because what loads is chosen by `recipes.approved` in the app's preferences and read
/// from `Approved/`. A program running unsandboxed as the user can write both and forge an approval.
public final class RecipeApprovals: @unchecked Sendable {
    /// Why an automatic backup is made (step B11 makes it; a failed backup stops the change).
    public enum BackupReason: String, Sendable {
        case beforeUpdate = "update", beforeRemove = "remove"
    }

    public enum ApprovalError: Error, Equatable, CustomStringConvertible {
        /// The bytes fail the validator.
        case refused(RecipeError)
        /// A device recipe while `RecipeInbox.acceptsDeviceRecipes` is off.
        case deviceRecipe
        /// An approved id with another kind (ruling 7).
        case otherKind(id: String)
        /// The recipe is not added (or its approved copy is not what was approved).
        case notAdded(String)
        case approvedCopyChanged(String)
        /// The copy in the Recipes folder could not be written: the approval was rolled back.
        case cannotPlace(String)

        public var description: String {
            switch self {
            case .refused(let error): error.description
            case .deviceRecipe: RecipeInbox.deviceRecipeSentence
            case .otherKind: RecipeInbox.otherKindSentence
            case .notAdded(let id): tr("error.recipe.approvals.notAdded", "{id} is not an added recipe.", ["id": RecipeText.quote(id)])
            case .approvedCopyChanged(let id):
                tr("error.recipe.approvals.approvedCopyChanged", "The approved copy of {id} changed outside Open Orbital.", ["id": RecipeText.quote(id)])
            case .cannotPlace(let id):
                tr("error.recipe.approvals.cannotPlace", "Open Orbital can't put {id} into the Recipes folder; nothing was added.", ["id": RecipeText.quote(id)])
            }
        }
    }

    public let folders: AppFolders
    public let settings: AppSettings
    /// The registry the added recipes load into (nil: only the files and the settings change).
    public let registry: RecipeRegistry?
    private let now: @Sendable () -> Date
    /// Moves a file to the Trash (tests: somewhere else).
    private let trash: @Sendable (URL) throws -> Void
    /// Makes an automatic backup before an update or a remove; throwing stops the change.
    private let backup: (@Sendable (BackupReason, String) throws -> Void)?
    /// One lock for every read and change (review F5): a scan and the change it applies are one step, so a watcher's
    /// load can never apply what it read before a remove. Recursive: `approve` and `putBack` end with `load`.
    private let lock = NSRecursiveLock()
    private var memory = RecipeFolderScan.Memory()
    /// Tests: runs inside `load` between the scan and applying it.
    var afterScanForTests: (@Sendable () -> Void)?

    /// The names the app gives an added recipe's file in the Recipes folder: `<id>.openorbital-recipe`, or
    /// `<id> 2.openorbital-recipe` up to 9 when that name holds another file.
    static func fileNames(_ id: String) -> [String] {
        [AppFolders.approvedName(id)] + (2...9).map { "\(id) \($0).\(RecipeValidator.fileExtension)" }
    }

    public init(folders: AppFolders, settings: AppSettings, registry: RecipeRegistry? = nil,
                now: @escaping @Sendable () -> Date = { Date() },
                trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                backup: (@Sendable (BackupReason, String) throws -> Void)? = nil) {
        self.folders = folders; self.settings = settings; self.registry = registry
        self.now = now; self.trash = trash; self.backup = backup
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    // MARK: Reading

    /// Scans both folders against the stored approvals (at most `RecipeFolderScan.maxApprovals`). Writes nothing. Files
    /// are read one at a time, and only when they changed since the last scan. When the Recipes folder holds more than
    /// the cap, every approved recipe's file is still looked up by the names the app gives it (review F3). A file that is
    /// still being written makes `scanAgainAfter` non-nil: scan again then.
    public func scan() -> RecipeFolderScan.Result {
        locked {
            let (approvals, stored) = settings.recipesApproved(limit: RecipeFolderScan.maxApprovals)
            let recipesURL = folders.recipes, approvedURL = folders.approved
            var folder = SafeFolder.list(recipesURL, cap: RecipeFolderScan.maxEntries, limit: RecipeFolderScan.maxBytes, read: false,
                                         include: RecipeFolderScan.isRecipeName)
            if folder.count > RecipeFolderScan.maxEntries {
                var listed = Set(folder.entries.map(\.name))
                let remembered = memory.files.compactMap { key, seen -> (String, String)? in
                    guard key.hasPrefix("R/"), let id = seen.id else { return nil }
                    return (id, String(key.dropFirst(2)))
                }
                for id in approvals.keys.sorted() where RecipeValidator.isRecipeID(id) {
                    let names = Self.fileNames(id) + remembered.filter { $0.0 == id }.map(\.1)
                    for name in names where !listed.contains(name) && RecipeFolderScan.isRecipeName(name) {
                        if let entry = SafeFolder.entry(recipesURL, name: name, limit: RecipeFolderScan.maxBytes, read: false) {
                            folder.entries.append(entry)
                            listed.insert(name)
                        }
                    }
                }
            }
            var copies: [String: FolderEntry] = [:]
            for id in approvals.keys where RecipeValidator.isRecipeID(id) {
                copies[id] = SafeFolder.entry(approvedURL, name: AppFolders.approvedName(id), limit: RecipeFolderScan.maxBytes, read: false)
            }
            let result = RecipeFolderScan.scan(.init(
                folder: folder, approvedCopies: copies, approvals: approvals, approvalsStored: stored,
                knownNames: settings.recipesRemoved.mapValues(\.name), now: now(), memory: memory,
                read: { place, entry in
                    SafeFolder.entry(place == .recipes ? recipesURL : approvedURL, name: entry.name, limit: RecipeFolderScan.maxBytes)
                }))
            memory = result.memory
            return result
        }
    }

    /// The added recipes as the registry takes them, read only (the pane's loader): what may load, the tombstones (with
    /// one for each recipe whose file is missing), and the problems.
    public func read() -> UserRecipes {
        locked {
            let result = scan()
            var removed = settings.recipesRemoved
            for recipe in result.missing where removed[recipe.id] == nil { removed[recipe.id] = Self.tombstone(recipe, date: now()) }
            return UserRecipes(recipes: result.loadable, removed: RemovedRecipeRecord.trimmed(removed), problems: result.problems)
        }
    }

    /// The app's load: reads, applies to the registry in one change, and keeps the tombstones (written for missing and
    /// set-aside recipes, deleted for recipes that load again). Returns the scan (for its waiting files and its
    /// `scanAgainAfter`) and the problems.
    @discardableResult
    public func load() -> (scan: RecipeFolderScan.Result, problems: [RecipeProblem]) {
        locked {
            let result = scan()
            afterScanForTests?()
            let old = settings.recipesRemoved
            var removed = old
            let date = now()
            for recipe in result.missing where removed[recipe.id] == nil { removed[recipe.id] = Self.tombstone(recipe, date: date) }
            for recipe in result.loadable { removed[recipe.id] = nil }
            var problems = result.problems
            if let registry {
                problems = registry.setUserRecipes(result.loadable, removed: RemovedRecipeRecord.trimmed(removed), problems: result.problems)
                // A recipe set aside keeps (or gets) its tombstone; the registry knows it as set aside meanwhile.
                for recipe in registry.setAsideRecipes { removed[recipe.id] = old[recipe.id] ?? Self.tombstone(recipe, date: date) }
            }
            if removed != old { settings.recipesRemoved = removed }
            return (result, problems)
        }
    }

    /// A recipe's tombstone (ruling 9: kind, module or prefix, date); nil for a kind that has none (no key or icon names
    /// a device recipe or a language file).
    public static func tombstone(_ recipe: ValidatedRecipe, date: Date) -> RemovedRecipeRecord? {
        let name = String(recipe.recipe.header.name.prefix(80))
        if let app = recipe.app { return RemovedRecipeRecord(name: name, module: app.module, date: date) }
        if let set = recipe.iconSet { return RemovedRecipeRecord(name: name, prefix: set.prefix, date: date) }
        return nil
    }

    // MARK: Approving

    /// Approves these exact bytes (the user clicked Add Recipe or Update on the review sheet), in the contract's order:
    /// `Approved/<id>…`; `recipes.approved[<id>]`; the copy in the Recipes folder (the waiting file `fileName`, when it
    /// holds these bytes, is renamed to `<id>.openorbital-recipe`); the registry. An update makes an automatic backup
    /// first. All or nothing (review F4): when the copy in the Recipes folder can't be made, the approved copy and the
    /// approval go back to what they were and nothing loads.
    @discardableResult
    public func approve(_ data: Data, from source: RecipeApprovalRecord.Source, fileName: String? = nil) throws -> ValidatedRecipe {
        try locked {
            let recipe: ValidatedRecipe
            do { recipe = try RecipeValidator.read(data, source: .user) } catch let error as RecipeError { throw ApprovalError.refused(error) }
            if recipe.device != nil && !RecipeInbox.acceptsDeviceRecipes { throw ApprovalError.deviceRecipe }
            let id = recipe.id
            let sha = RecipeHash.sha256(data)
            var approvals = settings.recipesApproved
            let previous = approvals[id]
            var previousBytes: Data?
            if let previous {
                if let old = approvedRecipe(id), old.recipe.header.kind != recipe.recipe.header.kind { throw ApprovalError.otherKind(id: id) }
                if previous.sha256 != sha { try backup?(.beforeUpdate, id) }
                previousBytes = SafeFolder.entry(folders.approved, name: AppFolders.approvedName(id), limit: RecipeFolderScan.maxBytes)?.bytes
            }
            try folders.make(.approved)
            try SafeFolder.write(data, to: folders.approved, name: AppFolders.approvedName(id))
            approvals[id] = RecipeApprovalRecord(sha256: sha, date: now(), from: source)
            settings.recipesApproved = approvals
            do {
                try placeInFolder(data, id: id, sha: sha, preferred: fileName, replacing: previous?.sha256)
            } catch {
                // Roll back: the approved copy and the approval as they were.
                if let previousBytes { try? SafeFolder.write(previousBytes, to: folders.approved, name: AppFolders.approvedName(id)) }
                else { try? SafeFolder.delete(AppFolders.approvedName(id), in: folders.approved) }
                var restored = settings.recipesApproved
                restored[id] = previous
                settings.recipesApproved = restored
                throw ApprovalError.cannotPlace(id)
            }
            var removed = settings.recipesRemoved
            if removed.removeValue(forKey: id) != nil { settings.recipesRemoved = removed }
            load()
            return recipe
        }
    }

    /// Puts the bytes into the Recipes folder (review F3: every name is looked up directly, never in a capped list, and a
    /// file with other bytes is never overwritten):
    /// - a file at one of the recipe's names with these bytes already: nothing to do;
    /// - the file at `<id>.openorbital-recipe` holds `replacing` (the version this update replaces): it goes to the Trash;
    /// - the waiting file `preferred` holds these bytes: renamed to `<id>.openorbital-recipe` when that name is free;
    /// - else the bytes are written to the first free name of `fileNames(id)`. None free: an error.
    private func placeInFolder(_ data: Data, id: String, sha: String, preferred: String?, replacing: String?) throws {
        try folders.make(.recipes)
        let folder = folders.recipes
        func look(_ name: String) -> FolderEntry? { SafeFolder.entry(folder, name: name, limit: RecipeFolderScan.maxBytes) }
        func holds(_ entry: FolderEntry?, _ hash: String?) -> Bool {
            guard let entry, let hash, entry.kind == .file, let bytes = entry.bytes else { return false }
            return RecipeHash.sha256(bytes) == hash
        }
        let names = Self.fileNames(id)
        if names.contains(where: { holds(look($0), sha) }) { return }
        let name = names[0]
        var target = look(name)
        if target != nil, replacing != sha, holds(target, replacing) {
            try trash(folder.appendingPathComponent(name))
            target = look(name)
        }
        if let preferred, preferred != name, RecipeFolderScan.isRecipeName(preferred), holds(look(preferred), sha), target == nil {
            try SafeFolder.rename(preferred, to: name, in: folder, exclusive: true)
            return
        }
        for candidate in names where look(candidate) == nil {
            try SafeFolder.write(data, to: folder, name: candidate, exclusive: true)
            return
        }
        throw ApprovalError.cannotPlace(id)
    }

    /// The approved recipe of this id, when its copy is what was approved.
    public func approvedRecipe(_ id: String) -> ValidatedRecipe? {
        guard RecipeValidator.isRecipeID(id), let record = settings.recipesApproved[id],
              let entry = SafeFolder.entry(folders.approved, name: AppFolders.approvedName(id), limit: RecipeFolderScan.maxBytes),
              entry.kind == .file, let bytes = entry.bytes, RecipeHash.sha256(bytes) == record.sha256,
              let recipe = try? RecipeValidator.read(bytes, source: .user), recipe.id == id else { return nil }
        return recipe
    }

    // MARK: Removing, putting back

    /// Removes an added recipe, in the contract's order: an automatic backup; the registry drops it (one notice, with
    /// its tombstone, so its keys name it at once); its files in the Recipes folder with the approved bytes go to the
    /// Trash; `Approved/<id>…` is deleted; its approval is deleted; the tombstone is kept; its id leaves `recipes.off`.
    /// A file with its id and other bytes (a waiting update) stays and waits as a new recipe.
    public func remove(id: String) throws {
        try locked {
            guard RecipeValidator.isRecipeID(id), let record = settings.recipesApproved[id] else {
                throw ApprovalError.notAdded(id)
            }
            try backup?(.beforeRemove, id)
            let recipe = approvedRecipe(id) ?? registry?.recipe(id: id)
            var removed = settings.recipesRemoved
            // The tombstone comes from the recipe itself; with neither a good approved copy nor a loaded recipe, the one
            // kept already (if any) stays: a module is never guessed.
            if let recipe, let tombstone = Self.tombstone(recipe, date: now()) { removed[id] = tombstone }
            removed = RemovedRecipeRecord.trimmed(removed)
            if let registry {
                let input = registry.userInput
                registry.setUserRecipes(input.recipes.filter { $0.id != id }, removed: removed,
                                        problems: input.problems.filter { $0.recipeID != id }, off: registry.switchedOff.subtracting([id]))
            }
            let files = scan().files.filter { $0.id == id && $0.sha256 == record.sha256 }.map(\.name)
            for name in files { try trash(folders.recipes.appendingPathComponent(name)) }
            try SafeFolder.delete(AppFolders.approvedName(id), in: folders.approved)
            var approvals = settings.recipesApproved
            approvals[id] = nil
            settings.recipesApproved = approvals
            settings.recipesRemoved = removed
            settings.recipesOff = settings.recipesOff.subtracting([id])
        }
    }

    /// Put Back (problem `missing`): copies the approved bytes into the Recipes folder again (never over a file with other
    /// bytes), and the recipe loads.
    public func putBack(id: String) throws {
        try locked {
            guard let record = settings.recipesApproved[id] else { throw ApprovalError.notAdded(id) }
            guard approvedRecipe(id) != nil,
                  let bytes = SafeFolder.entry(folders.approved, name: AppFolders.approvedName(id), limit: RecipeFolderScan.maxBytes)?.bytes,
                  RecipeHash.sha256(bytes) == record.sha256 else { throw ApprovalError.approvedCopyChanged(id) }
            try placeInFolder(bytes, id: id, sha: record.sha256, preferred: nil, replacing: nil)
            load()
        }
    }
}
