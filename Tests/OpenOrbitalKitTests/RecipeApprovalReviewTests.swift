import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// The review of B3/B4 (findings F1 to F6), each from the reviewer's steps.
struct RecipeApprovalReviewTests {
    typealias F = ScanFixture
    static let approvedName = RecipeApprovalTests.approvedName
    static let claudeApp = "com.anthropic.claudefordesktop"

    // MARK: F1: a module named like a block kind of no recipe

    @Test func reservedModuleNamesAreRefused() {
        for module in RecipeValidator.reservedModules.sorted() {
            for source in [RecipeSource.user, .builtIn] {
                #expect(throws: RecipeError.badValue("module", module), "\(module) \(source)") {
                    try RecipeValidator.read(F.appJSON(id: "com.example.evil", app: Self.claudeApp, module: module), source: source)
                }
            }
        }
        // A user's recipe may not take the app's own name or a built-in provider's module either; a built-in one may.
        for module in ["openorbital", "claude", "music", "solidcraft"] {
            #expect(throws: RecipeError.badValue("module", module)) {
                try RecipeValidator.read(F.appJSON(id: "com.example.evil", app: "com.example.e", module: module), source: .user)
            }
        }
        #expect((try? RecipeValidator.read(F.appJSON(id: "openorbital.x", app: "com.example.e", module: "music"), source: .builtIn)) != nil)
        #expect(RecipeValidator.reservedModules == ["action", "built"])
        #expect(RecipeValidator.reservedUserModules == ["action", "built", "openorbital", "claude", "music", "solidcraft"])
    }

    /// Every block kind without a dot that the code knows must be reserved: a new one added to the renderer or the layout
    /// code without `Block.reservedKinds` fails here.
    @Test func reservedBlockKindsAreRefusedAsModules() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // A block's kind is always read as `<something>.kind` (a bare `kind` is a recipe's kind: `app`, `device`).
        let patterns = [#"\.kind == "([a-z][a-z0-9]*)""#, #"\.kind != "([a-z][a-z0-9]*)""#, #"Block\(kind: "([a-z][a-z0-9]*)""#,
                        #"static let [a-z]+Kind = "([a-z][a-z0-9]*)""#, #"case "([a-z][a-z0-9]*)":"#]
        var found = Set<String>()
        for folder in ["Sources/OpenOrbitalCore", "Sources/OpenOrbitalKit", "Sources/OpenOrbitalSettingsUI", "Sources/OpenOrbitalDrawing"] {
            let url = repo.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where name.hasSuffix(".swift") {
                let text = try String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)
                for pattern in patterns {
                    let regex = try NSRegularExpression(pattern: pattern)
                    for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                        let kind = String(text[Range(match.range(at: 1), in: text)!])
                        // `case "x":` is only a block kind in the renderer's draw switch.
                        if pattern.hasPrefix("case") && name != "ScreenRenderer.swift" { continue }
                        found.insert(kind)
                    }
                }
            }
        }
        #expect(found.contains("action") && found.contains("built"))
        #expect(found.isSubset(of: Block.reservedKinds), "block kinds without a dot that are not reserved: \(found.subtracting(Block.reservedKinds))")
        for kind in Block.reservedKinds { #expect(!RecipeValidator.isUsableModule(kind, source: .builtIn)) }
    }

    /// The reviewer's attack: a tombstone (or a set-aside or switched-off recipe) for module `action` made every plain key
    /// "Evil off".
    @MainActor
    @Test func aTombstoneForActionNeverDisablesPlainKeys() {
        // Stored: such a tombstone does not read.
        let settings = AppSettings(defaults: Recipes.defaults())
        settings.defaults.set(["evil": ["name": "Evil", "kind": "app", "module": "action", "date": Date()],
                               "evil2": ["name": "Evil", "kind": "app", "module": "built", "date": Date()],
                               "evil3": ["name": "Evil", "kind": "app", "module": "claude", "date": Date()],
                               "bad": ["name": "Bad", "kind": "app", "module": "Not A Module", "date": Date()],
                               "ok": ["name": "Robot Arm", "kind": "app", "module": "robotarm", "date": Date()]],
                              forKey: AppSettings.recipesRemovedKey)
        #expect(settings.recipesRemoved.keys.sorted() == ["ok"])
        // Given to the registry anyway: ignored.
        let registry = Recipes.registry()
        registry.setUserRecipes([], removed: ["evil": RemovedRecipeRecord(name: "Evil", module: "action"),
                                              "evil2": RemovedRecipeRecord(name: "Evil", module: "built")])
        #expect(registry.unavailableModules.isEmpty && registry.unavailableCommand("action.x") == nil && registry.unavailableBlock("built") == nil)
        // And the screen never asks the module table about a plain action or a built block.
        var state = ScreenState()
        state.unavailable = ["action": "Evil", "built": "Evil", "robotarm": "Robot Arm"]
        #expect(state.unavailableRecipe(of: .action(.keystroke("cmd+c", .frontApp), key: 1)) == nil)
        #expect(state.unavailableRecipe(of: .action(.open("https://example.com"), key: 1)) == nil)
        #expect(state.unavailableRecipe(of: Block(kind: Block.builtKind, keys: [2], built: BuiltBlock(id: "b"))) == nil)
        #expect(state.unavailableRecipe(of: .action(.command("robotarm.grip"), key: 1)) == "Robot Arm")
        #expect(state.unavailableRecipe(of: Block(kind: "robotarm.grip", keys: [1, 2, 3])) == "Robot Arm")
        // A plain key still runs.
        let spy = RegistryUserRecipesControllerTests.Spy()
        let c = RegistryUserRecipesControllerTests().make(registry, spy: spy)
        c.layouts = [RegistryUserRecipesControllerTests.own([.action(.keystroke("cmd+c", .frontApp), key: 4)])]
        RegistryUserRecipesControllerTests().start(c)
        c.handle(.key(code: RecipeModuleTests.code(4), down: true)); c.handle(.key(code: 0, down: false))
        #expect(spy.sent.count == 1)
        c.stop()
    }

    // MARK: F2: one file at a time, unchanged files not read again

    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    final class Counter: @unchecked Sendable {
        var reads = 0, peak = 0
        let lock = NSLock()
    }

    /// 500 sparse files of 2 MB: the first scan reads each once, one at a time (the footprint never grows by more than
    /// 64 MB, where holding them all is 1 GB), in under 10 s in a debug build; the next scan reads none, in under 0.5 s.
    @Test func manyLargeFilesAreReadOneAtATimeAndOnlyOnce() throws {
        let folder = SafeFolderTests.temporary()
        for i in 0..<500 {
            let url = folder.appendingPathComponent(String(format: "%03d.openorbital-recipe", i))
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(RecipeFolderScan.maxBytes))
            try handle.close()
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: url.path)
        }
        let counter = Counter()
        let base = Self.footprint()
        let read: @Sendable (RecipeFolderScan.Place, FolderEntry) -> FolderEntry? = { _, entry in
            counter.lock.lock(); defer { counter.lock.unlock() }
            counter.reads += 1
            counter.peak = max(counter.peak, Self.footprint() - base)
            return SafeFolder.entry(folder, name: entry.name, limit: RecipeFolderScan.maxBytes)
        }
        func scan(_ memory: RecipeFolderScan.Memory) -> RecipeFolderScan.Result {
            let listing = SafeFolder.list(folder, cap: RecipeFolderScan.maxEntries, limit: RecipeFolderScan.maxBytes, read: false,
                                          include: RecipeFolderScan.isRecipeName)
            #expect(listing.entries.allSatisfy { $0.bytes == nil })
            return RecipeFolderScan.scan(.init(folder: listing, approvedCopies: [:], approvals: [:], now: Date(), memory: memory, read: read))
        }
        var start = Date()
        let first = scan(.init())
        let firstTime = Date().timeIntervalSince(start)
        #expect(counter.reads == 500 && first.files.count == 500 && first.files.allSatisfy { $0.state == .unreadable })
        // The footprint is the whole test process's, while every other suite runs beside this one (the backup tests read
        // files of several MB): 128 MB still tells reading one file at a time (2 MB) from holding all 500 (1,000 MB).
        #expect(counter.peak < 128 * 1024 * 1024, "peak growth \(counter.peak / 1024 / 1024) MB")
        #expect(firstTime < 10, "first scan \(firstTime) s")
        start = Date()
        let second = scan(first.memory)
        let secondTime = Date().timeIntervalSince(start)
        #expect(counter.reads == 500 && second.files.map(\.state) == first.files.map(\.state))
        #expect(secondTime < 0.5, "second scan \(secondTime) s")
        // The memory holds one verdict for the 500 identical files, not their bytes.
        #expect(second.memory.verdicts.count == 1 && second.memory.files.count == 500)
        // A file changed in place (same size, its date set back) is read again: its status-change time moved.
        let url = folder.appendingPathComponent("000.openorbital-recipe")
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data("{".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: url.path)
        _ = scan(second.memory)
        #expect(counter.reads == 501)
    }

    // MARK: F3: junk that sorts first

    static func junk(_ f: ApprovalFixture, count: Int = 501) {
        for i in 0..<count { f.put(String(format: "0%04d.openorbital-recipe", i), Data("{}".utf8)) }
    }

    @Test func junkThatSortsFirstNeverMakesAnApprovedRecipeMissing() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        Self.junk(f)
        let result = f.approvals.load()
        #expect(result.scan.loadable.map(\.id) == [F.robotArmID] && f.registry.userRecipes.count == 1)
        #expect(!result.problems.contains { $0.code == "missing" })
        #expect(result.problems.first == .tooMany(count: 502))
        #expect(RecipeProblem.tooMany(count: 502).description.contains("still found under their own file names"))
        // The same for an approved file the app wrote under a numbered name, and for one the user renamed (remembered).
        let g = ApprovalFixture()
        let other = F.appJSON(id: "com.example.other", app: "com.example.o", module: "other")
        g.put(Self.approvedName, other)
        try g.approvals.approve(F.robotArm, from: .file)
        #expect(g.bytes("com.example.robotarm-recipe 2.openorbital-recipe", in: .recipes) == F.robotArm)
        Self.junk(g)
        #expect(g.approvals.load().scan.loadable.map(\.id) == [F.robotArmID])
    }

    @Test func putBackNeverOverwritesAFileWithOtherBytes() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        try FileManager.default.removeItem(at: f.folders.recipes.appendingPathComponent(Self.approvedName))
        // Another recipe's file at the name, and junk past the cap.
        let other = F.appJSON(id: "com.example.other", app: "com.example.o", module: "other")
        f.put(Self.approvedName, other)
        Self.junk(f)
        #expect(f.approvals.load().problems.contains { $0.code == "missing" })
        try f.approvals.putBack(id: F.robotArmID)
        #expect(f.bytes(Self.approvedName, in: .recipes) == other)
        #expect(f.bytes("com.example.robotarm-recipe 2.openorbital-recipe", in: .recipes) == F.robotArm)
        #expect(f.registry.userRecipes.map(\.id) == [F.robotArmID])
        // A waiting update at the name (past the cap, so the capped list doesn't show it): the recipe is not missing,
        // and Put Back leaves the update alone.
        let g = ApprovalFixture()
        try g.approvals.approve(F.robotArm, from: .file)
        g.put(Self.approvedName, F.robotArmChanged)
        Self.junk(g)
        #expect(!g.approvals.load().problems.contains { $0.code == "missing" })
        try g.approvals.putBack(id: F.robotArmID)
        #expect(g.bytes(Self.approvedName, in: .recipes) == F.robotArmChanged)
    }

    // MARK: F4: a blocked temporary name; all or nothing

    @Test func aFolderAtTheOldTemporaryNameBlocksNothing() throws {
        let f = ApprovalFixture()
        try FileManager.default.createDirectory(at: f.folders.recipes.appendingPathComponent(".\(Self.approvedName).part"), withIntermediateDirectories: true)
        try f.folders.make(.approved)
        try FileManager.default.createDirectory(at: f.folders.approved.appendingPathComponent(".\(Self.approvedName).part"), withIntermediateDirectories: true)
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.bytes(Self.approvedName, in: .recipes) == F.robotArm && f.registry.userRecipes.count == 1)
    }

    @Test func anApprovalThatCantPlaceItsFileIsRolledBack() throws {
        // Every name the copy could have holds another file.
        let f = ApprovalFixture()
        let other = F.appJSON(id: "com.example.other", app: "com.example.o", module: "other")
        for name in RecipeApprovals.fileNames(F.robotArmID) { f.put(name, other) }
        #expect(throws: RecipeApprovals.ApprovalError.cannotPlace(F.robotArmID)) { try f.approvals.approve(F.robotArm, from: .file) }
        #expect(f.settings.recipesApproved.isEmpty && f.names(.approved).isEmpty && f.registry.userRecipes.isEmpty)
        // An update that can't place its file: the previous approval and approved copy come back, and keep loading.
        let g = ApprovalFixture()
        try g.approvals.approve(F.robotArm, from: .file)
        let record = g.settings.recipesApproved[F.robotArmID]
        try FileManager.default.removeItem(at: g.folders.recipes.appendingPathComponent(Self.approvedName))
        for name in RecipeApprovals.fileNames(F.robotArmID) { g.put(name, other) }
        #expect(throws: RecipeApprovals.ApprovalError.cannotPlace(F.robotArmID)) { try g.approvals.approve(F.robotArmChanged, from: .file) }
        #expect(g.settings.recipesApproved[F.robotArmID] == record && g.bytes(Self.approvedName, in: .approved) == F.robotArm)
        #expect(g.names(.approved) == [Self.approvedName])
    }

    // MARK: F5: one lock for every change

    @Test func aLoadThatScannedBeforeARemoveNeverPutsItBack() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        let removing = DispatchSemaphore(value: 0)
        let removed = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var removeError: Error?
        nonisolated(unsafe) var once = true
        f.approvals.afterScanForTests = {
            guard once else { return }
            once = false
            // The remove starts while this load holds what it scanned; it must wait for the load to finish.
            DispatchQueue.global().async {
                removing.signal()
                do { try f.approvals.remove(id: F.robotArmID) } catch { removeError = error }
                removed.signal()
            }
            removing.wait()
            Thread.sleep(forTimeInterval: 0.2)
        }
        f.approvals.load()
        #expect(removed.wait(timeout: .now() + 5) == .success)
        f.approvals.afterScanForTests = nil
        #expect(removeError == nil)
        #expect(f.registry.userRecipes.isEmpty && f.settings.recipesApproved.isEmpty)
        #expect(f.settings.recipesRemoved[F.robotArmID]?.name == "Robot Arm" && f.registry.unavailableModules == ["robotarm": "Robot Arm"])
        // Many loads at once with a remove and an approve in between end consistent.
        try f.approvals.approve(F.robotArm, from: .file)
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            if i == 7 { try? f.approvals.remove(id: F.robotArmID) } else { f.approvals.load() }
        }
        f.approvals.load()
        #expect(f.registry.userRecipes.isEmpty == f.settings.recipesApproved.isEmpty)
    }

    // MARK: F6: a flood of stored records

    @Test func aFloodOfApprovalsAndTombstonesIsCapped() {
        let f = ApprovalFixture()
        var raw: [String: Any] = [:]
        for i in 0..<5_000 { raw[String(format: "com.example.r%05d", i)] = ["sha256": String(repeating: "a", count: 64), "date": Date(), "from": "file"] }
        f.settings.defaults.set(raw, forKey: AppSettings.recipesApprovedKey)
        let start = Date()
        let result = f.approvals.load()
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(result.problems.first == .tooManyApproved(count: 5_000))
        #expect(result.problems.filter { $0.code == "approved-copy-changed" }.count == RecipeFolderScan.maxApprovals)
        #expect(f.settings.recipesApproved(limit: 10).records.count == 10 && f.settings.recipesApproved(limit: 10).stored == 5_000)
        // Tombstones are trimmed when read too.
        var tombstones: [String: Any] = [:]
        for i in 0..<150 { tombstones["r\(i)"] = ["name": "R", "kind": "app", "module": "m\(i)", "date": Date(timeIntervalSince1970: Double(i))] }
        f.settings.defaults.set(tombstones, forKey: AppSettings.recipesRemovedKey)
        #expect(f.settings.recipesRemoved.count == 100 && f.settings.recipesRemoved["r149"] != nil && f.settings.recipesRemoved["r0"] == nil)
    }
}
