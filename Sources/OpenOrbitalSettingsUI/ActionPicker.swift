import SwiftUI
import OpenOrbitalCore

// The action menu (screen 04): the same menu for a display key and a side key. Commands of the app being configured
// first, other apps' commands one level down, then what works in any app. Live blocks only for display keys.

/// What the user picked in the action menu.
enum ActionChoice: Equatable {
    case action(Action)
    /// A module's live block, in one of its sizes (display keys only).
    case block(kind: String, size: Int)
    /// Record a keystroke (the panel shows the recorder).
    case recordKeystroke
    case openApp
    case openLink
}

/// Apps as the settings name them: Launch Services, no other app is asked (fast, safe on the main thread).
enum Apps {
    static func name(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return ModuleCatalog.module(forApp: bundleID)?.shownName ?? DeviceLayouts.fallbackName(bundleID)
    }

    static func isInstalled(_ bundleID: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    /// What an action is called, with real app names.
    static func describe(_ action: Action, builtIn: String? = nil) -> String {
        ActionText.describe(action, builtIn: builtIn ?? tr("settings.actionPicker.default", "Default"), appName: name)
    }
}

/// The app's icon (or a dashed placeholder when it isn't installed), at a size.
struct AppBadge: View {
    let bundleID: String?
    var size: CGFloat = 20
    var body: some View {
        Group {
            if let bundleID { AppIcon(bundleID: bundleID) }
            else { Image(systemName: "square.grid.2x2").resizable().scaledToFit().padding(size * 0.15).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ActionMenu: View {
    /// The app being configured (nil: Any Application).
    let scopeApp: String?
    let forDisplayKey: Bool
    /// What the menu's button says.
    let title: String
    /// What "the key's own job" is called here ("Use the Any Application setting", "Default (Escape)"), nil to leave it out.
    let builtInLabel: String?
    let onPick: (ActionChoice) -> Void

    var body: some View {
        Menu {
            if let app = scopeApp, let module = ModuleCatalog.module(forApp: app), !module.commands.isEmpty || (forDisplayKey && !module.blocks.isEmpty) {
                Section(tr("settings.actionPicker.thisApp", "This app · {name}", ["name": module.shownName])) { items(of: module) }
            }
            let others = ModuleCatalog.all.filter { $0.app != scopeApp && (!$0.commands.isEmpty || (forDisplayKey && !$0.blocks.isEmpty)) }
            if !others.isEmpty {
                Section(tr("settings.actionPicker.otherApps", "Other apps")) {
                    ForEach(others, id: \.id) { module in
                        Menu(module.shownName) { items(of: module) }
                    }
                }
            }
            Section(tr("settings.actionPicker.anyApp", "Any app")) {
                Button { onPick(.recordKeystroke) } label: { Label(tr("settings.actionPicker.keystroke", "Keystroke…"), systemImage: "keyboard") }
                Menu {
                    ForEach(MediaKey.allCases, id: \.self) { key in
                        Button(key.label) { onPick(.action(.media(key))) }
                    }
                } label: { Label(tr("settings.actionPicker.media", "Media keys (any player)"), systemImage: "speaker.wave.2") }
                Button { onPick(.openApp) } label: { Label(tr("settings.actionPicker.openApp", "Open an App…"), systemImage: "macwindow") }
                Button { onPick(.openLink) } label: { Label(tr("settings.actionPicker.openLink", "Open a Link…"), systemImage: "link") }
                Menu {
                    ForEach(ModuleCatalog.all.filter { $0.layerID != nil }, id: \.id) { module in
                        Button(tr("settings.actionPicker.showScreenItem", "{name} screen", ["name": module.shownName])) { onPick(.action(.showLayer(module.layerID!))) }
                    }
                } label: { Label(tr("settings.actionPicker.showScreen", "Show a Screen"), systemImage: "rectangle.on.rectangle") }
                Menu {
                    ForEach(SystemAction.allCases, id: \.self) { action in
                        Button(action.label) { onPick(.action(.system(action))) }
                    }
                } label: { Label(tr("settings.actionPicker.system", "Mac and Open Orbital"), systemImage: "desktopcomputer") }
            }
            Divider()
            if let builtInLabel {
                Button { onPick(.action(.builtIn)) } label: { Label(builtInLabel, systemImage: "arrow.uturn.backward") }
            }
            Button { onPick(.action(.nothing)) } label: { Label(tr("settings.actionPicker.nothing", "Nothing"), systemImage: "nosign") }
        } label: {
            Text(title).lineLimit(1).truncationMode(.middle)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func items(of module: ModuleInfo) -> some View {
        ForEach(module.commands, id: \.id) { command in
            Button { onPick(.action(.command(command.id))) } label: { Label(module.shownLabel(command), systemImage: command.symbol) }
        }
        if forDisplayKey {
            ForEach(module.blocks, id: \.kind) { block in
                if block.sizes.count == 1 {
                    Button { onPick(.block(kind: block.kind, size: block.sizes[0])) } label: {
                        Label(block.sizes[0] == 1 ? module.shownLabel(block) : trPlural("settings.actionPicker.blockSized", count: block.sizes[0], one: "{label} ({count} key)", other: "{label} ({count} keys)", ["label": module.shownLabel(block)]), systemImage: block.symbol)
                    }
                } else {
                    Menu {
                        ForEach(block.sizes, id: \.self) { size in
                            Button(trPlural("settings.actionPicker.sizeItem", count: size, one: "{count} key", other: "{count} keys")) { onPick(.block(kind: block.kind, size: size)) }
                        }
                    } label: { Label(module.shownLabel(block), systemImage: block.symbol) }
                }
            }
        }
    }
}

/// Records one keystroke: click it, press the keys. Esc alone cancels; Delete alone clears.
struct KeystrokeRecorder: View {
    let current: String?
    /// Starts listening at once (chosen from the action menu).
    var startRecording = false
    let onRecord: (String) -> Void
    @State private var recording = false

    var body: some View {
        HStack(spacing: 8) {
            Button(recording ? tr("settings.actionPicker.recorder.press", "Press the Keys…") : (current.map(KeyShortcut.symbols) ?? tr("settings.actionPicker.recorder.record", "Record Keystroke"))) { recording.toggle() }
                .background(recording ? KeyCatcher { text in recording = false; if let text { onRecord(text) } } : nil)
            if recording { Text(tr("settings.actionPicker.recorder.cancelNote", "Esc alone cancels")).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { if startRecording { recording = true } }
        .onChange(of: startRecording) { if $0 { recording = true } }
    }
}

/// Catches the next key press while it is shown (a local event monitor; removed when it goes).
private struct KeyCatcher: NSViewRepresentable {
    let done: (String?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags
            var modifiers: KeyShortcut.Modifiers = []
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            if event.keyCode == 53, modifiers.isEmpty { done(nil); return nil }      // Esc alone: cancel
            if let text = KeyShortcut.text(keyCode: CGKeyCode(event.keyCode), modifiers: modifiers) { done(text) } else { NSSound.beep() }
            return nil
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var monitor: Any? }
}

/// Asks for a link (https://…). Nil when cancelled or not a link.
@MainActor
func askForLink() -> String? {
    let alert = NSAlert()
    alert.messageText = tr("settings.actionPicker.link.title", "Open a Link")
    alert.informativeText = tr("settings.actionPicker.link.message", "The key opens this address in your browser.")
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
    field.placeholderString = "https://"
    alert.accessoryView = field
    alert.addButton(withTitle: tr("common.ok", "OK"))
    alert.addButton(withTitle: tr("common.cancel", "Cancel"))
    alert.window.initialFirstResponder = field
    // The layout validator's rule (https, http or mailto, scheme in lower case, printable ASCII, the action at most 200
    // characters), so a saved layout always opens again. A link it refuses is asked again with the reason; only Cancel
    // returns nil.
    while true {
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        if let link = LayoutValidator.linkForField(field.stringValue) { return link }
        alert.informativeText = tr("settings.actionPicker.link.refused", "This link can't be used: only https, http and mailto links, in plain letters (no accents), up to 195 characters.")
    }
}
