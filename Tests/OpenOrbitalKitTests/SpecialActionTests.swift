import Testing
import Foundation
@testable import OpenOrbitalKit

/// Special actions: the pairs, their stored form and the first-key rule (docs/history/PLAN-app-layouts.md, stage 3b, task 2).
struct SpecialActionSettingsTests {
    private func fresh() -> (UserDefaults, String) {
        let name = "test.special.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }
    let device = "spaceMouseEnterprise"

    @Test func defaultsLockTheMacWithShiftOrFitAndLock() {
        let special = SpecialActions()
        #expect(special.pairs == [SpecialPair(.shift, .lock): .system(.lockMac), SpecialPair(.fit, .lock): .system(.lockMac)])
        #expect(special.firstKeys == [.shift, .fit])
    }

    @Test func roundTripsAndStoresOnlyChanges() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        var special = SpecialActions()
        special.set(nil, for: SpecialPair(.shift, .lock))
        special.set(.system(.sleepDisplay), for: SpecialPair(.ctrl, .esc))
        special.set(.showLayer("music"), for: SpecialPair(.display1, .display2))
        special.save(to: defaults, device: device)
        #expect(defaults.string(forKey: "special.spaceMouseEnterprise.pair.shift.lock") == "none")
        #expect(defaults.string(forKey: "special.spaceMouseEnterprise.pair.ctrl.esc") == "system:sleepDisplay")
        #expect(defaults.object(forKey: "special.spaceMouseEnterprise.pair.fit.lock") == nil)      // still the default
        #expect(SpecialActions.load(from: defaults, device: device) == special)
        // Back to the defaults: nothing stays stored.
        SpecialActions().save(to: defaults, device: device)
        #expect(defaults.persistentDomain(forName: name)?.keys.isEmpty ?? true)
        #expect(SpecialActions.load(from: defaults, device: device) == SpecialActions())
        // Another device's pairs are its own.
        special.save(to: defaults, device: "other")
        #expect(SpecialActions.load(from: defaults, device: device) == SpecialActions())
    }

    @Test func unknownTextAndInvalidPairsAreSkipped() {
        let (defaults, name) = fresh()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("system:selfDestruct", forKey: "special.spaceMouseEnterprise.pair.shift.lock")   // a newer version
        defaults.set("system:handBack", forKey: "special.spaceMouseEnterprise.pair.topBottom.lock")   // long press: no
        defaults.set("system:handBack", forKey: "special.spaceMouseEnterprise.pair.enter.lock")       // no report-3 bit
        defaults.set("system:handBack", forKey: "special.spaceMouseEnterprise.pair.lock.lock")
        defaults.set("system:handBack", forKey: "special.spaceMouseEnterprise.pair.nokey.lock")
        #expect(SpecialActions.load(from: defaults, device: device) == SpecialActions())
    }

    @Test func firstKeysHaveAReport3BitAndNoLongPress() {
        for code in EnterpriseKey.allCodes {
            let key = EnterpriseKey(code: code)!
            #expect(key.id.canStartPair == (key.report3Bit != nil && !CapBridgeMapper.hasLongPress(key.id)), "\(key)")
        }
    }

    @Test func pairTextRoundTrips() {
        let pair = SpecialPair(.fit, .lock)
        #expect(pair.text == "fit.lock")
        #expect(SpecialPair(text: "fit.lock") == pair)
        #expect(SpecialPair(text: "fit") == nil)
        #expect(SpecialPair(text: "fit.lock.esc") == nil)
    }
}

/// The pair detector (stage 3b, task 3).
struct PairDetectorTests {
    static let shift = 25, lock = 27, fit = 2, esc = 23, key1 = 13, ctrl = 26
    func down(_ code: Int) -> KeyChange { KeyChange(code: code, down: true) }
    func up(_ code: Int) -> KeyChange { KeyChange(code: code, down: false) }
    let lockMac = Action.system(.lockMac)

    @Test func aKeyOfNoPairPassesAtOnce() {
        var d = PairDetector()
        for code in [Self.lock, Self.esc, Self.key1, 77, 104, 999] {      // Lock is only ever a second key; 999 is unknown
            #expect(d.handle(down(code), at: 1) == [.pass(down(code), heldBack: nil)])
            #expect(d.handle(up(code), at: 1.3) == [.pass(up(code), heldBack: nil)])
        }
        #expect(!d.isHoldingBack)
    }

    @Test func aFirstKeyAloneActsOnRelease() {
        var d = PairDetector()
        #expect(d.handle(down(Self.fit), at: 10) == [.wait(down(Self.fit))])
        #expect(d.isHoldingBack)
        #expect(d.handle(up(Self.fit), at: 10.25) == [.pass(down(Self.fit), heldBack: 0.25), .pass(up(Self.fit), heldBack: 0.25)])
        #expect(!d.isHoldingBack)
        // Held a long time: still its own job (no timeout).
        _ = d.handle(down(Self.shift), at: 20)
        #expect(d.handle(up(Self.shift), at: 80) == [.pass(down(Self.shift), heldBack: 60), .pass(up(Self.shift), heldBack: 60)])
    }

    @Test func bothDefaultPairsLockTheMacAndSwallowBothKeys() {
        for first in [Self.shift, Self.fit] {
            var d = PairDetector()
            let pair = SpecialPair(EnterpriseKey(code: first)!.id, .lock)
            #expect(d.handle(down(first), at: 0) == [.wait(down(first))])
            #expect(d.handle(down(Self.lock), at: 0.4) == [.fire(pair, lockMac)])
            // Release in the usual order: second key first.
            #expect(d.handle(up(Self.lock), at: 0.5) == [.swallow(up(Self.lock))])
            #expect(d.handle(up(first), at: 0.6) == [.swallow(up(first))])
            #expect(!d.isHoldingBack)
        }
    }

    @Test func releaseOrderDoesNotMatter() {
        var d = PairDetector()
        _ = d.handle(down(Self.fit), at: 0)
        _ = d.handle(down(Self.lock), at: 0.1)
        #expect(d.handle(up(Self.fit), at: 0.2) == [.swallow(up(Self.fit))])            // first key let go first
        #expect(d.handle(up(Self.lock), at: 0.3) == [.swallow(up(Self.lock))])
        // Afterwards both keys are their plain selves again.
        #expect(d.handle(down(Self.lock), at: 1) == [.pass(down(Self.lock), heldBack: nil)])
        #expect(d.handle(up(Self.lock), at: 1.1) == [.pass(up(Self.lock), heldBack: nil)])
        #expect(d.handle(down(Self.fit), at: 2) == [.wait(down(Self.fit))])
    }

    @Test func theSecondKeyPressedTwiceFiresTwice() {
        var d = PairDetector()
        _ = d.handle(down(Self.shift), at: 0)
        let pair = SpecialPair(.shift, .lock)
        #expect(d.handle(down(Self.lock), at: 0.1) == [.fire(pair, lockMac)])
        #expect(d.handle(up(Self.lock), at: 0.2) == [.swallow(up(Self.lock))])
        #expect(d.handle(down(Self.lock), at: 0.3) == [.fire(pair, lockMac)])
        #expect(d.handle(up(Self.lock), at: 0.4) == [.swallow(up(Self.lock))])
        #expect(d.handle(up(Self.shift), at: 0.5) == [.swallow(up(Self.shift))])
    }

    @Test func aSecondKeyWithoutItsFirstKeyIsItself() {
        var d = PairDetector()
        _ = d.handle(down(Self.fit), at: 0)
        _ = d.handle(up(Self.fit), at: 0.1)                                             // Fit released before Lock
        #expect(d.handle(down(Self.lock), at: 0.2) == [.pass(down(Self.lock), heldBack: nil)])
    }

    @Test func anUnrelatedKeyWhileAFirstKeyIsHeld() {
        var d = PairDetector()
        _ = d.handle(down(Self.shift), at: 0)
        // Esc is no second key of Shift: it passes at once, and Shift still does its own job on release.
        #expect(d.handle(down(Self.esc), at: 0.1) == [.pass(down(Self.esc), heldBack: nil)])
        #expect(d.handle(up(Self.esc), at: 0.2) == [.pass(up(Self.esc), heldBack: nil)])
        #expect(d.handle(up(Self.shift), at: 0.3) == [.pass(down(Self.shift), heldBack: 0.3), .pass(up(Self.shift), heldBack: 0.3)])
    }

    @Test func twoFirstKeysHeld() {
        var d = PairDetector()
        #expect(d.handle(down(Self.fit), at: 0) == [.wait(down(Self.fit))])
        #expect(d.handle(down(Self.shift), at: 0.1) == [.wait(down(Self.shift))])     // Fit + Shift is no pair
        // The key held longest picks the pair; both are used up.
        #expect(d.handle(down(Self.lock), at: 0.2) == [.fire(SpecialPair(.fit, .lock), lockMac)])
        #expect(d.handle(up(Self.shift), at: 0.3) == [.swallow(up(Self.shift))])
        #expect(d.handle(up(Self.fit), at: 0.4) == [.swallow(up(Self.fit))])
        #expect(d.handle(up(Self.lock), at: 0.5) == [.swallow(up(Self.lock))])
    }

    @Test func aKeyCanBeTheSecondOfOnePairAndTheFirstOfAnother() {
        var special = SpecialActions()
        special.set(.media(.mute), for: SpecialPair(.lock, .esc))
        var d = PairDetector(special: special)
        // Lock with Shift held: the Shift pair fires, Lock is not held back.
        _ = d.handle(down(Self.shift), at: 0)
        #expect(d.handle(down(Self.lock), at: 0.1) == [.fire(SpecialPair(.shift, .lock), lockMac)])
        #expect(d.handle(down(Self.esc), at: 0.2) == [.pass(down(Self.esc), heldBack: nil)])   // Lock was used, not held back
        _ = d.handle(up(Self.esc), at: 0.25); _ = d.handle(up(Self.lock), at: 0.3); _ = d.handle(up(Self.shift), at: 0.3)
        // Lock alone is now a first key: held back, and Lock + Esc mutes.
        #expect(d.handle(down(Self.lock), at: 1) == [.wait(down(Self.lock))])
        #expect(d.handle(down(Self.esc), at: 1.1) == [.fire(SpecialPair(.lock, .esc), .media(.mute))])
    }

    @Test func pairsThatAreOffDoNothing() {
        var special = SpecialActions()
        special.set(nil, for: SpecialPair(.fit, .lock))
        var d = PairDetector(special: special)
        #expect(d.handle(down(Self.fit), at: 0) == [.pass(down(Self.fit), heldBack: nil)])   // no pair: Fit acts at once again
        #expect(d.handle(down(Self.lock), at: 0.1) == [.pass(down(Self.lock), heldBack: nil)])
        d = PairDetector(special: SpecialActions(pairs: [:]))
        #expect(d.handle(down(Self.shift), at: 0) == [.pass(down(Self.shift), heldBack: nil)])
    }

    @Test func resetDropsEverythingHalfDone() {
        // The Mac was locked by the pair: what is still held afterwards does nothing half done.
        var d = PairDetector()
        _ = d.handle(down(Self.shift), at: 0)
        _ = d.handle(down(Self.lock), at: 0.1)
        d.reset()
        #expect(!d.isHoldingBack)
        #expect(d.handle(up(Self.shift), at: 5) == [.pass(up(Self.shift), heldBack: nil)])    // a release only: no press runs
        // A first key held when the Mac locks never acts later.
        _ = d.handle(down(Self.fit), at: 6)
        d.reset()
        #expect(d.handle(up(Self.fit), at: 9) == [.pass(up(Self.fit), heldBack: nil)])
    }
}

/// A fake of SolidCraft's bridge: always has a client, keeps the lines.
@MainActor
final class FakeBridge: NavBridgeLink {
    var hasClient = true
    var lines: [String] = []
    func send(_ lines: [String]) { self.lines += lines }
    var views: [String] { lines.compactMap { line in line.contains(#""t":"view""#) ? line.components(separatedBy: #""name":""#).last?.dropLast(2).description : nil } }
}

/// Own mode's key path reads report 3 next to report 28 (stage 3b, task 4).
@MainActor
struct OwnKeyPathTests {
    typealias Spy = StandaloneControllerTests.Spy
    func make(_ spy: Spy) -> StandaloneController { StandaloneControllerTests().make(spy: spy, device: FakeDevice()) }
    func r3(_ keys: EnterpriseKey...) -> DeviceEvent {
        var bytes: [UInt8] = [3, 0, 0, 0, 0]
        for key in keys { if let bit = key.report3Bit { bytes[bit.byte] |= 1 << bit.bit } }
        return .buttons(bytes)
    }

    @Test func aKeyHeldWhileAnotherIsPressedStaysShownPressed() {
        let spy = Spy(), c = make(spy)
        c.handle(r3(.display(1))); c.handle(.key(code: 13, down: true))
        #expect(c.screenState.pressed == [1])
        c.handle(r3(.display(1), .display(2))); c.handle(.key(code: 14, down: true))
        #expect(c.screenState.pressed == [1, 2])
        c.handle(r3(.display(1))); c.handle(.key(code: 0, down: false))
        #expect(c.screenState.pressed == [1])                                    // key 1 is still held
        c.handle(r3()); c.handle(.key(code: 0, down: false))
        #expect(c.screenState.pressed.isEmpty)
    }

    @Test func aReleaseFromReport3EndsAViewKeysPress() {
        let spy = Spy(), c = make(spy), bridge = FakeBridge()
        c.solidCraft?.navBridge = bridge
        c.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
        c.handle(r3(.topBottom)); c.handle(.key(code: 3, down: true))
        #expect(bridge.views.isEmpty)                                            // waiting: short or long press?
        // Shift pressed and let go meanwhile does not end T/B's press.
        c.handle(r3(.topBottom, .shift)); c.handle(r3(.topBottom))
        #expect(bridge.views.isEmpty)
        c.handle(r3()); c.handle(.key(code: 0, down: false))
        #expect(bridge.views == ["top"])
        // Fit has no long press: its view goes at once.
        c.handle(r3(.fit)); c.handle(.key(code: 2, down: true)); c.handle(r3()); c.handle(.key(code: 0, down: false))
        #expect(bridge.views == ["top", "fit"])
    }

    @Test func theLockKeyRunsOnceWhicheverReportComesFirst() {
        let spy = Spy(), c = make(spy)
        var locks = 0
        c.onLockKey = { locks += 1 }
        c.handle(.key(code: 27, down: true)); c.handle(r3(.lock)); c.handle(r3()); c.handle(.key(code: 0, down: false))
        #expect(locks == 1)
        c.handle(r3(.lock)); c.handle(.key(code: 27, down: true)); c.handle(.key(code: 0, down: false)); c.handle(r3())
        #expect(locks == 2)
        c.macLocked = true
        c.handle(r3(.lock)); c.handle(r3())
        #expect(locks == 2)                                                      // nothing while the Mac is locked
    }
}

/// Pairs fire in own mode (stage 3b, task 5).
@MainActor
struct SpecialActionControllerTests {
    final class Env {
        var sent: [String] = []; var system: [SystemAction] = []; var handedBack = 0; var time = 0.0
        var locks = 0; var trusted = true; var log: [String] = []
    }
    func make(_ env: Env) -> (StandaloneController, FakeBridge) {
        let c = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { env.sent.append($0.description); _ = $1; return true },
            scroll: { _, _ in },
            handBack: { env.handedBack += 1 },
            now: { env.time },
            system: { env.system.append($0); return env.trusted }),
            settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        let bridge = FakeBridge()
        c.solidCraft?.navBridge = bridge
        c.onLockKey = { env.locks += 1 }
        c.keyTrace = { env.log.append($0) }
        c.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
        c.specialActions = SpecialActions()
        return (c, bridge)
    }
    /// The device's reports for `keys` held now: report 3, then report 28 with the newest key (0 when none).
    func hold(_ c: StandaloneController, _ keys: EnterpriseKey..., newest: Int? = nil) {
        var bytes: [UInt8] = [3, 0, 0, 0, 0]
        for key in keys { if let bit = key.report3Bit { bytes[bit.byte] |= 1 << bit.bit } }
        c.handle(.buttons(bytes))
        c.handle(.key(code: newest ?? 0, down: newest != nil))
    }

    @Test func shiftAndLockLockTheMacAndSendNoLockOrShiftCommand() {
        let env = Env(), (c, bridge) = make(env)
        c.layouts = [Layout(id: "any", name: "Any Application", device: "spaceMouseEnterprise", keys: ["shift": .keystroke("cmd+s", .frontApp)])]
        hold(c, .shift, newest: 25)
        hold(c, .shift, .lock, newest: 27)
        #expect(env.system == [.lockMac])
        hold(c, .shift); hold(c)
        #expect(env.system == [.lockMac] && env.locks == 0 && env.sent.isEmpty && bridge.lines.isEmpty)
    }

    @Test func fitAndLockLockTheMacAndSendNoFitOrLock() {
        let env = Env(), (c, bridge) = make(env)
        hold(c, .fit, newest: 2)
        env.time = 0.3
        hold(c, .fit, .lock, newest: 27)
        hold(c, .lock); hold(c)                                                  // Fit let go first this time
        #expect(env.system == [.lockMac] && env.locks == 0 && bridge.views.isEmpty)
        #expect(!c.isLocked && !c.rotationLocked)
    }

    @Test func fitAloneFitsTheViewOnRelease() {
        let env = Env(), (c, bridge) = make(env)
        env.time = 1
        hold(c, .fit, newest: 2)
        #expect(bridge.views.isEmpty)                                            // held back: a pair could follow
        env.time = 1.2
        hold(c)
        #expect(bridge.views == ["fit"] && env.system.isEmpty)
        #expect(env.log.contains { $0.contains("key=fit down=yes held back 0.200s") })
    }

    @Test func theLockKeyAndEveryKeyOfNoPairActAtOnce() {
        let env = Env(), (c, bridge) = make(env)
        hold(c, .lock, newest: 27)
        #expect(env.locks == 1)                                                  // on the press, not the release
        hold(c)
        hold(c, .iso, newest: 11)
        #expect(bridge.views == ["iso"])
        hold(c)
        c.handle(.key(code: 36, down: true))                                     // Enter: report 28 only
        #expect(env.sent == ["return"])
        c.handle(.key(code: 0, down: false))
        // The key log: every key of no pair "at once".
        let presses = env.log.filter { $0.contains("down=yes") }
        #expect(presses.count == 3 && presses.allSatisfy { $0.contains(" at once") })
    }

    @Test func nothingFiresWhileTheMacIsLocked() {
        let env = Env(), (c, _) = make(env)
        c.macLocked = true
        hold(c, .shift, newest: 25); hold(c, .shift, .lock, newest: 27); hold(c, .shift); hold(c)
        #expect(env.system.isEmpty && env.locks == 0)
        // A first key held when the Mac locks does nothing half done after the unlock.
        hold(c, .fit, newest: 2)
        c.macLocked = false
        hold(c, .fit, .lock, newest: 27)
        #expect(env.system.isEmpty && env.locks == 1)                            // Lock is plain Lock: Fit's hold was before the unlock
    }

    @Test func otherActionsAndSettings() {
        let env = Env(), (c, bridge) = make(env)
        var special = SpecialActions()
        special.set(.system(.handBack), for: SpecialPair(.ctrl, .esc))
        special.set(.system(.sleepDisplay), for: SpecialPair(.alt, .esc))
        special.set(nil, for: SpecialPair(.fit, .lock))
        c.specialActions = special
        hold(c, .ctrl, newest: 26); hold(c, .ctrl, .esc, newest: 23); hold(c, .ctrl); hold(c)
        #expect(env.handedBack == 1 && env.sent.isEmpty)                         // no Escape sent
        hold(c, .alt, newest: 24); hold(c, .alt, .esc, newest: 23); hold(c, .alt); hold(c)
        #expect(env.system == [.sleepDisplay])
        // Fit is no first key any more: it fits at once, and Fit + Lock is plain Lock.
        hold(c, .fit, newest: 2)
        #expect(bridge.views == ["fit"])
        hold(c, .fit, .lock, newest: 27)
        #expect(env.locks == 1)
        hold(c, .fit); hold(c)
        // Without Accessibility the Mac can't be locked: the screen says so.
        env.trusted = false
        hold(c, .shift, newest: 25); hold(c, .shift, .lock, newest: 27)
        #expect(c.screenState.note == "Not locked (Accessibility access missing)")
    }
}
