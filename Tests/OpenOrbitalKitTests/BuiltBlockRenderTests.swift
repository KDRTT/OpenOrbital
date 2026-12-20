import Testing
import Foundation
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// Stage 4b task 4: built blocks on the device's screen, drawn by the code the editor's preview uses.
struct BuiltBlockRenderTests {
    static let build = BuiltBlockTests.build
    static let run: BuiltBlock = {
        var b = BuiltBlock(id: "b-run", name: "Run", size: 2, icon: .line("play"), iconWeight: .bold, iconSize: 28, iconColour: .green,
                           label: "Run", textSize: .large, textBold: false, textPlace: .beside, background: .tileGreen,
                           action: .keystroke("cmd+r", .frontApp), pressedLook: .outline, activeWhen: .musicPlaying)
        b.corners = 12
        return b
    }()
    static let note = BuiltBlock(id: "b-note", name: "Note", size: 3, icon: .letters("Ab"), label: "A long label that is cut",
                                 textSize: .small, textPlace: .textOnly, background: .tilePurple, outline: 1, outlineColour: .purple,
                                 corners: 0, action: .open("com.apple.Notes"))

    static func state(_ blocks: [Block], pressed: Set<Int> = [], front: String? = nil, playing: Bool = false) -> ScreenState {
        var state = ScreenState()
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: blocks)
        state.pressed = pressed
        state.frontApp = front
        if playing { state.media.availability = .playing }
        return state
    }

    static let screens: [(name: String, state: ScreenState)] = {
        let blocks = [Block.built(build, keys: [4]), Block.built(run, keys: [1, 2]), Block.built(note, keys: [10, 11, 12])]
        return [("built-normal", state(blocks)),
                ("built-pressed", state(blocks, pressed: [4, 2, 11])),
                ("built-active", state(blocks, front: "com.apple.dt.Xcode", playing: true)),
                ("built-pressed-active", state(blocks, pressed: [4], front: "com.apple.dt.Xcode"))]
    }()

    /// Recorded 2026-12-13 on macOS 27.2 (Apple silicon). Same rule as `ScreenFixtureTests`.
    static let recorded: [String: UInt64] = [
        "built-normal": 0xee136e8f5b7f9d48,
        "built-pressed": 0xf1a9d22248da250f,
        "built-active": 0xd9f23eb356336ca3,
        "built-pressed-active": 0xb246538d1482d06c,
    ]

    @Test func builtBlocksDrawAsRecorded() {
        var frames: [String: [UInt16]] = [:]
        for (name, state) in Self.screens {
            let frame = ScreenRenderer.render(state)
            frames[name] = frame
            let value = ScreenFixtureTests.fingerprint(frame)
            if ProcessInfo.processInfo.environment["FIXTURE_DUMP"] == "1" { print("fixture         \"\(name)\": 0x\(String(value, radix: 16)),") }
            #expect(Self.recorded[name] == value, "\(name) changed")
        }
        // Each state looks different from the others.
        #expect(Set(frames.values.map(ScreenFixtureTests.fingerprint)).count == Self.screens.count)
    }

    /// The device's 16-bit pixels inside `rect` (no colour correction), and the preview's, packed the same way.
    static func deviceCrop(_ frame: [UInt16], _ rect: CGRect) -> [UInt16] {
        var out: [UInt16] = []
        for y in Int(rect.minY)..<Int(rect.maxY) { for x in Int(rect.minX)..<Int(rect.maxX) { out.append(frame[y * ScreenLayout.width + x]) } }
        return out
    }

    static func previewPacked(_ block: BuiltBlock, pressed: Bool, active: Bool) -> [UInt16] {
        let picture = BlockArtist.pixels(block, pressed: pressed, active: active)
        return picture.rgba.withUnsafeBufferPointer { PixelFormat.bgr565(rgba: $0, correction: ColorCorrection(red: 1, green: 1, blue: 1)) }
    }

    @Test func thePreviewShowsExactlyWhatTheDeviceShows() {
        let identity = ColorCorrection(red: 1, green: 1, blue: 1)
        for (block, keys) in [(Self.build, [4]), (Self.run, [7, 8]), (Self.note, [1, 2, 3])] {
            let rect = ScreenRenderer.rect(of: Block.built(block, keys: keys))
            for (pressed, active) in [(false, false), (true, false), (false, true)] {
                var state = Self.state([Block.built(block, keys: keys)], pressed: pressed ? Set(keys) : [])
                if active { state.frontApp = block.activeApp; state.media.availability = .playing }
                #expect(block.isActive(frontApp: state.frontApp, musicPlaying: active) == (active && block.activeWhen != .never))
                let device = Self.deviceCrop(ScreenRenderer.render(state, correction: identity), rect)
                let preview = Self.previewPacked(block, pressed: pressed, active: active && block.activeWhen != .never)
                #expect(device == preview, "\(block.name) pressed \(pressed) active \(active)")
            }
        }
    }

    @Test func blocksLeaveTheirKeysAndNothingElse() {
        // A built block draws only inside its keys: the rest of the screen stays the background.
        let empty = ScreenRenderer.render(Self.state([]))
        let one = ScreenRenderer.render(Self.state([Block.built(Self.build, keys: [4])]))
        let rect = ScreenRenderer.rect(of: Block.built(Self.build, keys: [4]))
        for (i, (a, b)) in zip(empty, one).enumerated() where a != b {
            let x = i % ScreenLayout.width, y = i / ScreenLayout.width
            #expect(rect.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)), "pixel \(x),\(y) outside key 4 changed")
        }
        #expect(empty != one)
    }

    @MainActor @Test func pressingABuiltBlockRunsItsAction() {
        let spy = StandaloneControllerTests.Spy(), device = FakeDevice()
        let controller = StandaloneControllerTests().make(spy: spy, device: device)
        controller.frontmostChanged(bundleID: "com.example.cad", pid: 99)
        var save = Self.build; save.action = .keystroke("cmd+s", .frontApp)
        controller.layouts = [Layout(id: "com.example.cad", name: "CAD", device: "spaceMouseEnterprise", app: "com.example.cad",
                                     blocks: [Block.built(save, keys: [1, 2])])]
        controller.handle(.key(code: 103, down: true)); controller.handle(.key(code: 0, down: false))   // V1: leave the layer
        #expect(controller.screenState.layout?.id == "com.example.cad")
        controller.handle(.key(code: 14, down: true))                        // display key 2: part of the block
        #expect(spy.sent.count == 1 && spy.sent[0].0 == "cmd+s" && spy.sent[0].1 == 99)
        #expect(controller.screenState.frontApp == "com.example.cad")
    }
}
