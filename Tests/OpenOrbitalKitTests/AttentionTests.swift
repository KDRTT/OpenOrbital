import Testing
import Foundation
@testable import OpenOrbitalKit

struct LEDStateTests {
    @Test func steadyRingAndLockBits() {
        var state = LEDState()
        #expect(state.mask(at: 0) == 1)
        state.lockOn = true
        #expect(state.mask(at: 0) == 3)
        state.ringOn = false
        #expect(state.mask(at: 0) == 2)
    }

    @Test func waitingPulsesTheRingAndKeepsTheLockBit() {
        var state = LEDState()
        state.lockOn = true
        state.attention = .waiting(since: 100)
        #expect(state.mask(at: 100.0) == 3)        // on at the start of a pulse
        #expect(state.mask(at: 100.6) == 2)        // off in the second half
        #expect(state.mask(at: 100.95) == 3)       // next pulse
    }

    @Test func celebrationBlinksThreeTimesThenIsSteady() {
        var state = LEDState()
        state.attention = .celebrating(since: 0)
        #expect(state.mask(at: 0.1) == 1)
        #expect(state.mask(at: 0.4) == 0)
        #expect(state.mask(at: 0.7) == 1)
        #expect(state.mask(at: 1.0) == 0)
        #expect(state.mask(at: 1.3) == 1)
        #expect(state.mask(at: 1.6) == 0)
        #expect(state.mask(at: 2.5) == 1)          // after three blinks the ring stays on
    }

    @Test func theSettingTurnsPulsingOff() {
        var state = LEDState()
        state.attention = .waiting(since: 0)
        state.attentionEnabled = false
        #expect(state.mask(at: 0.7) == 1)
    }
}

struct AttentionTrackerTests {
    @Test func notificationStartsWaitingAndAnAnswerEndsIt() {
        var tracker = AttentionTracker()
        tracker.apply(.notification, at: 10)
        #expect(tracker.attention == .waiting(since: 10))
        tracker.apply(.preToolUse, at: 12)
        #expect(tracker.attention == .none)
    }

    @Test func stopBlinksAndThenEnds() {
        var tracker = AttentionTracker()
        tracker.apply(.stop, at: 5)
        #expect(tracker.attention == .celebrating(since: 5))
        tracker.tick(at: 5.5)
        #expect(tracker.attention == .celebrating(since: 5))
        tracker.tick(at: 7)
        #expect(tracker.attention == .none)
    }

    @Test func aStopDoesNotEraseTheNeedForAnswerAndLaterPromptDoes() {
        var tracker = AttentionTracker()
        tracker.apply(.notification, at: 1)
        tracker.apply(.userPromptSubmit, at: 2)
        #expect(tracker.attention == .none)
        tracker.apply(.userPromptSubmit, at: 3)    // nothing to clear
        #expect(tracker.attention == .none)
    }

    @Test func oldWaitingEndsByItself() {
        var tracker = AttentionTracker()
        tracker.apply(.notification, at: 0)
        tracker.tick(at: 60)
        #expect(tracker.attention == .waiting(since: 0))
        tracker.tick(at: 16 * 60)
        #expect(tracker.attention == .none)
    }
}

struct AttentionFileTests {
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("attention-\(UUID().uuidString).log") }
    func append(_ text: String, to url: URL) throws {
        if let handle = try? FileHandle(forWritingTo: url) { try handle.seekToEnd(); try handle.write(contentsOf: Data(text.utf8)); try handle.close() }
        else { try text.write(to: url, atomically: true, encoding: .utf8) }
    }

    @Test func startsAtTheEndAndReadsOnlyNewLines() throws {
        let url = temp(); defer { try? FileManager.default.removeItem(at: url) }
        try append(#"{"event":"stop","time":1}"# + "\n", to: url)
        let file = AttentionFile(url: url)
        #expect(file.poll().isEmpty)                         // old events are not replayed
        try append(#"{"event":"notification","time":2}"# + "\n" + #"{"event":"nonsense","time":3}"# + "\n" + #"{"event":"preToolUse","time":4}"# + "\n", to: url)
        #expect(file.poll() == [.notification, .preToolUse])
        #expect(file.poll().isEmpty)
    }

    @Test func aMissingFileIsFineAndAShrunkFileIsReadAgain() throws {
        let url = temp(); defer { try? FileManager.default.removeItem(at: url) }
        let file = AttentionFile(url: url)
        #expect(file.poll().isEmpty)
        try append(#"{"event":"stop","time":1}"# + "\n" + #"{"event":"stop","time":2}"# + "\n", to: url)
        #expect(file.poll().isEmpty)                         // first sight of the file: mark the end
        try #"{"event":"notification","time":9}"#.appending("\n").write(to: url, atomically: true, encoding: .utf8)   // trimmed, smaller
        #expect(file.poll() == [.notification])
    }
}

struct HookInstallerTests {
    func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("csm-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        return home
    }

    @Test func embeddedScriptMatchesTheScriptInTheRepo() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/claude-attention.sh")
        #expect(try String(contentsOf: url, encoding: .utf8) == HookInstaller.script)
    }

    @Test func mergesWithExistingHooksAndOtherSettings() throws {
        let home = try temporaryHome(); defer { try? FileManager.default.removeItem(at: home) }
        let settings = StatusLineInstaller.settingsURL(home: home)
        try #"{"effortLevel":"high","hooks":{"Stop":[{"hooks":[{"type":"command","command":"my-own-stop.sh"}]}]}}"#
            .write(to: settings, atomically: true, encoding: .utf8)
        guard case let .installed(backup) = HookInstaller.install(home: home, date: Date(timeIntervalSince1970: 0)) else { Issue.record("expected installed"); return }
        #expect(backup != nil && FileManager.default.fileExists(atPath: backup!.path))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        #expect(object["effortLevel"] as? String == "high")
        let hooks = try #require(object["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["Notification", "Stop", "UserPromptSubmit", "PreToolUse"])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)                              // theirs and ours
        #expect(HookInstaller.isInstalled(home: home))
        #expect(HookInstaller.install(home: home) == .alreadyInstalled)
        #expect(FileManager.default.isExecutableFile(atPath: HookInstaller.scriptURL(home: home).path))
    }

    @Test func uninstallRemovesOnlyOurEntries() throws {
        let home = try temporaryHome(); defer { try? FileManager.default.removeItem(at: home) }
        let settings = StatusLineInstaller.settingsURL(home: home)
        try #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"my-own-stop.sh"}]}]}}"#.write(to: settings, atomically: true, encoding: .utf8)
        _ = HookInstaller.install(home: home)
        let before = try Data(contentsOf: settings)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(HookInstaller.uninstall(home: home, date: day))
        #expect(!HookInstaller.isInstalled(home: home))
        // Code review 4: the file as it was is kept next to it, as `install` does.
        let backups = try FileManager.default.contentsOfDirectory(atPath: settings.deletingLastPathComponent().path).filter { $0.hasPrefix("settings.json.bak-hooks-removed-") }
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: settings.deletingLastPathComponent().appendingPathComponent(backups[0])) == before)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        let hooks = try #require(object["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["Stop"])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(((stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "my-own-stop.sh")
    }

    @Test func refusesBrokenSettingsAndCreatesMissingOnes() throws {
        let home = try temporaryHome(); defer { try? FileManager.default.removeItem(at: home) }
        try "not json".write(to: StatusLineInstaller.settingsURL(home: home), atomically: true, encoding: .utf8)
        if case .failed = HookInstaller.install(home: home) {} else { Issue.record("expected failure") }
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("csm-hooks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fresh) }
        guard case .installed = HookInstaller.install(home: fresh) else { Issue.record("expected installed"); return }
        #expect(HookInstaller.isInstalled(home: fresh))
    }
}

@MainActor
final class FakeLEDOutput: LEDOutput {
    var written: [UInt8] = []
    var fail = false
    var closed = false
    func write(mask: UInt8) -> Bool { if fail { return false }; written.append(mask); return true }
    func close() { closed = true }
}

@MainActor
struct LEDControllerTests {
    final class Clock { var time = 100.0 }

    func make(output: FakeLEDOutput, clock: Clock, file: AttentionFile = AttentionFile(url: URL(fileURLWithPath: "/nonexistent/attention.log"))) -> LEDController {
        let led = LEDController(file: file, now: { clock.time }, connect: { output })
        led.enabled = true                                   // as `start` does, without its timer
        return led
    }

    @Test func writesOnlyWhenTheMaskChanges() {
        let out = FakeLEDOutput(), clock = Clock()
        let led = make(output: out, clock: clock)
        led.tick(); led.tick(); led.tick()
        #expect(out.written == [1])
        led.setLocked(true)
        #expect(out.written == [1, 3])
        led.setLocked(false)
        #expect(out.written == [1, 3, 1])
    }

    @Test func notificationPulsesUntilAnswered() {
        let out = FakeLEDOutput(), clock = Clock()
        let led = make(output: out, clock: clock)
        led.tick()
        led.apply(.notification)
        #expect(out.written.last == 1)                  // pulse starts on
        clock.time += 0.6; led.tick()
        #expect(out.written.last == 0)                  // off half
        clock.time += 0.4; led.tick()
        #expect(out.written.last == 1)                  // next pulse
        led.apply(.userPromptSubmit)
        #expect(out.written.last == 1)                  // steady again
        clock.time += 0.6; led.tick()
        #expect(out.written.last == 1)
    }

    @Test func settingOffKeepsTheRingSteady() {
        let out = FakeLEDOutput(), clock = Clock()
        let led = make(output: out, clock: clock)
        led.setAttentionEnabled(false)
        led.apply(.notification)
        clock.time += 0.6; led.tick()
        #expect(out.written.allSatisfy { $0 == 1 })
    }

    @Test func reconnectsAfterAFailedWriteAndLeavesTheRingOnWhenStopped() {
        let out = FakeLEDOutput(), clock = Clock()
        let led = make(output: out, clock: clock)
        led.tick()
        out.fail = true
        led.setLocked(true)                              // write fails: output dropped
        out.fail = false
        clock.time += 1; led.tick()                      // too early to reconnect
        #expect(out.written == [1])
        clock.time += 3; led.tick()                      // reconnects and writes the current state
        #expect(out.written.last == 3)
        led.stop()
        #expect(out.written.last == 1 && out.closed)
    }

    @Test func aBorrowedDeviceHandleReplacesTheOwnOneAndIsNeverClosedByTheController() {
        let own = FakeLEDOutput(), borrowed = FakeLEDOutput(), clock = Clock()
        let led = make(output: own, clock: clock)
        led.tick()
        #expect(own.written == [1])
        led.borrow(borrowed)                             // own mode seizes the device
        #expect(own.closed)
        #expect(borrowed.written == [1])
        led.setLocked(true)
        #expect(borrowed.written == [1, 3] && own.written == [1])
        borrowed.fail = true
        led.setAttentionEnabled(true); clock.time += 5; led.tick()    // a refused write is no reason to reconnect elsewhere
        #expect(!borrowed.closed)
        led.stop()
        #expect(!borrowed.closed)
    }

    @Test func givingTheHandleBackLetsTheControllerOpenTheDeviceAgain() {
        let own = FakeLEDOutput(), borrowed = FakeLEDOutput(), clock = Clock()
        let led = make(output: own, clock: clock)
        led.borrow(borrowed)
        led.borrow(nil)
        clock.time += 4; led.tick()
        #expect(own.written.last == 1)
    }
}

struct BridgeAxesSettingsTests {
    @Test func axisSettingsChangeWhatTheMapperSends() {
        var mapper = CapBridgeMapper()
        var axes = BridgeAxes.defaults
        axes.settings[.panX] = BridgeAxisSetting(source: .z, invert: true, speed: 2)
        mapper.axes = axes
        let report = [0, 0, 350, 0, 0, 0]               // z fully deflected
        #expect(mapper.amount(.panX, report: report) == -2)
        #expect(mapper.amount(.panY, report: report) == 1)   // z still drives pan Y by default
    }

    @Test func overallSpeedScalesTheMovement() {
        var slow = CapBridgeMapper(), fast = CapBridgeMapper()
        slow.speed = 1; fast.speed = 2
        _ = slow.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        _ = fast.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        let a = slow.lines(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0.016)
        let b = fast.lines(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0.016)
        #expect(a != b && a.count == b.count)
    }

    @Test func tiltingTheCapSideways_sendsARollUnlessRotationIsLocked() {
        var mapper = CapBridgeMapper()
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        let lines = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 350, yaw: 0, now: 0.016)
        #expect(lines.count == 1 && lines[0].contains(#""t":"roll""#))
        mapper.rotationLocked = true
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 1)
        #expect(mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 350, yaw: 0, now: 1.016).isEmpty)
    }

    @Test func incidentalTiltDoesNotRoll() {
        var mapper = CapBridgeMapper()
        _ = mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0, now: 0)
        // a push with a little tilt, and a twist that tilts the cap a bit: no roll
        #expect(!mapper.lines(x: 200, y: 0, z: 0, pitch: 0, roll: 40, yaw: 0, now: 0.016).contains { $0.contains("roll") })
        #expect(!mapper.lines(x: 0, y: 0, z: 0, pitch: 0, roll: 100, yaw: 250, now: 0.032).contains { $0.contains(#""t":"roll""#) })
        #expect(mapper.lines(x: 0, y: 0, z: 0, pitch: 10, roll: 150, yaw: 20, now: 0.048).contains { $0.contains(#""t":"roll""#) })
    }
}
