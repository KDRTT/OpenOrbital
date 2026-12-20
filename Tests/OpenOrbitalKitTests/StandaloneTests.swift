import Testing
import Foundation
@testable import OpenOrbitalKit

struct EnterpriseInputTests {
    @Test func decodesTheMeasuredKeyCodes() {
        for (code, key) in [(13, 1), (14, 2), (15, 3), (22, 10), (77, 11), (78, 12)] {
            #expect(EnterpriseKey(code: code) == .display(key), "code \(code)")
        }
        #expect(EnterpriseKey(code: 23) == .esc)
        #expect(EnterpriseKey(code: 27) == .lock)
        #expect(EnterpriseKey(code: 175) == .tab)
        #expect(EnterpriseKey(code: 103) == .v1)
        #expect(EnterpriseKey(code: 0) == nil)       // release
        #expect(EnterpriseKey(code: 200) == nil)
    }

    @Test func allMeasuredCodesAreKnownAndUnique() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/enterprise-keymap.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let keys = try #require(json?["keys"] as? [[String: Any]])
        #expect(keys.count == 31)
        let codes = keys.compactMap { $0["code"] as? Int }
        #expect(Set(codes).count == 31)
        for code in codes { #expect(EnterpriseKey(code: code) != nil, "code \(code) not in the table") }
    }
}

struct ScrollMapperTests {
    @Test func staysQuietInsideTheDeadZone() {
        var mapper = ScrollMapper()
        #expect(mapper.update(pitch: 40, now: 0) == nil)
        #expect(mapper.update(pitch: -60, now: 0.01) == nil)
    }

    @Test func tiltForwardScrollsDownAndBackScrollsUp() {
        var mapper = ScrollMapper()
        _ = mapper.update(pitch: -300, now: 0)
        let down = mapper.update(pitch: -300, now: 0.05)
        #expect((down ?? 0) < 0)
        mapper.reset()
        _ = mapper.update(pitch: 300, now: 1)
        let up = mapper.update(pitch: 300, now: 1.05)
        #expect((up ?? 0) > 0)
    }

    @Test func harderTiltScrollsFaster() {
        var gentle = ScrollMapper(), hard = ScrollMapper()
        _ = gentle.update(pitch: 120, now: 0); _ = hard.update(pitch: 340, now: 0)
        let a = abs(gentle.update(pitch: 120, now: 0.05) ?? 0)
        let b = abs(hard.update(pitch: 340, now: 0.05) ?? 0)
        #expect(b > a)
    }
}

struct ScreenTests {
    @Test func cellsFitTheScreenAndDoNotOverlap() {
        let screen = CGRect(x: 0, y: 0, width: ScreenLayout.width, height: ScreenLayout.height)
        let cells = (1...12).compactMap { ScreenLayout.cell(forKey: $0) }
        #expect(cells.count == 12)
        for cell in cells { #expect(screen.contains(cell)) }
        for i in 0..<cells.count { for j in (i + 1)..<cells.count { #expect(!cells[i].intersects(cells[j]), "\(i + 1) and \(j + 1)") } }
        #expect(ScreenLayout.cell(forKey: 13) == nil)
    }

    @Test func physicalOrderIsLeftBlockThenRightBlock() {
        let k1 = ScreenLayout.cell(forKey: 1)!, k3 = ScreenLayout.cell(forKey: 3)!
        let k4 = ScreenLayout.cell(forKey: 4)!, k7 = ScreenLayout.cell(forKey: 7)!, k10 = ScreenLayout.cell(forKey: 10)!
        #expect(k1.minX < k3.minX && k3.maxX < k4.minX)
        #expect(k7.minY > k1.minY && k7.minX == k1.minX)
        #expect(k10.minY > k4.minY && k10.minX == k4.minX)
    }

    @Test func pixelFormatPacksChannelsAndNeverWritesZero() {
        let rgba: [UInt8] = [255, 0, 0, 255,   0, 255, 0, 255,   0, 0, 255, 255,   0, 0, 0, 255]
        let out = rgba.withUnsafeBufferPointer { PixelFormat.bgr565(rgba: $0, correction: ColorCorrection(red: 1, green: 1, blue: 1)) }
        #expect(out == [0x001F, 0x07E0, 0xF800, 0x0001])     // red low bits, blue high bits, black = 1
    }

    @Test func rendererFillsTheWholeScreenAndShowsPresses() {
        var state = ScreenState()
        let idle = ScreenRenderer.render(state.onClaudeScreen())
        #expect(idle.count == ScreenLayout.width * ScreenLayout.height)
        #expect(!idle.contains(0))
        state.pressed = [1]
        #expect(ScreenRenderer.render(state.onClaudeScreen()) != idle)
    }
}

@MainActor
final class FakeDevice: DirectDevice {
    var frames = 0
    var brightness: Int?
    var closed = false
    func write(frame pixels: [UInt16]) -> Bool { frames += 1; return true }
    func setBrightness(_ percent: Int) { brightness = percent }
    func close() { closed = true }
}

@MainActor
struct StandaloneControllerTests {
    final class Spy { var sent: [(String, pid_t)] = []; var scrolled: [(Int, pid_t)] = []; var handedBack = 0; var time = 0.0 }

    func make(spy: Spy, device: FakeDevice, settings: UserDefaults? = nil) -> StandaloneController {
        StandaloneController(device: device, hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true },
            scroll: { spy.scrolled.append(($0, $1)) },
            handBack: { spy.handedBack += 1 },
            now: { spy.time }),
            settings: settings ?? UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
    }

    @Test func keyOneSendsNewChatToClaudeOnly() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.start()
        #expect(device.brightness == 100 && device.frames == 1)
        controller.handle(.key(code: 13, down: true))                       // Claude not in front
        #expect(spy.sent.isEmpty)
        #expect(controller.screenState.note == "Bring Claude to the front")
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        controller.handle(.key(code: 13, down: true))
        #expect(spy.sent.count == 1 && spy.sent[0].1 == 42)
    }

    @Test func keyFiveAcceptsTheSuggestionWithTab() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        controller.handle(.key(code: 17, down: true))
        #expect(spy.sent.count == 1 && spy.sent[0].1 == 42 && spy.sent[0].0.lowercased().contains("tab"))
    }

    @Test func keyTwelveSendsAndDoesNotHandBack() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.handle(.key(code: 78, down: true))                       // Claude not in front
        #expect(spy.handedBack == 0 && spy.sent.isEmpty)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        controller.handle(.key(code: 78, down: true))
        #expect(spy.handedBack == 0 && spy.sent.count == 1 && spy.sent[0].1 == 42)
    }

    @Test func redrawsOnlyWhenSomethingChanged() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.start()
        controller.redrawIfNeeded(); controller.redrawIfNeeded()
        #expect(device.frames == 1)
        controller.handle(.key(code: 14, down: true))
        controller.redrawIfNeeded()
        #expect(device.frames == 2)
        controller.handle(.key(code: 14, down: false))
        #expect(controller.screenState.pressed.isEmpty)
    }

    @Test func tiltScrollsOnlyWhileClaudeIsInFront() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        spy.time = 0.05
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        #expect(spy.scrolled.isEmpty)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 7)
        spy.time = 1
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        spy.time = 1.05
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        #expect(spy.scrolled.count == 1 && spy.scrolled[0].1 == 7 && spy.scrolled[0].0 < 0)
    }

    @Test func assignedKeysRunTheirCommandAndKeyboardKeysSendThemselves() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        controller.layouts = [Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise",
                                     keys: ["menu": .keystroke("cmd+s", .frontApp), "alt": .nothing])]
        controller.handle(.key(code: 1, down: true))                         // Menu → Save in the app in front
        #expect(spy.sent.count == 1 && spy.sent[0].1 == 99 && spy.sent[0].0 == "cmd+s")
        controller.handle(.key(code: 24, down: true))                        // Alt → nothing
        #expect(spy.sent.count == 1)
        controller.handle(.key(code: 23, down: true))                        // Esc, not assigned → sends Escape
        #expect(spy.sent.count == 2 && spy.sent[1].0 == "escape")
        controller.handle(.key(code: 13, down: true))                        // a screen key is not reassignable
        #expect(controller.screenState.note == "Bring Claude to the front")
    }

    @Test func aReassignedKeyNeverReachesALockedMac() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        controller.layouts = [Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise",
                                     keys: ["menu": .keystroke("cmd+s", .frontApp)])]
        controller.macLocked = true
        controller.handle(.key(code: 1, down: true)); controller.handle(.key(code: 23, down: true))
        #expect(spy.sent.isEmpty)
    }

    @Test func aLockedMacLetsNothingThroughAndShowsLocked() {
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device)
        controller.start()
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42)
        controller.macLocked = true
        #expect(device.frames == 2 && controller.screenState.macLocked)       // the locked screen is drawn at once
        controller.handle(.key(code: 13, down: true))                        // a command key
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        spy.time = 0.05
        controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
        #expect(!controller.toggleLock())                                    // nor the Lock key
        #expect(spy.sent.isEmpty && spy.scrolled.isEmpty && !controller.isLocked)
        controller.macLocked = false
        controller.handle(.key(code: 13, down: true))
        #expect(spy.sent.count == 1)
    }

    @Test func scrollDirectionIsASettingThatIsRemembered() {
        let suite = "csm-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let spy = Spy(), device = FakeDevice(), controller = make(spy: spy, device: device, settings: defaults)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 7)
        func tilt() -> Int? {
            spy.scrolled.removeAll(); spy.time += 1
            controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
            spy.time += 0.05
            controller.handle(.motion(x: 0, y: 0, z: 0, pitch: -300, roll: 0, yaw: 0))
            return spy.scrolled.first?.0
        }
        let normal = tilt()
        #expect((normal ?? 0) < 0)
        controller.setScrollInverted(true)
        #expect(controller.scrollInverted)
        #expect((tilt() ?? 0) > 0)
        // a new controller starts with the saved setting
        let again = make(spy: spy, device: FakeDevice(), settings: defaults)
        #expect(again.scrollInverted)
    }
}

struct StatusLineUsageTests {
    func write(_ json: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func readsTheChosenWindowAndRounds() throws {
        let url = try write(#"{"updated": 1000, "five_hour": 42.5, "seven_day": 12}"#)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StatusLineUsageSource(fileURL: url, now: { Date(timeIntervalSince1970: 1100) })
        #expect(source.currentPercent() == 43)
        source.window = .weekly
        #expect(source.currentPercent() == 12)
    }

    @Test func oldOrBrokenFilesAreUnknown() throws {
        let old = try write(#"{"updated": 1000, "five_hour": 50}"#)
        let broken = try write("not json")
        defer { try? FileManager.default.removeItem(at: old); try? FileManager.default.removeItem(at: broken) }
        #expect(StatusLineUsageSource(fileURL: old, maxAge: 3600, now: { Date(timeIntervalSince1970: 1000 + 7200) }).currentPercent() == nil)
        #expect(StatusLineUsageSource(fileURL: broken).currentPercent() == nil)
        #expect(StatusLineUsageSource(fileURL: URL(fileURLWithPath: "/nonexistent/usage.json")).currentPercent() == nil)
    }

    @Test func missingWindowAndOutOfRangeValues() throws {
        let url = try write(#"{"updated": 1000, "five_hour": 250}"#)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = StatusLineUsageSource(fileURL: url, now: { Date(timeIntervalSince1970: 1001) })
        #expect(source.currentPercent() == 100)          // clamped
        source.window = .weekly
        #expect(source.currentPercent() == nil)          // no weekly value in the file
    }

    @Test func onlyAWeeklyNumberShowsTheWeeklyLimit() throws {
        // Ultra has no 5-hour limit, so Claude Code's status line gives only the weekly number.
        let url = try write(#"{"updated": 1000, "seven_day": 21}"#)
        defer { try? FileManager.default.removeItem(at: url) }
        let combined = CombinedUsageSource(app: ClaudeAppUsageSource(autostart: false),
                                           statusLine: StatusLineUsageSource(fileURL: url, now: { Date(timeIntervalSince1970: 1001) }))
        #expect(combined.shownWindow() == .weekly)
        #expect(combined.currentPercent() == 21)
    }

    @Test func bothNumbersKeepTheChosenLimit() throws {
        let url = try write(#"{"updated": 1000, "five_hour": 40, "seven_day": 21}"#)
        defer { try? FileManager.default.removeItem(at: url) }
        let combined = CombinedUsageSource(app: ClaudeAppUsageSource(autostart: false),
                                           statusLine: StatusLineUsageSource(fileURL: url, now: { Date(timeIntervalSince1970: 1001) }))
        #expect(combined.shownWindow() == .fiveHour)
        #expect(combined.currentPercent() == 40)
    }
}

@MainActor
struct LockIntoAppTests {
    final class Spy { var sent: [(String, pid_t)] = []; var changes: [Bool] = [] }

    func make(_ spy: Spy) -> StandaloneController {
        let controller = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { spy.sent.append(($0.description, $1)); return true },
            scroll: { _, _ in }, handBack: {}, now: { 0 }),
            settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.onLockChanged = { spy.changes.append($0) }
        return controller
    }

    @Test func lockedIntoClaudeTheKeysStillReachClaudeFromAnotherApp() {
        let spy = Spy(), controller = make(spy)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42, name: "Claude")
        #expect(controller.toggleLock())
        #expect(controller.screenState.lockedAppName == "Claude")
        controller.frontmostChanged(bundleID: "com.apple.Safari", pid: 7, name: "Safari")
        #expect(controller.screenState.claudeInFront)                 // Claude is still the active app
        controller.handle(.key(code: 13, down: true))                 // key 1: new chat
        #expect(spy.sent.count == 1 && spy.sent[0].1 == 42)
        #expect(!controller.toggleLock())                             // release
        #expect(!controller.screenState.claudeInFront)                // front app is Safari now
        controller.handle(.key(code: 13, down: true))
        #expect(spy.sent.count == 1)                                  // nothing more was sent
        #expect(spy.changes == [true, false])
    }

    @Test func lockingIntoAnotherAppKeepsItSelectedButClaudeActionsStayOff() {
        let spy = Spy(), controller = make(spy)
        controller.frontmostChanged(bundleID: "com.apple.Safari", pid: 7, name: "Safari")
        #expect(controller.toggleLock())
        #expect(controller.screenState.lockedAppName == "Safari")
        #expect(!controller.screenState.claudeInFront)
        controller.frontmostChanged(bundleID: "com.anthropic.claudefordesktop", pid: 42, name: "Claude")
        #expect(!controller.screenState.claudeInFront)                // still locked into Safari
        #expect(controller.isLocked)
    }

    /// A module that takes the Lock key for itself, like SolidCraft's rotation lock.
    final class LockingModule: OwnModule {
        var on = false
        func toggleLock() -> Bool? { on.toggle(); return on }
        var holdsLock: Bool { on }
    }

    @Test func aModulesOwnLockCountsAsLockedSoTheLEDStaysOn() {
        // Found on the device 2026-12-12: SolidCraft's rotation lock lit the lock LED, then the app read
        // `isLocked` (only the lock into an app) and switched it off again.
        let spy = Spy(), controller = make(spy)
        controller.modules.insert(LockingModule(), at: 0)
        controller.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 9, name: "SolidCraft")
        #expect(controller.toggleLock())
        #expect(controller.isLocked)
        #expect(controller.screenState.lockedAppName == nil)          // the module's lock, not a lock into the app
        #expect(!controller.toggleLock())
        #expect(!controller.isLocked)
    }

    @Test func ourOwnAppAndNoAppAreNotLockable() {
        let spy = Spy(), controller = make(spy)
        #expect(!controller.toggleLock())                             // no front app known
        #expect(controller.screenState.note == "Nothing to lock into")
        controller.frontmostChanged(bundleID: "com.kdrtt.openorbital", pid: 1, name: "OpenOrbital")
        #expect(!controller.toggleLock())
        #expect(!controller.isLocked && spy.changes.isEmpty)
    }
}
