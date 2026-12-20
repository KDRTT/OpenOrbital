import Testing
import Foundation
@testable import OpenOrbitalKit

@MainActor
struct FakeProbe: SystemProbe {
    var driverInstalled = true
    var deviceConnected = true
    var accessibilityGranted = true
    var claudeInstalled = true
    var profileAdded = true
    var statusLineInstalled = true
    var usageAge: TimeInterval? = 120
    var hooksInstalled = true
}

@MainActor
struct SetupChecksTests {
    @Test func everythingInPlaceIsReady() {
        #expect(SetupChecks.isReady(FakeProbe(), mode: .official))
        #expect(SetupChecks.items(for: FakeProbe(), mode: .official).allSatisfy { $0.status == .ok })
    }

    @Test func aMissingPermissionNeedsAttentionAndOffersTheRightButton() {
        var probe = FakeProbe(); probe.accessibilityGranted = false
        let item = SetupChecks.items(for: probe, mode: .own).first { $0.id == "accessibility" }
        #expect(item?.status == .todo)
        #expect(item?.action == .openAccessibility)
        #expect(!SetupChecks.isReady(probe, mode: .own))
    }

    @Test func theProfileOnlyMattersForTheOfficialRoute() {
        var probe = FakeProbe(); probe.profileAdded = false
        #expect(SetupChecks.items(for: probe, mode: .official).first { $0.id == "profile" }?.status == .todo)
        #expect(SetupChecks.items(for: probe, mode: .own).first { $0.id == "profile" }?.status == .optional)
        #expect(SetupChecks.isReady(probe, mode: .own))
    }

    @Test func usageNumbersAreOptionalAndExplainWhatIsMissing() {
        var probe = FakeProbe(); probe.statusLineInstalled = false; probe.usageAge = nil
        let notInstalled = SetupChecks.items(for: probe, mode: .own).first { $0.id == "usage" }
        #expect(notInstalled?.status == .optional && notInstalled?.action == .installStatusLine)
        probe.statusLineInstalled = true
        let waiting = SetupChecks.items(for: probe, mode: .own).first { $0.id == "usage" }
        #expect(waiting?.status == .optional && waiting?.detail.contains("Waiting") == true)
        #expect(SetupChecks.isReady(probe, mode: .own))
    }

    @Test func missingDriverAndDeviceAreReported() {
        var probe = FakeProbe(); probe.driverInstalled = false; probe.deviceConnected = false
        let ids = SetupChecks.items(for: probe, mode: .official).filter { $0.status == .todo }.map(\.id)
        #expect(ids == ["driver", "device"])
    }
}

struct StatusLineInstallerTests {
    func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("csm-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        return home
    }

    @Test func embeddedScriptMatchesTheScriptInTheRepo() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/claude-statusline.sh")
        #expect(try String(contentsOf: url, encoding: .utf8) == StatusLineInstaller.script)
    }

    @Test func installsWithABackupAndKeepsOtherSettings() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = StatusLineInstaller.settingsURL(home: home)
        try #"{"effortLevel":"high","tui":true}"#.write(to: settings, atomically: true, encoding: .utf8)

        let result = StatusLineInstaller.install(home: home, date: Date(timeIntervalSince1970: 0))
        guard case let .installed(backup) = result else { Issue.record("expected installed, got \(result)"); return }
        #expect(backup != nil && FileManager.default.fileExists(atPath: backup!.path))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        #expect(object["effortLevel"] as? String == "high")
        #expect((object["statusLine"] as? [String: Any])?["command"] as? String == StatusLineInstaller.command)
        #expect(StatusLineInstaller.isInstalled(home: home))
        let script = StatusLineInstaller.scriptURL(home: home)
        #expect(FileManager.default.isExecutableFile(atPath: script.path))
        #expect(StatusLineInstaller.install(home: home) == .alreadyInstalled)
    }

    @Test func neverOverwritesAnExistingStatusLine() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = StatusLineInstaller.settingsURL(home: home)
        let original = #"{"statusLine":{"type":"command","command":"my-own-line.sh"}}"#
        try original.write(to: settings, atomically: true, encoding: .utf8)
        #expect(StatusLineInstaller.install(home: home) == .otherStatusLinePresent)
        #expect(try String(contentsOf: settings, encoding: .utf8) == original)
        #expect(!StatusLineInstaller.isInstalled(home: home))
    }

    @Test func refusesBrokenSettingsFiles() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try "not json".write(to: StatusLineInstaller.settingsURL(home: home), atomically: true, encoding: .utf8)
        if case .failed = StatusLineInstaller.install(home: home) {} else { Issue.record("expected failure") }
        #expect(try String(contentsOf: StatusLineInstaller.settingsURL(home: home), encoding: .utf8) == "not json")
    }

    @Test func createsTheSettingsFileWhenThereIsNone() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("csm-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        guard case let .installed(backup) = StatusLineInstaller.install(home: home) else { Issue.record("expected installed"); return }
        #expect(backup == nil)
        #expect(StatusLineInstaller.isInstalled(home: home))
    }
}

struct AppSettingsTests {
    @Test func defaultsAndRoundTrip() {
        let suite = "csm-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.mode == .official && !settings.scrollInverted && settings.usageWindow == .fiveHour && !settings.setupShown)
        settings.mode = .own; settings.scrollInverted = true; settings.usageWindow = .weekly; settings.setupShown = true
        let again = AppSettings(defaults: defaults)
        #expect(again.mode == .own && again.scrollInverted && again.usageWindow == .weekly && again.setupShown)
    }

    @Test func unknownStoredValuesFallBackToDefaults() {
        let suite = "csm-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("nonsense", forKey: AppSettings.modeKey)
        defaults.set("nonsense", forKey: AppSettings.usageWindowKey)
        let settings = AppSettings(defaults: defaults)
        #expect(settings.mode == .official && settings.usageWindow == .fiveHour)
    }
}
