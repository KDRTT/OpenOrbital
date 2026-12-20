import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

// The import sheet joined to the backup builder's controller: an import through the real controller (scratch defaults,
// temporary folders), the wait, undo and the recipes it handed on, the backup before a removal, and read-only mode.

/// The sheet's performer over the real controller, mapping results as the app's `BackupScreens.outcome` does.
@MainActor
final class ControllerPerformer: ImportPerforming {
    let controller: BackupController
    init(_ controller: BackupController) { self.controller = controller }

    static func outcome(_ result: BackupImportResult) -> ImportSheetOutcome {
        switch result {
        case .imported(let done): .imported(done)
        case .undone(let undone): .undone(undone)
        case .notStarted(let phrase, let line): .notStarted(phrase, line)
        case .failed(let phrase): .failed(phrase)
        }
    }

    func importBackup(_ backup: BackupImport, choosing groups: Set<BackupPlan.Group>) async -> ImportSheetOutcome {
        Self.outcome(await controller.importBackup(backup, choosing: groups))
    }

    func undoImport(_ done: ImportDone) async -> ImportSheetOutcome { Self.outcome(await controller.undoImport(done)) }
}

@MainActor
struct StageBBackupJoinTests {
    typealias I = BackupImportTests

    /// `BackupImportTests.withScratch`, on the main actor.
    func scratch(_ body: (UserDefaults, String, AppFolders) async throws -> Void) async throws {
        let (defaults, name) = BackupTests.scratch()
        let folders = try I.folders()
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folders.root) }
        try await body(defaults, name, folders)
    }

    static var example: Data { RecipeModuleFixture.file("Tests/Fixtures/recipes/backup-1-example.openorbital-backup") }

    func sheet(_ controller: BackupController, clock: TestClock, performer: ControllerPerformer) async throws -> ImportSheetModel {
        guard case .review(let backup) = await controller.openBackup(Self.example, fileName: "example.openorbital-backup") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return ImportSheetModel(backup: backup, context: ReviewSamples.context(), performer: performer,
                                clock: { clock.read() }, sleep: { clock.advance($0) })
    }

    @Test func anImportThroughTheRealControllerAndItsUndo() async throws {
        try await scratch { defaults, domain, folders in
            let handed = I.Box<[String]>([])
            let controller = I.controller(defaults, domain, folders: folders, handed: handed)
            let performer = ControllerPerformer(controller)
            let model = try await sheet(controller, clock: TestClock(), performer: performer)
            #expect(await model.press(.confirm) == false)               // the window was never key: Import waits
            await model.becameKey()
            #expect(model.confirmEnabled)
            #expect(await model.press(.confirm))
            guard case .finished(.imported(let done)) = model.phase else { Issue.record("\(model.phase)"); return }
            #expect(done.undo != nil)
            #expect(!(defaults.persistentDomain(forName: domain) ?? [:]).isEmpty)
            #expect(!handed.get().isEmpty)                                // the recipes ask for approval afterwards
            #expect(await controller.automaticBackups().contains { $0.reason == .beforeImport })
            await model.undo()
            guard case .finished(.undone) = model.phase else { Issue.record("\(model.phase)"); return }
        }
    }

    @Test func untickingEverythingImportsNothing() async throws {
        try await scratch { defaults, domain, folders in
            let controller = I.controller(defaults, domain, folders: folders)
            let model = try await sheet(controller, clock: TestClock(), performer: ControllerPerformer(controller))
            for row in model.review.groups where row.chosen { model.toggle(row) }
            #expect(!model.review.canImport)
            await model.becameKey()
            #expect(!model.isEnabled(.confirm))
            #expect(await model.press(.confirm) == false)
            #expect((defaults.persistentDomain(forName: domain) ?? [:]).isEmpty)
        }
    }

    @Test func theWaitStartsOverWhenTheSheetIsKeyAgain() async throws {
        try await scratch { defaults, domain, folders in
            let controller = I.controller(defaults, domain, folders: folders)
            let clock = TestClock()
            guard case .review(let backup) = await controller.openBackup(Self.example, fileName: nil) else { return }
            let model = ImportSheetModel(backup: backup, context: ReviewSamples.context(), performer: ControllerPerformer(controller),
                                         clock: { clock.read() }, sleep: { _ in })
            await model.becameKey()
            #expect(!model.confirmEnabled)
            clock.advance(3); model.refresh()
            #expect(model.confirmEnabled)
            model.resignedKey()
            #expect(!model.confirmEnabled && !model.isEnabled(.confirm))
            await model.becameKey()
            #expect(!model.confirmEnabled)                                // from the start again
            clock.advance(3); model.refresh()
            #expect(model.confirmEnabled)
        }
    }

    @Test func escapeCancelsAndUndoCancelsTheRecipesStillWaiting() async throws {
        try await scratch { defaults, domain, folders in
            let cancelled = I.Box(0)
            let controller = BackupController(.init(defaults: defaults, domain: domain, folders: folders, appVersion: "0.3.0", appBuild: "7",
                                                    timeZone: I.utc, now: { [clock = I.Clock()] in clock.next() }, context: { ReviewSamples.context() },
                                                    notifySettingsChanged: {},
                                                    handOffRecipes: { recipes, _ in { cancelled.set { $0 += 1 }; return recipes.count } }))
            let model = try await sheet(controller, clock: TestClock(), performer: ControllerPerformer(controller))
            var closed = false
            model.onClose = { closed = true }
            await model.becameKey()
            await model.press(.confirm)
            guard case .finished(.imported) = model.phase else { Issue.record("\(model.phase)"); return }
            await model.undo()
            guard case .finished(.undone) = model.phase else { Issue.record("\(model.phase)"); return }
            #expect(cancelled.get() == 1)                                 // Undo Import takes the waiting recipe sheets off
            await model.escape()
            #expect(closed)
        }
    }

    @Test func aRemovalMakesItsAutomaticBackupFirst() async throws {
        try await scratch { defaults, domain, folders in
            let controller = I.controller(defaults, domain, folders: folders)
            let settings = AppSettings(defaults: defaults)
            let approvals = RecipeApprovals(folders: folders, settings: settings, registry: RecipeRegistry(),
                                            trash: { try FileManager.default.removeItem(at: $0) }, backup: controller.approvalsBackupHook)
            try folders.make(.recipes)
            try approvals.approve(ScanFixture.robotArm, from: .file)
            #expect(await controller.automaticBackups().isEmpty)
            try approvals.remove(id: ScanFixture.robotArmID)
            let backups = await controller.automaticBackups()
            #expect(backups.map(\.reason) == [.beforeRemove])
        }
    }

    @Test func readOnlySettingsWriteNothing() async throws {
        let g = GeneralFixture()
        try g.f.approvals.approve(ScanFixture.robotArm, from: .file)
        g.f.settings.defaults.set(SettingsFormat.current + 1, forKey: "settings.formatVersion")
        #expect(g.store.isReadOnly)
        let before = g.f.settings.defaults.dictionaryRepresentation().filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") }
        g.store.setRecipe(ScanFixture.robotArmID, on: false)
        g.store.setScrollInverted(true)
        g.store.editLayouts { $0.setDisplayKey(1, to: .media(.mute), label: "M", in: .anyApp) }
        let general = g.general(manager: g.manager)
        general.setOn("openorbital.music", false)
        general.requestRemove(ScanFixture.robotArmID)
        #expect(general.removing == nil)
        let after = g.f.settings.defaults.dictionaryRepresentation().filter { !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("Apple") }
        #expect(NSDictionary(dictionary: before).isEqual(to: after))
        // A file that arrives gets no sheet.
        let url = SafeFolderTests.temporary().appendingPathComponent("x.openorbital-recipe")
        try ScanFixture.robotArmChanged.write(to: url)
        await g.arrivals.receive([url], arrival: .finder)
        #expect(g.presented.isEmpty && g.told.count == 1)
    }
}
