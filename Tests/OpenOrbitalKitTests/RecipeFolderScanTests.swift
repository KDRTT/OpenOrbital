import Testing
import Foundation
@testable import OpenOrbitalCore

/// Step B3: the scan of the Recipes folder against the approvals, as a pure function (no disk), and the safe folder
/// reader on a temporary folder.
enum ScanFixture {
    static let robotArm = RecipeModuleFixture.file("Tests/Fixtures/recipes/app-1-robotarm.openorbital-recipe")
    static let robotArmID = "com.example.robotarm-recipe"
    /// The robot arm with one label changed: other bytes, same id.
    static var robotArmChanged: Data { Data(String(decoding: robotArm, as: UTF8.self).replacingOccurrences(of: "\"Grip\"", with: "\"Grab\"").utf8) }
    static let sixKeys = RecipeModuleFixture.file("Tests/Fixtures/recipes/device-1-sixkeys.openorbital-recipe")

    static func appJSON(id: String, app: String, module: String, name: String? = nil, commands: [[String: Any]]? = nil) -> Data {
        let object: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": id,
                                     "name": name ?? module.capitalized, "app": app, "module": module,
                                     "commands": commands ?? [["id": "\(module).go", "label": "Go", "symbol": "play", "run": "media:playPause"]]]
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static let now = Date(timeIntervalSince1970: 1_000_000)
    static let old = Date(timeIntervalSince1970: 1_000)

    static func record(_ data: Data) -> RecipeApprovalRecord {
        RecipeApprovalRecord(sha256: RecipeHash.sha256(data), date: old, from: .file)
    }

    static func scan(folder: [FolderEntry], approved: [String: Data] = [:], approvals: [String: RecipeApprovalRecord]? = nil,
                     now: Date = now, memory: RecipeFolderScan.Memory = .init(), count: Int? = nil) -> RecipeFolderScan.Result {
        let copies = approved.mapValues { FolderEntry.file("x", $0, modified: old) }
        return RecipeFolderScan.scan(.init(folder: FolderListing(entries: folder, count: count), approvedCopies: copies,
                                           approvals: approvals ?? approved.mapValues(record), now: now, memory: memory))
    }

    static func file(_ name: String, _ data: Data, modified: Date = old) -> FolderEntry { .file(name, data, modified: modified) }
}

struct RecipeFolderScanTests {
    typealias F = ScanFixture

    @Test func aFileThatWasNeverApprovedNeverLoads() {
        let result = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)])
        #expect(result.loadable.isEmpty && result.problems.isEmpty)
        #expect(result.files.map(\.state) == [.waitingNew] && result.waiting.first?.id == F.robotArmID)
        #expect(result.waiting.first?.recipeName == "Robot Arm")
        // Bytes in `Approved/` without an approval do nothing either.
        let copies = [F.robotArmID: FolderEntry.file("x", F.robotArm)]
        let forged = RecipeFolderScan.scan(.init(folder: FolderListing(entries: [F.file("a.openorbital-recipe", F.robotArm)]),
                                                 approvedCopies: copies, approvals: [:], now: F.now))
        #expect(forged.loadable.isEmpty && forged.files.map(\.state) == [.waitingNew])
    }

    @Test func anApprovedFileLoadsFromItsApprovedCopy() {
        let result = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: F.robotArm])
        #expect(result.loadable.map(\.id) == [F.robotArmID] && result.problems.isEmpty)
        #expect(result.files.map(\.state) == [.installed] && result.waiting.isEmpty && result.scanAgainAfter == nil)
        #expect(result.loadable.first?.source == .user)
    }

    @Test func changedBytesInTheApprovedStoreDoNotLoad() {
        // The approval is for the robot arm; `Approved/` holds other bytes (a writer changed it).
        let result = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: F.robotArmChanged],
                            approvals: [F.robotArmID: F.record(F.robotArm)])
        #expect(result.loadable.isEmpty)
        #expect(result.problems == [.approvedCopyChanged(id: F.robotArmID, name: "Robot Arm")])
        #expect(result.problems.first?.code == "approved-copy-changed")
        // A copy that fails the validator, has another id inside, or is a device recipe: the same.
        let other = F.appJSON(id: "com.example.other", app: "com.example.o", module: "other")
        for bytes in [Data("{".utf8), other, F.sixKeys] {
            let bad = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: bytes],
                             approvals: [F.robotArmID: F.record(bytes)])
            #expect(bad.loadable.isEmpty && bad.problems.map(\.code) == ["approved-copy-changed"])
        }
    }

    @Test func aChangedFileForAnApprovedIDWaitsAndTheApprovedCopyKeepsLoading() {
        let result = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArmChanged)], approved: [F.robotArmID: F.robotArm])
        #expect(result.loadable.map(\.id) == [F.robotArmID])
        #expect(result.loadable.first?.app?.commands.contains { $0.label == "Grip" } == true)    // the approved bytes
        #expect(result.files.map(\.state) == [.waitingUpdate] && result.problems.isEmpty)
    }

    @Test func aRenameChangesNothing() {
        let before = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: F.robotArm])
        let after = F.scan(folder: [F.file("my arm.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: F.robotArm],
                           memory: before.memory)
        #expect(after.loadable == before.loadable && after.problems.isEmpty && after.files.map(\.state) == [.installed])
    }

    @Test func twoFilesWithOneIDTheApprovedOneIsInstalledTheOtherWaits() {
        let result = F.scan(folder: [F.file("a.openorbital-recipe", F.robotArmChanged), F.file("b.openorbital-recipe", F.robotArm)],
                            approved: [F.robotArmID: F.robotArm])
        #expect(result.files.map(\.state) == [.waitingUpdate, .installed])
        #expect(result.loadable.map(\.id) == [F.robotArmID] && result.problems.isEmpty)
        // Neither approved: both wait, nothing loads.
        let none = F.scan(folder: [F.file("a.openorbital-recipe", F.robotArmChanged), F.file("b.openorbital-recipe", F.robotArm)])
        #expect(none.files.map(\.state) == [.waitingNew, .waitingNew] && none.loadable.isEmpty)
    }

    @Test func aHalfWrittenFileIsReadAgainOnTheNextScan() {
        let half = Data(F.robotArm.prefix(100))
        // Old enough: read as it is, unreadable now.
        let first = F.scan(folder: [F.file("robot.openorbital-recipe", half)])
        #expect(first.files.map(\.state) == [.unreadable] && first.problems.map(\.code) == ["unreadable"])
        // Valid on the next scan (its size changed: it settles one more second first).
        let second = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], memory: first.memory)
        #expect(second.files.map(\.state) == [.settling] && second.scanAgainAfter == 1 && second.problems.isEmpty)
        let third = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], memory: second.memory)
        #expect(third.files.map(\.state) == [.waitingNew] && third.problems.isEmpty && third.scanAgainAfter == nil)
    }

    @Test func aYoungFileSettlesAtMostTenScansThenIsReadAsItIs() {
        let half = Data(F.robotArm.prefix(100))
        var memory = RecipeFolderScan.Memory()
        for scan in 1...RecipeFolderScan.maxSettleScans {
            let result = F.scan(folder: [F.file("r.openorbital-recipe", half, modified: F.now)], memory: memory)
            #expect(result.files.map(\.state) == [.settling] && result.problems.isEmpty && result.scanAgainAfter == 1, "scan \(scan)")
            memory = result.memory
        }
        let last = F.scan(folder: [F.file("r.openorbital-recipe", half, modified: F.now)], memory: memory)
        #expect(last.files.map(\.state) == [.unreadable] && last.scanAgainAfter == nil)
    }

    /// While an approved recipe's file is rewritten in place it is not taken for missing.
    @Test func anApprovedFileBeingRewrittenIsNotMissing() {
        let first = F.scan(folder: [F.file("robot.openorbital-recipe", F.robotArm)], approved: [F.robotArmID: F.robotArm])
        let during = F.scan(folder: [F.file("robot.openorbital-recipe", Data(F.robotArm.prefix(10)), modified: F.now)],
                            approved: [F.robotArmID: F.robotArm], memory: first.memory)
        #expect(during.loadable.map(\.id) == [F.robotArmID] && during.missing.isEmpty && during.files.map(\.state) == [.settling])
    }

    @Test func aFileOverTheLimitIsUnreadable() {
        let big = FolderEntry(name: "big.openorbital-recipe", kind: .file, size: RecipeFolderScan.maxBytes + 1, modified: F.old, bytes: nil)
        let result = F.scan(folder: [big])
        #expect(result.files.map(\.state) == [.unreadable])
        guard case .unreadable(let file, let code, let sentence) = result.problems.first else { Issue.record("no problem"); return }
        #expect(file == "big.openorbital-recipe" && code == "too-big" && sentence.contains("2 MB"))
    }

    @Test func linksFoldersAndDeviceFilesAreRefused() {
        let entries = [FolderEntry(name: "a.openorbital-recipe", kind: .link, size: 10, modified: F.old, bytes: nil),
                       FolderEntry(name: "b.openorbital-recipe", kind: .folder, size: 0, modified: F.old, bytes: nil),
                       FolderEntry(name: "c.openorbital-recipe", kind: .other, size: 0, modified: F.old, bytes: nil)]
        let result = F.scan(folder: entries)
        #expect(result.files.map(\.state) == [.unreadable, .unreadable, .unreadable])
        #expect(result.problems.allSatisfy { if case .unreadable(_, let code, _) = $0 { code == "not-a-file" } else { false } })
        // In `Approved/`: the approved copy is a link (or a folder): not loaded.
        for kind in [FolderEntry.Kind.link, .folder, .other] {
            let copy = FolderEntry(name: "x", kind: kind, size: F.robotArm.count, modified: F.old, bytes: nil)
            let approved = RecipeFolderScan.scan(.init(folder: FolderListing(entries: [F.file("r.openorbital-recipe", F.robotArm)]),
                                                       approvedCopies: [F.robotArmID: copy],
                                                       approvals: [F.robotArmID: F.record(F.robotArm)], now: F.now))
            #expect(approved.loadable.isEmpty && approved.problems.map(\.code) == ["approved-copy-changed"])
        }
    }

    @Test func aFileThatIsNotARecipeIsUnreadableWithTheValidatorsCode() {
        let result = F.scan(folder: [F.file("a.openorbital-recipe", Data("not json".utf8)),
                                     F.file("b.openorbital-recipe", Data(#"{"format":"other"}"#.utf8))])
        #expect(result.files.map(\.state) == [.unreadable, .unreadable])
        #expect(result.problems.map { if case .unreadable(_, let code, _) = $0 { code } else { "" } } == ["not-json", "not-a-recipe"])
        // The problem's text quotes the file name cut and cleaned.
        let long = String(repeating: "x", count: 60) + "\u{202E}.openorbital-recipe"
        let named = F.scan(folder: [F.file(long, Data("{".utf8))])
        #expect(!named.problems[0].description.contains("\u{202E}") && named.problems[0].description.contains("…"))
    }

    /// Since stage D a device recipe from a file waits for its review like any other, and loads once approved.
    @Test func aDeviceRecipeWaitsAndLoadsLikeAnyOther() throws {
        let id = try RecipeValidator.read(F.sixKeys, source: .user).id
        let waiting = F.scan(folder: [F.file("keys.openorbital-recipe", F.sixKeys)])
        #expect(waiting.files.map(\.state) == [.waitingNew] && waiting.loadable.isEmpty && waiting.problems.isEmpty)
        let approved = F.scan(folder: [F.file("keys.openorbital-recipe", F.sixKeys)], approved: [id: F.sixKeys])
        #expect(approved.files.map(\.state) == [.installed] && approved.loadable.map(\.id) == [id])
    }

    @Test func anApprovalWithoutAFile() {
        // No file in the Recipes folder: missing, the recipe stops.
        let missing = F.scan(folder: [], approved: [F.robotArmID: F.robotArm])
        #expect(missing.loadable.isEmpty && missing.missing.map(\.id) == [F.robotArmID])
        #expect(missing.problems == [.missing(id: F.robotArmID, name: "Robot Arm")])
        // A file with its id but other bytes is not missing (the approved copy runs, the file waits).
        let update = F.scan(folder: [F.file("r.openorbital-recipe", F.robotArmChanged)], approved: [F.robotArmID: F.robotArm])
        #expect(update.missing.isEmpty && update.loadable.count == 1)
        // No approved copy: the approved copy changed (gone); the name comes from the folder's file, else the tombstone.
        let gone = F.scan(folder: [F.file("r.openorbital-recipe", F.robotArm)], approvals: [F.robotArmID: F.record(F.robotArm)])
        #expect(gone.loadable.isEmpty && gone.problems == [.approvedCopyChanged(id: F.robotArmID, name: "Robot Arm")])
        let nothing = RecipeFolderScan.scan(.init(folder: FolderListing(entries: []), approvedCopies: [:],
                                                  approvals: [F.robotArmID: F.record(F.robotArm)],
                                                  knownNames: [F.robotArmID: "My Arm"], now: F.now))
        #expect(nothing.problems == [.approvedCopyChanged(id: F.robotArmID, name: "My Arm")])
        // An approval whose id is not a recipe id (a forged record: "../x") is never used as a path.
        let forged = F.scan(folder: [], approved: [:], approvals: ["../x": F.record(F.robotArm)])
        #expect(forged.loadable.isEmpty && forged.problems.map(\.code) == ["approved-copy-changed"])
    }

    @Test func moreThanTheLimitOfFiles() {
        let result = F.scan(folder: [F.file("a.openorbital-recipe", F.robotArm)], count: 501)
        #expect(result.problems.first == .tooMany(count: 501))
        #expect(RecipeProblem.tooMany(count: 501).description.contains("first 500"))
    }

    @Test func approvedRecipesLoadInFileNameOrder() {
        let a = F.appJSON(id: "a.b", app: "com.example.ab", module: "ab")
        let b = F.appJSON(id: "a", app: "com.example.a", module: "aa")
        let result = F.scan(folder: [F.file("1.openorbital-recipe", a), F.file("2.openorbital-recipe", b)], approved: ["a.b": a, "a": b])
        // "a.b.openorbital-recipe" sorts before "a.openorbital-recipe".
        #expect(result.loadable.map(\.id) == ["a.b", "a"])
    }

    @Test func theScanNamesTheFilesItReads() {
        #expect(RecipeFolderScan.isRecipeName("x.openorbital-recipe"))
        #expect(!RecipeFolderScan.isRecipeName(".x.openorbital-recipe") && !RecipeFolderScan.isRecipeName("x.json"))
        #expect(!RecipeFolderScan.isRecipeName(".openorbital-recipe") && !RecipeFolderScan.isRecipeName("x.openorbital-recipe.part"))
    }
}

/// The safe reader and the folders, on a temporary folder (never the real Application Support folder).
struct SafeFolderTests {
    static func temporary() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oo-folders-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func theFoldersAreMadeUserOnlyAndNeverInsideAnApp() throws {
        let root = Self.temporary().appendingPathComponent("OpenOrbital")
        let folders = try AppFolders(root: root)
        for folder in AppFolders.Folder.allCases {
            let url = try folders.make(folder)
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            #expect(mode == 0o700, "\(folder)")
        }
        #expect(folders.recipes.lastPathComponent == "Recipes" && folders.approved.lastPathComponent == "Approved")
        #expect(folders.backups.lastPathComponent == "Backups")
        #expect(throws: AppFolders.FolderError.self) { try AppFolders(root: URL(fileURLWithPath: "/Applications/OpenOrbital.app/Contents/x")) }
        // A link in a folder's place is refused, never followed.
        let other = try AppFolders(root: Self.temporary())
        try FileManager.default.createSymbolicLink(at: other.approved, withDestinationURL: Self.temporary())
        #expect(throws: AppFolders.FolderError.notAFolder(other.approved.path)) { try other.make(.approved) }
        // A wider folder is made user-only.
        let wide = try AppFolders(root: Self.temporary())
        try FileManager.default.createDirectory(at: wide.recipes, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try wide.make(.recipes)
        #expect(try FileManager.default.attributesOfItem(atPath: wide.recipes.path)[.posixPermissions] as? Int == 0o700)
        #expect(try AppFolders.standard().root.path.hasSuffix("Library/Application Support/OpenOrbital"))
    }

    @Test func linksFoldersAndPipesAreNeverFollowedOrOpened() throws {
        let folder = Self.temporary()
        let outside = Self.temporary().appendingPathComponent("real.openorbital-recipe")
        try ScanFixture.robotArm.write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.openorbital-recipe"), withDestinationURL: outside)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("dir.openorbital-recipe"), withIntermediateDirectories: false)
        #expect(mkfifo(folder.appendingPathComponent("pipe.openorbital-recipe").path, 0o600) == 0)
        try ScanFixture.robotArm.write(to: folder.appendingPathComponent("plain.openorbital-recipe"))
        try Data("x".utf8).write(to: folder.appendingPathComponent(".hidden.openorbital-recipe"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("other.json"))
        let listing = SafeFolder.list(folder, cap: 500, limit: RecipeFolderScan.maxBytes, include: RecipeFolderScan.isRecipeName)
        #expect(listing.entries.map(\.name) == ["dir.openorbital-recipe", "link.openorbital-recipe", "pipe.openorbital-recipe", "plain.openorbital-recipe"])
        #expect(listing.entries.map(\.kind) == [.folder, .link, .other, .file])
        #expect(listing.entries.map { $0.bytes != nil } == [false, false, false, true])
        #expect(listing.entries[3].bytes == ScanFixture.robotArm)
        // The folder itself as a link: not read.
        let linked = Self.temporary().appendingPathComponent("Recipes")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: folder)
        #expect(SafeFolder.list(linked, cap: 500, limit: 100, include: { _ in true }).exists == false)
        #expect(SafeFolder.entry(linked, name: "plain.openorbital-recipe", limit: RecipeFolderScan.maxBytes) == nil)
        #expect(SafeFolder.entry(folder, name: "link.openorbital-recipe", limit: 1_000_000)?.kind == .link)
        #expect(SafeFolder.entry(folder, name: "../x", limit: 1) == nil)
    }

    @Test func aFileOverTheLimitIsNotReadIntoMemory() throws {
        let folder = Self.temporary()
        let url = folder.appendingPathComponent("big.openorbital-recipe")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(RecipeFolderScan.maxBytes + 1))     // sparse: 2 MB + 1 byte
        try handle.close()
        let entry = try #require(SafeFolder.entry(folder, name: "big.openorbital-recipe", limit: RecipeFolderScan.maxBytes))
        #expect(entry.kind == .file && entry.bytes == nil && entry.size == RecipeFolderScan.maxBytes + 1)
        // Reading stops one byte past the limit, whatever the file's length.
        let file = open(url.path, O_RDONLY)
        defer { close(file) }
        #expect(SafeFolder.read(file, limit: 1000)?.count == 1001)
    }

    @Test func onlyTheFirst500NamesAreRead() throws {
        let folder = Self.temporary()
        for i in 0..<501 { try Data("{}".utf8).write(to: folder.appendingPathComponent(String(format: "%04d.openorbital-recipe", i))) }
        let listing = SafeFolder.list(folder, cap: RecipeFolderScan.maxEntries, limit: 100, include: RecipeFolderScan.isRecipeName)
        #expect(listing.count == 501 && listing.entries.count == 500 && listing.entries.last?.name == "0499.openorbital-recipe")
        let result = RecipeFolderScan.scan(.init(folder: listing, approvedCopies: [:], approvals: [:], now: Date()))
        #expect(result.problems.first == .tooMany(count: 501))
    }

    @Test func writingGoesThroughAHiddenPartFileAndNeverThroughALink() throws {
        let folder = Self.temporary()
        let target = Self.temporary().appendingPathComponent("victim")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(".a.openorbital-recipe.part"), withDestinationURL: target)
        try SafeFolder.write(Data("new".utf8), to: folder, name: "a.openorbital-recipe")
        #expect(try Data(contentsOf: target) == Data("keep".utf8))
        #expect(try Data(contentsOf: folder.appendingPathComponent("a.openorbital-recipe")) == Data("new".utf8))
        // The link at the old fixed temporary name is left alone; no temporary file of this write is left.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [".a.openorbital-recipe.part", "a.openorbital-recipe"])
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("a.openorbital-recipe").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(throws: (any Error).self) { try SafeFolder.write(Data(), to: folder, name: "../escape") }
    }

    @Test func theHashIsLowerCaseHex() {
        #expect(RecipeHash.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
