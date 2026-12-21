import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalBridge

/// The always-on log, its redaction and the diagnostic report (first outside report, 2026-12-21).
struct DiagnosticRedactionTests {
    let me = DiagnosticFacts.sampleIdentity

    @Test func theHomeFolderBecomesATilde() {
        #expect(DiagnosticRedaction.redact("/Users/alex/Library/Logs/OpenOrbital", identity: me) == "~/Library/Logs/OpenOrbital")
        #expect(DiagnosticRedaction.redact("file:///Users/alex/Desktop/a.txt", identity: me) == "~/Desktop/a.txt")
        #expect(DiagnosticRedaction.redact("at /Users/alex", identity: me) == "at ~")
        // Another folder that only starts with the same letters is someone else's, never "~".
        #expect(DiagnosticRedaction.redact("/Users/alexandra/x", identity: me) == "/Users/(someone)/x")
        #expect(DiagnosticRedaction.redact("/Users/Shared/OpenOrbital", identity: me) == "/Users/Shared/OpenOrbital")
    }

    @Test func namesComputersAndEmailsGo() {
        let text = "Alex Example (alex) on Alex’s MacBook Pro, alexs-macbook-pro.local, mail alex@example.com"
        let out = DiagnosticRedaction.redact(text, identity: me)
        #expect(out == "(user) ((user)) on (computer), (computer), mail (email)")
        // A word that only contains the short name stays.
        #expect(DiagnosticRedaction.redact("alexander and Alexa", identity: me) == "alexander and Alexa")
        #expect(DiagnosticRedaction.redact("Example", identity: me) == "(user)")
    }

    @Test func nothingElseChanges() {
        let text = "[mode] own mode runs; SpaceMouse Enterprise · USB; 127.0.0.1:8765"
        #expect(DiagnosticRedaction.redact(text, identity: me) == text)
    }
}

struct AppLogTests {
    func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openorbital-log-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func writesRedactedLinesWithTheirArea() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(clock: { Date(timeIntervalSince1970: 0) })
        log.start(folder: dir, redaction: DiagnosticFacts.sampleIdentity)
        log.write("mode", "own mode runs")
        log.write("error", "cannot read /Users/alex/file\nsecond line")
        log.flush()
        let text = try String(contentsOf: dir.appendingPathComponent(AppLog.fileName), encoding: .utf8)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix(" [mode] own mode runs"))
        #expect(lines[1].hasSuffix(" [error] cannot read ~/file second line"))
        #expect(log.tail(1) == [lines[1]])
        let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(AppLog.fileName).path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func rotatesAndKeepsOnePreviousFile() throws {
        let dir = folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog()
        log.start(folder: dir, maxBytes: 1024, redaction: DiagnosticFacts.sampleIdentity)
        for n in 0..<100 { log.write("app", "line \(n) " + String(repeating: "x", count: 40)) }
        log.flush()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(names == [AppLog.previousFileName, AppLog.fileName])
        for name in names {
            let size = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)[.size] as? NSNumber
            #expect((size?.intValue ?? 0) <= 1024)
        }
        // The tail reaches into the previous file and ends with the newest line.
        let tail = log.tail(15)
        #expect(tail.count == 15 && tail.last?.contains("line 99 ") == true && tail.first?.contains("line 85 ") == true)
    }

    @Test func beforeStartNothingIsWrittenAndABadFolderNeverThrows() {
        let log = AppLog()
        log.write("app", "nobody hears this")
        log.flush()
        #expect(log.fileURL == nil && log.tail(5).isEmpty)
        // A folder that cannot be made: writing goes on quietly.
        let bad = URL(fileURLWithPath: "/dev/null/OpenOrbital")
        log.start(folder: bad)
        log.write("app", "lost")
        log.flush()
        #expect(log.tail(5).isEmpty)
        log.stop()
    }
}

struct DiagnosticReportTests {
    /// The whole report of the made-up Mac, as a user would read it before saving.
    static let expected = """
    Open Orbital diagnostic report
    Made 2026-12-21 09:00:00
    This file stays on your Mac until you send it yourself.
    It holds no key presses, no serial numbers and nothing of Claude. Your home folder is written as ~.

    == App ==
    Open Orbital: 0.9.0 (90)
    macOS: 26.1 (Build 25B78)
    Chip: Apple M2 Pro (arm64)
    Mode chosen: own
    Mode running: own
    Last problem: none
    Key log: off

    == Devices ==
    SpaceMouse Enterprise · USB

    == 3DxWare ==
    Driver (Navlib framework) installed: yes (version 1.3.2)
    3DconnexionHelper installed: yes (version 10.9.3)
    3DconnexionHelper running: no

    == SolidCraft navigation ==
    Move SolidCraft's view: on
    Port 8765 for older versions: on
    Bridge: waiting
    Clients: none
    SolidCraft installed: yes (version 0.71.0)
    SolidCraft open: yes
    SolidCraft connected: no (notConnected)

    == Apps with screens ==
    com.anthropic.claudefordesktop
    com.apple.Music
    io.tangencylabs.solidcraft

    == Recipes switched off ==
    none

    == Setup checks ==
    [ok] 3DxWare driver: Installed.
    [ok] SpaceMouse Enterprise: Connected.
    [ok] Accessibility permission: Allowed. Keys can press shortcuts in Claude.
    [todo] SolidCraft navigation: SolidCraft is open but not connected, so the cap does not move its view. In SolidCraft, turn on Navigate with a device app on this computer (Preferences › 3D mouse › Advanced).

    == Log (last 9 lines) ==
    2026-12-21 08:58:01.204 [app] Open Orbital 0.9.0 (90) started on macOS 26.1 (Build 25B78), Apple M2 Pro (arm64)
    2026-12-21 08:58:01.913 [device] connected: SpaceMouse Enterprise · USB
    2026-12-21 08:58:02.020 [mode] switching to own (was stopped)
    2026-12-21 08:58:02.650 [helper] 3DconnexionHelper quit (own screen mode takes the device)
    2026-12-21 08:58:03.101 [bridge] navigation bridge: listening on 127.0.0.1:8765
    2026-12-21 08:58:03.102 [bridge] no client (waiting for SolidCraft)
    2026-12-21 08:58:03.180 [mode] own mode runs
    2026-12-21 08:59:12.400 [app] SolidCraft is open
    2026-12-21 08:59:40.002 [error] recipe folder ~/Library/Application Support/OpenOrbital/Recipes on (computer): (email)

    """

    @Test func theSampleReadsAsExpected() {
        let text = DiagnosticReport.text(.sample, identity: DiagnosticFacts.sampleIdentity, timeZone: TimeZone(identifier: "UTC")!)
        #expect(text == Self.expected)
    }

    @Test func noNameNoHomeNoComputerInTheReport() {
        let text = DiagnosticReport.text(.sample, identity: DiagnosticFacts.sampleIdentity)
        for secret in ["/Users/alex", "alex@", "Alexs-MacBook", "Alex’s", "Alex Example"] { #expect(!text.contains(secret)) }
    }

    @Test func theFileNameHasTheDay() {
        #expect(DiagnosticReport.fileName(DiagnosticFacts.sample.created) == "Open Orbital report 2026-12-21.txt")
    }

    @Test func devicesAreNamedByModelAndConnectionOnly() {
        #expect(DiagnosticFacts.deviceLines(["spaceMouseEnterprise": "USB", "cadMouseProWireless": "Bluetooth Low Energy"])
                == ["CadMouse Pro Wireless · Bluetooth Low Energy", "SpaceMouse Enterprise · USB"])
    }
}

/// SolidCraft and the navigation bridge: when to tell the user to turn on SolidCraft's own switch.
@MainActor
struct SolidCraftLinkTests {
    @Test func theStateFollowsModeBridgeAndSolidCraft() {
        typealias L = SolidCraftLink
        #expect(L.state(ownMode: false, bridgeOn: true, installed: true, running: true, connected: false) == .notNeeded)
        #expect(L.state(ownMode: true, bridgeOn: false, installed: true, running: true, connected: false) == .notNeeded)
        #expect(L.state(ownMode: true, bridgeOn: true, installed: false, running: false, connected: false) == .notNeeded)
        #expect(L.state(ownMode: true, bridgeOn: true, installed: true, running: false, connected: false) == .notRunning)
        #expect(L.state(ownMode: true, bridgeOn: true, installed: true, running: true, connected: false) == .notConnected)
        #expect(L.state(ownMode: true, bridgeOn: true, installed: true, running: true, connected: true) == .connected)
        #expect(L.bundleID == "io.tangencylabs.solidcraft")
    }

    @Test func theSetupGuideAsksForSolidCraftsSwitch() {
        let probe = FakeProbe()
        #expect(!SetupChecks.items(for: probe, mode: .own).contains { $0.id == "solidcraft" })
        let open = SetupChecks.items(for: probe, mode: .own, solidCraft: .notConnected).first { $0.id == "solidcraft" }
        #expect(open?.status == .todo)
        #expect(open?.detail.contains("Navigate with a device app on this computer") == true)
        #expect(open?.detail.contains("Preferences › 3D mouse › Advanced") == true)
        #expect(!SetupChecks.isReady(probe, mode: .own, solidCraft: .notConnected))
        #expect(SetupChecks.items(for: probe, mode: .own, solidCraft: .notRunning).first { $0.id == "solidcraft" }?.status == .optional)
        #expect(SetupChecks.items(for: probe, mode: .own, solidCraft: .connected).first { $0.id == "solidcraft" }?.status == .ok)
        #expect(SetupChecks.isReady(probe, mode: .own, solidCraft: .connected))
    }

    @Test func theKeyLogIsASettingOffByDefault() {
        let defaults = UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.keyLog)
        settings.keyLog = true
        #expect(defaults.bool(forKey: "debugKeys"))         // the same switch `defaults write … debugKeys` sets
        settings.keyLog = false
        #expect(defaults.object(forKey: "debugKeys") == nil)
        #expect(AppLog.keyLogURL.path.hasSuffix("Library/Application Support/OpenOrbital/keys.log"))
    }
}

/// The device says "SolidCraft is not connected" when the cap moves while SolidCraft has it and nothing is on the bridge,
/// at most once in `capHintInterval`.
@MainActor
struct SolidCraftCapHintTests {
    typealias Spy = StandaloneControllerTests.Spy
    let spy = Spy()
    static let note = "SolidCraft is not connected"

    func make(client: Bool) -> (StandaloneController, FakeBridge) {
        let c = StandaloneControllerTests().make(spy: spy, device: FakeDevice())
        let bridge = FakeBridge()
        bridge.hasClient = client
        c.solidCraft?.navBridge = bridge
        return (c, bridge)
    }

    func push(_ c: StandaloneController, yaw: Int = 300) { c.handle(.motion(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: yaw)) }

    @Test func theCapSaysSolidCraftIsNotConnectedOnceInAWhile() {
        let (c, bridge) = make(client: false)
        c.frontmostChanged(bundleID: ModuleCatalog.solidCraftApp, pid: 7)
        c.state.note = ""
        push(c, yaw: 10)                                   // the cap at rest: no hint
        #expect(c.state.note == "")
        push(c)
        #expect(c.state.note == Self.note && c.state.warning == .solidCraftNotConnected && bridge.lines.isEmpty)
        c.state.note = "Other"
        spy.time += 2; push(c)
        #expect(c.state.note == "Other")                   // not again so soon: the screen does not flicker
        spy.time += SolidCraftModule.capHintInterval; push(c)
        #expect(c.state.note == Self.note)
    }

    @Test func noHintWithAClientInAnotherAppOrWithoutTheBridge() {
        let (connected, bridge) = make(client: true)
        connected.frontmostChanged(bundleID: ModuleCatalog.solidCraftApp, pid: 7)
        connected.state.note = ""
        push(connected); spy.time += 0.016; push(connected)
        #expect(connected.state.note == "" && !bridge.lines.isEmpty)
        let (elsewhere, _) = make(client: false)
        elsewhere.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        elsewhere.state.note = ""
        push(elsewhere)
        #expect(elsewhere.state.note == "")
        let (off, _) = make(client: false)
        off.solidCraft?.navBridge = nil                    // "Move SolidCraft's view" off: nothing to tell
        off.frontmostChanged(bundleID: ModuleCatalog.solidCraftApp, pid: 7)
        off.state.note = ""
        push(off)
        #expect(off.state.note == "")
    }
}

/// `get_diagnostics` on the app's side: the same report, each line wrapped as untrusted.
struct DiagnosticsForAssistantsTests {
    @Test func theAnswerIsTheReportLineByLineAsUntrustedData() throws {
        let answer = DiagnosticReport.mcpAnswer(.sample, identity: DiagnosticFacts.sampleIdentity, timeZone: TimeZone(identifier: "UTC")!)
        let lines = try #require(answer["report"]?.arrayValue)
        #expect(lines.compactMap { $0["untrusted"]?.stringValue }.joined(separator: "\n") + "\n" == DiagnosticReportTests.expected)
        #expect(answer["logLines"] == 9 && answer["runningMode"] == "own" && answer["solidCraftLink"] == "notConnected")
        #expect(answer["logFile"] == "~/Library/Logs/OpenOrbital/OpenOrbital.log")
        #expect(!answer.serialized(escapeMarkup: false).contains("/Users/alex"))
    }

    @Test func theAppAnswersTheOperationOnlyWithItsReport() async throws {
        let fixture = ApprovalFixture(registry: HostServicesTests.builtIn())
        let none = HostServices(build: .init(version: "0.9.0", build: "90"), settings: fixture.settings, registry: fixture.registry, approvals: nil)
        if case .failure(let error) = await none.answer(MCPCall(op: .diagnostics, args: [:])) { #expect(error.code == "failed") } else { Issue.record("answered") }
        let asked = LockedInts()
        let services = HostServices(build: .init(version: "0.9.0", build: "90"), settings: fixture.settings, registry: fixture.registry, approvals: nil,
                                    diagnostics: { lines in asked.append(lines); return ["report": []] })
        _ = try await services.answer(MCPCall(op: .diagnostics, args: ["logLines": 999])).get()
        _ = try await services.answer(MCPCall(op: .diagnostics, args: [:])).get()
        #expect(asked.values == [300, 200])
    }
}

final class LockedInts: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Int] = []
    func append(_ value: Int) { lock.lock(); list.append(value); lock.unlock() }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return list }
}
