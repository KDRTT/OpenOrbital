import SwiftUI
import Combine
import ServiceManagement
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI
import UniformTypeIdentifiers

// MARK: Settings

@MainActor
final class SettingsModel: ObservableObject {
    private unowned let controller: AppController
    var store: SettingsStore { controller.settingsStore }
    var general: GeneralStore { controller.general }
    @Published var hooksInstalled: Bool

    init(controller: AppController) {
        self.controller = controller
        hooksInstalled = HookInstaller.isInstalled()
    }

    func removeHooks() { HookInstaller.uninstall(); hooksInstalled = HookInstaller.isInstalled() }
    func openSetup() { controller.showSetup() }
    var settings: AppSettings { controller.settings }
    func saveReport() { controller.showDiagnosticReport() }
    /// Files dropped on the window: a recipe file switches to General › Recipes first (design 1.2).
    func dropped(_ urls: [URL]) {
        if urls.contains(where: { FileArrivals.kind(of: $0.lastPathComponent) == .recipe }) { store.showPage = "general" }
        controller.receive(urls, arrival: .dropped)
    }
}

enum SMAppServiceStatus { static var isEnabled: Bool { SMAppService.mainApp.status == .enabled } }

/// The app's own settings window: the same pages as the System Settings pane (General first, then the devices), and
/// on the General page the app's own extras (the setup guide, Claude Code's hooks). Files dropped anywhere on it arrive
/// as "dropped on the window".
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    /// The settings window's root: its own extras redraw in the new language (the pages do it themselves, and keep their
    /// state), and the layout direction follows the language.
    @StateObject private var language = StringsRevision()

    var body: some View {
        DeviceSettingsView(store: model.store, general: model.general, generalExtras: AnyView(extras), sectionPicker: false)
            .frame(minWidth: 680, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
            .environment(\.layoutDirection, languageLayoutDirection())
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                let group = DispatchGroup()
                let found = DroppedURLs()
                for provider in providers {
                    group.enter()
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { found.add(url) }
                        group.leave()
                    }
                }
                group.notify(queue: .main) { MainActor.assumeIsolated { model.dropped(found.urls) } }
                return true
            }
    }

    @ViewBuilder private var extras: some View {
        Section(tr("menu.settings.setupSection", "Setup")) {
            Button(tr("menu.settings.openSetupGuide", "Open setup guide…")) { model.openSetup() }
        }
        TroubleshootingSection(settings: model.settings, saveReport: { model.saveReport() },
                               showLog: { Diagnostics.showLogInFinder() }, showKeyLog: { Diagnostics.showKeyLogInFinder() })
        if BuiltInProvider.claude.isOn() {
            Section(tr("menu.settings.hooksSection", "Claude Code hooks")) {
                Text(tr("menu.settings.hooksNote", "The ring pulses when Claude needs you; installed from the setup guide.")).font(.callout).foregroundStyle(.secondary)
                if model.hooksInstalled { Button(tr("menu.settings.removeHooks", "Remove the Claude Code hooks")) { model.removeHooks() } }
            }
        }
    }
}

/// URLs collected from drop providers on their own threads.
final class DroppedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    func add(_ url: URL) { lock.lock(); list.append(url); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return list }
}

// MARK: Setup guide

@MainActor
final class SetupModel: ObservableObject {
    /// The mode and the checklist, read again every two seconds.
    private let read: () -> (AppMode, [SetupItem])
    @Published var items: [SetupItem] = []
    @Published var message: String?
    @Published var mode: AppMode = .official

    init(controller: AppController, probe: LiveProbe) {
        read = { [unowned controller] in
            let mode = controller.modes.state == .running(.own) ? .own : controller.settings.mode
            return (mode, SetupChecks.items(for: probe, mode: mode, claude: BuiltInProvider.claude.isOn(), solidCraft: controller.solidCraftLink))
        }
        refresh()
    }

    /// For pictures (`--snapshot-setup`): a made-up Mac.
    init(read: @escaping () -> (AppMode, [SetupItem])) {
        self.read = read
        refresh()
    }

    func refresh() {
        (mode, items) = read()
    }

    var ready: Bool { !items.contains { $0.status == .todo } }

    func perform(_ action: SetupItem.Action) {
        switch action {
        case .openAccessibility:
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .open3DxSettings:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Library/PreferencePanes/3Dconnexion.prefPane"))
        case .openDriverPage:
            open("https://3dconnexion.com/us/drivers-and-software/")
        case .installHooks:
            switch HookInstaller.install() {
            case let .installed(backup):
                message = tr("setup.guide.hooksInstalled", "Installed. Backup of your Claude Code settings: {backup}. The ring pulses from the next time Claude needs you. To remove the hooks again, use Settings.", ["backup": backup?.lastPathComponent ?? tr("setup.guide.noBackupNeeded", "none needed")])
            case .alreadyInstalled: message = tr("setup.guide.alreadyInstalled", "Already installed.")
            case let .failed(reason): message = tr("setup.guide.installFailed", "Could not install: {reason}", ["reason": reason])
            }
            refresh()
        case .installStatusLine:
            switch StatusLineInstaller.install() {
            case let .installed(backup):
                message = tr("setup.guide.statusLineInstalled", "Installed. Backup of your Claude Code settings: {backup}. The numbers appear after you use Claude Code in a terminal.", ["backup": backup?.lastPathComponent ?? tr("setup.guide.noBackupNeeded", "none needed")])
            case .alreadyInstalled: message = tr("setup.guide.alreadyInstalled", "Already installed.")
            case .otherStatusLinePresent:
                message = tr("setup.guide.otherStatusLine", "You already have your own Claude Code status line, so nothing was changed. Call ~/Library/Application Support/OpenOrbital/statusline.sh from it to share the numbers.")
            case let .failed(reason): message = tr("setup.guide.installFailed", "Could not install: {reason}", ["reason": reason])
            }
            refresh()
        }
    }

    private func open(_ string: String) { if let url = URL(string: string) { NSWorkspace.shared.open(url) } }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("setup.guide.title", "Set up Open Orbital")).font(.title2).bold()
            Text(model.ready ? tr("setup.guide.ready", "Everything needed for this mode is in place.") : tr("setup.guide.notReady", "A few things still need you. This app never changes permissions or other apps' settings by itself."))
                .foregroundStyle(.secondary)
            List(model.items) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: symbol(item.status)).foregroundStyle(color(item.status)).font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).bold()
                        Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let action = item.action { Button(label(action)) { model.perform(action) } }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 280)
            if let message = model.message { Text(message).font(.callout).foregroundStyle(.blue) }
            Text(model.mode == .own ? tr("setup.guide.modeOwn", "Mode now: own screen. You can change it in the menu bar.") : tr("setup.guide.modeOfficial", "Mode now: 3DxWare (official screen). You can change it in the menu bar."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(minWidth: 520, minHeight: 480)
        .onReceive(timer) { _ in model.refresh() }
    }

    private func symbol(_ status: SetupItem.Status) -> String {
        switch status { case .ok: "checkmark.circle.fill"; case .todo: "exclamationmark.circle.fill"; case .optional: "circle.dashed" }
    }
    private func color(_ status: SetupItem.Status) -> Color {
        switch status { case .ok: .green; case .todo: .orange; case .optional: .secondary }
    }
    private func label(_ action: SetupItem.Action) -> String {
        switch action {
        case .openAccessibility: tr("setup.guide.openSettings", "Open settings")
        case .open3DxSettings: tr("setup.guide.open3Dx", "Open 3Dconnexion")
        case .installStatusLine, .installHooks: tr("setup.guide.install", "Install")
        case .openDriverPage: tr("setup.guide.openPage", "Open page")
        }
    }
}
