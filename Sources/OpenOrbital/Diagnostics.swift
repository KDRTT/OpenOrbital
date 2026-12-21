import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// Help › Save Diagnostic Report…, the log in the Finder, and the key log. Nothing here sends anything anywhere: the report
/// is saved only where the user chooses.
@MainActor
enum Diagnostics {
    /// Asks where to save the report (a save panel on `window` when there is one) and writes it there.
    static func save(_ text: String, date: Date, from window: NSWindow?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = DiagnosticReport.fileName(date)
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        // The Desktop, where a file to attach is easy to find (the panel otherwise opens in the last folder used, often
        // /Applications after an app picker).
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do { try Data(text.utf8).write(to: url, options: .atomic) }
            catch {
                AppLog.log(.error, "diagnostic report not saved: \(error.localizedDescription)")
                let alert = NSAlert()
                alert.messageText = tr("report.saveFailed", "The report could not be saved.")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: write) } else { write(panel.runModal()) }
    }

    /// Shows the log file in the Finder (its folder when there is no file yet).
    static func showLogInFinder() {
        let folder = AppLog.standardFolder
        let file = folder.appendingPathComponent(AppLog.fileName)
        reveal(file, folder: folder)
    }

    /// Shows the key log in the Finder (its folder when there is no file yet).
    static func showKeyLogInFinder() {
        let file = AppLog.keyLogURL
        reveal(file, folder: file.deletingLastPathComponent())
    }

    private static func reveal(_ file: URL, folder: URL) {
        if FileManager.default.fileExists(atPath: file.path) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }
}

/// The report, whole, before it is saved: the user reads exactly what is in it.
struct DiagnosticReportView: View {
    let text: String
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("report.window.heading", "Diagnostic report")).font(.title2).bold()
            Text(tr("report.window.intro", "This is everything the report holds. Read it, then save it and send it to whoever helps you. Open Orbital never sends it anywhere."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
            HStack {
                Text(tr("report.window.privacy", "No key presses, serial numbers or Claude content. Your home folder shows as ~."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("report.window.close", "Close"), action: close).keyboardShortcut(.cancelAction)
                Button(tr("report.window.save", "Save…"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 600, minHeight: 540)
    }
}

/// Settings › General › Troubleshooting (the app's window only: the pane cannot make a report).
struct TroubleshootingSection: View {
    let settings: AppSettings
    let saveReport: () -> Void
    let showLog: () -> Void
    let showKeyLog: () -> Void
    @State private var keyLog: Bool

    init(settings: AppSettings, saveReport: @escaping () -> Void, showLog: @escaping () -> Void, showKeyLog: @escaping () -> Void) {
        self.settings = settings; self.saveReport = saveReport; self.showLog = showLog; self.showKeyLog = showKeyLog
        _keyLog = State(initialValue: settings.keyLog)
    }

    var body: some View {
        Section {
            row(tr("settings.general.troubleshooting.report.title", "Diagnostic report"),
                tr("settings.general.troubleshooting.report.detail", "What Open Orbital knows about your devices, its mode and SolidCraft, with the end of its log. You read it before you save it."),
                button: tr("settings.general.troubleshooting.report.button", "Save Report…"), action: saveReport)
            row(tr("settings.general.troubleshooting.log.title", "Log"),
                tr("settings.general.troubleshooting.log.detail", "Kept in ~/Library/Logs/OpenOrbital. Holds mode switches, devices and errors; no key presses."),
                button: tr("settings.general.troubleshooting.log.button", "Show in Finder"), action: showLog)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("settings.general.troubleshooting.keyLog.title", "Key log"))
                    Text(tr("settings.general.troubleshooting.keyLog.detail", "Records when each key goes down and up, to find timing problems. Saved in ~/Library/Application Support/OpenOrbital/keys.log. A change applies the next time own screen mode starts."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                // The same button as the Log row's, then the switch at the row's end.
                Button(tr("settings.general.troubleshooting.keyLog.button", "Show in Finder"), action: showKeyLog)
                Toggle(isOn: Binding(get: { keyLog }, set: { keyLog = $0; settings.keyLog = $0 })) {
                    Text(tr("settings.general.troubleshooting.keyLog.title", "Key log"))
                }
                .labelsHidden().toggleStyle(.switch)
            }
        } header: {
            Text(tr("settings.general.troubleshooting.header", "Troubleshooting")).font(.headline).foregroundStyle(.primary)
        }
    }

    private func row(_ title: String, _ detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(button, action: action)
        }
    }
}
