import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Task A6: a connected client alone changes nothing; the bridge gets the cap, the view keys and the Lock key only while
/// SolidCraft has the cap (in front, locked into, or the cap kept on it). With SolidCraft in front nothing changed.
@MainActor
struct BridgeOnlyForSolidCraftTests {
    typealias Spy = StandaloneControllerTests.Spy
    static let solidCraft = ModuleCatalog.solidCraftApp, safari = "com.apple.Safari"

    let spy = Spy()

    func make() -> (StandaloneController, FakeBridge) {
        let c = StandaloneControllerTests().make(spy: spy, device: FakeDevice())
        let bridge = FakeBridge()
        c.solidCraft?.navBridge = bridge
        return (c, bridge)
    }

    /// Two cap reports 16 ms apart, twisting: an orbit when the bridge has the cap.
    func move(_ c: StandaloneController) {
        c.handle(.motion(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 300))
        spy.time += 0.016
        c.handle(.motion(x: 0, y: 0, z: 0, pitch: 0, roll: 0, yaw: 300))
    }

    @Test func inAnotherAppAConnectedClientTakesNothing() {
        let (c, bridge) = make()
        c.frontmostChanged(bundleID: Self.safari, pid: 9, name: "Safari")
        move(c)
        #expect(bridge.lines.isEmpty)                                 // the cap stays with the other modules
        c.handle(.key(code: 3, down: true)); c.handle(.key(code: 0, down: false))   // a view key (T)
        #expect(bridge.views.isEmpty)
        #expect(c.toggleLock() && c.isLocked && !c.rotationLocked)   // the Lock key locks into Safari, as with no client
        #expect(c.state.lockedAppName == "Safari")
        c.toggleLock()
        #expect(!c.isLocked)
    }

    @Test func withSolidCraftInFrontEverythingIsAsBefore() {
        let (c, bridge) = make()
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        move(c)
        #expect(!bridge.lines.isEmpty)
        #expect(c.toggleLock() && c.rotationLocked && c.state.lockedAppName == nil)   // the rotation lock
        // The rotation lock stays when SolidCraft goes; another app's Lock key does its own job, back in SolidCraft it unlocks.
        c.frontmostChanged(bundleID: Self.safari, pid: 9, name: "Safari")
        #expect(c.toggleLock() && c.state.lockedAppName == "Safari" && c.rotationLocked)
        c.toggleLock()
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        #expect(!c.toggleLock() && !c.rotationLocked)
    }

    @Test func lockedIntoSolidCraftOrTheCapKeptOnItTheBridgeHasTheCap() {
        let (c, bridge) = make()
        bridge.hasClient = false                                      // lock into SolidCraft before a client connects
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7, name: "SolidCraft")
        #expect(c.toggleLock() && c.state.lockedAppName == "SolidCraft")
        bridge.hasClient = true
        c.frontmostChanged(bundleID: Self.safari, pid: 9, name: "Safari")
        move(c)
        #expect(!bridge.lines.isEmpty)
        // The cap kept on SolidCraft in the focus settings.
        let (kept, keptBridge) = make()
        kept.focusSettings = FocusSettings(parts: [.cap: .app(Self.solidCraft)])
        kept.frontmostChanged(bundleID: Self.safari, pid: 9, name: "Safari")
        move(kept)
        #expect(!keptBridge.lines.isEmpty)
    }

    /// A6 review B1: the rotation lock is remembered while another app has the cap, but the LED and `isLocked` show only
    /// what applies there.
    @Test func theLockLightFollowsTheCap() {
        let (c, _) = make()
        var light: [Bool] = []
        c.onLockChanged = { light.append($0) }
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7, name: "SolidCraft")
        #expect(c.toggleLock() && c.rotationLocked && c.isLocked && light.last == true)          // rotation locked
        c.frontmostChanged(bundleID: Self.safari, pid: 9, name: "Safari")
        #expect(!c.isLocked && light.last == false && c.rotationLocked)                          // LED off, lock kept
        #expect(c.toggleLock() && c.state.lockedAppName == "Safari" && c.isLocked && light.last == true)
        #expect(!c.toggleLock() && !c.isLocked && light.last == false)                           // released
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7, name: "SolidCraft")
        #expect(c.isLocked && c.rotationLocked && light.last == true)                            // back: LED on again
        #expect(!c.toggleLock() && !c.rotationLocked && !c.isLocked && light.last == false)
    }

    /// A6 review B2: a view key pressed in SolidCraft sends nothing when the cap leaves before the release, nor its long
    /// press later.
    @Test func aViewKeyHeldWhileTheCapLeavesSendsNothing() async throws {
        let (c, bridge) = make()
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        c.handle(.key(code: 3, down: true))                          // T, held
        c.frontmostChanged(bundleID: Self.safari, pid: 9)
        c.handle(.key(code: 0, down: false))                         // released within 0.5 s
        #expect(bridge.views.isEmpty)
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        c.handle(.key(code: 3, down: true))
        c.frontmostChanged(bundleID: Self.safari, pid: 9)
        c.solidCraft!.longPressElapsed()                             // past the long press, without waiting for a timer
        c.handle(.key(code: 0, down: false))
        #expect(bridge.views.isEmpty)
        // While SolidCraft has the cap the long press itself still works.
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        c.handle(.key(code: 3, down: true))
        c.solidCraft!.longPressElapsed()
        c.handle(.key(code: 0, down: false))
        #expect(bridge.views.count == 1 && bridge.views != ["top"])  // the opposite view, once
        bridge.lines.removeAll()
        // In SolidCraft both still work.
        c.frontmostChanged(bundleID: Self.solidCraft, pid: 7)
        c.handle(.key(code: 3, down: true)); c.handle(.key(code: 0, down: false))
        #expect(bridge.views == ["top"])
    }
}
