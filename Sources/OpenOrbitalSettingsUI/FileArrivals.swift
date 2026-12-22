import AppKit
import OpenOrbitalCore
import OpenOrbitalProviders

/// Every way a file reaches the app ends here (docs/history/DESIGN-stage-B.md 1.2): a double-click or "Open With"
/// (`application(_:open:)`), a drop on the settings window or the menu-bar icon, "Add Recipe…" (an open panel), and
/// "Review…" on a file waiting in the Recipes folder, and the settings' "Open a Screen File…". The bytes are read ONCE,
/// off the main thread; those bytes are what the sheet shows and what is approved (a file changed on disk meanwhile
/// changes nothing). A recipe goes to `RecipeInbox.review`, then `RecipeApprovals.approve`; a screen file goes to the same sheet ("Use this screen?") and, approved, into
/// `SettingsStore.importApprovedLayout`, the one function that puts a screen file into the settings; a backup file goes
/// to `BackupActions`. Only the app has one: the pane never receives a file.
@MainActor
public final class FileArrivals {
    public enum Kind: Equatable, Sendable { case recipe, layout, backup }

    /// The kind of a file by its extension; nil for a file the app does not take.
    public nonisolated static func kind(of name: String) -> Kind? {
        switch (name as NSString).pathExtension.lowercased() {
        case RecipeValidator.fileExtension: .recipe
        case LayoutFile.fileExtension: .layout
        case backupExtension: .backup
        default: nil
        }
    }

    public nonisolated static let backupExtension = "openorbital-backup"
    /// The largest file read: a backup's limit (32 MB); recipes and layouts are refused far below it by their validators.
    public nonisolated static let readLimit = 32 * 1024 * 1024

    let inbox: RecipeInbox
    let approvals: RecipeApprovals
    let settings: SettingsStore
    /// Late-bound: the backup builder's actions (or the stand-in).
    let backup: @MainActor () -> BackupActions
    /// Reads a file's bytes (at most `readLimit + 1`); nil when it can't be read. Runs off the main thread.
    let read: @Sendable (URL) -> Data?
    /// Tells the user something short (a title and a detail).
    let tell: @MainActor (String, String) -> Void
    /// Hands the next sheet its pictures (a proposed screen); called just before the review.
    let prepare: @MainActor (ReviewPictures?) -> Void
    /// The two pictures of a screen file (the file, the device, the screen it replaces): the device's renderer, from the app.
    let pictures: @MainActor (ValidatedLayout, String, LayoutScope) -> ReviewPictures?
    /// After an approval or an import: the app reloads its recipes and tells the pane.
    let changed: @MainActor () -> Void
    private let work = DispatchQueue(label: "com.kdrtt.openorbital.arrivals", qos: .userInitiated)
    /// One arrival at a time: sheets come one after the other.
    private var last: Task<Void, Never>?

    public init(inbox: RecipeInbox, approvals: RecipeApprovals, settings: SettingsStore, backup: @escaping @MainActor () -> BackupActions,
                read: @escaping @Sendable (URL) -> Data? = FileArrivals.readFile,
                tell: @escaping @MainActor (String, String) -> Void,
                prepare: @escaping @MainActor (ReviewPictures?) -> Void = { _ in },
                pictures: @escaping @MainActor (ValidatedLayout, String, LayoutScope) -> ReviewPictures? = { _, _, _ in nil },
                changed: @escaping @MainActor () -> Void = {}) {
        self.inbox = inbox; self.approvals = approvals; self.settings = settings; self.backup = backup
        self.read = read; self.tell = tell; self.prepare = prepare; self.pictures = pictures; self.changed = changed
    }

    /// Reads a plain file given by the user (never through a link at its last component), up to `readLimit + 1` bytes.
    public nonisolated static func readFile(_ url: URL) -> Data? {
        let file = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        return try? handle.read(upToCount: readLimit + 1) ?? Data()
    }

    /// Files that arrived (a double-click, Open With, a drop, an open panel). Files of another kind are left alone.
    public func receive(_ urls: [URL], arrival: ReviewSource.Arrival) async {
        let files = urls.filter { Self.kind(of: $0.lastPathComponent) != nil }
        await serially {
            for (index, url) in files.enumerated() {
                let data = await self.readOffMain(url)
                await self.handle(data, name: url.lastPathComponent, kind: Self.kind(of: url.lastPathComponent)!, arrival: arrival,
                                  queue: (index + 1, files.count))
            }
        }
    }

    /// "Open a Screen File…" in the settings: the chosen file goes to the same reader and sheet as a dropped one, but
    /// replaces `scope` (the screen the user was configuring) instead of the app the file names. Read as a screen file
    /// whatever its extension (the open panel also offers `.json`).
    public func receiveScreenFile(_ url: URL, into scope: LayoutScope) async {
        await serially {
            let data = await self.readOffMain(url)
            await self.handle(data, name: url.lastPathComponent, kind: .layout, arrival: .finder, queue: nil, into: scope)
        }
    }

    /// "Add Screens…" on an app's page: the screens Open Orbital brings that the user has nothing for yet, through the same
    /// validator and sheet as a file. What is left to add is worked out here, when the sheet's turn comes.
    public func receiveReadyScreens(forApp app: String) async {
        await serially {
            guard let set = ReadyScreens.missing(forApp: app, in: self.settings.layouts), let data = try? set.encoded() else { return }
            await self.handle(data, name: "\(set.name).\(LayoutFile.fileExtension)", kind: .layout, arrival: .builtIn, queue: nil)
        }
    }

    /// "Review…" on a file waiting in the Recipes folder: read from the app's own folder, through `SafeFolder`.
    public func reviewWaiting(_ name: String) async {
        let folder = approvals.folders.recipes
        await serially {
            let data: Data? = await withCheckedContinuation { done in
                self.work.async { done.resume(returning: SafeFolder.entry(folder, name: name, limit: RecipeFolderScan.maxBytes)?.bytes) }
            }
            await self.handle(data, name: name, kind: .recipe, arrival: .folder, queue: nil)
        }
    }

    /// A recipe the app itself made ("Add a Device…"): the same validator, sheet and approval as a file. True when the user
    /// approved it and it was stored.
    public func reviewMade(_ data: Data, id: String) async -> Bool {
        guard !settings.isReadOnly else { return false }
        let result = Recorded<Bool>(false)
        await serially { result.value = await self.recipe(data, name: AppFolders.approvedName(id), arrival: .addDevice, queue: nil) }
        return result.value
    }

    @MainActor private final class Recorded<T> { var value: T; init(_ value: T) { self.value = value } }

    func serially(_ body: @escaping @MainActor () async -> Void) async {
        let previous = last
        let task = Task { @MainActor in
            await previous?.value
            await body()
        }
        last = task
        await task.value
    }

    private func readOffMain(_ url: URL) async -> Data? {
        let read = self.read
        return await withCheckedContinuation { done in work.async { done.resume(returning: read(url)) } }
    }

    func offMain<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in work.async { done.resume(returning: body()) } }
    }

    func handle(_ data: Data?, name: String, kind: Kind, arrival: ReviewSource.Arrival, queue: (Int, Int)?,
                into target: LayoutScope? = nil) async {
        guard let data else {
            tell(StageBText.text("arrival.approveFailed"), StageBText.text("arrival.cannotRead"))
            return
        }
        // Settings saved by a newer Open Orbital: nothing is added or imported (docs/history/DESIGN-stage-B.md 6.7).
        if kind != .backup, settings.isReadOnly {
            tell(StageBText.text("arrival.approveFailed"), StageBText.text(SettingsFormat.readOnlySentence.key.rawValue))
            return
        }
        switch kind {
        case .recipe: _ = await recipe(data, name: name, arrival: arrival, queue: queue)
        case .layout: await layout(data, name: name, arrival: arrival, queue: queue, into: target)
        case .backup: backup().openBackup(data, fileName: name)
        }
    }

    /// True when the user approved the recipe and it was stored.
    private func recipe(_ data: Data, name: String, arrival: ReviewSource.Arrival, queue: (Int, Int)?) async -> Bool {
        let approvals = self.approvals
        // The validator, and whether these exact bytes are added already, off the main thread.
        let checked: (subject: ReviewSubject, already: ValidatedRecipe?) = await offMain {
            do {
                let recipe = try RecipeValidator.read(data, source: .user)
                if recipe.device != nil && !RecipeInbox.acceptsDeviceRecipes { return (.deviceRecipeFromFile, nil) }
                let same = approvals.settings.recipesApproved[recipe.id]?.sha256 == RecipeHash.sha256(data) && approvals.approvedRecipe(recipe.id) != nil
                return (.recipe(recipe), same ? recipe : nil)
            } catch let error as RecipeError {
                return (.refusedRecipe(error), nil)
            } catch {
                return (.refusedRecipe(.notJSON), nil)
            }
        }
        if let already = checked.already {
            // Design 2.5: no sheet. The title is the app's sentence; the name and version follow an app word, quoted and
            // isolated, in the detail (review F4).
            let header = already.recipe.header
            let detail = header.version.map { StageBText.text("arrival.alreadyAdded.detail", ["name": ReviewInk.isolated(.value(header.name)),
                                                                                               "version": ReviewInk.isolated(.value($0))]) }
                ?? StageBText.text("arrival.alreadyAdded.detailNoVersion", ["name": ReviewInk.isolated(.value(header.name))])
            tell(StageBText.text("arrival.alreadyAdded.title"), detail)
            return false
        }
        prepare(nil)
        guard let answer = try? await inbox.review(checked.subject, source: .file(name: name, arrival: arrival),
                                                   queue: queue.map { (position: $0.0, total: $0.1) }),
              answer == .approved, case .recipe = checked.subject else { return false }
        // Approve the bytes that were read and shown, never the file again.
        let result: Result<Void, Error> = await offMain {
            Result { _ = try approvals.approve(data, from: arrival == .folder ? .folder : .file, fileName: arrival == .folder ? name : nil) }
        }
        changed()
        if case .failure(let error) = result { tell(StageBText.text("arrival.approveFailed"), ErrorCode.detail(error)); return false }
        return true
    }

    /// A screen file: checked, shown on the sheet, and only when approved handed to the settings. `target` is the scope
    /// "Open a Screen File…" imports into; nil (a dropped or opened file) means the app and mode the file names.
    private func layout(_ data: Data, name: String, arrival: ReviewSource.Arrival, queue: (Int, Int)?, into target: LayoutScope?) async {
        let device = SettingsStore.layoutDevice
        let subject: ReviewSubject = await offMain {
            do {
                switch try LayoutValidator.readFile(data, device: device) {
                case .one(let layout): return .layout(layout, device: device, scope: target ?? ApprovedScreenFile.scope(of: layout.file))
                // Version 2: every screen goes to the app and mode it names, also from "Open a Screen File…".
                case .set(let set): return .screens(set, device: device)
                }
            } catch let error as LayoutFile.ReadError {
                return .refusedLayout(error)
            } catch let error as RecipeError {
                return .refusedLayout(.refused(error))
            } catch {
                return .refusedLayout(.notALayout)
            }
        }
        if case .layout(let layout, let device, let scope) = subject { prepare(pictures(layout, device, scope)) } else { prepare(nil) }
        guard let answer = try? await inbox.review(subject, source: .file(name: name, arrival: arrival),
                                                   queue: queue.map { (position: $0.0, total: $0.1) }),
              answer == .approved else { return }
        switch subject {
        case .layout(let layout, _, let scope):
            // The checked file and the scope the sheet named, never the file again.
            if let message = settings.importApprovedLayout(ApprovedScreenFile(file: layout.file, scope: scope)) { tell(message, "") }
        case .screens(let set, _):
            // All the screens the sheet named, in one change. Of the screens Open Orbital brings, only those the user still has
            // nothing for: the settings stay usable while the sheet is open.
            var file = set.file
            if arrival == .builtIn {
                guard let missing = ReadyScreens.missing(forApp: file.app, in: settings.layouts, sets: [file]) else { return }
                file = missing
            }
            if let message = settings.importApprovedScreenSet(ApprovedScreenSet(file: file)) { tell(message, "") }
        case .recipe, .refusedRecipe, .refusedLayout, .deviceRecipeFromFile: return
        }
        changed()
    }
}

/// How the review of an assistant's proposal ended (stage E).
public enum ProposalOutcome: Equatable, Sendable {
    case done, failed, undecided
    case declined(reply: String?)
}

extension FileArrivals {
    /// An AI assistant's proposal the user opened from the menu or the General page (docs/history/DESIGN-mcp.md 3.13 and 3.14): the
    /// same sheet as a file's, in its proposal form, and the same two ways in. `bytes`: a recipe's exact bytes, the ones
    /// the validator read. Nothing is written before the user's Add Recipe or Replace; a screen gets its automatic backup
    /// first, and a backup that fails stops the change.
    public func review(proposal subject: ReviewSubject, bytes: Data?, source: ReviewSource, backUp: @escaping @Sendable () throws -> Void) async -> ProposalOutcome {
        guard source.isProposal else { return .undecided }
        var outcome = ProposalOutcome.undecided
        await serially { outcome = await self.proposal(subject, bytes, source, backUp) }
        return outcome
    }

    private func proposal(_ subject: ReviewSubject, _ bytes: Data?, _ source: ReviewSource, _ backUp: @escaping @Sendable () throws -> Void) async -> ProposalOutcome {
        if case .layout(let layout, let device, let scope) = subject { prepare(pictures(layout, device, scope)) } else { prepare(nil) }
        guard let answer = try? await inbox.review(subject, source: source) else { return .undecided }
        switch answer {
        case .cancelled: return .undecided
        case .declined(let reply): return .declined(reply: reply?.text)
        case .approved: break
        }
        // Settings saved by a newer Open Orbital meanwhile: nothing is added.
        guard !settings.isReadOnly else {
            tell(StageBText.text("arrival.approveFailed"), StageBText.text(SettingsFormat.readOnlySentence.key.rawValue))
            return .failed
        }
        let approvals = self.approvals
        let result: Result<Void, Error>
        switch subject {
        case .recipe:
            guard let bytes else { return .failed }
            result = await offMain { Result { _ = try approvals.approve(bytes, from: .assistant) } }
        case .layout(let layout, _, let scope):
            result = await offMain { Result { try backUp() } }
            if case .success = result, let message = settings.importApprovedLayout(ApprovedScreenFile(file: layout.file, scope: scope)) { tell(message, "") }
        case .screens(let set, _):
            result = await offMain { Result { try backUp() } }
            if case .success = result, let message = settings.importApprovedScreenSet(ApprovedScreenSet(file: set.file)) { tell(message, "") }
        case .refusedRecipe, .refusedLayout, .deviceRecipeFromFile: return .failed
        }
        changed()
        if case .failure(let error) = result {
            tell(StageBText.text("arrival.approveFailed"), ErrorCode.detail(error))
            return .failed
        }
        return .done
    }
}

/// A screen file the user approved on the review sheet, and the screen it replaces. Only this file makes one (its
/// initializer is file-private), and only after the sheet's answer is `.approved`: `SettingsStore.importApprovedLayout`
/// takes nothing else, so no way in skips the review (`StageCScreenFileTests` scans the sources for it).
public struct ApprovedScreenFile: Sendable {
    let file: LayoutFile
    let scope: LayoutScope

    fileprivate init(file: LayoutFile, scope: LayoutScope) { self.file = file; self.scope = scope }

    /// The scope a file names: its app (and mode), or Any Application when it names none.
    nonisolated static func scope(of file: LayoutFile) -> LayoutScope {
        file.app.map { app in file.context.map { .appContext(app, context: $0) } ?? .app(app) } ?? .anyApp
    }
}

/// A version 2 screen file the user approved on the review sheet: every screen goes to the app and mode it names. Made only
/// here, after `.approved`, as `ApprovedScreenFile`.
public struct ApprovedScreenSet: Sendable {
    let file: ScreenSetFile

    fileprivate init(file: ScreenSetFile) { self.file = file }
}

/// What the review sheet looks up, answered from macOS, the registry and the stored settings. The closures run on the
/// inbox's executor, off the main thread.
public enum LiveReviewContext {
    /// `connectedDevice`: the name a connected device with these ids gives itself (the app asks the IORegistry; the pane and
    /// tests know none).
    public nonisolated static func make(approvals: RecipeApprovals, defaults: UserDefaults, registry: RecipeRegistry = .shared,
                                        connectedDevice: @escaping @Sendable (DeviceRecipe.Match) -> String? = { _ in nil }) -> ReviewContext {
        let device = DeviceKind.spaceMouseEnterprise.settingsKey
        let suite = UncheckedDefaults(defaults)
        @Sendable func layouts() -> DeviceLayouts {
            DeviceLayouts.load(from: suite.value, device: device, defaultScreens: ProviderScreens.all(device: device, showSessions: AppSettings(defaults: suite.value).showSessions))
        }
        var context = ReviewContext(
            appName: { bundle in NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map {
                FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } },
            deviceName: { registry.device(settingsKey: $0).map { $0.guardedName(registry: registry) } },
            keyName: { key, id in registry.device(settingsKey: key)?.guardedLabel(ofKey: id, registry: registry) },
            connectedDevice: connectedDevice,
            commandLabel: { id in
                registry.allRecipes.filter { $0.source == .builtIn }.compactMap(\.app).flatMap(\.commands).first { $0.id == id }?.label
            },
            keysUsing: { id in
                KeyUsage.count(in: layouts(), blockKinds: []) { if case .command(let command) = $0 { command == id } else { false } }
            },
            approved: { approvals.approvedRecipe($0) },
            currentScreen: { _, scope in
                let all = layouts()
                var keys: [String: Action] = [:]
                for key in EnterpriseKeyID.sideKeys { keys[key.rawValue] = all.sideKey(key.rawValue, in: scope) }
                return ReviewScreen(blocks: all.screen(scope).blocks, keys: keys)
            },
            iconPrefixInUse: { prefix, id in
                let icons = BuiltBlockLibrary.load(from: suite.value).compactMap { block -> String? in
                    if case .line(let name) = block.icon { return name } else { return nil }
                }
                return IconSetRecipe.prefixIsInUse(prefix, id: id, removed: approvals.settings.recipesRemoved, storedIconNames: icons,
                                                   recipes: registry.allRecipes)
            })
        context.library = { BuiltBlockLibrary.load(from: suite.value) }
        context.loadedRecipe = { id in registry.allRecipes.first { $0.id == id && $0.language == nil } }
        context.overrides = { registry.addedLanguages(for: $0) }
        context.appTexts = { registry.appTexts }
        context.shownLanguage = { Strings.current.language }
        return context
    }
}

/// `UserDefaults` is thread-safe; this lets a `@Sendable` closure hold one.
struct UncheckedDefaults: @unchecked Sendable {
    let value: UserDefaults
    init(_ value: UserDefaults) { self.value = value }
}
