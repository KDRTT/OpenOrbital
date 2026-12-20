import Foundation

// The device's screen and the game around the task (SCREEN.md): which mode the screen shows, what its four live blocks
// say, the best time, the stars and the perfect drop. Pure and deterministic: the site and the seconds in, the mode and
// the blocks' contents out. The protocol's lines are made in `StreamLines` (StreamInput.swift), from `BlockShow`.

/// The modes the device's screen follows, each with its own screen in the demo's screen file. Every mode changes what the
/// player should press or watch.
public enum ScreenMode: String, CaseIterable, Sendable {
    /// Nothing held, nothing in reach: drive to a pod.
    case empty
    /// Nothing held and closing the jaws now would hold a pod: Grip.
    case inreach
    /// A pod is held and still in its rack slot: pull it straight out.
    case pulling
    /// A pod is held, out of the rack, not over the pad: carry it there.
    case carrying
    /// A pod is held over the pad: lower it and Release.
    case overpad
    /// Stop was pressed: Home.
    case stopped
    /// All three pods are loaded: the lift-off; Home starts again.
    case finished

    /// The ids sent with `context`: the mode first, then the mode whose screen stands in for it when the user has no
    /// screen for this one.
    public var contextIDs: [String] {
        switch self {
        case .inreach: return ["inreach", "empty"]
        case .pulling: return ["pulling", "carrying"]
        case .overpad: return ["overpad", "carrying"]
        default: return [rawValue]
        }
    }
}

/// What the mode rule looks at, from the site (or written out by a test).
public struct ModeFacts: Equatable, Sendable {
    public var finished = false, stopped = false, holding = false, heldInSlot = false, overPad = false, inReach = false

    public init(finished: Bool = false, stopped: Bool = false, holding: Bool = false, heldInSlot: Bool = false, overPad: Bool = false,
                inReach: Bool = false) {
        self.finished = finished; self.stopped = stopped; self.holding = holding; self.heldInSlot = heldInSlot
        self.overPad = overPad; self.inReach = inReach
    }

    /// The facts now: `inReach` is the core's own grip rule (`CargoTask.check`: a pod on the ground or in the rack that
    /// closing the jaws would hold). A pod loaded on the pad, and a pod still moving (one just let go, which the core lets
    /// the jaws catch), do not count: the screen never says "Grip" for the pod the player just put down. `overPad`: the held
    /// pod's centre over the pad.
    public init(_ site: Site) {
        let pose = site.machine.pose
        let reach = !site.task.holding && !site.task.finished
            && site.task.pods.contains { ($0.state == .ground || $0.state == .racked) && CargoTask.check($0, pose) == .ok }
        self.init(finished: site.task.finished, stopped: site.machine.state.stopped, holding: site.task.holding,
                  heldInSlot: site.task.heldInSlot, overPad: site.overPad, inReach: reach)
    }
}

/// The mode rule, with its hysteresis (SCREEN.md, "The modes"). In priority order: finished, stopped, then holding (pulling
/// while the pod is in its slot, overpad over the pad, else carrying), then not holding (inreach, else empty).
/// `inreach` comes at once and goes 0.25 s after the pod left reach; `overpad` comes after 0.15 s over the pad without a
/// break and goes after 0.25 s away from it. Everything else changes at once.
public struct ModeTracker: Equatable, Sendable {
    public static let reachHold = 0.25, padEnter = 0.15, padLeave = 0.25

    public private(set) var mode = ScreenMode.empty
    private var reachLatched = false, sinceReach = 0.0
    private var padLatched = false, onPad = 0.0, offPad = 0.0

    public init() {}

    @discardableResult
    public mutating func update(_ facts: ModeFacts, seconds: Double) -> ScreenMode {
        let dt = max(seconds.isFinite ? seconds : 0, 0), eps = 1e-9
        if facts.holding || facts.finished {
            reachLatched = false; sinceReach = 0
        } else if facts.inReach {
            reachLatched = true; sinceReach = 0
        } else if reachLatched {
            sinceReach += dt
            if sinceReach >= Self.reachHold - eps { reachLatched = false; sinceReach = 0 }
        }
        if facts.holding, !facts.heldInSlot {
            if facts.overPad {
                onPad += dt; offPad = 0
                if onPad >= Self.padEnter - eps { padLatched = true }
            } else {
                offPad += dt; onPad = 0
                if offPad >= Self.padLeave - eps { padLatched = false }
            }
        } else {
            padLatched = false; onPad = 0; offPad = 0
        }
        if facts.finished { mode = .finished }
        else if facts.stopped { mode = .stopped }
        else if facts.holding { mode = facts.heldInSlot ? .pulling : padLatched ? .overpad : .carrying }
        else { mode = reachLatched ? .inreach : .empty }
        return mode
    }
}

/// The game's numbers, in one place (SCREEN.md, "Stars and the perfect drop").
public enum GameRules {
    /// ★★★: done within this time (s) and no pod left off the pad: where a practised player lands. The scripted run
    /// (`three-pods.json`, 1:42) does one motion at a time and waits 28.5 s in pauses; a player who knows the way and
    /// moves both caps at once saves most of that: about 1:15–1:30. First guesses, to calibrate (SCREEN.md).
    public static let threeStars = 90.0
    /// ★★: done within this time (s) with at most one pod left off the pad: where a first-time player lands, learning the
    /// rack and the side tilt on the way (two to three times the scripted run).
    public static let twoStars = 240.0
    /// A perfect drop: released with the pod's bottom at most this high above the pad (m)…
    public static let perfectHeight = 0.15
    /// …and its centre within this of the pad's centre (m), at the release and where it comes to rest.
    public static let perfectCentre = 1.0
    /// How long a message stays on the target block (s).
    public static let messageTime = 1.5

    /// ★ for the finish, ★★ and ★★★ by the time and the pods left off the pad.
    public static func stars(time: Double, drops: Int) -> Int {
        if time <= threeStars + 1e-9, drops == 0 { return 3 }
        if time <= twoStars + 1e-9, drops <= 1 { return 2 }
        return 1
    }

    /// "★ ★ ☆".
    public static func starText(_ n: Int) -> String {
        (0..<3).map { $0 < n ? "★" : "☆" }.joined(separator: " ")
    }
}

/// A live block's tone (the stream's version 2): the colour of its bar, title and icon.
public enum BlockTone: String, Sendable {
    case neutral, go, warn, alert, gold
}

/// What one live block shows, without the protocol's words: `StreamLines.show` makes the line.
public struct BlockShow: Equatable, Sendable {
    public var title: String
    public var value: Double?
    public var unit: String?
    public var line: String?
    public var level: Double?
    public var tone: BlockTone
    public var icon: String?

    public init(title: String, value: Double? = nil, unit: String? = nil, line: String? = nil, level: Double? = nil,
                tone: BlockTone = .neutral, icon: String? = nil) {
        self.title = title; self.value = value; self.unit = unit; self.line = line
        self.level = level.map { ($0.clamped01 * 100).rounded() / 100 }
        self.tone = tone; self.icon = icon
    }
}

/// How one run ended.
public struct GameResult: Equatable, Sendable {
    /// The task's clock at the finish (s).
    public var time: Double
    public var stars: Int
    /// Pods that came to rest off the pad after a release, during the run.
    public var drops: Int
    public var perfect: Int
    /// Faster than the best before (or the first finish).
    public var newBest: Bool
    /// The best before this run; nil at the first finish.
    public var previousBest: Double?
}

/// The game around the task: the screen's mode, the short messages, the drops and perfect drops, the best time and the
/// stars. Update it after every `Site.step`. A Home after the finish (the site's clock going back to 0) starts a new run;
/// the best time stays.
public struct ExcavatorGame: Sendable {
    public private(set) var modes = ModeTracker()
    public var mode: ScreenMode { modes.mode }
    /// Pods that came to rest off the pad after a release (the core's `droppedOffPad`), this run.
    public private(set) var drops = 0
    /// Perfect drops this run.
    public private(set) var perfect = 0
    /// The message the target block shows for `GameRules.messageTime` after a pod was loaded or left off the pad.
    public private(set) var message: BlockShow?
    /// The pod last let go, while it is still moving (in the air, hopping or sliding).
    public private(set) var flying: Int?
    /// The best time (s), kept by the app in its settings; nil before the first finish. Set at the finish.
    public var best: Double?
    /// How the run ended; nil before the finish.
    public private(set) var result: GameResult?
    /// A perfect drop was counted in the last update (the window's toast says so).
    public private(set) var perfectNow = false

    private var messageAge = 0.0
    private var lowRelease: [Int: Bool] = [:]
    private var lastClock = 0.0

    public init(best: Double? = nil) { self.best = best }

    /// A run that ended so (for the window's pictures and tests).
    public static func picture(time: Double, drops: Int = 0, perfect: Int = 0, best: Double? = nil) -> ExcavatorGame {
        var game = ExcavatorGame(best: best)
        game.drops = drops
        game.perfect = perfect
        game.finish(time: time)
        game.modes.update(ModeFacts(finished: true), seconds: 0)
        return game
    }

    public mutating func update(_ site: Site, seconds: Double) {
        let dt = max(seconds.isFinite ? seconds : 0, 0)
        if site.clock < lastClock - 1e-9 || (!site.clockStarted && site.clock == 0 && result != nil && !site.task.finished) {
            // A new run (Home after the finish): the best stays.
            let keep = best
            self = ExcavatorGame(best: keep)
        }
        lastClock = site.clock
        perfectNow = false
        if message != nil {
            messageAge += dt
            if messageAge >= GameRules.messageTime - 1e-9 { message = nil; messageAge = 0 }
        }
        for event in site.events {
            switch event {
            case let .podReleased(pod, _):
                guard site.task.pods.indices.contains(pod), site.task.pods[pod].state == .moving else { continue }
                lowRelease[pod] = Self.lowAndCentred(site.task.pods[pod].position)
                flying = pod
            case let .podAtRest(pod, at, onPad):
                if onPad, lowRelease[pod] == true, at.flatDistance(to: CargoTask.pad) <= GameRules.perfectCentre + 1e-9 {
                    perfect += 1
                    perfectNow = true
                }
                lowRelease[pod] = nil
                if flying == pod { flying = nil }
            default: break
            }
        }
        for event in site.task.events {
            switch event {
            case .loaded(let n):
                let left = site.task.pods.count - n
                guard left > 0 else { break }
                let line = "\(left) to go"
                show(perfectNow ? BlockShow(title: "Perfect drop", line: line, level: 1, tone: .gold, icon: "excavator.pad")
                                : BlockShow(title: "Pod loaded", line: line, level: 1, tone: .go, icon: "excavator.pad"))
            case .droppedOffPad:
                drops += 1
                show(BlockShow(title: "Off the pad", line: "Pick it up again", tone: .warn, icon: "excavator.pod"))
            default: break
            }
        }
        if let f = flying, !site.task.pods.indices.contains(f) || site.task.pods[f].state != .moving { flying = nil }
        if site.task.finished, result == nil { finish(time: site.clock) }
        modes.update(ModeFacts(site), seconds: dt)
    }

    private mutating func show(_ m: BlockShow) { message = m; messageAge = 0 }

    private mutating func finish(time: Double) {
        let newBest = best.map { time < $0 - 1e-9 } ?? true
        result = GameResult(time: time, stars: GameRules.stars(time: time, drops: drops), drops: drops, perfect: perfect,
                            newBest: newBest, previousBest: best)
        if newBest { best = time }
        message = nil
    }

    /// Low over the pad and near its middle: the first half of a perfect drop.
    public static func lowAndCentred(_ centre: Point3) -> Bool {
        centre.y - Pod.height / 2 - CargoTask.padHeight <= GameRules.perfectHeight + 1e-9
            && centre.flatDistance(to: CargoTask.pad) <= GameRules.perfectCentre + 1e-9
    }
}

/// The four live blocks (SCREEN.md, "The live blocks").
public enum DeviceBlocks {
    public static let target = "excavator.target", cargo = "excavator.cargo", machine = "excavator.machine", clock = "excavator.clock"
    /// The blocks in the order they are sent.
    public static let kinds = [target, cargo, machine, clock]
    /// At most one line per this many seconds, per block: 4 + 2 + 2 + 1 = 9 a second at worst, under the protocol's 10.
    public static let every: [String: Double] = [target: 0.25, cargo: 0.5, machine: 0.5, clock: 1.0]
    /// The target's bar is full at the target and empty this far from it (m).
    public static let barRange = 12.0
    /// Over the pad the bar is full at the pad and empty this high (m).
    public static let heightRange = 3.0
    /// The lander's altitude bar is full this high (m).
    public static let altitudeRange = 60.0

    /// Every block's content now.
    public static func all(_ site: Site, _ game: ExcavatorGame) -> [(kind: String, show: BlockShow)] {
        [(target, targetShow(site, game)), (cargo, cargoShow(site, game)), (machine, machineShow(site, game)), (clock, clockShow(site, game))]
    }

    // MARK: The target (keys 1–2)

    public static func targetShow(_ site: Site, _ game: ExcavatorGame) -> BlockShow {
        let task = site.task
        if task.finished {
            let result = game.result
            let time = result?.time ?? site.clock
            return BlockShow(title: "\(task.pods.count) pods in " + Site.clockText(time), line: GameRules.starText(result?.stars ?? 1),
                             level: 1, tone: .gold, icon: "excavator.liftoff")
        }
        if site.machine.state.stopped {
            return BlockShow(title: "Machine stopped", line: "Press Home", tone: .alert, icon: "excavator.stop")
        }
        if let message = game.message { return message }
        let arm = site.limitWord(.arm)
        switch game.mode {
        case .pulling:
            let i = task.heldIndex ?? 0, pod = task.pods[i]
            let out = pod.slot.map { Rail(seat: Rack.seat($0), out: Rack.out).along(pod.position) / Rail.clear } ?? 1
            if arm == "Rack in the way" { return BlockShow(title: "In the rack", line: "Rack in the way", level: out, tone: .warn, icon: "excavator.rack") }
            return BlockShow(title: "In the rack", line: "Pull it straight out", level: out, icon: "excavator.rack")
        case .overpad, .carrying:
            guard let i = task.heldIndex else { break }
            let p = task.pods[i].position
            if game.mode == .overpad {
                let height = max(p.y - Pod.height / 2 - CargoTask.padHeight, 0)
                let low = height <= GameRules.perfectHeight + 1e-9, centred = p.flatDistance(to: CargoTask.pad) <= GameRules.perfectCentre + 1e-9
                let line = low ? (centred ? "Release now" : "Move to the middle") : "Lower it, then Release"
                return BlockShow(title: "Over the pad", value: tenths(height), unit: "m", line: line, level: 1 - height / heightRange,
                                 tone: low && centred ? .go : .neutral, icon: "excavator.pad")
            }
            let d = p.flatDistance(to: CargoTask.pad)
            if let word = arm, word.hasPrefix("Load") {
                return BlockShow(title: "To the pad", value: tenths(d), unit: "m", line: word, level: 1 - d / barRange, tone: .warn, icon: "excavator.pad")
            }
            return BlockShow(title: "To the pad", value: tenths(d), unit: "m", line: cabLine(site, to: CargoTask.pad), level: 1 - d / barRange,
                             icon: "excavator.pad")
        case .inreach:
            return BlockShow(title: "Pod in reach", line: "Grip now", level: 1, tone: .go, icon: "excavator.pod")
        default: break
        }
        if let f = game.flying, task.pods.indices.contains(f) {
            return BlockShow(title: "Released", line: task.pods[f].support == nil ? "In flight…" : "Settling…", icon: "excavator.pod")
        }
        let jaw = site.machine.pose.jaw
        let open = task.pods.indices.filter { task.pods[$0].state != .loaded && task.pods[$0].state != .held }
        guard let nearest = open.min(by: { task.pods[$0].position.distance(to: jaw) < task.pods[$1].position.distance(to: jaw) }) else {
            return BlockShow(title: "Next pod", line: "–", icon: "excavator.target")
        }
        let pod = task.pods[nearest].position, d = pod.distance(to: jaw)
        if let short = shortHint(site.hint(grip: "", release: "")) {
            return BlockShow(title: "Nearest pod", value: tenths(d), unit: "m", line: short, level: 1 - d / barRange, tone: .warn, icon: "excavator.target")
        }
        if let word = arm, word == "Pod in the way" || word == "Rack in the way" {
            return BlockShow(title: "Nearest pod", value: tenths(d), unit: "m", line: word, level: 1 - d / barRange, tone: .warn, icon: "excavator.target")
        }
        return BlockShow(title: "Nearest pod", value: tenths(d), unit: "m", line: cabLine(site, to: pod), level: 1 - d / barRange,
                         icon: "excavator.target")
    }

    /// The core's hint, when it is about the grapple's angle, in the few words the block has room for.
    public static func shortHint(_ hint: String?) -> String? {
        switch hint {
        case "Tilt the grapple level to reach into the rack"?: return "Tilt level"
        case "Point the grapple down to grip it"?: return "Point down"
        case "Straighten the grapple to grip it"?: return "Straighten"
        default: return nil
        }
    }

    /// Which way to turn the cab to face a point: "Cab ◀ 40°" (left), "Cab ▶ 25°" (right), in steps of 5°; "Cab ahead"
    /// within 10°.
    public static func cabLine(_ site: Site, to target: Point3) -> String {
        let s = site.machine.state
        let facing = s.heading + s.swing
        let forward = Point3(-sin(facing), 0, -cos(facing))
        let to = Point3(target.x - s.x, 0, target.z - s.z)
        guard to.length > 0.5 else { return "Cab ahead" }
        // Seen from above, y up: a positive cross product's y is to the left.
        let cross = forward.z * to.x - forward.x * to.z
        let degrees = atan2(cross, forward.x * to.x + forward.z * to.z) * 180 / .pi
        let rounded = Int((abs(degrees) / 5).rounded()) * 5
        guard abs(degrees) >= 10 else { return "Cab ahead" }
        return "Cab " + (degrees > 0 ? "◀" : "▶") + " \(rounded)°"
    }

    // MARK: Cargo (key 3)

    public static func cargoShow(_ site: Site, _ game: ExcavatorGame) -> BlockShow {
        let n = site.task.loaded, total = site.task.pods.count
        return BlockShow(title: "Cargo", value: Double(n), unit: "/ \(total)", level: total > 0 ? Double(n) / Double(total) : 0,
                         tone: site.task.finished ? .gold : .neutral, icon: "excavator.pod")
    }

    // MARK: Reach (keys 4–5)

    /// The longest reach the bar measures against (m): the boom's pivot, the boom, the arm and the grapple in a line.
    public static var longestReach: Double { let g = MachineGeometry(); return g.boomPivotForward + g.boom + g.arm + g.grapple }

    public static func machineShow(_ site: Site, _ game: ExcavatorGame) -> BlockShow {
        if site.task.finished {
            let h = site.task.landerHeight
            return BlockShow(title: "Lander altitude", value: h.rounded(), unit: "m", level: h / altitudeRange, icon: "excavator.liftoff")
        }
        let s = site.machine.state
        let jaw = Machine.jaw(s, site.machine.geometry)
        let up = abs(jaw.h) < 0.05 ? 0 : jaw.h
        let side = Int((s.side * 180 / .pi).rounded())
        let title: String
        if s.tracksMoving {
            title = site.machineTitle
        } else if side != 0 {
            title = "Up " + String(format: "%.1f", up) + " m · side \(abs(side))° " + (side > 0 ? "R" : "L")
        } else {
            title = "Reach · up " + String(format: "%.1f", up) + " m"
        }
        let word = s.stopped ? nil : site.limitWord(.arm) ?? site.limitWord(.drive)
        return BlockShow(title: String(title.prefix(24)), value: tenths(jaw.r), unit: "m", line: word, level: jaw.r / longestReach,
                         tone: word == nil ? .neutral : .warn, icon: "excavator.arm")
    }

    // MARK: The clock (key 6)

    public static func clockShow(_ site: Site, _ game: ExcavatorGame) -> BlockShow {
        if let result = game.result {
            if result.newBest {
                return BlockShow(title: "New best!", line: Site.clockText(result.time), level: 1, tone: .gold, icon: "trophy")
            }
            return BlockShow(title: "Best " + Site.clockText(result.previousBest ?? result.time), line: Site.clockText(result.time), level: 1,
                             icon: "timer")
        }
        let now = site.clock
        guard let best = game.best, best > 0 else { return BlockShow(title: "Time", line: Site.clockText(now), icon: "timer") }
        return BlockShow(title: "Best " + Site.clockText(best), line: Site.clockText(now), level: now / best,
                         tone: now > best ? .warn : .neutral, icon: "timer")
    }

    static func tenths(_ v: Double) -> Double { (v * 10).rounded() / 10 }
}

extension Double {
    var clamped01: Double { isFinite ? Swift.min(Swift.max(self, 0), 1) : 0 }
}
