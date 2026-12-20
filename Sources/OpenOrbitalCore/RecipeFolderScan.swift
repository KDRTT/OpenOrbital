import Foundation

// What may arrive as a recipe file: `RecipeInbox` (RecipeInbox.swift) holds the rules the inbox and this scan share.

/// The scan of the Recipes folder against the approvals (docs/history/DESIGN-stage-B.md, section 4.2): a pure function from what
/// is in the two folders and the stored records to the state of every file and the recipes that may load. Tested
/// without a disk; `RecipeApprovals` feeds it what `SafeFolder` read.
///
/// What may load (the contract's "What makes an added recipe load", points 1 to 4 and 6; points 5, switched off, and 7,
/// clashes, are the registry's): the id has an approval; `Approved/<id>.openorbital-recipe` is a plain file whose SHA-256
/// equals the approval's; those bytes pass `RecipeValidator.read` (source `.user`) with the same id; it is not a device
/// recipe; and the Recipes folder holds a file with that id. Nothing in the Recipes folder ever loads by itself.
public enum RecipeFolderScan {
    /// The most recipe files read from the Recipes folder.
    public static let maxEntries = 500
    /// The largest file read.
    public static let maxBytes = RecipeValidator.maxBytes
    /// A file younger than this, or whose size changed since the last scan, is scanned again after this long.
    public static let settleTime: TimeInterval = 1
    /// How often a file is scanned again before it is read as it is.
    public static let maxSettleScans = 10

    /// True for a name the Recipes folder's scan reads: not hidden, with the recipe extension.
    public static func isRecipeName(_ name: String) -> Bool {
        !name.hasPrefix(".") && name.hasSuffix("." + RecipeValidator.fileExtension) && name.count > RecipeValidator.fileExtension.count + 1
    }

    /// The most approvals read from `recipes.approved` (by id); more are reported as one problem.
    public static let maxApprovals = 1000

    /// What one scan remembers for the next: for each file (by folder and name), what it looked like (size, date, inode),
    /// how often it settled, its hash and the id it last had; and the validator's verdict by hash. A file that looks the
    /// same as at the last scan is not read again. Bounded by the files still there.
    public struct Memory: Sendable, Equatable {
        struct Seen: Sendable, Equatable {
            var size: Int
            var modified: Date
            var statusChanged: Date
            var inode: UInt64
            var scans: Int
            var id: String?
            /// Its hash when it was read and settled (nil: read it again next time).
            var sha256: String?
        }
        var files: [String: Seen] = [:]
        var verdicts: [String: Verdict] = [:]
        public init() {}
    }

    enum Verdict: Sendable, Equatable {
        case recipe(ValidatedRecipe)
        case refused(code: String, sentence: String)
    }

    /// Which folder a file is in.
    public enum Place: Sendable { case recipes, approved }

    public struct Input: Sendable {
        /// The Recipes folder. Entries may come without bytes: `read` reads one when it is needed.
        public var folder: FolderListing
        /// By approved id: its entry in `Approved/` (absent when there is none), with or without bytes.
        public var approvedCopies: [String: FolderEntry]
        public var approvals: [String: RecipeApprovalRecord]
        /// How many approvals are stored (more than `approvals.count` when the reader capped them).
        public var approvalsStored: Int
        /// Names to use in a problem when the approved copy can't say (the tombstones).
        public var knownNames: [String: String]
        public var now: Date
        public var memory: Memory
        /// Reads one file with its bytes (nil when it is gone). The default returns the entry as given.
        public var read: @Sendable (Place, FolderEntry) -> FolderEntry?

        public init(folder: FolderListing, approvedCopies: [String: FolderEntry], approvals: [String: RecipeApprovalRecord],
                    approvalsStored: Int? = nil, knownNames: [String: String] = [:], now: Date, memory: Memory = Memory(),
                    read: @escaping @Sendable (Place, FolderEntry) -> FolderEntry? = { $1 }) {
            self.folder = folder; self.approvedCopies = approvedCopies; self.approvals = approvals
            self.approvalsStored = approvalsStored ?? approvals.count; self.knownNames = knownNames
            self.now = now; self.memory = memory; self.read = read
        }
    }

    /// The scan's verdict on everything it saw.
    public struct Result: Sendable {
        public enum FileState: Hashable, Sendable {
            /// Its hash is the approved one for its id.
            case installed
            /// It passes the validator and its id has no approval. Never loaded, drawn or run.
            case waitingNew
            /// It passes the validator, its id has an approval, its hash differs. The approved version keeps running.
            case waitingUpdate
            case unreadable
            /// Young or still changing: scanned again in `settleTime`.
            case settling
        }

        public struct File: Hashable, Sendable {
            public var name: String
            public var state: FileState
            /// The recipe's id and name as the file says them (file text: show only quoted), when it was read.
            public var id: String?
            public var recipeName: String?
            public var sha256: String?

            public init(name: String, state: FileState, id: String? = nil, recipeName: String? = nil, sha256: String? = nil) {
                self.name = name; self.state = state; self.id = id; self.recipeName = recipeName; self.sha256 = sha256
            }
        }

        /// Every recipe file read in the Recipes folder, by name.
        public var files: [File]
        /// The approved recipes that may load, in file-name order of `Approved/`.
        public var loadable: [ValidatedRecipe]
        /// Approved ids whose file is gone from the Recipes folder (the recipe stops), with the approved recipe.
        public var missing: [ValidatedRecipe]
        public var problems: [RecipeProblem]
        /// When to scan again (a file is settling), nil when nothing waits.
        public var scanAgainAfter: TimeInterval?
        /// What the next scan needs.
        public var memory: Memory

        public var waiting: [File] { files.filter { $0.state == .waitingNew || $0.state == .waitingUpdate } }
    }

    public static func scan(_ input: Input) -> Result {
        var memory = Memory()
        var verdicts = input.memory.verdicts
        var problems: [RecipeProblem] = []
        func verdict(_ bytes: Data, _ sha: String) -> Verdict {
            if let known = verdicts[sha] { return known }
            let found: Verdict
            do { found = .recipe(try RecipeValidator.read(bytes, source: .user)) }
            catch let error as RecipeError { found = .refused(code: error.code, sentence: error.description) }
            catch { found = .refused(code: RecipeProblem.UnreadableCode.cannotRead, sentence: RecipeInbox.cannotReadSentence) }
            verdicts[sha] = found
            return found
        }
        /// The hash of a plain file: remembered when it looks as it did at the last scan (and had settled), else read
        /// (one file at a time; its bytes are dropped at once). Nil when it can't be read, or changed while it was read.
        func hash(_ place: Place, _ entry: FolderEntry, key: String) -> String? {
            if let seen = input.memory.files[key], let sha = seen.sha256, seen.size == entry.size, seen.modified == entry.modified,
               seen.statusChanged == entry.statusChanged, seen.inode == entry.inode, verdicts[sha] != nil { return sha }
            guard let full = entry.bytes != nil ? entry : input.read(place, entry), let bytes = full.bytes,
                  full.inode == entry.inode, bytes.count <= maxBytes else { return nil }
            let sha = RecipeHash.sha256(bytes)
            _ = verdict(bytes, sha)
            return sha
        }

        // The approvals: at most `maxApprovals`, by id.
        let approvalIDs = input.approvals.keys.sorted().prefix(maxApprovals)
        let approvals = Dictionary(uniqueKeysWithValues: approvalIDs.map { ($0, input.approvals[$0]!) })
        if input.approvalsStored > approvals.count { problems.append(.tooManyApproved(count: input.approvalsStored)) }

        // The approved copies: what each approval would load.
        var approved: [String: ValidatedRecipe] = [:]
        for id in approvalIDs {
            guard let record = approvals[id], RecipeValidator.isRecipeID(id),
                  let entry = input.approvedCopies[id], entry.kind == .file, entry.size <= maxBytes else { continue }
            let key = "A/" + entry.name
            guard let sha = hash(.approved, entry, key: key) else { continue }
            memory.files[key] = .init(size: entry.size, modified: entry.modified, statusChanged: entry.statusChanged, inode: entry.inode, scans: 0, sha256: sha)
            guard sha == record.sha256, case .recipe(let recipe) = verdicts[sha], recipe.id == id,
                  RecipeInbox.acceptsDeviceRecipes || recipe.device == nil else { continue }
            approved[id] = recipe
        }

        // The Recipes folder.
        var files: [Result.File] = []
        if input.folder.count > maxEntries { problems.append(.tooMany(count: input.folder.count)) }
        var idsPresent = Set<String>()
        var settling = false
        var seenNames = Set<String>()
        for entry in input.folder.entries where seenNames.insert(entry.name).inserted {
            let key = "R/" + entry.name
            let before = input.memory.files[key]
            guard entry.kind == .file else {
                files.append(Result.File(name: entry.name, state: .unreadable))
                problems.append(.unreadable(file: entry.name, code: RecipeProblem.UnreadableCode.notAFile, sentence: RecipeInbox.notAFileSentence))
                continue
            }
            // A young file, or one whose size changed since the last scan, is looked at again (at most `maxSettleScans` times).
            let young = input.now.timeIntervalSince(entry.modified) < settleTime
            let grew = before.map { $0.size != entry.size } ?? false
            let scans = (young || grew) ? (before?.scans ?? 0) + 1 : 0
            let settles = scans > 0 && scans <= maxSettleScans
            let sha = entry.size <= maxBytes ? hash(.recipes, entry, key: key) : nil
            guard let sha else {
                memory.files[key] = .init(size: entry.size, modified: entry.modified, statusChanged: entry.statusChanged, inode: entry.inode, scans: scans, id: before?.id)
                if settles { settling = true; files.append(Result.File(name: entry.name, state: .settling)); continue }
                files.append(Result.File(name: entry.name, state: .unreadable))
                problems.append(entry.size > maxBytes
                    ? .unreadable(file: entry.name, code: "too-big", sentence: RecipeError.tooBig(bytes: entry.size).description)
                    : .unreadable(file: entry.name, code: RecipeProblem.UnreadableCode.cannotRead, sentence: RecipeInbox.cannotReadSentence))
                continue
            }
            let found = verdicts[sha]!
            var id: String?, recipeName: String?
            if case .recipe(let recipe) = found { id = recipe.id; recipeName = recipe.recipe.header.name }
            memory.files[key] = .init(size: entry.size, modified: entry.modified, statusChanged: entry.statusChanged, inode: entry.inode, scans: scans, id: id ?? before?.id,
                                      sha256: settles ? nil : sha)
            if settles {
                settling = true
                // Until it settles, the file counts for the id it has now, or had at the last scan.
                if let known = id ?? before?.id { idsPresent.insert(known) }
                files.append(Result.File(name: entry.name, state: .settling, id: id, recipeName: recipeName, sha256: sha))
                continue
            }
            switch found {
            case .refused(let code, let sentence):
                files.append(Result.File(name: entry.name, state: .unreadable, sha256: sha))
                problems.append(.unreadable(file: entry.name, code: code, sentence: sentence))
            case .recipe(let recipe):
                if recipe.device != nil && !RecipeInbox.acceptsDeviceRecipes {
                    files.append(Result.File(name: entry.name, state: .unreadable, id: recipe.id, recipeName: recipe.recipe.header.name, sha256: sha))
                    problems.append(.unreadable(file: entry.name, code: RecipeProblem.UnreadableCode.deviceRecipeLater,
                                                sentence: RecipeInbox.deviceRecipeSentence))
                    continue
                }
                if let mine = approved[recipe.id], mine.recipe.header.kind != recipe.recipe.header.kind {
                    files.append(Result.File(name: entry.name, state: .unreadable, id: recipe.id, recipeName: recipe.recipe.header.name, sha256: sha))
                    problems.append(.unreadable(file: entry.name, code: RecipeProblem.UnreadableCode.otherKind, sentence: RecipeInbox.otherKindSentence))
                    continue
                }
                idsPresent.insert(recipe.id)
                let state: Result.FileState
                if let record = approvals[recipe.id] { state = record.sha256 == sha ? .installed : .waitingUpdate }
                else { state = .waitingNew }
                files.append(Result.File(name: entry.name, state: state, id: recipe.id, recipeName: recipe.recipe.header.name, sha256: sha))
            }
        }

        // Every approval: loads, is missing, or its approved copy changed. In file-name order of `Approved/`.
        var loadable: [ValidatedRecipe] = [], missing: [ValidatedRecipe] = []
        let byFileName = approvalIDs.sorted { AppFolders.approvedName($0) < AppFolders.approvedName($1) }
        for id in byFileName {
            guard let recipe = approved[id] else {
                let name = files.first { $0.id == id && $0.recipeName != nil }?.recipeName ?? input.knownNames[id] ?? id
                problems.append(.approvedCopyChanged(id: id, name: name))
                continue
            }
            if idsPresent.contains(id) { loadable.append(recipe) }
            else { missing.append(recipe); problems.append(.missing(id: id, name: recipe.recipe.header.name)) }
        }

        // Keep the verdicts of what is still there only.
        let shas = Set(memory.files.values.compactMap(\.sha256) + files.compactMap(\.sha256))
        memory.verdicts = verdicts.filter { shas.contains($0.key) }
        return Result(files: files, loadable: loadable, missing: missing, problems: problems,
                      scanAgainAfter: settling ? settleTime : nil, memory: memory)
    }
}
