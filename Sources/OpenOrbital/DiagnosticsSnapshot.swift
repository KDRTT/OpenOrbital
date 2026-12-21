import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// `OpenOrbital --snapshot-diagnostics DIR` (developer): the troubleshooting screens as pictures, for the help pages and
/// translators. A made-up Mac only: the setup guide with SolidCraft open but not connected (`SnapshotProbe`), the report
/// window with `DiagnosticFacts.sample`, and Settings › General › Troubleshooting with the key log on. Like
/// `--snapshot-settings` it opens no device, asks no app, and stores only in its own settings suite, removed at the end.
/// `SNAP_LIGHT=1` draws the light appearance.
@MainActor
enum DiagnosticsSnapshotCommand {
    static func run(arguments: [String]) -> Never {
        guard let dir = arguments.first else { print("usage: --snapshot-diagnostics DIR"); exit(2) }
        let environment = ProcessInfo.processInfo.environment
        let language = SettingsSnapshotCommand.chooseLanguage(environment)
        let suite = "com.kdrtt.openorbital.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { print("no throw-away settings"); exit(1) }   // never the user's
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.keyLog = true
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        let light = environment["SNAP_LIGHT"] == "1"
        _ = NSApplication.shared
        let probe = SnapshotProbe()
        let setup = SetupModel(read: { (.own, SetupChecks.items(for: probe, mode: .own, claude: true, solidCraft: .notConnected)) })
        let report = DiagnosticReport.text(.sample, identity: DiagnosticFacts.sampleIdentity)
        let pictures: [(name: String, size: NSSize, view: AnyView)] = [
            ("setup-solidcraft-not-connected", NSSize(width: 560, height: 620), AnyView(SetupView(model: setup))),
            ("diagnostic-report", NSSize(width: 640, height: 600), AnyView(DiagnosticReportView(text: report, save: {}, close: {}))),
            ("general-troubleshooting", NSSize(width: 700, height: 300), AnyView(
                Form { TroubleshootingSection(settings: settings, saveReport: {}, showLog: {}, showKeyLog: {}) }.formStyle(.grouped))),
        ]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for picture in pictures {
                Strings.shared.startRecordingKeys()
                let png = try draw(picture.view, size: picture.size, light: light)
                let keys = Strings.shared.stopRecordingKeys()
                let file = folder.appendingPathComponent(picture.name + ".png")
                try png.write(to: file)
                try SnapshotIndex.record(.init(language: language, arguments: [picture.name], environment: environment, keys: keys), of: file)
                print("wrote \(file.path)")
            }
        } catch { print("cannot write into \(dir): \(error.localizedDescription)"); exit(1) }
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }

    static func draw(_ view: AnyView, size: NSSize, light: Bool) throws -> Data {
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        hosting.frame = NSRect(origin: .zero, size: size)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // let SwiftUI lay out
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { throw CocoaError(.fileWriteUnknown) }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
}

/// A Mac where everything is set up, for the pictures: the setup guide's other items are all in place.
@MainActor
struct SnapshotProbe: SystemProbe {
    var driverInstalled = true
    var deviceConnected = true
    var accessibilityGranted = true
    var claudeInstalled = true
    var profileAdded = true
    var statusLineInstalled = true
    var usageAge: TimeInterval? = 240
    var hooksInstalled = true
}
