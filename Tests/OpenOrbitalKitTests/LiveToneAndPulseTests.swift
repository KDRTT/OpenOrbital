import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalDrawing
@testable import OpenOrbitalKit

/// The review of an app's device screen, 2026-12-20: a tone and an icon for a live block (stream version 2), a large value
/// on a one-key live block, the grey veil on a built block whose command can't start, and a pulsing tile.
struct LiveToneAndPulseTests {
    static let folder = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/stream/2")
    static let identity = ColorCorrection(red: 1, green: 1, blue: 1)

    // MARK: The stream

    @Test func toneAndIconAreReadFromVersion2On() throws {
        let line = Data(try StreamVersion2MessageTests.line("client/show").utf8)
        let two = try StreamDecoder.read(line, version: 2)
        #expect(two == .show(StreamShow(kind: "robotarm.status", title: "Gripper", line: "Holding", value: 0.82, unit: "kg", level: 0.4, tone: .warn, icon: "hand")))
        // A version 1 client's fields of those names are unknown to it: ignored, as before.
        #expect(try StreamDecoder.read(line, version: 1) == .show(StreamShow(kind: "robotarm.status", title: "Gripper", line: "Holding", value: 0.82, unit: "kg", level: 0.4)))
        #expect(try StreamDecoder.read(line) == StreamDecoder.read(line, version: 1))
        // Each tone by its name; null is left out.
        for tone in StreamTone.allCases {
            let show = try StreamDecoder.read(Data(#"{"t":"show","kind":"a.b","tone":"\#(tone.rawValue)"}"#.utf8), version: 2)
            #expect(show == .show(StreamShow(kind: "a.b", tone: tone)))
        }
        #expect(try StreamDecoder.read(Data(#"{"t":"show","kind":"a.b","tone":null,"icon":null}"#.utf8), version: 2) == .show(StreamShow(kind: "a.b")))
        #expect(try StreamDecoder.read(Data(#"{"t":"show","kind":"a.b","icon":"excavator.grip-open"}"#.utf8), version: 2) == .show(StreamShow(kind: "a.b", icon: "excavator.grip-open")))
        // Version 1's released show reads the same with both versions.
        let released = Data(try String(contentsOf: RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/stream/1/client/show.json"), encoding: .utf8).dropLast().utf8)
        #expect(try StreamDecoder.read(released, version: 2) == StreamDecoder.read(released, version: 1))
    }

    @Test func aBadToneOrIconRefusesTheMessageFromVersion2OnOnly() throws {
        struct Refused: Decodable { var line: String; var code: String; var field: String? }
        let list = try JSONDecoder().decode([Refused].self, from: Data(contentsOf: Self.folder.appendingPathComponent("show-refused.json")))
        #expect(list.count >= 12)
        for item in list {
            #expect(throws: StreamRefusal(code: item.code, field: item.field), "\(item.line)") { try StreamDecoder.read(Data(item.line.utf8), version: 2) }
            guard case .show(let show) = try StreamDecoder.read(Data(item.line.utf8), version: 1) else { Issue.record("not a show: \(item.line)"); continue }
            #expect(show.tone == .neutral && show.icon == nil, "\(item.line)")
        }
    }

    @Test func theSessionReadsWithTheVersionBothSidesSpeak() throws {
        let app = try StreamSessionTests.app()
        let toned = Data(#"{"t":"show","kind":"robotarm.status","line":"Holding","tone":"alert","icon":"hand"}"#.utf8)
        var two = StreamSession(recipe: app)
        _ = two.receive(StreamSessionTests.hello(2), now: 0)
        #expect(two.receive(toned, now: 0) == .show(StreamShow(kind: "robotarm.status", line: "Holding", tone: .alert, icon: "hand")))
        #expect(two.receive(Data(#"{"t":"show","kind":"robotarm.status","tone":"pink"}"#.utf8), now: 0) == .ignored(StreamRefusal(code: "bad-value", field: "tone")))
        var one = StreamSession(recipe: app)
        _ = one.receive(StreamSessionTests.hello(1), now: 0)
        #expect(one.receive(toned, now: 0) == .show(StreamShow(kind: "robotarm.status", line: "Holding")))
        #expect(one.receive(Data(#"{"t":"show","kind":"robotarm.status","tone":"pink"}"#.utf8), now: 0) == .show(StreamShow(kind: "robotarm.status")))
    }

    @Test func theToneNamesAndColoursAreFixed() {
        #expect(StreamTone.allCases.map(\.rawValue) == ["neutral", "go", "warn", "alert", "gold"])
        #expect(StreamTone.allCases.map(\.hex) == [nil, "#34C759", "#FF9F0A", "#FF453A", "#FFD60A"])
        // Four hues that stay apart in the panel's 16 bits.
        #expect(Set(StreamTone.allCases.compactMap(\.colour).map(Self.pack)).count == 4)
    }

    // MARK: Drawing a live block

    static func pack(_ colour: BlockColour) -> UInt16 {
        let r = Int((colour.red * 255).rounded()), g = Int((colour.green * 255).rounded()), b = Int((colour.blue * 255).rounded())
        return UInt16((b >> 3) << 11 | (g >> 2) << 5 | (r >> 3))
    }

    static func liveState(keys: [Int], show: StreamShow?) -> ScreenState {
        var state = ScreenState()
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: [Block(kind: "robotarm.status", keys: keys)])
        state.liveBlocks = ["robotarm.status": "Status"]
        if let show { state.liveValues = ["robotarm.status": show] }
        return state
    }

    static func render(_ state: ScreenState) -> [UInt16] { ScreenRenderer.render(state, correction: identity) }
    static func pixel(_ frame: [UInt16], _ x: Int, _ y: Int) -> UInt16 { frame[y * ScreenLayout.width + x] }

    /// The rows (top down) where two frames differ.
    static func rows(_ a: [UInt16], _ b: [UInt16]) -> Set<Int> {
        Set(zip(a, b).enumerated().filter { $0.element.0 != $0.element.1 }.map { $0.offset / ScreenLayout.width })
    }

    @Test func aToneColoursTheBarAndTheTitleAndNothingElse() throws {
        let rect = ScreenRenderer.rect(of: Block(kind: "robotarm.status", keys: [1, 2]))
        let base = StreamShow(kind: "robotarm.status", title: "Reach", value: 4.1, unit: "m", level: 1)
        let neutral = Self.render(Self.liveState(keys: [1, 2], show: base))
        // Neutral is version 1's block: the same pixels as a show without a tone, and the screen's orange bar.
        var plain = base; plain.tone = .neutral
        #expect(Self.render(Self.liveState(keys: [1, 2], show: plain)) == neutral)
        let barX = Int(rect.minX) + 14, barY = Int(rect.maxY) - 7
        #expect(Self.pixel(neutral, barX, barY) == Self.pixel(Self.render(Self.liveState(keys: [1, 2], show: StreamShow(kind: "robotarm.status", level: 1))), barX, barY))
        var frames: [StreamTone: [UInt16]] = [:]
        for tone in StreamTone.allCases where tone != .neutral {
            var show = base; show.tone = tone
            let frame = Self.render(Self.liveState(keys: [1, 2], show: show))
            frames[tone] = frame
            #expect(Self.pixel(frame, barX, barY) == Self.pack(tone.colour!), "\(tone)")
            // Only the title's rows and the bar's rows change; the value between them stays white.
            let changed = Self.rows(neutral, frame)
            let title = Int(rect.minY) + 4...Int(rect.minY) + 21, bar = Int(rect.maxY) - 10...Int(rect.maxY) - 3
            #expect(!changed.isEmpty && changed.allSatisfy { title.contains($0) || bar.contains($0) }, "\(tone): \(changed.sorted())")
        }
        #expect(Set(frames.values).count == 4)
    }

    @Test func anIconStandsBeforeTheTitleInTheTonesColour() throws {
        let rect = ScreenRenderer.rect(of: Block(kind: "robotarm.status", keys: [1, 2]))
        let base = StreamShow(kind: "robotarm.status", title: "Grip", line: "Holding", tone: .go)
        let without = Self.render(Self.liveState(keys: [1, 2], show: base))
        var show = base; show.icon = "hand"
        let with = Self.render(Self.liveState(keys: [1, 2], show: show))
        #expect(with != without)
        #expect(Self.rows(without, with).allSatisfy { (Int(rect.minY) + 3...Int(rect.minY) + 21).contains($0) })
        // The icon's box holds the tone's green, and no other hue.
        let box = (Int(rect.minX) + 10..<Int(rect.minX) + 23, Int(rect.minY) + 5..<Int(rect.minY) + 18)
        var inked: [UInt16] = []
        for y in box.1 { for x in box.0 { inked.append(Self.pixel(with, x, y)) } }
        let greenest = inked.max { ($0 >> 5) & 0x3F < ($1 >> 5) & 0x3F }!
        let g = Self.pack(StreamTone.go.colour!)
        #expect((greenest >> 5) & 0x3F >= ((g >> 5) & 0x3F) - 4 && greenest & 0x1F < 16, "\(String(greenest, radix: 16))")
        // Another tone draws the same icon in its own colour; a name that is not installed draws nothing at all.
        var alert = show; alert.tone = .alert
        #expect(Self.render(Self.liveState(keys: [1, 2], show: alert)) != with)
        var missing = base; missing.icon = "nosuch-icon"
        #expect(Self.render(Self.liveState(keys: [1, 2], show: missing)) == without)
        var foreign = base; foreign.icon = "nosuch.set-icon"
        #expect(Self.render(Self.liveState(keys: [1, 2], show: foreign)) == without)
    }

    /// The white rows of a frame inside a rectangle: how tall its white text is.
    static func whiteRows(_ frame: [UInt16], _ rect: CGRect) -> Int {
        let white = Self.pack(BlockColour(red: 1, green: 1, blue: 1))
        return (Int(rect.minY)..<Int(rect.maxY)).filter { y in (Int(rect.minX)..<Int(rect.maxX)).contains { Self.pixel(frame, $0, y) == white } }.count
    }

    /// The one change a version 1 client sees: Open Orbital itself now draws this case larger (docs/DESIGN-motion-stream.md
    /// §9); every other block of a version 1 client is the same pixels as before.
    @Test func aOneKeyBlockWithAValueAndNoLineDrawsItLarge() {
        let one = ScreenRenderer.rect(of: Block(kind: "robotarm.status", keys: [6]))
        let value = StreamShow(kind: "robotarm.status", title: "Pods", value: 3)
        let large = Self.whiteRows(Self.render(Self.liveState(keys: [6], show: value)), one)
        var withLine = value; withLine.line = "of 3"
        let small = Self.whiteRows(Self.render(Self.liveState(keys: [6], show: withLine)), one)
        #expect(large >= 20 && large >= small + 5, "large \(large), small \(small)")
        // Two keys wide: as before, whatever the line.
        let two = ScreenRenderer.rect(of: Block(kind: "robotarm.status", keys: [5, 6]))
        let wide = Self.whiteRows(Self.render(Self.liveState(keys: [5, 6], show: value)), two)
        #expect(wide <= small + 1, "wide \(wide), small \(small)")
        // Without a value (the line is the main text) nothing grows.
        let text = StreamShow(kind: "robotarm.status", line: "Done")
        #expect(Self.whiteRows(Self.render(Self.liveState(keys: [6], show: text)), one) <= small + 1)
    }

    // MARK: Built blocks

    static let grip = BuiltBlock(id: "b-grip", name: "Grip", size: 1, icon: .line("hand"), iconColour: BlockColour(hex: "#FFD60A")!, label: "Grip",
                                 background: BlockColour(hex: "#2B2B2B")!, action: .command("excavator.grip"))

    static func builtState(_ blocks: [Block], pulse: Double = 1, grey: Set<String> = [], pressed: Set<Int> = []) -> ScreenState {
        var state = ScreenState()
        state.layout = Layout(id: "x", name: "x", device: "spaceMouseEnterprise", blocks: blocks)
        state.pulse = pulse
        state.greyCommands = grey
        state.pressed = pressed
        return state
    }

    @Test func aBuiltBlockWhoseCommandCantStartIsVeiled() {
        let block = Block.built(Self.grip, keys: [4])
        let rect = ScreenRenderer.rect(of: block)
        let plain = Self.render(Self.builtState([block]))
        let grey = Self.render(Self.builtState([block], grey: ["excavator.grip"]))
        #expect(grey != plain)
        // The tile's own grey under the screen's background at 65 %: darker, never brighter.
        let corner = (Int(rect.minX) + 50, Int(rect.maxY) - 3)
        #expect(Self.pixel(grey, corner.0, corner.1) != Self.pixel(plain, corner.0, corner.1))
        #expect(Self.rows(plain, grey).allSatisfy { (Int(rect.minY)..<Int(rect.maxY)).contains($0) })
        // Another command's greyness, or a press, shows the block as it is.
        #expect(Self.render(Self.builtState([block], grey: ["excavator.release"])) == plain)
        #expect(Self.render(Self.builtState([block], grey: ["excavator.grip"], pressed: [4])) == Self.render(Self.builtState([block], pressed: [4])))
    }

    @Test func aPulsingTileBreathesBetweenItsBackgroundAndABrighterOne() {
        var pulsing = Self.grip; pulsing.pulse = true
        let block = Block.built(pulsing, keys: [4])
        let rect = ScreenRenderer.rect(of: block)
        let spot = (Int(rect.minX) + 50, Int(rect.maxY) - 3)            // the tile's background, under the label
        let low = Self.render(Self.builtState([block], pulse: 0)), high = Self.render(Self.builtState([block], pulse: 1))
        #expect(Self.pixel(low, spot.0, spot.1) == Self.pack(pulsing.background))
        #expect(Self.pixel(high, spot.0, spot.1) == Self.pack(pulsing.pulsedBackground(1)))
        #expect(pulsing.pulsedBackground(1).hex == "#605623" && pulsing.pulsedBackground(0) == pulsing.background)    // a quarter of the way to #FFD60A
        #expect(Set([low, Self.render(Self.builtState([block], pulse: 0.5)), high]).count == 3)
        // At its own background it is the block without a pulse; a block without one never follows the beat.
        #expect(low == Self.render(Self.builtState([Block.built(Self.grip, keys: [4])], pulse: 1)))
        #expect(Self.render(Self.builtState([Block.built(Self.grip, keys: [4])], pulse: 0)) == Self.render(Self.builtState([Block.built(Self.grip, keys: [4])], pulse: 1)))
        // The editor's preview shows the brighter state, steady.
        #expect(BlockArtist.pixels(pulsing).rgba != BlockArtist.pixels(Self.grip).rgba)
        // A third pulsing tile (a screen of the settings can hold one) stays steady and bright.
        let three = (0..<3).map { i -> Block in var b = pulsing; b.id = "b-p\(i)"; return Block.built(b, keys: [7 + i]) }
        let third = ScreenRenderer.rect(of: three[2]), first = ScreenRenderer.rect(of: three[0])
        let dim = Self.render(Self.builtState(three, pulse: 0))
        #expect(Self.pixel(dim, Int(third.minX) + 50, Int(third.maxY) - 3) == Self.pack(pulsing.pulsedBackground(1)))
        #expect(Self.pixel(dim, Int(first.minX) + 50, Int(first.maxY) - 3) == Self.pack(pulsing.background))
    }
}

/// The pulse on the device: the controller steps it on the screen's beat, writes a frame only when a step changes, and
/// holds it still with Reduce motion on.
@MainActor
struct PulseBeatTests {
    final class Device: DirectDevice {
        var frames = 0
        var clock: TimeInterval = 0
        func write(frame pixels: [UInt16]) -> Bool { frames += 1; return true }
        func setBrightness(_ percent: Int) {}
        func close() {}
    }

    /// Frames written in four seconds of 50 ms ticks while a screen with `blocks` shows.
    func frames(_ blocks: [Block], reduceMotion: Bool) -> (count: Int, levels: [Double]) {
        let device = Device()
        let c = StandaloneController(device: device, hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { device.clock },
                                                                 reduceMotion: { reduceMotion }),
                                     settings: Recipes.defaults(), registry: RecipeRegistry(loader: { (Recipes.builtIn, []) }))
        c.start()
        defer { c.stop() }
        c.frontmostChanged(bundleID: "com.apple.finder", pid: 5)
        c.handle(.key(code: 103, down: true)); c.handle(.key(code: 0, down: false))         // V1: the screen follows the apps
        c.layouts = [Layout(id: "com.example.robotarm", name: "Arm", device: "spaceMouseEnterprise", app: "com.example.robotarm", blocks: blocks)]
        c.frontmostChanged(bundleID: "com.example.robotarm", pid: 6)
        c.redrawIfNeeded()
        // The start's note shows in a strip for 3 s and its going costs one frame of its own (0.9.1): count from after it,
        // at 16 s, a whole number of breaths.
        device.clock = 16
        c.redrawIfNeeded()
        let before = device.frames
        var levels: [Double] = []
        for tick in 1...80 {
            device.clock = Double(320 + tick) / 20
            c.redrawIfNeeded()
            levels.append(c.screenState.pulse)
        }
        return (device.frames - before, levels)
    }

    @Test func aPulseCostsTwoAndAHalfFramesASecondAndNoneWithReduceMotion() {
        var pulsing = LiveToneAndPulseTests.grip; pulsing.pulse = true
        let screen = [Block.built(pulsing, keys: [4]), Block(kind: "action", keys: [1], actions: [1: .media(.mute)])]
        let moving = frames(screen, reduceMotion: false)
        #expect(moving.count == 10, "4 seconds: \(moving.count) frames")                    // 2.5 a second
        // One step every 0.4 s: 0, ½, 1, ½, 0 … (a breath in 1.6 s).
        #expect(Array(moving.levels.prefix(24)) == Array(repeating: 0.0, count: 7) + Array(repeating: 0.5, count: 8) + Array(repeating: 1.0, count: 8) + [0.5])
        #expect(Set(moving.levels) == [0, 0.5, 1])
        let still = frames(screen, reduceMotion: true)
        #expect(still.count == 0 && Set(still.levels) == [1])
        // A screen without a pulsing tile never redraws for it.
        let none = frames([Block.built(LiveToneAndPulseTests.grip, keys: [4])], reduceMotion: false)
        #expect(none.count == 0 && Set(none.levels) == [1])
        // A stored pulsing block the renderer does not draw (no shape a block may have, from a backup or older settings)
        // never keeps the screen redrawing: the beat follows the renderer's own list (`LayoutValidator.pulsingBlocks`).
        let hidden = frames([Block(kind: Block.builtKind, keys: [3, 4], built: pulsing)], reduceMotion: false)
        #expect(hidden.count == 0 && Set(hidden.levels) == [1])
    }
}
