import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// A note shows on every screen: the Claude screens in their status tile, every other screen in a strip for a few seconds
/// (found on the device 2026-12-21: "SolidCraft is not connected" was set but a SolidCraft screen of blocks showed nothing).
@MainActor
struct NoteBannerTests {
    typealias Spy = StandaloneControllerTests.Spy
    static let blocks = Layout(id: "io.tangencylabs.solidcraft", name: "SolidCraft", device: "spaceMouseEnterprise", app: "io.tangencylabs.solidcraft",
                               blocks: (1...12).map { .action(.keystroke("e", .frontApp), key: $0) })

    @Test func theStripIsDrawnOnlyWhereNoTileShowsTheNote() {
        var plain = ScreenState(); plain.layout = Self.blocks
        var noted = plain; noted.note = "SolidCraft is not connected"
        #expect(ScreenRenderer.render(noted) == ScreenRenderer.render(plain), "without the strip a note changes nothing here")
        var strip = noted; strip.noteBanner = true
        #expect(ScreenRenderer.render(strip) != ScreenRenderer.render(plain))
        // The Claude screen shows its note in the status tile; the strip is never drawn over it.
        var claude = ScreenSamples.all.first { $0.name == "solidcraft-not-connected" }!.state
        claude.warning = nil; claude.warningShown = false
        var claudeStrip = claude; claudeStrip.noteBanner = true
        #expect(ScreenRenderer.showsNote(claude.screenLayout) && !ScreenRenderer.showsNote(Self.blocks))
        #expect(ScreenRenderer.render(claudeStrip) == ScreenRenderer.render(claude))
        #expect(ScreenSamples.all.contains { $0.name == "blocks-note" && $0.state.noteBanner })
    }

    @Test func theControllerShowsTheStripForAFewSecondsAndAgainForTheSameNote() {
        let spy = Spy(), device = FakeDevice(), c = StandaloneControllerTests().make(spy: spy, device: device)
        c.layouts = [Self.blocks]
        c.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
        c.followApps()                                           // the screen follows the apps (not a V key's layer)
        c.state.note = ""
        c.redrawIfNeeded()
        #expect(c.state.screenLayout.id == Self.blocks.id)
        let frames = device.frames
        c.state.note = "SolidCraft is not connected"
        c.redrawIfNeeded()
        #expect(c.state.noteBanner && device.frames == frames + 1)
        spy.time += 1; c.redrawIfNeeded()
        #expect(c.state.noteBanner && device.frames == frames + 1, "no redraw while it stays")
        spy.time += ScreenRenderer.noteBannerSeconds; c.redrawIfNeeded()
        #expect(!c.state.noteBanner && device.frames == frames + 2, "one redraw takes it away")
        c.state.note = "SolidCraft is not connected"            // the same words again: shown again
        c.redrawIfNeeded()
        #expect(c.state.noteBanner)
    }

    /// Found on the device 2026-12-22: every key that sent its shortcut put it in the strip, over the lower keys.
    @Test func aKeyThatWorkedShowsNoStripAndOneThatDidNotDoes() {
        let spy = Spy(), device = FakeDevice(), c = StandaloneControllerTests().make(spy: spy, device: device)
        c.layouts = [Self.blocks]
        c.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
        c.followApps()
        c.state.note = ""
        for key in 1...12 {
            c.handle(.key(code: BuiltInLayoutAgreementTests.code(forDisplayKey: key), down: true))
            c.redrawIfNeeded()
            #expect(spy.sent.count == key && !c.state.note.isEmpty && !c.state.noteBanner, "key \(key)")
            c.handle(.key(code: 0, down: false))
            c.redrawIfNeeded()
            #expect(!c.state.noteBanner, "key \(key) released")
        }
        c.perform(.keystroke("e", .app("com.example.gone")))     // not running: that must be seen
        c.redrawIfNeeded()
        #expect(c.state.noteBanner)
        c.perform(.keystroke("e", .frontApp))                    // the next key works: the old problem goes at once
        c.redrawIfNeeded()
        #expect(!c.state.noteBanner)
    }

    @Test func onTheClaudeScreenTheStripNeverComes() {
        let spy = Spy(), device = FakeDevice(), c = StandaloneControllerTests().make(spy: spy, device: device)
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        c.redrawIfNeeded()
        #expect(ScreenRenderer.showsNote(c.state.screenLayout))
        c.state.note = "Nothing to lock into"
        c.redrawIfNeeded()
        let frames = device.frames
        spy.time += ScreenRenderer.noteBannerSeconds + 1; c.redrawIfNeeded()
        #expect(!c.state.noteBanner && device.frames == frames)
    }

    // MARK: Warnings (W02)

    @Test func aWarningFramesEveryScreenAndKeepsTheUpperRow() {
        for name in ["solidcraft-not-connected", "solidcraft-blocks-not-connected"] {
            let warned = ScreenSamples.all.first { $0.name == name }!.state
            var plain = warned; plain.warningShown = false; plain.noteBanner = false
            let a = ScreenRenderer.render(warned), b = ScreenRenderer.render(plain)
            #expect(a != b, "\(name)")
            let width = ScreenLayout.width
            func px(_ x: Int, _ y: Int, _ p: [UInt16]) -> UInt16 { p[y * width + x] }
            // The frame: the screen's edge is the warning colour, on every side.
            let orange = px(1, 1, a)
            #expect(orange == px(638, 148, a) && orange == px(320, 2, a) && orange == px(2, 75, a) && orange != px(1, 1, b))
            // The upper row is drawn as before (inside the frame), the lower row is the banner.
            for y in 6..<70 { for x in stride(from: 6, to: 634, by: 7) { #expect(px(x, y, a) == px(x, y, b)) } }
            #expect(px(10, 140, a) != px(10, 140, b) || px(600, 140, a) != px(600, 140, b))
        }
    }

    @Test func theWarningShowsForAFewSecondsOnEveryScreenAndPutsTheStripAside() {
        let spy = Spy(), device = FakeDevice(), c = StandaloneControllerTests().make(spy: spy, device: device)
        c.frontmostChanged(bundleID: "com.apple.Safari", pid: 9, name: "Safari")
        c.redrawIfNeeded()
        #expect(ScreenRenderer.showsNote(c.state.screenLayout), "the Claude screen gets it too")
        let frames = device.frames
        c.state.note = "SolidCraft is not connected"; c.state.warning = .solidCraftNotConnected
        c.redrawIfNeeded()
        #expect(c.state.warningShown && !c.state.noteBanner && device.frames == frames + 1)
        spy.time += 1; c.redrawIfNeeded()
        #expect(c.state.warningShown && device.frames == frames + 1)
        spy.time += ScreenRenderer.noteBannerSeconds; c.redrawIfNeeded()
        #expect(!c.state.warningShown && device.frames == frames + 2)
        #expect(ScreenWarning.solidCraftNotConnected.title == "SolidCraft is not connected")
        #expect(ScreenWarning.solidCraftNotConnected.fix == "In SolidCraft, turn on Navigate with a device app (3D mouse settings)")
    }
}
