import AppKit
import UniformTypeIdentifiers
import OpenOrbitalCore

/// The app's side of the General page's recipe buttons (the pane has none). Work on files runs off the main thread;
/// every change ends with `changed` (the app loads again and tells the pane).
@MainActor
public final class AppRecipeManager: RecipeManaging {
    let arrivals: FileArrivals
    let approvals: RecipeApprovals
    /// Shows a review that needs no answer (a recipe's details).
    let show: @MainActor (RecipeReview) -> Void
    let changed: @MainActor () -> Void
    let context: ReviewContext
    private let work = DispatchQueue(label: "com.kdrtt.openorbital.recipes", qos: .userInitiated)

    public init(arrivals: FileArrivals, approvals: RecipeApprovals, context: ReviewContext,
                show: @escaping @MainActor (RecipeReview) -> Void, changed: @escaping @MainActor () -> Void) {
        self.arrivals = arrivals; self.approvals = approvals; self.context = context; self.show = show; self.changed = changed
    }

    static var recipeType: UTType { UTType(filenameExtension: RecipeValidator.fileExtension, conformingTo: .json) ?? .json }

    public func addRecipe() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.recipeType]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = StageBText.text("review.button.addRecipe")
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await arrivals.receive(urls, arrival: .finder) }
    }

    /// Opens "Add a Device…" (the app sets it: the window lives in the app).
    public var openAddDevice: (@MainActor () -> Void)?
    public func addDevice() { openAddDevice?() }

    public func review(waitingFile name: String) { Task { await arrivals.reviewWaiting(name) } }

    public func showDetails(id: String) {
        let approvals = self.approvals, context = self.context
        work.async {
            let recipe = approvals.approvedRecipe(id)
            let date = approvals.settings.recipesApproved[id]?.date
            let file = approvals.scan().files.first { $0.id == id }?.name
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let recipe {
                        self.show(.details(of: recipe, addedOn: ReviewWords.addedOn(date ?? Date()), context: context))
                    } else if let file {
                        // The approved copy changed: review the file in the Recipes folder again.
                        self.review(waitingFile: file)
                    }
                }
            }
        }
    }

    public func saveCopy(id: String) {
        let approvals = self.approvals
        work.async {
            let bytes = approvals.approvedRecipe(id) == nil ? nil
                : SafeFolder.entry(approvals.folders.approved, name: AppFolders.approvedName(id), limit: RecipeFolderScan.maxBytes)?.bytes
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let bytes else { tellUser(StageBText.text("general.saveCopy.failed"), StageBText.text("arrival.errorCode", ["code": "approved-copy-changed"])); return }
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = AppFolders.approvedName(id)
                    panel.allowedContentTypes = [Self.recipeType]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do { try bytes.write(to: url, options: .atomic) }
                    catch { tellUser(StageBText.text("general.saveCopy.failed"), ErrorCode.detail(error)) }
                }
            }
        }
    }

    public func remove(id: String) async throws {
        let approvals = self.approvals
        try await run { try approvals.remove(id: id) }
    }

    public func putBack(id: String) async throws {
        let approvals = self.approvals
        try await run { try approvals.putBack(id: id) }
    }

    public func moveToTrash(file name: String) async throws {
        guard !name.contains("/"), RecipeFolderScan.isRecipeName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = approvals.folders.recipes.appendingPathComponent(name)
        try await run { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    private func run(_ body: @escaping @Sendable () throws -> Void) async throws {
        let result: Result<Void, Error> = await withCheckedContinuation { done in work.async { done.resume(returning: Result { try body() }) } }
        changed()
        try result.get()
    }
}

/// A short message: an app sentence and an app detail (callers pass keyed text only).
@MainActor
func tellUser(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.runModal()
}
