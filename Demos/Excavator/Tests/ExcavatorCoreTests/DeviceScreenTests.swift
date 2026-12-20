import Foundation
import Testing
@testable import ExcavatorCore

// The device screen and the game around the task (SCREEN.md): the modes with their hysteresis, the four blocks' exact
// lines (stream versions 2 and 1), the send rates, the best time, the stars, the perfect drop, and the panel's new row.

private func script(_ name: String) throws -> PlayScript {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../playtest/\(name)").standardized
    return try PlayScript.parse(try Data(contentsOf: url))
}

private let frame = 1 / 60.0

@Suite struct ModeRuleTests {
    @Test func priorityOrder() {
        func mode(_ f: ModeFacts) -> ScreenMode { var t = ModeTracker(); return t.update(f, seconds: frame) }
        #expect(mode(ModeFacts()) == .empty)
        #expect(mode(ModeFacts(inReach: true)) == .inreach)
        #expect(mode(ModeFacts(holding: true)) == .carrying)
        #expect(mode(ModeFacts(holding: true, heldInSlot: true, overPad: true)) == .pulling)  // in the slot wins over the pad
        #expect(mode(ModeFacts(stopped: true, holding: true, inReach: true)) == .stopped)
        #expect(mode(ModeFacts(finished: true, stopped: true)) == .finished)
        // Over the pad needs 0.15 s: one frame is still carrying.
        #expect(mode(ModeFacts(holding: true, overPad: true)) == .carrying)
    }

    @Test func contextIDsFallBack() {
        #expect(ScreenMode.allCases.map(\.contextIDs) == [["empty"], ["inreach", "empty"], ["pulling", "carrying"], ["carrying"],
                                                          ["overpad", "carrying"], ["stopped"], ["finished"]])
    }

    /// In reach: at once; out of reach for 0.25 s before it goes.
    @Test func inReachHysteresis() {
        var t = ModeTracker()
        #expect(t.update(ModeFacts(inReach: true), seconds: frame) == .inreach)
        for _ in 0..<14 { #expect(t.update(ModeFacts(), seconds: frame) == .inreach) }       // 0.233 s
        #expect(t.update(ModeFacts(), seconds: frame) == .empty)                              // 0.25 s
        // Back in reach for a frame restarts the wait.
        #expect(t.update(ModeFacts(inReach: true), seconds: frame) == .inreach)
        for _ in 0..<10 { t.update(ModeFacts(), seconds: frame) }
        #expect(t.update(ModeFacts(inReach: true), seconds: frame) == .inreach)
        for _ in 0..<14 { #expect(t.update(ModeFacts(), seconds: frame) == .inreach) }
        // A grip goes straight to carrying, and a release straight to empty (the latch is gone).
        #expect(t.update(ModeFacts(holding: true), seconds: frame) == .carrying)
        #expect(t.update(ModeFacts(), seconds: frame) == .empty)
    }

    /// Over the pad: 0.15 s without a break to come; 0.25 s away to go.
    @Test func overPadHysteresis() {
        var t = ModeTracker()
        let over = ModeFacts(holding: true, overPad: true), away = ModeFacts(holding: true)
        for _ in 0..<5 { t.update(over, seconds: frame) }
        t.update(away, seconds: frame)                                                         // a break: start again
        for _ in 0..<8 { #expect(t.update(over, seconds: frame) == .carrying) }
        #expect(t.update(over, seconds: frame) == .overpad)                                    // 9 frames = 0.15 s
        for _ in 0..<14 { #expect(t.update(away, seconds: frame) == .overpad) }
        #expect(t.update(away, seconds: frame) == .carrying)
        // Released over the pad: empty at once.
        for _ in 0..<9 { t.update(over, seconds: frame) }
        #expect(t.update(ModeFacts(), seconds: frame) == .empty)
    }

    /// The scripts go through the modes a player would see, and a pod just put down is never "in reach".
    @Test func scriptsGoThroughTheModes() throws {
        var one = Playtest(devices: 2)
        one.play(try script("one-pod.json"))
        #expect(one.modes == [.empty, .inreach, .pulling, .carrying, .overpad, .empty])
        var three = Playtest(devices: 2)
        three.play(try script("three-pods.json"))
        #expect(three.modes == [.empty, .inreach, .carrying, .overpad, .empty, .inreach, .pulling, .carrying, .overpad, .empty,
                                .inreach, .pulling, .carrying, .overpad, .empty, .finished])
        var mistakes = Playtest(devices: 2)
        mistakes.play(try script("mistakes.json"))
        #expect(mistakes.modes == [.empty, .inreach, .carrying, .stopped, .carrying, .empty])
        #expect(mistakes.game.drops == 1)
        var thrown = Playtest(devices: 2)
        thrown.play(try script("throw.json"))
        #expect(thrown.modes.last == .empty && thrown.game.drops == 0 && thrown.site.task.loaded == 1)
    }

    /// Stopped: both jaw commands do nothing until Home, so both are reported (their keys grey).
    @Test func stoppedReportsBothJawCommands() {
        var site = Site()
        site.run(.stop)
        #expect(site.unavailable == ["grip", "release"])
        site.run(.home)
        #expect(site.unavailable == ["release"])                       // the jaws rest fully open
    }
}

@Suite struct DeviceLineTests {
    @Test func stoppedLinesForBothVersions() {
        var site = Site(), game = ExcavatorGame()
        site.run(.stop)
        game.update(site, seconds: frame)
        #expect(game.mode == .stopped)
        let show = DeviceBlocks.targetShow(site, game)
        #expect(StreamLines.show(DeviceBlocks.target, show, version: 2)
                == #"{"icon":"excavator.stop","kind":"excavator.target","line":"Press Home","t":"show","title":"Machine stopped","tone":"alert"}"#)
        #expect(StreamLines.show(DeviceBlocks.target, show, version: 1)
                == #"{"kind":"excavator.target","line":"Press Home","t":"show","title":"Machine stopped"}"#)
    }

    @Test func startLines() {
        let site = Site()
        var game = ExcavatorGame()
        game.update(site, seconds: frame)
        let lines = DeviceBlocks.all(site, game).map { StreamLines.show($0.kind, $0.show, version: 2) }
        #expect(lines[0] == #"{"icon":"excavator.target","kind":"excavator.target","level":0.37,"line":"Cab ahead","t":"show","title":"Nearest pod","unit":"m","value":7.6}"#)
        #expect(lines[1] == #"{"icon":"excavator.pod","kind":"excavator.cargo","level":0,"t":"show","title":"Cargo","unit":"/ 3","value":0}"#)
        #expect(lines[2] == #"{"icon":"excavator.arm","kind":"excavator.machine","level":0.53,"t":"show","title":"Reach · up 0.6 m","unit":"m","value":3.7}"#)
        #expect(lines[3] == #"{"icon":"timer","kind":"excavator.clock","line":"0:00","t":"show","title":"Time"}"#)
        // Version 1: the same without tone and icon.
        #expect(StreamLines.show(DeviceBlocks.cargo, DeviceBlocks.cargoShow(site, game), version: 1)
                == #"{"kind":"excavator.cargo","level":0,"t":"show","title":"Cargo","unit":"/ 3","value":0}"#)
    }

    /// Every line of a whole play is valid JSON within the protocol's limits.
    @Test func everyLineFitsTheProtocol() throws {
        var play = Playtest(devices: 2)
        var titles = Set<String>(), seen = 0
        play.play(try script("three-pods.json"), frame: { p in
            for block in DeviceBlocks.all(p.site, p.game) {
                for version in [1, 2] {
                    let line = StreamLines.show(block.kind, block.show, version: version)
                    seen += 1
                    guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { Issue.record("not JSON: \(line)"); return }
                    #expect(line.utf8.count < StreamParser.maxSentLine)
                    #expect((object["title"] as? String).map { (1...24).contains($0.count) } == true)
                    #expect(((object["line"] as? String)?.count ?? 0) <= 40)
                    #expect(((object["unit"] as? String)?.count ?? 0) <= 6)
                    if let level = object["level"] as? Double { #expect((0...1).contains(level)) }
                    #expect((object["tone"] != nil || object["icon"] != nil) == false || version == 2)
                    if version == 2, let tone = object["tone"] as? String { #expect(["go", "warn", "alert", "gold"].contains(tone)) }
                }
                titles.insert(block.show.title)
            }
        })
        #expect(seen > 10_000)
        #expect(titles.isSuperset(of: ["Nearest pod", "Pod in reach", "In the rack", "To the pad", "Over the pad", "Released", "Pod loaded",
                                       "3 pods in 1:42", "Cargo", "Lander altitude", "New best!"]))
    }

    /// Numbers go out in their shortest exact form.
    @Test func numbersAreShort() {
        #expect(StreamLines.json(["a": 3.4, "b": 0.0, "c": 23.0, "d": "x/y", "e": [1, 2]]) == #"{"a":3.4,"b":0,"c":23,"d":"x/y","e":[1,2]}"#)
        #expect(BlockShow(title: "x", level: 0.333333).level == 0.33 && BlockShow(title: "x", level: 2).level == 1)
    }

    /// The warn tone and the short words when the grapple's angle is what blocks a grip.
    @Test func angleHintsAreShort() {
        #expect(DeviceBlocks.shortHint("Tilt the grapple level to reach into the rack") == "Tilt level")
        #expect(DeviceBlocks.shortHint("Point the grapple down to grip it") == "Point down")
        #expect(DeviceBlocks.shortHint("Straighten the grapple to grip it") == "Straighten")
        #expect(DeviceBlocks.shortHint("Carry it over the pad") == nil)
    }

    /// At the rack with the grapple pointing down, the target warns "Tilt level"; pulling, its bar fills as the pod comes out.
    @Test func rackScriptWarnsAndFills() throws {
        var play = Playtest(devices: 2)
        var warned = false, levels: [Double] = []
        play.play(try script("rack.json"), frame: { p in
            let show = DeviceBlocks.targetShow(p.site, p.game)
            if show.tone == .warn, show.line == "Tilt level" { warned = true }
            if p.game.mode == .pulling, show.line == "Pull it straight out" { levels.append(show.level ?? -1) }
        })
        #expect(warned)
        #expect(!levels.isEmpty && levels.last! > 0.9 && levels.first! < 0.2)
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $1 >= $0 - 0.02 })                  // it only fills
    }

    /// A released pod: "In flight…", then "Settling…", then the 1.5 s message, and the count moves only at rest.
    @Test func releaseThenRestThenMessage() throws {
        var play = Playtest(devices: 2)
        var order: [String] = [], countAtFlight = -1
        play.play(try script("one-pod.json"), frame: { p in
            let show = DeviceBlocks.targetShow(p.site, p.game)
            let word = show.title == "Released" ? show.line! : show.title
            if order.last != word { order.append(word) }
            if show.line == "In flight…" { countAtFlight = p.site.task.loaded }
        })
        let tail = Array(order.drop { $0 != "Over the pad" })
        #expect(tail.prefix(4) == ["Over the pad", "In flight…", "Settling…", "Pod loaded"])
        #expect(countAtFlight == 0)
        #expect(order.last == "Nearest pod")                                                        // the message went after 1.5 s
    }

    /// The send rates: each block at most as often as `DeviceBlocks.every` says, and all four under 10 a second.
    @Test func ratesStayUnderTheProtocolLimit() throws {
        var box = Outbox()
        var sent: [(time: Double, kind: String)] = []
        var play = Playtest(devices: 2)
        play.play(try script("three-pods.json"), frame: { p in
            for block in DeviceBlocks.all(p.site, p.game) {
                box.set(block.kind, StreamLines.show(block.kind, block.show, version: 2), every: DeviceBlocks.every[block.kind]!)
            }
            for line in box.due(now: p.time) {
                let kind = DeviceBlocks.kinds.first { line.contains("\"kind\":\"\($0)\"") }!
                sent.append((p.time, kind))
            }
        })
        var worst = 0, worstPerKind: [String: Int] = [:]
        for (i, s) in sent.enumerated() {
            let window = sent[i...].prefix { $0.time < s.time + 1 - 1e-9 }
            worst = max(worst, window.count)
            for kind in DeviceBlocks.kinds { worstPerKind[kind] = max(worstPerKind[kind] ?? 0, window.filter { $0.kind == kind }.count) }
        }
        #expect(worst <= 9)
        #expect(worstPerKind[DeviceBlocks.target]! <= 4 && worstPerKind[DeviceBlocks.machine]! <= 2
                && worstPerKind[DeviceBlocks.cargo]! <= 2 && worstPerKind[DeviceBlocks.clock]! <= 1)
        #expect(sent.count > 300)
    }
}

@Suite struct GameTests {
    @Test func starsAtEachThreshold() {
        #expect(GameRules.stars(time: 90, drops: 0) == 3)
        #expect(GameRules.stars(time: 90.01, drops: 0) == 2)
        #expect(GameRules.stars(time: 60, drops: 1) == 2)
        #expect(GameRules.stars(time: 240, drops: 1) == 2)
        #expect(GameRules.stars(time: 240.01, drops: 0) == 1)
        #expect(GameRules.stars(time: 60, drops: 2) == 1)
        #expect(GameRules.starText(2) == "★ ★ ☆")
    }

    @Test func bestTime() {
        let first = ExcavatorGame.picture(time: 110)
        #expect(first.result?.newBest == true && first.best == 110 && first.result?.previousBest == nil)
        let better = ExcavatorGame.picture(time: 98, best: 102)
        #expect(better.result?.newBest == true && better.best == 98 && better.result?.previousBest == 102)
        let slower = ExcavatorGame.picture(time: 120, best: 102)
        #expect(slower.result?.newBest == false && slower.best == 102)
        let site = Site.finishedPicture()
        #expect(StreamLines.show(DeviceBlocks.clock, DeviceBlocks.clockShow(site, better), version: 2)
                == #"{"icon":"trophy","kind":"excavator.clock","level":1,"line":"1:38","t":"show","title":"New best!","tone":"gold"}"#)
        #expect(StreamLines.show(DeviceBlocks.clock, DeviceBlocks.clockShow(site, slower), version: 2)
                == #"{"icon":"timer","kind":"excavator.clock","level":1,"line":"2:00","t":"show","title":"Best 1:42"}"#)
        #expect(StreamLines.show(DeviceBlocks.target, DeviceBlocks.targetShow(site, better), version: 2)
                == #"{"icon":"excavator.liftoff","kind":"excavator.target","level":1,"line":"★ ★ ☆","t":"show","title":"3 pods in 1:38","tone":"gold"}"#)
    }

    /// The clock against the best: warn once it is slower.
    @Test func clockAgainstTheBest() {
        let site = Site()
        var game = ExcavatorGame(best: 102)
        game.update(site, seconds: frame)
        let show = DeviceBlocks.clockShow(site, game)
        #expect(show.title == "Best 1:42" && show.line == "0:00" && show.tone == .neutral && show.level == 0)
    }

    /// The scripted run: 1:42 with no pod off the pad is ★★ (★★★ is under 1:30), and a new best (none before).
    @Test func threePodScriptScores() throws {
        var play = Playtest(devices: 2)
        play.play(try script("three-pods.json"))
        #expect(play.game.result == GameResult(time: play.site.clock, stars: 2, drops: 0, perfect: 0, newBest: true, previousBest: nil))
        #expect(play.summary.contains("3 pods in 1:42; ★ ★ ☆"))
        #expect(play.game.best == play.site.clock)
    }

    /// A perfect drop: the one-pod script, lowered to 0.1 m over the pad before the release.
    @Test func perfectDrop() throws {
        var full = try script("one-pod.json")
        let tail = Array(full.steps[22...])
        full.steps = Array(full.steps[..<22])
        var play = Playtest(devices: 2)
        play.play(full)
        let i = try #require(play.site.task.heldIndex)
        while play.site.task.pods[i].position.y - Pod.height / 2 - CargoTask.padHeight > 0.1 { play.tick(arm: StreamAxes(z: -0.5), drive: .zero) }
        #expect(DeviceBlocks.targetShow(play.site, play.game).line == "Release now")
        #expect(DeviceBlocks.targetShow(play.site, play.game).tone == .go)
        var rest = PlayScript()
        rest.steps = tail
        var message: BlockShow?
        play.play(rest, frame: { p in if message == nil, let m = p.game.message { message = m } })
        #expect(play.game.perfect == 1 && play.site.task.loaded == 1)
        #expect(message == BlockShow(title: "Perfect drop", line: "2 to go", level: 1, tone: .gold, icon: "excavator.pad"))
        // The plain script releases from about 0.6 m: loaded, not perfect.
        var plain = Playtest(devices: 2)
        plain.play(try script("one-pod.json"))
        #expect(plain.game.perfect == 0 && plain.site.task.loaded == 1)
        #expect(!ExcavatorGame.lowAndCentred(Point3(6, Pod.height / 2 + CargoTask.padHeight + 0.16, -12)))
        #expect(ExcavatorGame.lowAndCentred(Point3(6.99, Pod.height / 2 + CargoTask.padHeight + 0.15, -12)))
        #expect(!ExcavatorGame.lowAndCentred(Point3(7.01, Pod.height / 2 + CargoTask.padHeight, -12)))
    }

    /// Home after the finish starts a new run: the counts go, the best stays.
    @Test func homeAfterTheFinishStartsANewRun() throws {
        var play = Playtest(devices: 2)
        play.play(try script("three-pods.json"))
        let best = play.game.best
        var again = PlayScript()
        again.steps = [PlayScript.Step(seconds: 0.5, commands: [.home])]
        play.play(again)
        #expect(play.game.result == nil && play.game.mode == .empty && play.game.best == best && play.game.drops == 0)
    }

    /// The arm panel's fifth row: the side tilt on the ANSI , and . places.
    @Test func sideTiltRow() {
        let row = HandLabels.rows(.arm)[4]
        #expect(row.gesture == "Tilt sideways" && row.text == "Jaws left / right" && row.keys == [43, 47])
    }
}

extension Site {
    /// A finished task as the pictures show it (clock at 0: the game's result carries the time).
    static func finishedPicture() -> Site {
        var s = Site()
        s.replaceTask(.picture(loaded: 3, since: 4))
        return s
    }
}
