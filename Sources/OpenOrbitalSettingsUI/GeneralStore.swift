import AppKit
import OpenOrbitalCore

// The General page's model (docs/history/DESIGN-stage-B.md 3 and 11.4; FigCraft frames G01–G03): the recipe lists, their
// switches, removing with its confirmation, Put Back, the problems; the backup section's actions; Start at Login. The
// app and the System Settings pane show the same page; only the app can add, review, remove or import (the pane's
// buttons for those open the app on this page).

/// What the backup section's buttons, and a backup file that arrives, do: the screens' side of step B11. Its calls
/// mirror the UI-less `BackupService` of the backup builder (`exportEverything(to:)`, `openBackup(_:fileName:)`,
/// `automaticBackups()`, `openAutomaticBackup(_:)`), so the real one is a thin layer over that service: it asks for a
/// file with a save or open panel, calls the service, and shows the import sheet (frames I01–I03) from its result.
/// Until then `BackupActionsStandIn` says "Not available yet.". Every call comes on the main thread.
@MainActor
public protocol BackupActions: AnyObject {
    /// "Export Everything…": a save panel, then `BackupService.exportEverything(to:)`.
    func exportEverything()
    /// "Import…": an open panel, the file's bytes read once, then `openBackup(_:fileName:)`.
    func importBackup()
    /// A backup file that arrived (double-click, Open With, a drop) or was chosen: its bytes, read once, and its name;
    /// `BackupService.openBackup(_:fileName:)`, then the import sheet (or the refusal).
    func openBackup(_ data: Data, fileName: String?)
    /// "Automatic Backups…": the list of automatic backups (frame I03).
    func showAutomaticBackups()
    /// "Restore…" on one automatic backup: `BackupService.openAutomaticBackup(_:)`, then the import sheet, all groups ticked.
    func openAutomaticBackup(_ entry: AutomaticBackupItem)
    /// The automatic backups, newest first (`BackupService.automaticBackups()`); the General page shows the first three.
    func automaticBackups() async -> [AutomaticBackupItem]
}

/// One automatic backup as the screens list it: the fields of the backup builder's `AutomaticBackups.Entry`, by the same
/// names, so the real `BackupActions` maps one to the other field by field.
public struct AutomaticBackupItem: Hashable, Sendable {
    /// The file's name in `Backups/`.
    public var name: String
    public var created: Date
    public var reason: Backup.Reason
    /// Bytes on disk.
    public var size: Int
    public init(name: String, created: Date, reason: Backup.Reason, size: Int) {
        self.name = name; self.created = created; self.reason = reason; self.size = size
    }
}

/// Until step B11 is joined: every backup button says "Not available yet.".
@MainActor
public final class BackupActionsStandIn: BackupActions {
    /// Shows the message (tests: record it).
    let tell: @MainActor () -> Void
    public init() {
        tell = {
            let alert = NSAlert()
            alert.messageText = StageBText.text("general.backup.notAvailable")
            alert.informativeText = StageBText.text("general.backup.notAvailable.detail")
            alert.runModal()
        }
    }
    init(tell: @escaping @MainActor () -> Void) { self.tell = tell }
    public func exportEverything() { tell() }
    public func importBackup() { tell() }
    public func openBackup(_ data: Data, fileName: String?) { tell() }
    public func showAutomaticBackups() { tell() }
    public func openAutomaticBackup(_ entry: AutomaticBackupItem) { tell() }
    public func automaticBackups() async -> [AutomaticBackupItem] { [] }
}

/// The pane's backup buttons: each opens the app on the General page (the pane never imports or writes a backup).
@MainActor
final class OpenAppBackupActions: BackupActions {
    let open: @MainActor () -> Void
    init(open: @escaping @MainActor () -> Void) { self.open = open }
    func exportEverything() { open() }
    func importBackup() { open() }
    func openBackup(_ data: Data, fileName: String?) { open() }
    func showAutomaticBackups() { open() }
    func openAutomaticBackup(_ entry: AutomaticBackupItem) { open() }
    func automaticBackups() async -> [AutomaticBackupItem] { [] }
}

/// What only the app can do with recipes (the pane has none of it). Every call comes on the main thread; the work on
/// files runs off it.
@MainActor
public protocol RecipeManaging: AnyObject {
    /// "Add Recipe…": an open panel, then a review sheet per file.
    func addRecipe()
    /// "Add a Device…": the window that teaches the app a device and makes its recipe.
    func addDevice()
    /// "Review…" on a waiting file of the Recipes folder.
    func review(waitingFile name: String)
    /// "Show Details…": the added recipe's review content, read only.
    func showDetails(id: String)
    /// Removes an added recipe (after the confirmation): `RecipeApprovals.remove`, off the main thread.
    func remove(id: String) async throws
    /// Put Back: `RecipeApprovals.putBack`, off the main thread.
    func putBack(id: String) async throws
    /// Moves an unreadable file of the Recipes folder to the Trash.
    func moveToTrash(file name: String) async throws
    /// "Save a Copy…": the approved bytes, written where the user chooses in a save panel.
    func saveCopy(id: String)
}

/// The Start at Login switch: the app reads and sets its login item; the pane has none (its row opens the app).
public struct StartAtLogin {
    public var isOn: () -> Bool
    /// Sets it; returns what it is afterwards.
    public var set: (Bool) -> Bool
    public init(isOn: @escaping () -> Bool, set: @escaping (Bool) -> Bool) { self.isOn = isOn; self.set = set }
}

/// An added recipe as the General page lists it.
public struct AddedRecipeRow: Identifiable, Hashable {
    public enum Kind: Hashable { case app, icons, language, device }
    public var id: String
    /// File text: drawn quoted.
    public var name: FileText
    public var kind: Kind
    public var version: FileText?
    public var points: Int
    public var icons: Int
    public var on: Bool
    public var setAside: Bool

    /// The row's title: what kind of recipe it is (app text).
    var kindKey: String {
        switch kind {
        case .app: "general.recipes.added.kindApp"
        case .icons: "general.recipes.added.kindIcons"
        case .language: "general.recipes.added.kindLanguage"
        case .device: "general.recipes.kind.device"
        }
    }

    var kindSymbol: String {
        switch kind {
        case .app: "puzzlepiece.extension"
        case .icons: "photo"
        case .language: "globe"
        case .device: "rotate.3d"
        }
    }
}

/// A recipe that comes with the app. Made only from a built-in recipe (review F2): an added recipe named "Claude" can
/// never become one of these rows, which draw their name as the app's own text.
public struct BuiltInRecipeRow: Identifiable, Hashable {
    public enum Kind: Hashable { case app, device }
    public let id: String
    public let name: String
    public let kind: Kind
    public let app: String?
    public let on: Bool
    /// The name of the added recipe that replaces this one while it is on (`replaces`), as file text; nil when none does.
    public let replacedBy: FileText?

    /// Nil for a recipe that does not come with the app.
    init?(_ recipe: ValidatedRecipe, on: Bool, registry: RecipeRegistry = .current) {
        guard recipe.source == .builtIn else { return nil }
        id = recipe.id; self.on = on
        replacedBy = registry.replacement(of: recipe.id).map { .value($0.recipe.header.name) }
        if let app = recipe.app { name = RecipeTexts.shown(app.name, recipe: recipe.id, field: "name", registry: registry, shippedOnly: true); kind = .app; self.app = app.app }
        else if let device = recipe.device { name = device.guardedName(registry: registry); kind = .device; app = nil }
        else { return nil }
    }
}

/// What an error is, for a message: an app sentence's code, never the error's own description (review F1: a refusal's
/// finished English can hold a name the file chose).
enum ErrorCode {
    static func of(_ error: Error) -> String {
        switch error {
        case let approval as RecipeApprovals.ApprovalError:
            switch approval {
            case .refused(let refusal): return refusal.code
            case .deviceRecipe: return RecipeProblem.UnreadableCode.deviceRecipeLater
            case .otherKind: return RecipeProblem.UnreadableCode.otherKind
            case .notAdded: return "not-added"
            case .approvedCopyChanged: return "approved-copy-changed"
            case .cannotPlace: return "cannot-place"
            }
        case let refusal as RecipeError: return refusal.code
        case is AppFolders.FolderError: return "folder"
        default:
            let ns = error as NSError
            return "\(ns.domain) \(ns.code)"
        }
    }

    /// "Code: …", for an alert's informative text.
    static func detail(_ error: Error) -> String { StageBText.text("arrival.errorCode", ["code": of(error)]) }
}

@MainActor
public final class GeneralStore: ObservableObject {
    public let settings: SettingsStore
    public let registry: RecipeRegistry
    /// Nil in the pane: there, adding, reviewing, removing and trashing open the app instead.
    public let manager: RecipeManaging?
    public let backup: BackupActions
    public let startAtLogin: StartAtLogin?
    /// What the app's side of "AI assistants" does now; nil in the pane.
    public let assistants: AssistantsModel?
    /// The MCP helper in the app bundle, for the text the user copies; nil when there is none.
    public let assistantHelper: URL?
    /// Reads the Recipes folder for the waiting list (writes nothing), off the main thread. Nil: no list.
    private let approvals: RecipeApprovals?
    /// Opens the app on the General page (the pane's buttons; tests record it).
    private let openApp: @MainActor () -> Void
    private let work = DispatchQueue(label: "com.kdrtt.openorbital.general", qos: .userInitiated)
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    /// Files in the Recipes folder that wait for review (by file name; only the name and the quoted `name` are shown).
    @Published public private(set) var waiting: [RecipeFolderScan.Result.File] = []
    /// The recipe being removed: the confirmation is open.
    @Published public var removing: AddedRecipeRow?
    /// A short message after something failed.
    @Published public var message: (title: String, detail: String)?
    @Published public private(set) var loginOn: Bool
    /// Why each unreadable file of the Recipes folder was refused, by file name, as the sheet says it (review F1): from
    /// the validator's code and field, read again off the main thread, never from the problem's finished sentence.
    @Published public private(set) var refusals: [String: ReviewPhrase] = [:]
    /// The newest automatic backups (the Backup section's rows), read with `refreshBackups()`.
    @Published public private(set) var backups: [AutomaticBackupItem] = []

    public var canManage: Bool { manager != nil }

    public init(settings: SettingsStore, registry: RecipeRegistry? = nil, manager: RecipeManaging?, backup: BackupActions? = nil,
                startAtLogin: StartAtLogin?, approvals: RecipeApprovals?, assistants: AssistantsModel? = nil, assistantHelper: URL? = nil,
                openApp: (@MainActor () -> Void)? = nil) {
        self.assistants = assistants
        self.assistantHelper = assistantHelper
        self.settings = settings
        self.registry = registry ?? settings.registry
        self.manager = manager
        self.startAtLogin = startAtLogin
        self.approvals = approvals
        let open = openApp ?? { GeneralStore.openAppOnRecipes() }
        self.openApp = open
        self.backup = backup ?? (manager == nil ? OpenAppBackupActions(open: open) : BackupActionsStandIn())
        loginOn = startAtLogin?.isOn() ?? false
        observer = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: self.registry, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    /// The pane's way into the app: asks the app to show General › Recipes, then opens it.
    public static func openAppOnRecipes() {
        DistributedNotificationCenter.default().postNotificationName(SettingsLink.showRecipes, object: nil, userInfo: nil, deliverImmediately: true)
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SettingsLink.domain) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Lists

    /// Added recipes in use or switched off, then those set aside.
    public var added: [AddedRecipeRow] {
        let off = settings.recipesOff
        func row(_ recipe: ValidatedRecipe, setAside: Bool) -> AddedRecipeRow {
            AddedRecipeRow(id: recipe.id, name: .value(recipe.recipe.header.name), kind: recipe.device != nil ? .device : (recipe.iconSet != nil ? .icons : (recipe.language != nil ? .language : .app)),
                           version: recipe.recipe.header.version.map(FileText.value), points: recipe.sensitivePoints.filter { $0.severity != .note }.count,
                           icons: recipe.iconSet?.icons.count ?? 0, on: !setAside && !off.contains(recipe.id), setAside: setAside)
        }
        return registry.userRecipes.map { row($0, setAside: false) } + registry.setAsideRecipes.map { row($0, setAside: true) }
    }

    /// The recipes that come with the app: apps, then devices.
    public var builtIn: [BuiltInRecipeRow] {
        let off = settings.recipesOff
        let all = registry.allRecipes.filter { $0.source == .builtIn }
        let rows = all.compactMap { BuiltInRecipeRow($0, on: !off.contains($0.id), registry: registry) }
        return rows.filter { $0.kind == .app } + rows.filter { $0.kind == .device }
    }

    public var problems: [RecipeProblem] { registry.problems }

    // MARK: Switches

    /// The same switch for built-in and added recipes (`recipes.off`); a set-aside recipe has none that works.
    public func setOn(_ id: String, _ on: Bool) {
        guard !registry.setAsideRecipes.contains(where: { $0.id == id }) else { return }
        settings.setRecipe(id, on: on)
    }

    public func setLogin(_ on: Bool) {
        guard let startAtLogin else { openApp(); return }
        loginOn = startAtLogin.set(on)
    }

    // MARK: The waiting list

    /// Reads the Recipes folder again, off the main thread (it writes nothing), and shows its waiting files.
    public func refreshWaiting() {
        guard let approvals else { return }
        work.async { [weak self] in
            let waiting = approvals.scan().waiting
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.waiting = waiting; self?.refreshRefusals() } }
        }
    }

    /// The app's loader hands over each scan's waiting files.
    public func setWaiting(_ files: [RecipeFolderScan.Result.File]) { waiting = files; refreshRefusals() }

    /// Reads the refusal of every unreadable file again, off the main thread (it writes nothing).
    public func refreshRefusals() {
        guard let folder = approvals?.folders.recipes else { return }
        let files = registry.problems.compactMap { problem -> String? in if case .unreadable(let file, _, _) = problem { file } else { nil } }
        guard !files.isEmpty else { refusals = [:]; return }
        work.async { [weak self] in
            var found: [String: ReviewPhrase] = [:]
            for file in files {
                guard let bytes = SafeFolder.entry(folder, name: file, limit: RecipeFolderScan.maxBytes)?.bytes else { continue }
                do { _ = try RecipeValidator.read(bytes, source: .user) } catch let error as RecipeError { found[file] = RecipeReview.refusalPhrase(error) } catch {}
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refusals = found } }
        }
    }

    /// A problem's reason as the sheet says it.
    public func refusal(file: String, code: String) -> ReviewPhrase { refusals[file] ?? RecipeReview.refusalPhrase(code: code) }

    /// Reads the automatic backups again (the backup builder's service reads its folder off the main thread).
    public func refreshBackups() async {
        backups = Array(await backup.automaticBackups().filter { $0.reason != .export }.prefix(3))
    }


    // MARK: Actions (the app's; the pane opens the app)

    public func addRecipe() { if let manager { manager.addRecipe() } else { openApp() } }
    public func addDevice() { if let manager { manager.addDevice() } else { openApp() } }
    public func review(waitingFile name: String) { if let manager { manager.review(waitingFile: name) } else { openApp() } }
    public func showDetails(_ id: String) { if let manager { manager.showDetails(id: id) } else { openApp() } }
    public func saveCopy(_ id: String) { if let manager { manager.saveCopy(id: id) } else { openApp() } }

    /// "Remove…": the confirmation (G03); in the pane, the app opens instead.
    public func requestRemove(_ id: String) {
        guard canManage else { openApp(); return }
        guard !settings.isReadOnly else { return }
        removing = added.first { $0.id == id }
    }

    /// The confirmation's Remove Recipe.
    public func confirmRemove() async {
        guard let manager, let row = removing else { return }
        guard !settings.isReadOnly else { return }
        removing = nil
        do { try await manager.remove(id: row.id) } catch { tell("general.remove.failed", error) }
        refreshWaiting()
    }

    public func putBack(_ id: String) async {
        guard let manager else { openApp(); return }
        guard !settings.isReadOnly else { return }
        do { try await manager.putBack(id: id) } catch { tell("arrival.approveFailed", error) }
        refreshWaiting()
    }

    public func moveToTrash(file name: String) async {
        guard let manager else { openApp(); return }
        guard !settings.isReadOnly else { return }
        do { try await manager.moveToTrash(file: name) } catch { tell("general.trash.failed", error) }
        refreshWaiting()
    }

    private func tell(_ key: String, _ error: Error) {
        message = (StageBText.text(key), ErrorCode.detail(error))
    }

    /// How many of the user's keys use an added recipe's commands or blocks (the remove confirmation says so).
    public func keysUsing(_ id: String) -> Int {
        guard let app = (registry.recipe(id: id) ?? registry.setAsideRecipes.first { $0.id == id })?.app else { return 0 }
        let commands = Set(app.commands.map(\.id)), kinds = Set(app.blocks.map(\.kind))
        return KeyUsage.count(in: settings.layouts, blockKinds: kinds) { action in
            if case .command(let command) = action { return commands.contains(command) }
            return false
        }
    }

    // MARK: Finder (reading only: allowed in the pane too)

    public func showRecipesFolder() {
        guard let folders = try? AppFolders.standard(), (try? folders.make(.recipes)) != nil else { return }
        NSWorkspace.shared.open(folders.recipes)
    }

    /// Shows a file of the Recipes folder in Finder (an unreadable file, or an added recipe's copy).
    public func showInFinder(file name: String) {
        guard let folders = try? AppFolders.standard(), !name.contains("/") else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folders.recipes.appendingPathComponent(name)])
    }

    /// Shows an added recipe's file in the Recipes folder (the name the app gave it, else the folder).
    public func showInFinder(recipe id: String) {
        guard let folders = try? AppFolders.standard() else { return }
        let name = AppFolders.approvedName(id)
        if FileManager.default.fileExists(atPath: folders.recipes.appendingPathComponent(name).path) { showInFinder(file: name) }
        else { showRecipesFolder() }
    }
}

/// A button under a problem row (docs/history/DESIGN-stage-B.md 3.5).
public enum ProblemButton: Hashable, Sendable {
    case showInFinder(file: String), moveToTrash(file: String), removeMine(id: String), remove(id: String), putBack(id: String),
         review(id: String), showFolder

    /// Its label's key.
    public var key: String {
        switch self {
        case .showInFinder, .showFolder: "general.problem.button.showInFinder"
        case .moveToTrash: "general.problem.button.moveToTrash"
        case .removeMine: "general.problem.button.removeMine"
        case .remove: "general.problem.button.remove"
        case .putBack: "general.problem.button.putBack"
        case .review: "general.recipes.button.review"
        }
    }

    /// True for a button that changes files or approvals: in the pane it opens the app instead.
    public var needsApp: Bool {
        switch self {
        case .showInFinder, .showFolder: false
        default: true
        }
    }
}

extension RecipeProblem {
    /// The General page's row text key (`general.problem.*`).
    public var rowKey: String {
        switch self {
        case .unreadable: "general.problem.unreadable"
        case .setAside: "general.problem.setAside"
        case .clash: "general.problem.clash"
        case .missing: "general.problem.missing"
        case .approvedCopyChanged: "general.problem.approvedCopyChanged"
        case .tooMany: "general.problem.tooMany"
        case .tooManyApproved: "general.problem.tooManyApproved"
        case .builtInBroken: "general.problem.builtInBroken"
        }
    }

    /// The row's buttons, as the design's table (3.5) has them.
    public var buttons: [ProblemButton] {
        switch self {
        case .unreadable(let file, _, _): [.showInFinder(file: file), .moveToTrash(file: file)]
        case .setAside(let id, _, _, _): [.removeMine(id: id)]
        case .clash(let id, _, _, _): [.remove(id: id)]
        case .missing(let id, _): [.putBack(id: id), .remove(id: id)]
        case .approvedCopyChanged(let id, _): [.review(id: id), .remove(id: id)]
        case .tooMany: [.showFolder]
        case .tooManyApproved, .builtInBroken: []
        }
    }
}

extension GeneralStore {
    /// A problem's button was pressed.
    public func press(_ button: ProblemButton) async {
        switch button {
        case .showInFinder(let file): showInFinder(file: file)
        case .showFolder: showRecipesFolder()
        case .moveToTrash(let file): await moveToTrash(file: file)
        case .removeMine(let id), .remove(let id): requestRemove(id)
        case .putBack(let id): await putBack(id)
        case .review(let id): showDetails(id)
        }
    }
}

/// Counts the user's keys whose action or block a test picks (for the remove confirmation and an update's note).
public enum KeyUsage {
    public static func count(in layouts: DeviceLayouts, blockKinds: Set<String>, uses: (Action) -> Bool) -> Int {
        var count = 0
        func add(_ blocks: [Block]) {
            for block in blocks {
                if blockKinds.contains(block.kind) { count += block.keys.count; continue }
                count += block.keys.filter { uses(block.action(for: $0)) }.count
            }
        }
        for layout in layouts.layouts + layouts.contextLayouts {
            add(layout.blocks)
            count += layout.keys.values.filter(uses).count
        }
        add(layouts.pinned)
        return count
    }
}
