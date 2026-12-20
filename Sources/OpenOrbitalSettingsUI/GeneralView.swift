import SwiftUI
import OpenOrbitalCore

/// A stage B text by its key, as `Text` (no literals in the General page's views; `StageBTextTests` checks every key
/// used here exists).
func tx(_ key: String) -> Text { Text(verbatim: StageBText.text(key)) }
func tx(_ key: String, _ values: [String: String]) -> Text { Text(verbatim: StageBText.text(key, values)) }
func st(_ key: String) -> String { StageBText.text(key) }

/// The General page (docs/history/DESIGN-stage-B.md 11.4; FigCraft G01–G03): Recipes, Backup, Startup, Language and AI assistants. Shown in the app's settings window and in the pane; in the pane the buttons that add, review, remove or
/// import open the app instead.
struct GeneralContent: View {
    @ObservedObject var general: GeneralStore
    let extras: AnyView?
    /// Whether the built-in apps and devices are folded out (open at first).
    @State private var appsOpen = true
    @State private var devicesOpen = true

    var body: some View {
        recipes
        backup
        startup
        language
        AssistantsSection(settings: general.settings, model: general.assistants, helper: general.assistantHelper)
        StreamProgramsSection(settings: general.settings)
        if let extras { extras }
    }

    // MARK: Recipes

    @ViewBuilder private var recipes: some View {
        Section { } header: {
            VStack(alignment: .leading, spacing: 4) {
                tx("general.recipes.header").font(.headline).foregroundStyle(.primary)
                // One kind of file adds both devices and apps (the owner's review of the design, 2026-12-19).
                tx("general.recipes.intro").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 8)
        }
        if !general.waiting.isEmpty {
            Section {
                ForEach(general.waiting, id: \.name) { file in
                    // An app word first, then the file's name quoted in the secondary colour (review F2).
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            (tx("general.recipes.waiting.fileLabel") + Text(verbatim: " ") + ReviewInk.file(.value(file.name))).lineLimit(1)
                            tx("general.recipes.waiting.found").font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: st("general.recipes.waiting.fileLabel") + " " + ReviewInk.isolated(.value(file.name))
                                                 + ". " + st("general.recipes.waiting.found")))
                        Spacer()
                        Button(st("general.recipes.button.review")) { general.review(waitingFile: file.name) }
                    }
                }
            } header: {
                tx("general.recipes.waiting.header", ["count": ReviewInk.number(general.waiting.count)])
            }
        }
        Section {
            if general.added.isEmpty {
                FormNote(st("general.recipes.added.empty"))
            }
            ForEach(general.added) { row in addedRow(row) }
        } header: {
            tx("general.recipes.added.header")
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button(st("general.recipes.button.add")) { general.addRecipe() }
                    Button(st("general.recipes.button.showFolder")) { general.showRecipesFolder() }
                }
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                    tx("general.recipes.footnote")
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
        if !general.problems.isEmpty {
            Section {
                ForEach(Array(general.problems.enumerated()), id: \.offset) { _, problem in problemRow(problem) }
            } header: {
                tx("general.recipes.problems.header", ["count": ReviewInk.number(general.problems.count)])
            }
        }
        // The recipes that come with Open Orbital: apps and devices, each a group that folds in and out.
        Section {
            DisclosureGroup(isExpanded: $appsOpen) {
                ForEach(general.builtIn.filter { $0.kind == .app }) { row in builtInRow(row) }
            } label: { groupLabel("general.recipes.builtInApps.header") }
        } header: {
            tx("general.recipes.builtIn.header")
        }
        Section {
            DisclosureGroup(isExpanded: $devicesOpen) {
                ForEach(general.builtIn.filter { $0.kind == .device }) { row in builtInRow(row) }
            } label: { groupLabel("general.recipes.builtInDevices.header") }
        } footer: {
            Button(st("settings.addDevice.open.button")) { general.addDevice() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }
        .alert(Text(verbatim: general.removing.map { st("general.remove.title").replacingOccurrences(of: "{name}", with: ReviewInk.isolated($0.name)) } ?? ""),
               isPresented: Binding(get: { general.removing != nil }, set: { if !$0 { general.removing = nil } }),
               presenting: general.removing) { _ in
            Button(st("common.button.cancel"), role: .cancel) { general.removing = nil }
            Button(st("general.remove.button")) { Task { await general.confirmRemove() } }
        } message: { row in
            let keys = general.keysUsing(row.id)
            Text(verbatim: keys == 0 ? st("general.remove.bodyNone")
                 : StageBText.text("general.remove.body", count: keys))
        }
        .alert(Text(verbatim: general.message?.title ?? ""),
               isPresented: Binding(get: { general.message != nil }, set: { if !$0 { general.message = nil } })) {
            Button(st("common.button.ok")) { general.message = nil }
        } message: {
            Text(verbatim: general.message?.detail ?? "")
        }
    }

    private func addedRow(_ row: AddedRecipeRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: row.kindSymbol).foregroundStyle(.secondary).frame(width: 20)
                .accessibilityHidden(true)
            // The kind is the row's title (app text); the name follows, quoted, in the secondary colour (review F2).
            VStack(alignment: .leading, spacing: 2) {
                tx(row.kindKey)
                (ReviewInk.file(row.name) + addedDetail(row)).font(.caption).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Menu {
                Button(st("general.recipes.menu.showDetails")) { general.showDetails(row.id) }
                Button(st("general.recipes.menu.showInFinder")) { general.showInFinder(recipe: row.id) }
                Button(st("general.recipes.menu.saveCopy")) { general.saveCopy(row.id) }
                Divider()
                Button(st("general.recipes.menu.remove")) { general.requestRemove(row.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(Text(verbatim: st("general.recipes.more.label")))
            .help(st("general.recipes.more.label"))
            Toggle(isOn: Binding(get: { row.on }, set: { general.setOn(row.id, $0) })) { Text(verbatim: st(row.kindKey) + " " + ReviewInk.isolated(row.name)) }
                .labelsHidden().toggleStyle(.switch).disabled(row.setAside)
        }
        .padding(.vertical, 2)
    }

    /// After the quoted name: " · version “1.1” · 3 points need attention", " · 214 icons", or " · Set aside · see Problems".
    private func addedDetail(_ row: AddedRecipeRow) -> Text {
        let dot = ReviewInk.key(.listDot).foregroundColor(.secondary)
        if row.setAside { return dot + tx("general.recipes.added.setAside").foregroundColor(.orange) }
        var parts: [Text] = []
        switch row.kind {
        case .icons:
            parts.append(Text(verbatim: StageBText.text("general.recipes.added.iconsSummary", count: row.icons)))
        case .app, .language, .device:
            if let version = row.version {
                parts.append(StageBText.pieces("general.recipes.added.version").reduce(Text(verbatim: "")) { text, piece in
                    switch piece {
                    case .text(let words): text + Text(verbatim: words)
                    case .placeholder: text + ReviewInk.file(version)
                    }
                })
            }
            if row.points > 0 { parts.append(Text(verbatim: StageBText.text("general.recipes.added.points", count: row.points))) }
        }
        return parts.reduce(Text(verbatim: "")) { $0 + dot + $1 }.foregroundColor(.secondary)
    }

    /// A group's label inside "Recipes that come with Open Orbital": Apps or Devices.
    private func groupLabel(_ key: String) -> some View {
        tx(key).font(.callout.weight(.medium)).foregroundStyle(.secondary)
    }

    /// "Replaced by “My Music”": a built-in app recipe that an added recipe in use replaces (`replaces`). The name is file
    /// text, isolated so it cannot turn the sentence around.
    static func replacedText(_ name: FileText) -> String {
        tr("general.recipes.builtIn.replacedBy", "Replaced by {name}", ["name": ReviewInk.isolated(name)])
    }

    /// A built-in recipe: its group says whether it is an app or a device, so the row does not.
    private func builtInRow(_ row: BuiltInRecipeRow) -> some View {
        HStack(spacing: 10) {
            Group {
                if let app = row.app { AppIcon(bundleID: app) } else { Image(systemName: "computermouse").foregroundStyle(.secondary) }
            }
            .frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.name)
                if let other = row.replacedBy { Text(verbatim: Self.replacedText(other)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Toggle(isOn: Binding(get: { row.on }, set: { general.setOn(row.id, $0) })) { Text(verbatim: row.name) }
                .labelsHidden().toggleStyle(.switch)
        }
        .padding(.vertical, 2)
    }

    // MARK: Problems

    private func problemRow(_ problem: RecipeProblem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                problemText(problem).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { problemButtons(problem) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    /// The row's text: a key, with file text quoted (`ReviewInk.file`) and the validator's cleaned sentence as is.
    private func problemText(_ problem: RecipeProblem) -> Text {
        func fill(_ key: String, _ values: [String: Text]) -> Text {
            StageBText.pieces(key).reduce(Text(verbatim: "")) { text, piece in
                switch piece {
                case .text(let words): text + Text(verbatim: words)
                case .placeholder(let name): text + (values[name] ?? Text(verbatim: "{\(name)}"))
                }
            }
        }
        let q = { (text: String) in ReviewInk.file(.value(text)) }
        switch problem {
        case .unreadable(let file, let code, _):
            return fill(problem.rowKey, ["file": q(file), "sentence": ReviewInk.phrase(general.refusal(file: file, code: code))])
        case .setAside(let id, let name, _, _):
            let app = general.registry.setAsideRecipes.first { $0.id == id }?.app?.app
            let appText = app.map { bundle in DeviceSettingsView.installedName(bundle).map { Text(verbatim: $0) } ?? ReviewInk.file(.identifier(bundle)) }
            return fill(problem.rowKey, ["name": q(name), "app": appText ?? q(name)])
        case .clash(_, let name, let other, _): return fill(problem.rowKey, ["name": q(name), "other": q(other)])
        case .missing(_, let name): return fill(problem.rowKey, ["name": q(name)])
        case .approvedCopyChanged(_, let name): return fill(problem.rowKey, ["name": q(name)])
        case .tooMany(let count):
            return fill(problem.rowKey, ["count": Text(verbatim: ReviewInk.number(count)),
                                                    "limit": Text(verbatim: ReviewInk.number(RecipeFolderScan.maxEntries))])
        case .tooManyApproved(let count):
            return fill(problem.rowKey, ["count": Text(verbatim: ReviewInk.number(count)),
                                                            "limit": Text(verbatim: ReviewInk.number(RecipeFolderScan.maxApprovals))])
        case .builtInBroken(let file, _): return fill(problem.rowKey, ["file": q(file)])
        }
    }

    @ViewBuilder private func problemButtons(_ problem: RecipeProblem) -> some View {
        ForEach(problem.buttons, id: \.self) { button in
            Button(st(button.key)) { Task { await general.press(button) } }
        }
    }

    // MARK: Backup

    @ViewBuilder private var backup: some View {
        Section {
            backupRow("general.backup.export.title", "general.backup.export.detail", "general.backup.export.button") { general.backup.exportEverything() }
            backupRow("general.backup.import.title", "general.backup.import.detail", "general.backup.import.button") { general.backup.importBackup() }
            backupRow("general.backup.auto.title", "general.backup.auto.detail", "general.backup.auto.button") { general.backup.showAutomaticBackups() }
            ForEach(general.backups, id: \.name) { item in
                HStack(spacing: 10) {
                    Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(verbatim: ReviewInk.day(item.created, time: .shortened))
                    tx("backup.reason." + item.reason.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)).foregroundStyle(.secondary)
                    Button(st("backups.button.restore")) { general.backup.openAutomaticBackup(item) }
                }
                .padding(.leading, 12)
            }
        } header: {
            tx("general.backup.header").font(.headline).foregroundStyle(.primary)
        }
        .task { await general.refreshBackups() }
    }

    private func backupRow(_ title: String, _ detail: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                tx(title)
                tx(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(st(button), action: action)
        }
    }

    // MARK: Startup

    @ViewBuilder private var startup: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    tx("general.startAtLogin.toggle")
                    tx("general.startAtLogin.hint").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if general.startAtLogin != nil {
                    Toggle(isOn: Binding(get: { general.loginOn }, set: { general.setLogin($0) })) { tx("general.startAtLogin.toggle") }
                        .labelsHidden().toggleStyle(.switch)
                } else {
                    Button(st("general.pane.openApp")) { general.setLogin(true) }
                }
            }
        } header: {
            tx("general.startup.header").font(.headline).foregroundStyle(.primary)
        }
    }

    // MARK: Language

    /// The language row: "Follow macOS (…)" and one entry per installed language by its own name. The choice is stored and
    /// switches at once; with only English installed the row still shows, with a note.
    @ViewBuilder private var language: some View {
        let row = LanguageSetting.row(strings: general.settings.strings)
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    tx("general.language.row")
                    Spacer()
                    Picker(selection: Binding(get: { row.selection ?? Self.followTag }, set: { choice in
                        general.settings.setLanguage(choice == Self.followTag ? nil : choice)
                    })) {
                        Text(verbatim: tr("settings.general.language.follow", "Follow macOS ({language})", ["language": row.followName])).tag(Self.followTag)
                        Divider()
                        ForEach(row.choices, id: \.tag) { choice in Text(verbatim: choice.name).tag(choice.tag) }
                    } label: { tx("general.language.row") }
                    .labelsHidden().fixedSize()
                }
                if row.onlyEnglish {
                    Text(verbatim: tr("settings.general.language.onlyEnglish", "Languages are added as recipe files."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            tx("general.language.header").font(.headline).foregroundStyle(.primary)
        }
    }

    /// The picker's tag for "Follow macOS" (no language tag is empty).
    private static let followTag = ""
}
