import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// The backup screens over the backup builder's `BackupController` (step B11): save and open panels, the bytes read once,
/// the import sheet (I01, I02), the list of automatic backups (I03). The controller does the work off the main thread;
/// this only asks for files and shows results.
@MainActor
final class BackupScreens: NSObject, BackupActions, ImportPerforming, NSWindowDelegate {
    let controller: BackupController
    let context: @Sendable () -> ReviewContext
    private var imports: [NSWindow: ImportSheetModel] = [:]
    private var listWindow: NSWindow?

    init(controller: BackupController, context: @escaping @Sendable () -> ReviewContext) {
        self.controller = controller; self.context = context
    }

    static var backupType: UTType { UTType(filenameExtension: FileArrivals.backupExtension, conformingTo: .json) ?? .json }

    // MARK: BackupActions

    func exportEverything() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Open Orbital \(Date().formatted(.iso8601.year().month().day())).\(FileArrivals.backupExtension)"
        panel.allowedContentTypes = [Self.backupType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if case .failed(let phrase, let line) = await controller.exportEverything(to: url) {
                tellUser(ReviewWords.text(phrase), ReviewWords.text(line))
            }
        }
    }

    func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.backupType]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // The bytes read once, off the main thread; those are what the sheet shows and what is imported.
        Task {
            let data = await Task.detached { FileArrivals.readFile(url) }.value
            guard let data else { tellUser(StageBText.text("arrival.approveFailed"), StageBText.text("arrival.cannotRead")); return }
            openBackup(data, fileName: url.lastPathComponent)
        }
    }

    func openBackup(_ data: Data, fileName: String?) {
        Task { show(await controller.openBackup(data, fileName: fileName)) }
    }

    func showAutomaticBackups() {
        Task { [weak self] in
            guard let self else { return }
            let entries = await automaticBackups()
            listWindow?.close()
            let view = AutomaticBackupsView(entries: entries, restore: { [weak self] in self?.openAutomaticBackup($0) },
                                            showInFinder: { [weak self] in self?.showBackupsFolder() },
                                            done: { [weak self] in self?.listWindow?.close() })
            listWindow = host(AnyView(view), measure: AnyView(view))
        }
    }

    func openAutomaticBackup(_ entry: AutomaticBackupItem) {
        Task {
            guard let found = await controller.automaticBackups().first(where: { $0.name == entry.name }) else { return }
            listWindow?.close()
            show(await controller.openAutomaticBackup(found))
        }
    }

    func automaticBackups() async -> [AutomaticBackupItem] {
        await controller.automaticBackups().map { AutomaticBackupItem(name: $0.name, created: $0.created, reason: $0.reason, size: $0.size) }
    }

    private func showBackupsFolder() {
        guard let folder = try? controller.environment.folders.make(.backups) else { return }
        NSWorkspace.shared.open(folder)
    }

    // MARK: ImportPerforming

    func importBackup(_ backup: BackupImport, choosing groups: Set<BackupPlan.Group>) async -> ImportSheetOutcome {
        Self.outcome(await controller.importBackup(backup, choosing: groups))
    }

    func undoImport(_ done: ImportDone) async -> ImportSheetOutcome {
        Self.outcome(await controller.undoImport(done))
    }

    /// The controller's result as the sheet shows it.
    nonisolated static func outcome(_ result: BackupImportResult) -> ImportSheetOutcome {
        switch result {
        case .imported(let done): .imported(done)
        case .undone(let undone): .undone(undone)
        case .notStarted(let phrase, let line): .notStarted(phrase, line)
        case .failed(let phrase): .failed(phrase)
        }
    }

    // MARK: Windows

    private func show(_ opened: BackupOpenResult) {
        switch opened {
        case .refused(let refusal):
            tellUser(ReviewWords.text(ReviewPhrase(refusal.title)), ReviewWords.text(refusal.phrase))
        case .review(let backup):
            let model = ImportSheetModel(backup: backup, context: context(), performer: self)
            let window = host(AnyView(ImportSheetView(model: model)), measure: AnyView(ImportSheetView(model: model, scrolls: false)))
            model.onClose = { [weak window] in window?.close() }
            imports[window] = model
            Task { await model.becameKey() }
        }
    }

    /// A small window in front, whose content refuses the click that makes it key (review F3).
    private func host(_ view: AnyView, measure: AnyView) -> NSWindow {
        let measuring = NSHostingView(rootView: measure)
        let room = (NSScreen.main?.visibleFrame.height ?? 900) - 80
        let size = measuring.fittingSize
        let height = min(size.height, room)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size.width, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        window.contentView = NoFirstClickHostingView(rootView: AnyView(view.frame(height: height).guardedLanguageRoot()))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let model = imports[window] else { return }
        Task { await model.becameKey() }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let model = imports[window] else { return }
        model.resignedKey()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        imports.removeValue(forKey: window)
        if window == listWindow { listWindow = nil }
    }
}

/// The recipes an import hands on (`BackupController.Environment.handOffRecipes`): each asks for approval on the review
/// sheet, one after the other; approving stores it with `"from": "backup"`. Undo Import calls the cancel: the sheets not
/// yet answered close, and their count goes back.
final class RecipeHandOff: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = Set<Int>()
    private var remaining: [Int: Int] = [:]
    private var next = 0
    /// Closes the open review windows of a hand-off.
    let closeOpen: @MainActor @Sendable (Int) -> Void
    let review: @MainActor @Sendable (ValidatedRecipe, ReviewSource, Int) async -> ReviewAnswer?
    let approve: @Sendable (Data) -> Void

    init(closeOpen: @escaping @MainActor @Sendable (Int) -> Void,
         review: @escaping @MainActor @Sendable (ValidatedRecipe, ReviewSource, Int) async -> ReviewAnswer?,
         approve: @escaping @Sendable (Data) -> Void) {
        self.closeOpen = closeOpen; self.review = review; self.approve = approve
    }

    func isCancelled(_ id: Int) -> Bool { lock.withLock { cancelled.contains(id) } }
    private func answered(_ id: Int) { lock.withLock { remaining[id, default: 1] -= 1 } }

    var handOff: BackupController.RecipeHandOff {
        { [self] recipes, source in
            lock.lock(); next += 1; let id = next; remaining[id] = recipes.count; lock.unlock()
            Task { @MainActor in
                for recipe in recipes {
                    if self.isCancelled(id) { break }
                    let answer = await self.review(recipe.recipe, source, id)
                    self.answered(id)
                    if answer == .approved, !self.isCancelled(id) {
                        let bytes = recipe.bytes
                        await Task.detached { self.approve(bytes) }.value
                    }
                }
            }
            return { [self] in
                lock.lock(); cancelled.insert(id); let left = remaining[id] ?? 0; lock.unlock()
                DispatchQueue.main.async { MainActor.assumeIsolated { self.closeOpen(id) } }
                return left
            }
        }
    }
}
