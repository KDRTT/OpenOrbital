import Testing
import Foundation
@testable import OpenOrbitalCore

/// Step B3: approving, updating, removing and putting back added recipes, on a temporary folder.
final class ApprovalFixture: @unchecked Sendable {
    let folders: AppFolders
    let settings: AppSettings
    let registry: RecipeRegistry
    let approvals: RecipeApprovals
    let trashFolder: URL
    var backups: [(RecipeApprovals.BackupReason, String)] = []
    var failBackup = false
    var clock = Date()

    init(registry: RecipeRegistry = RecipeRegistry()) {
        let root = SafeFolderTests.temporary()
        folders = try! AppFolders(root: root.appendingPathComponent("OpenOrbital"))
        settings = AppSettings(defaults: Recipes.defaults())
        self.registry = registry
        trashFolder = root.appendingPathComponent("Trash")
        try! FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let trash = trashFolder
        nonisolated(unsafe) var me: ApprovalFixture?
        approvals = RecipeApprovals(folders: folders, settings: settings, registry: registry,
                                    now: { me?.clock ?? Date() },
                                    trash: { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent(UUID().uuidString + "-" + $0.lastPathComponent)) },
                                    backup: { reason, id in
                                        if me?.failBackup == true { throw CocoaError(.fileWriteUnknown) }
                                        me?.backups.append((reason, id))
                                    })
        me = self
        try! folders.make(.recipes)
    }

    func put(_ name: String, _ data: Data, in folder: AppFolders.Folder = .recipes) {
        try! folders.make(folder)
        try! data.write(to: folders.url(folder).appendingPathComponent(name))
        // Old enough that the scan reads it at once.
        try! FileManager.default.setAttributes([.modificationDate: clock.addingTimeInterval(-60)],
                                               ofItemAtPath: folders.url(folder).appendingPathComponent(name).path)
    }

    func names(_ folder: AppFolders.Folder) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folders.url(folder).path)) ?? []).sorted()
    }

    func bytes(_ name: String, in folder: AppFolders.Folder) -> Data? { try? Data(contentsOf: folders.url(folder).appendingPathComponent(name)) }
}

struct RecipeApprovalTests {
    typealias F = ScanFixture
    static let approvedName = "com.example.robotarm-recipe.openorbital-recipe"

    @Test func approvingCopiesTheExactBytesAndRecordsTheirHash() throws {
        let f = ApprovalFixture()
        f.put("robot arm.openorbital-recipe", F.robotArm)
        #expect(f.approvals.load().scan.waiting.map(\.name) == ["robot arm.openorbital-recipe"])
        #expect(f.registry.userRecipes.isEmpty)
        let recipe = try f.approvals.approve(F.robotArm, from: .folder, fileName: "robot arm.openorbital-recipe")
        #expect(recipe.id == F.robotArmID)
        #expect(f.bytes(Self.approvedName, in: .approved) == F.robotArm)
        #expect(f.names(.approved) == [Self.approvedName])                         // no `.part` left
        let mode = try FileManager.default.attributesOfItem(atPath: f.folders.approved.appendingPathComponent(Self.approvedName).path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let record = try #require(f.settings.recipesApproved[F.robotArmID])
        #expect(record.sha256 == RecipeHash.sha256(F.robotArm) && record.from == .folder && record.date == f.clock)
        // The waiting file is renamed to `<id>.openorbital-recipe`; the registry has the recipe.
        #expect(f.names(.recipes) == [Self.approvedName])
        #expect(f.registry.userRecipes.map(\.id) == [F.robotArmID] && f.registry.modules.map(\.id) == ["robotarm"])
        #expect(f.backups.isEmpty)
        // Approving the same bytes again changes nothing on disk.
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.names(.recipes) == [Self.approvedName] && f.backups.isEmpty)
    }

    @Test func approvingFromAFileWritesTheCopyIntoTheRecipesFolder() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.names(.recipes) == [Self.approvedName] && f.bytes(Self.approvedName, in: .recipes) == F.robotArm)
        // A different recipe's file at that name is kept: the copy gets another name.
        let g = ApprovalFixture()
        let other = F.appJSON(id: "com.example.other", app: "com.example.o", module: "other")
        g.put(Self.approvedName, other)
        try g.approvals.approve(F.robotArm, from: .file)
        #expect(g.bytes(Self.approvedName, in: .recipes) == other)
        #expect(g.bytes("com.example.robotarm-recipe 2.openorbital-recipe", in: .recipes) == F.robotArm)
    }

    @Test func refusedApprovals() {
        let f = ApprovalFixture()
        #expect(throws: RecipeApprovals.ApprovalError.refused(.notJSON)) { try f.approvals.approve(Data("[]".utf8), from: .file) }
        #expect(f.settings.recipesApproved.isEmpty && f.names(.approved).isEmpty)
        #expect(throws: RecipeApprovals.ApprovalError.notAdded("x")) { try f.approvals.remove(id: "x") }
        #expect(throws: RecipeApprovals.ApprovalError.notAdded("x")) { try f.approvals.putBack(id: "x") }
    }

    @Test func onlyWritingTheRecipesFolderNeverMakesARecipeLoad() throws {
        let f = ApprovalFixture()
        // Files of every kind in the Recipes folder, and bytes in `Approved/` with no approval.
        f.put("a.openorbital-recipe", F.robotArm)
        f.put(Self.approvedName, F.robotArm, in: .approved)
        f.put("lights.openorbital-recipe", F.appJSON(id: "com.example.lights", app: "com.example.l", module: "lights"))
        let result = f.approvals.load()
        #expect(f.registry.userRecipes.isEmpty && result.scan.loadable.isEmpty && result.scan.waiting.count == 2)
        // An approved recipe: a writer replaces the folder's file with other bytes: the approved copy keeps running.
        try f.approvals.approve(F.robotArm, from: .folder, fileName: "a.openorbital-recipe")
        f.put(Self.approvedName, F.robotArmChanged)
        let after = f.approvals.load()
        #expect(f.registry.userRecipes.first?.app?.commands.contains { $0.label == "Grip" } == true)
        #expect(after.scan.files.first { $0.name == Self.approvedName }?.state == .waitingUpdate)
    }

    @Test func anApprovedCopyChangedOnDiskStopsTheRecipe() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.registry.userRecipes.count == 1)
        f.put(Self.approvedName, F.robotArmChanged, in: .approved)
        let result = f.approvals.load()
        #expect(f.registry.userRecipes.isEmpty && result.problems == [.approvedCopyChanged(id: F.robotArmID, name: "Robot Arm")])
        #expect(f.registry.problems == result.problems)
        // A link in its place: the same, never followed.
        try FileManager.default.removeItem(at: f.folders.approved.appendingPathComponent(Self.approvedName))
        let elsewhere = SafeFolderTests.temporary().appendingPathComponent("copy")
        try F.robotArm.write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: f.folders.approved.appendingPathComponent(Self.approvedName), withDestinationURL: elsewhere)
        #expect(f.approvals.load().problems.map(\.code) == ["approved-copy-changed"] && f.registry.userRecipes.isEmpty)
    }

    @Test func anUpdateWaitsThenReplacesTheApprovedCopyAfterABackup() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        f.put("robot arm 2.openorbital-recipe", F.robotArmChanged)
        let waiting = f.approvals.load().scan
        #expect(waiting.waiting.map(\.name) == ["robot arm 2.openorbital-recipe"] && waiting.waiting.first?.state == .waitingUpdate)
        #expect(f.registry.userRecipes.first?.app?.commands.contains { $0.label == "Grip" } == true)
        // A failed backup stops the update.
        f.failBackup = true
        #expect(throws: (any Error).self) { try f.approvals.approve(F.robotArmChanged, from: .folder, fileName: "robot arm 2.openorbital-recipe") }
        #expect(f.settings.recipesApproved[F.robotArmID]?.sha256 == RecipeHash.sha256(F.robotArm))
        f.failBackup = false
        try f.approvals.approve(F.robotArmChanged, from: .folder, fileName: "robot arm 2.openorbital-recipe")
        #expect(f.backups.map(\.0) == [.beforeUpdate] && f.backups.map(\.1) == [F.robotArmID])
        #expect(f.bytes(Self.approvedName, in: .approved) == F.robotArmChanged)
        // The approved file is renamed over the old version: one file, nothing waits.
        #expect(f.names(.recipes) == [Self.approvedName] && f.bytes(Self.approvedName, in: .recipes) == F.robotArmChanged)
        #expect(f.approvals.load().scan.waiting.isEmpty)
        #expect(f.registry.userRecipes.first?.app?.commands.contains { $0.label == "Grab" } == true)
    }

    @Test func removingLeavesATombstoneAndTakesTheFileAway() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        f.settings.recipesOff = [F.robotArmID]
        f.registry.setSwitchedOff([F.robotArmID])
        f.put("robot arm 2.openorbital-recipe", F.robotArmChanged)             // a waiting update stays
        f.clock = f.clock.addingTimeInterval(100)
        try f.approvals.remove(id: F.robotArmID)
        #expect(f.backups.map(\.0) == [.beforeRemove])
        #expect(f.names(.approved).isEmpty && f.settings.recipesApproved.isEmpty)
        #expect(f.names(.recipes) == ["robot arm 2.openorbital-recipe"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.trashFolder.path).count == 1)
        #expect(f.settings.recipesRemoved[F.robotArmID] == RemovedRecipeRecord(name: "Robot Arm", module: "robotarm", date: f.clock))
        #expect(f.settings.recipesOff.isEmpty && !f.registry.switchedOff.contains(F.robotArmID))
        #expect(f.registry.userRecipes.isEmpty && f.registry.unavailableModules == ["robotarm": "Robot Arm"])
        // The waiting file now waits as a new recipe; it does not load.
        let after = f.approvals.load().scan
        #expect(after.waiting.first?.state == .waitingNew && f.registry.userRecipes.isEmpty)
        // Added again: the tombstone goes.
        try f.approvals.approve(F.robotArm, from: .file)
        #expect(f.settings.recipesRemoved.isEmpty && f.registry.unavailableModules.isEmpty)
        // A failed backup stops the removal.
        f.failBackup = true
        #expect(throws: (any Error).self) { try f.approvals.remove(id: F.robotArmID) }
        #expect(f.settings.recipesApproved[F.robotArmID] != nil && f.registry.userRecipes.count == 1)
    }

    @Test func aFileDeletedByHandStopsTheRecipeAndPutBackRestoresIt() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        try FileManager.default.removeItem(at: f.folders.recipes.appendingPathComponent(Self.approvedName))
        let result = f.approvals.load()
        #expect(result.problems == [.missing(id: F.robotArmID, name: "Robot Arm")])
        #expect(f.registry.userRecipes.isEmpty && f.registry.unavailableModules == ["robotarm": "Robot Arm"])
        #expect(f.settings.recipesRemoved[F.robotArmID]?.module == "robotarm")
        #expect(f.settings.recipesApproved[F.robotArmID] != nil)                   // still approved: Put Back or Remove
        // The whole folder deleted: the same, and it is made again on Put Back.
        try FileManager.default.removeItem(at: f.folders.recipes)
        #expect(f.approvals.load().problems.map(\.code) == ["missing"])
        try f.approvals.putBack(id: F.robotArmID)
        #expect(f.names(.recipes) == [Self.approvedName] && f.registry.userRecipes.map(\.id) == [F.robotArmID])
        #expect(f.registry.problems.isEmpty && f.settings.recipesRemoved.isEmpty)
        // Put Back refuses an approved copy that changed.
        try FileManager.default.removeItem(at: f.folders.recipes.appendingPathComponent(Self.approvedName))
        f.put(Self.approvedName, F.robotArmChanged, in: .approved)
        #expect(throws: RecipeApprovals.ApprovalError.approvedCopyChanged(F.robotArmID)) { try f.approvals.putBack(id: F.robotArmID) }
    }

    @Test func thePanesReadWritesNothing() throws {
        let f = ApprovalFixture()
        try f.approvals.approve(F.robotArm, from: .file)
        try FileManager.default.removeItem(at: f.folders.recipes.appendingPathComponent(Self.approvedName))
        let before = f.settings.defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("recipes.") }.mapValues { "\($0)" }
        let read = f.approvals.read()
        #expect(read.recipes.isEmpty && read.removed[F.robotArmID]?.name == "Robot Arm" && read.problems.map(\.code) == ["missing"])
        let after = f.settings.defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("recipes.") }.mapValues { "\($0)" }
        #expect(before == after)
        // The pane's registry reads through the same code.
        let pane = RecipeRegistry()
        let reader = RecipeApprovals(folders: f.folders, settings: f.settings)
        pane.setUserLoader { reader.read() }
        #expect(pane.reloadUserRecipes().map(\.code) == ["missing"] && pane.unavailableModules == ["robotarm": "Robot Arm"])
    }

    @Test func atMost100TombstonesTheOldestGoFirst() {
        var records: [String: RemovedRecipeRecord] = [:]
        for i in 0..<105 { records["r\(i)"] = RemovedRecipeRecord(name: "R\(i)", module: "m\(i)", date: Date(timeIntervalSince1970: Double(i))) }
        let kept = RemovedRecipeRecord.trimmed(records)
        #expect(kept.count == 100 && kept["r0"] == nil && kept["r4"] == nil && kept["r5"] != nil && kept["r104"] != nil)
        let settings = AppSettings(defaults: Recipes.defaults())
        settings.recipesRemoved = records
        #expect(settings.recipesRemoved.count == 100)
        // Stored with kind and date (ruling 9); an icon set's with its prefix; an entry missing them does not read.
        settings.recipesRemoved = ["a": RemovedRecipeRecord(name: "A", module: "a", date: Date(timeIntervalSince1970: 5)),
                                   "b": RemovedRecipeRecord(name: "CAD Icons", prefix: "cad", date: Date(timeIntervalSince1970: 6))]
        let raw = settings.defaults.dictionary(forKey: AppSettings.recipesRemovedKey) as? [String: [String: Any]]
        #expect(raw?["a"]?["kind"] as? String == "app" && raw?["a"]?["module"] as? String == "a" && raw?["a"]?["date"] is Date)
        #expect(raw?["b"]?["kind"] as? String == "icons" && raw?["b"]?["prefix"] as? String == "cad" && raw?["b"]?["module"] == nil)
        settings.defaults.set(["c": ["name": "C", "module": "c"], "d": ["name": "", "kind": "app", "module": "d", "date": Date()],
                               "e": ["name": "E", "kind": "icons", "module": "e", "date": Date()]], forKey: AppSettings.recipesRemovedKey)
        #expect(settings.recipesRemoved.isEmpty)
    }
}
