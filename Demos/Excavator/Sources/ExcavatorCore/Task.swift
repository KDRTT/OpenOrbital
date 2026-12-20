import Foundation

/// A cargo pod: a short cylinder, and a simple rigid body (Physics.swift; CONTROLS.md, sections 7 and 8).
public struct Pod: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// At rest off the pad; in the jaws; at rest on the pad (loaded); moving (in the air, bouncing, sliding, pushed);
        /// lying in its rack slot.
        case ground, held, loaded, moving, racked
    }

    public static let radius = 0.35
    public static let height = 0.7

    /// Its centre. A free pod meets the world as an upright cylinder; a held or racked one as itself (along `axis`).
    public var position: Point3
    public var state: State
    /// Just gripped (or going back into its slot): where it was and how it lay, and how far it has moved into the jaws
    /// (0…1 over `CargoTask.seatTime`).
    public var seatFrom: Point3?
    public var seatAxisFrom: Point3?
    public var seat = 1.0
    /// Metres a second. Held: the jaws' velocity (what a release throws it with).
    public var velocity = Point3.zero
    /// Its orientation as a lean: the axis (bottom to top) tips towards +x by `leanX` and towards +z by `leanZ` in
    /// radians (the lean's size is the angle from upright, its direction the way the top goes); `axis` gives it as a unit
    /// vector. A free pod's lean springs back to upright; held, it is the grapple's; racked, it lies along its slot.
    public var leanX = 0.0, leanZ = 0.0
    /// The turn about its own axis (radians, positive anticlockwise seen from its top).
    public var spin = 0.0
    public var leanRateX = 0.0, leanRateZ = 0.0, spinRate = 0.0
    /// What it stands on now; nil in the air, held or racked.
    public var support: SiteEvent.Surface?
    /// The rack slot it is in (0 lower, 1 upper), also while it is held and not yet clear of it; nil once out.
    public var slot: Int?
    /// Held: its centre is this far from the jaw point along the grapple's axis, towards the head (`Grapple.holdOffsets`).
    public var holdOffset = 0.0
    /// Seconds it has been slow on a surface it can stand on (at rest after `Physics.restTime`).
    var still = 0.0
    /// This motion began with a release (a throw or a drop), or the pod last rested on the pad: for the toasts.
    var thrown = false
    var restedOnPad = false
    /// Seconds after a release before its lean starts to right itself: it drops clear of the tines first.
    var rightingDelay = 0.0
    /// How far it has sunk into a surface it slides off (m, at most `Physics.slideSink`): the slide's speed is paid for
    /// with height, so no energy is made.
    var sink = 0.0
    /// What it touched in the last frame, so a hit gives one event when it begins.
    var touchingTracks = false, touchingGrapple = false, touchingPods: Set<Int> = []

    public init(position: Point3, state: State) {
        self.position = position; self.state = state
    }

    public var atRest: Bool { state == .ground || state == .loaded }
    /// Loose on the site (not held, not in the rack).
    public var isFree: Bool { state == .ground || state == .loaded || state == .moving }

    /// The lean's size: the angle from upright (radians).
    public var tilt: Double { (leanX * leanX + leanZ * leanZ).squareRoot() }

    /// Its axis, bottom to top (unit).
    public var axis: Point3 {
        let t = tilt
        guard t > 1e-12 else { return Point3(0, 1, 0) }
        return Point3(leanX / t * sin(t), cos(t), leanZ / t * sin(t))
    }

    public mutating func setAxis(_ a: Point3) {
        let l = max(a.length, 1e-12), u = a * (1 / l)
        let t = acos(min(max(u.y, -1), 1)), f = (u.x * u.x + u.z * u.z).squareRoot()
        if f < 1e-9 { leanX = t < 1 ? 0 : t; leanZ = 0 } else { leanX = u.x / f * t; leanZ = u.z / f * t }
    }

    /// Its shape as it is (for a held or racked pod; a free pod's shape for the physics is upright).
    public var shape: PodShape { PodShape(centre: position, axis: axis) }

    /// Where to draw its centre: a free pod is lifted so the low edge of its base stays on what it stands on while it
    /// leans; held and racked pods are drawn at `position`.
    public var drawPosition: Point3 {
        guard isFree else { return position }
        let a = min(tilt, Double.pi / 2)
        return Point3(position.x, position.y + Self.radius * sin(a) + Self.height / 2 * (cos(a) - 1), position.z)
    }
}

/// What happened in a frame, for the window's short messages.
public enum TaskEvent: Equatable, Sendable {
    case gripped, missed, droppedOffPad, loaded(Int)
}

/// Why closing the jaws now would not hold a pod: everything fits but the grapple's angle, or the pod is not there.
public enum GripCheck: Equatable, Sendable { case ok, angle, place }

/// The task: three cargo pods onto the cargo pad beside the lander. Two lie in the rack's slots, one on the ground behind
/// the rock. Pure and deterministic.
///
/// A pod is held when the tines close on it: the jaws stop where the tines touch it (`Grapple.holdOpening`), with the pod
/// between them, the grapple's axis close enough to the pod's own (`downCone` for a pod on the ground, `slotCone` for a
/// racked one) and the jaw point in its window. Held, it is rigid on the grapple's axis. A racked pod slides only along
/// its slot until it is clear. Opening the jaws lets it go with their velocity. Free pods are rigid bodies in lunar
/// gravity (`Physics`). No shape of the grapple ever goes into a pod: open tines lowered over a pod guide it to their
/// axis (the funnel); a pod that cannot give way stops the machine (`blocked`). A pod counts when it rests on the pad.
public struct CargoTask: Equatable, Sendable {
    public static let gravity = 1.62
    /// The opening at which closing jaws hold a pod (the tines touch it), and below which they count as closed.
    public static var closedBelow: Double { Grapple.holdOpening }
    /// The funnel's reach: an upright pod within this distance (axis to axis) of open tines coming down is guided in.
    public static let gripRadius = Physics.funnelRadius
    /// An upright pod's grip window: the jaw point between the pod's centre less `gripBelow` and its centre plus `gripTop`.
    public static let gripBelow = 0.30, gripTop = 0.15
    /// A racked pod's window: the jaw point between `slotWindow` (m, along the slot, positive deeper than the pod's
    /// centre) and within the tines' fit of its axis.
    public static let slotWindow = -0.25...0.05
    /// The grapple's axis must be within this angle of the pod's: straight down for a pod on the ground, into the slot
    /// for a racked one.
    public static let downCone = 35 * Double.pi / 180, slotCone = 25 * Double.pi / 180
    /// A moving pod slower than this (m/s) and upright can be gripped (caught) too.
    public static let catchSpeed = 1.5
    /// How long a gripped pod takes to move into the jaws.
    public static let seatTime = 0.15
    /// A racked pod, loose in its slot, follows open tines: its centre up to `slotPlay` (across, up/down) from its seat,
    /// its axis up to `slotYaw` and `slotPitch` from the slot's, at most `slotFollow` m/s and rad/s.
    public static let slotPlay = (across: 0.30, up: 0.08), slotYaw = 25 * Double.pi / 180, slotPitch = 8 * Double.pi / 180
    public static let slotFollow = 1.5

    /// The cargo pad: a marked area on the ground, beside the lander.
    public static let pad = Point3(6, 0, -12)
    public static let padRadius = 2.5
    public static let padHeight = 0.05
    /// The lander stands beside the pad, its legs clear of it.
    public static let lander = Point3(10.6, 0, -14)
    public static let landerBodyRadius = 0.95
    /// The big rock in front of one pod: the grapple has to be lifted over it.
    public static let rock = Point3(11, 0, -6.5)
    public static let rockRadius = 0.6, rockHeight = 1.3
    /// What the machine may not enter: the lander (its body for the grapple, its legs for the tracks) and the rock.
    public static let obstacles = [
        Obstacle(name: "lander", x: lander.x, z: lander.z, radius: 1.3, top: 4.1, trackRadius: 3.6),
        Obstacle(name: "rock", x: rock.x, z: rock.z, radius: rockRadius, top: rockHeight, trackRadius: 2.5),
    ]
    /// Where the pods are at the start: the first two in the rack (lower, upper slot), the third on the ground behind
    /// the rock.
    public static let starts = [Rack.seat(0), Rack.seat(1), Point3(12, Pod.height / 2, -5.5)]

    /// The lift-off: a pause after the third pod comes to rest on the pad; the pods slide to the lander's side one after
    /// another (each in `loadTime`, `loadStagger` apart); the engine lights (`ignitionTime`, the thrust rising to
    /// `idleThrust`); then it rises: gently for a while, then fast, up to a ceiling.
    public static let liftDelay = 1.5, loadTime = 1.4, loadStagger = 0.4, ignitionTime = 1.0, idleThrust = 0.35
    public static let firstAcceleration = 0.8, firstStage = 3.0, secondAcceleration = 3.0, ceiling = 400.0
    /// Seconds after the finish when the loading ends and when the lander leaves the ground.
    public static var loadingEnd: Double { liftDelay + loadTime + 2 * loadStagger }
    public static var riseStart: Double { loadingEnd + ignitionTime }

    public internal(set) var pods: [Pod]
    /// How high the lander has risen.
    public private(set) var landerHeight = 0.0
    /// The engine's thrust, 0 (off) … 1 (full), for the plume: it lights at ignition, holds `idleThrust`, rises to 0.6
    /// as the lander leaves the ground and to 1 in the fast stage; 0 again at the ceiling.
    public private(set) var thrust = 0.0
    /// The lift-off's stage now (nil before it, and during the first pause).
    public private(set) var liftStage: SiteEvent.LiftStage?
    /// Seconds since the third pod came to rest on the pad, nil before.
    public private(set) var sinceFinish: Double?
    /// What happened in the last update: for the toasts, and for the scene's effects.
    public private(set) var events: [TaskEvent] = []
    public private(set) var physicsEvents: [SiteEvent] = []
    /// In the last update: a pod touched the tracks (they lose speed); a shape of the machine is in a pod that could not
    /// give way, or a pod is caught between the machine and something that does not give (the site puts the machine
    /// back where it was).
    public private(set) var pushedByTracks = false
    public private(set) var blocked = false
    /// The pod let go in the last update: it leaves the tines it just touched, so it does not count in `overlap` yet.
    private var justReleased: Int?
    /// The pod the closing jaws are centring: they hold it when they reach the hold opening.
    public private(set) var closingOn: Int?
    /// Where each loaded pod lay on the pad when the loading began (for the slide to the lander's side).
    private var padPlaces: [Point3] = []

    public init() {
        pods = Self.starts.map { Pod(position: $0, state: .ground) }
        for slot in 0..<2 {
            pods[slot].state = .racked
            pods[slot].slot = slot
            pods[slot].setAxis(Rack.out)
        }
    }

    public mutating func reset() { self = CargoTask() }

    /// A task with `loaded` pods already on the pad and the lift-off `since` seconds along: for the window's pictures
    /// (`-snapshot`), never for play.
    public static func picture(loaded: Int, since: Double? = nil) -> CargoTask {
        var task = CargoTask()
        for i in 0..<min(max(loaded, 0), task.pods.count) {
            let angle = 2.2 + Double(i) * 0.9
            let r = padRadius - 0.9
            task.pods[i] = Pod(position: Point3(pad.x + r * cos(angle), Pod.height / 2 + padHeight, pad.z - r * sin(angle)), state: .loaded)
            task.pods[i].restedOnPad = true
            task.pods[i].support = .pad
        }
        if task.finished, let since {
            task.sinceFinish = 0
            task.padPlaces = task.pods.map(\.position)
            task.advanceLiftOff(since)
            task.physicsEvents = []
        }
        return task
    }

    public var loaded: Int { pods.filter { $0.state == .loaded }.count }
    public var finished: Bool { loaded == pods.count }
    public var holding: Bool { pods.contains { $0.state == .held } }
    public var heldIndex: Int? { pods.firstIndex { $0.state == .held } }
    /// The held pod is still in its slot (it may only be pulled straight out).
    public var heldInSlot: Bool { heldIndex.map { pods[$0].slot != nil } ?? false }

    /// The held pod as the machine's limits see it.
    public var heldLoad: HeldLoad? {
        guard let i = heldIndex else { return nil }
        return HeldLoad(offset: pods[i].holdOffset, rail: pods[i].slot.map { Rail(seat: Rack.seat($0), out: Rack.out) })
    }

    /// Whether a point on the ground is on the pad.
    public static func onPad(_ p: Point3) -> Bool { p.flatDistance(to: pad) <= padRadius }

    static func angle(_ a: Point3, _ b: Point3) -> Double { acos(min(max(a.dot(b) / max(a.length * b.length, 1e-12), -1), 1)) }

    /// A plumb grapple at a point (for callers that only know the jaw point).
    public static func plumb(at jaw: Point3, opening: Double) -> Grapple.Pose {
        Grapple.Pose(wrist: jaw + Point3(0, MachineGeometry().grapple, 0), axis: Point3(0, -1, 0), jaw: jaw,
                     across: Point3(1, 0, 0), normal: Point3(0, 0, -1), opening: opening, turn: 0)
    }

    /// Whether closing the jaws now would hold this pod, or what is missing.
    public static func check(_ pod: Pod, _ p: Grapple.Pose) -> GripCheck {
        let fit = Grapple.fit(p.opening) + 0.02
        switch pod.state {
        case .ground, .loaded, .moving:
            // A loose pod: at rest, or slow and upright (a pod just let go can be caught again).
            if pod.state == .moving, pod.velocity.length > Self.catchSpeed || pod.tilt > Physics.maxLean { return .place }
            // Along the grapple's axis: the jaw point from the pod's centre less `gripBelow` to its centre plus `gripTop`
            // (straight down this is height); across it, within the tines' fit of the pod's centre.
            let c = pod.position, up = p.axis * -1
            let d = c - p.jaw, along = d.dot(up), across = (d - up * along).length
            let placed = p.opening > Grapple.holdOpening + 1e-9 && along >= -gripTop && along <= gripBelow && across <= fit
            guard placed else { return .place }
            return angle(p.axis, Point3(0, -1, 0)) <= downCone ? .ok : .angle
        case .racked:
            guard let slot = pod.slot else { return .place }
            // The window along the pod's own axis (loose in its slot, it may be turned a little); the angle against the slot.
            let c = pod.position, inward = Rack.out * -1, own = pod.axis * -1
            let d = p.jaw - c, deep = d.dot(own)
            let off = (d - own * deep).length
            let placed = p.opening > Grapple.holdOpening + 1e-9 && slotWindow.contains(deep) && off <= fit
            _ = slot
            guard placed else { return .place }
            return angle(p.axis, inward) <= slotCone ? .ok : .angle
        default:
            return .place
        }
    }

    /// The pod that closing the jaws now would hold: the nearest that fits; nil while holding or when the task is done.
    public func podInReach(_ p: Grapple.Pose) -> Int? {
        guard !holding, !finished else { return nil }
        return pods.indices.filter { Self.check(pods[$0], p) == .ok }.min { pods[$0].position.distance(to: p.jaw) < pods[$1].position.distance(to: p.jaw) }
    }

    /// The same for a plumb grapple at a point, fully open (for callers that only know the jaw point).
    public func podInReach(_ jaw: Point3) -> Int? { podInReach(Self.plumb(at: jaw, opening: 1)) }

    /// The lander's height after `t` seconds of rising.
    public static func landerHeight(rising t: Double) -> Double {
        guard t > 0 else { return 0 }
        let a1 = firstAcceleration, t1 = firstStage
        if t <= t1 { return a1 / 2 * t * t }
        let u = t - t1
        return min(a1 / 2 * t1 * t1 + a1 * t1 * u + secondAcceleration / 2 * u * u, ceiling)
    }

    /// The thrust `t` seconds after the finish.
    public static func thrust(since t: Double) -> Double {
        func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        if t < loadingEnd { return 0 }
        if t < riseStart { return idleThrust * ease((t - loadingEnd) / ignitionTime) }
        let u = t - riseStart
        if landerHeight(rising: u) >= ceiling { return 0 }
        return idleThrust + (0.6 - idleThrust) * ease(u / 0.3) + 0.4 * ease((u - firstStage) / 0.3)
    }

    /// Where the pods ride on the lander, on the side towards the pad, on the ground before it rises.
    public static func landerSide(_ index: Int) -> Point3 {
        let toward = atan2(pad.z - lander.z, pad.x - lander.x)
        let angle = toward + Double(index - 1) * 0.75
        let r = landerBodyRadius + Pod.radius + 0.05
        return Point3(lander.x + r * cos(angle), Pod.height / 2 + padHeight, lander.z + r * sin(angle))
    }

    /// One frame without the machine's shapes (for tests and pictures): a plumb grapple at its point.
    public mutating func update(grapple: Point3, openingBefore: Double, openingAfter: Double, seconds: Double) {
        update(pose: Self.plumb(at: grapple, opening: openingAfter), openingBefore: openingBefore, seconds: seconds, machine: nil)
    }

    /// One frame: the machine's shapes (the grapple's pose before and after its step) and the opening before it.
    public mutating func update(openingBefore: Double, seconds: Double, machine m: MachineColliders) {
        update(pose: m.pose, openingBefore: openingBefore, seconds: seconds, machine: m)
    }

    private mutating func update(pose: Grapple.Pose, openingBefore: Double, seconds: Double, machine: MachineColliders?) {
        let dt = min(max(seconds.isFinite ? seconds : 0, 0), 0.1)
        events = []; physicsEvents = []; pushedByTracks = false; blocked = false; justReleased = nil
        if let since = sinceFinish {
            advanceLiftOff(since + dt)
            return
        }
        let hold = Grapple.holdOpening
        let closing = openingBefore > hold + 1e-9 && pose.opening <= hold + 1e-9
        if pose.opening >= openingBefore || holding { closingOn = nil }
        if let held = heldIndex {
            if pose.opening > hold + 0.01 { release(held) }
        } else if closing {
            var before = pose
            before.opening = openingBefore
            if let i = closingOn ?? podInReach(before) {
                closingOn = nil
                grip(i, pose)
            } else {
                events.append(.missed)
                physicsEvents.append(.jawsClosed(onPod: nil))
            }
        }
        if let i = heldIndex { carry(i, pose, dt, machine) }
        for i in pods.indices where pods[i].state == .racked { settleInSlot(i, pose, dt) }

        simulate(dt, machine)
        if finished {
            sinceFinish = 0
            padPlaces = pods.map(\.position)
        }
    }

    /// The tines close on a pod: it is held, and moves into the jaws (centred, on the grapple's axis).
    private mutating func grip(_ i: Int, _ p: Grapple.Pose) {
        let up = p.axis * -1
        var offset = (pods[i].position - p.jaw).dot(up)
        offset = min(max(offset, Grapple.holdOffsets.lowerBound), Grapple.holdOffsets.upperBound)
        // Never lower than the ground: a tilted hold lifts the pod a little.
        if p.axis.y < -0.1 {
            let shape = PodShape(centre: p.jaw + up * offset, axis: up)
            let floor = Self.onPad(shape.centre) ? Self.padHeight : 0
            if shape.lowest < floor { offset = min(offset + (floor - shape.lowest) / -p.axis.y, Grapple.holdOffsets.upperBound) }
        }
        pods[i].holdOffset = offset
        pods[i].state = .held
        pods[i].seatFrom = pods[i].position
        pods[i].seatAxisFrom = pods[i].axis
        pods[i].seat = 0
        pods[i].velocity = .zero
        pods[i].support = nil
        pods[i].leanRateX = 0; pods[i].leanRateZ = 0
        events.append(.gripped)
        physicsEvents.append(.jawsClosed(onPod: i))
    }

    /// The held pod rides on the grapple's axis (moving into the jaws first); out of its slot by its length, it is clear.
    private mutating func carry(_ i: Int, _ p: Grapple.Pose, _ dt: Double, _ m: MachineColliders?) {
        let before = pods[i].position
        let up = p.axis * -1
        let goal = p.jaw + up * pods[i].holdOffset
        if let from = pods[i].seatFrom {
            pods[i].seat = min(pods[i].seat + dt / Self.seatTime, 1)
            let t = pods[i].seat, e = t * t * (3 - 2 * t)
            pods[i].position = from + (goal - from) * e
            let a0 = pods[i].seatAxisFrom ?? up
            pods[i].setAxis(a0 + (up - a0) * e)
            if t >= 1 { pods[i].seatFrom = nil; pods[i].seatAxisFrom = nil }
        } else {
            pods[i].position = goal
            pods[i].setAxis(up)
        }
        pods[i].velocity = dt > 0 ? (pods[i].position - before) * (1 / dt) : .zero
        if let m { pods[i].spin = Machine.wrap(pods[i].spin + m.jawSpinRate * dt); pods[i].spinRate = m.jawSpinRate }
        if let slot = pods[i].slot, Rail(seat: Rack.seat(slot), out: Rack.out).along(goal) >= Rail.clear {
            pods[i].slot = nil
            physicsEvents.append(.podLeftRack(pod: i))
        }
    }

    /// A racked pod is loose in its slot: it follows open tines that come over its front end (within the slot's play),
    /// and goes back to its seat otherwise.
    private mutating func settleInSlot(_ i: Int, _ p: Grapple.Pose, _ dt: Double) {
        guard let slot = pods[i].slot else { return }
        let seat = Rack.seat(slot), out = Rack.out
        var goalCentre = seat, goalAxis = out
        if let from = pods[i].seatFrom {
            // Let go while still in the slot: it slides back.
            pods[i].seat = min(pods[i].seat + dt / (2 * Self.seatTime), 1)
            let e = pods[i].seat * pods[i].seat * (3 - 2 * pods[i].seat)
            pods[i].position = from + (seat - from) * e
            let a0 = pods[i].seatAxisFrom ?? out
            pods[i].setAxis(a0 + (out - a0) * e)
            if pods[i].seat >= 1 { pods[i].seatFrom = nil; pods[i].seatAxisFrom = nil }
            return
        }
        let up = p.axis * -1
        let deep = (p.jaw - seat).dot(out * -1)
        if p.opening > Grapple.holdOpening + 1e-9, Self.angle(up, out) <= Self.slotCone + 0.1, deep > -0.9, deep < 0.5 {
            // The pod lines up with the grapple's axis, as far as the slot lets it.
            let horizontal = Point3(up.x, 0, up.z), l = max(horizontal.length, 1e-9)
            var yaw = atan2(horizontal.x / l, horizontal.z / l) - atan2(out.x, out.z)
            yaw = min(max(Machine.wrap(yaw), -Self.slotYaw), Self.slotYaw)
            let pitch = min(max(asin(min(max(up.y, -1), 1)), -Self.slotPitch), Self.slotPitch)
            goalAxis = Point3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
            // Its centre on the grapple's axis, at the seat's depth.
            let t = (seat - p.jaw).dot(out) / max(up.dot(out), 0.1)       // along the axis from the jaw point
            var c = p.jaw + up * t
            let d = c - seat
            // Only the pod the grapple is aimed at follows it.
            let aimedAcross = (Point3(d.x, 0, d.z) - out * Point3(d.x, 0, d.z).dot(out)).length
            guard abs(d.y) < 0.25, aimedAcross < 0.45 else { return settleInSlotHome(i, seat, out, dt) }
            let across = Point3(d.x, 0, d.z) - out * Point3(d.x, 0, d.z).dot(out)
            let al = across.length
            let acrossClamped = al > Self.slotPlay.across ? across * (Self.slotPlay.across / al) : across
            c = Point3(seat.x + acrossClamped.x, seat.y + min(max(d.y, -Self.slotPlay.up), Self.slotPlay.up), seat.z + acrossClamped.z)
            goalCentre = c
        }
        settleInSlotHome(i, goalCentre, goalAxis, dt)
    }

    /// A racked pod moves towards a pose at the slot's follow speed.
    private mutating func settleInSlotHome(_ i: Int, _ goalCentre: Point3, _ goalAxis: Point3, _ dt: Double) {
        let step = Self.slotFollow * dt
        let dc = goalCentre - pods[i].position, dl = dc.length
        pods[i].position = dl <= step ? goalCentre : pods[i].position + dc * (step / dl)
        let a = pods[i].axis, turn = Self.angle(a, goalAxis)
        pods[i].setAxis(turn <= step ? goalAxis : a + (goalAxis - a) * (step / turn))
        pods[i].velocity = .zero
    }

    /// Lets the held pod go: out of its slot with the jaws' velocity (capped); still in it, it slides back to its seat.
    private mutating func release(_ i: Int) {
        justReleased = i
        if pods[i].slot != nil {
            pods[i].state = .racked
            pods[i].seatFrom = pods[i].position
            pods[i].seatAxisFrom = pods[i].axis
            pods[i].seat = 0
            pods[i].velocity = .zero
            physicsEvents.append(.podReleased(pod: i, velocity: .zero))
            return
        }
        var v = pods[i].velocity
        let flat = (v.x * v.x + v.z * v.z).squareRoot()
        if flat > Physics.throwCap { v.x *= Physics.throwCap / flat; v.z *= Physics.throwCap / flat }
        v.y = min(max(v.y, -Physics.throwCapUp), Physics.throwCapUp)
        pods[i].velocity = v
        pods[i].state = .moving
        pods[i].seatFrom = nil; pods[i].seatAxisFrom = nil
        pods[i].thrown = true
        pods[i].still = 0
        pods[i].leanRateX = 0; pods[i].leanRateZ = 0
        pods[i].rightingDelay = Physics.rightingDelay
        physicsEvents.append(.podReleased(pod: i, velocity: v))
    }

    /// Home while a pod is held in its slot: it is let go there.
    public mutating func letGoInSlot() {
        if let i = heldIndex, pods[i].slot != nil { release(i) }
    }

    /// A pod pushed out of the way by hand (kept for callers; the tracks push through the physics now).
    public mutating func push(_ index: Int, to p: Point3) {
        guard pods.indices.contains(index), pods[index].atRest else { return }
        pods[index].position = Point3(p.x, pods[index].position.y, p.z)
    }

    private mutating func advanceLiftOff(_ t: Double) {
        let before = sinceFinish ?? 0
        sinceFinish = t
        for (stage, at) in [(SiteEvent.LiftStage.loading, Self.liftDelay), (.ignition, Self.loadingEnd), (.rising, Self.riseStart)]
        where before < at && t >= at {
            physicsEvents.append(.liftOff(stage))
        }
        liftStage = t >= Self.riseStart ? .rising : t >= Self.loadingEnd ? .ignition : t >= Self.liftDelay ? .loading : nil
        landerHeight = Self.landerHeight(rising: t - Self.riseStart)
        thrust = Self.thrust(since: t)
        for i in pods.indices where padPlaces.indices.contains(i) {
            // Each pod slides on the ground to the lander's side (an ease), leaning against its acceleration.
            let u = min(max((t - Self.liftDelay - Double(i) * Self.loadStagger) / Self.loadTime, 0), 1)
            let e = u * u * (3 - 2 * u)
            let a = padPlaces[i], b = Self.landerSide(i)
            pods[i].position = a + (b - a) * e + Point3(0, landerHeight, 0)
            let accel = (b - a).flat * ((u > 0 && u < 1 ? 6 - 12 * u : 0) / (Self.loadTime * Self.loadTime))
            pods[i].leanX = max(min(-0.05 * accel.x, 0.12), -0.12)
            pods[i].leanZ = max(min(-0.05 * accel.z, 0.12), -0.12)
            pods[i].velocity = .zero
        }
    }

    /// A falling pod never ends inside the lander's body: it is moved out to its side.
    static func outOfLander(_ p: Point3) -> Point3 {
        let d = p.flatDistance(to: lander), keep = landerBodyRadius + Pod.radius
        guard d < keep else { return p }
        let a = d > 1e-9 ? atan2(p.z - lander.z, p.x - lander.x) : 0
        return Point3(lander.x + keep * cos(a), p.y, lander.z + keep * sin(a))
    }

    /// The ground's height under a point: the ground, the pad or the top of a loose pod (for the drop line).
    public func groundHeight(under p: Point3, except index: Int? = nil) -> Double {
        var y = Self.onPad(p) ? Self.padHeight : 0
        for (i, other) in pods.enumerated() where i != index && other.isFree {
            if other.position.flatDistance(to: p) <= Pod.radius { y = max(y, other.position.y + Pod.height / 2) }
        }
        return y
    }

    // MARK: Physics

    /// The rack as loose pods meet it: the whole rack, and the racked pods' ends sticking out of it.
    private var rackBoxes: [MachineColliders.Box] {
        func box(_ b: Rack.Box) -> MachineColliders.Box {
            let cx = (b.min.x + b.max.x) / 2, cz = (b.min.z + b.max.z) / 2, halfZ = (b.max.z - b.min.z) / 2
            return MachineColliders.Box(x: cx, z: cz, angle: 0, alongMin: -halfZ, alongMax: halfZ, across: (b.max.x - b.min.x) / 2,
                                        bottom: b.min.y, top: b.max.y, before: (cx, cz, 0))
        }
        var list = [box(Rack.block)]
        for pod in pods where pod.state == .racked || (pod.state == .held && pod.slot != nil) {
            let c = pod.position
            list.append(box(Rack.Box(name: "end", min: Point3(c.x - Pod.radius, c.y - Pod.radius, Rack.front.z),
                                     max: Point3(c.x + Pod.radius, c.y + Pod.radius, Rack.front.z + Rack.sticksOut + 0.05))))
        }
        return list
    }

    /// The free pods over one frame, in `Physics.substeps` sub-steps.
    private mutating func simulate(_ dt: Double, _ machine: MachineColliders?) {
        guard dt > 0 else { return }
        let h = dt / Double(Physics.substeps)
        var tracksNow = Set<Int>(), grappleNow = Set<Int>(), podsNow = Set<Int>()
        if let machine { funnel(machine); centreWhileClosing(machine) }
        let rack = rackBoxes
        for _ in 0..<Physics.substeps {
            for i in pods.indices where pods[i].isFree { integrate(i, h) }
            podContacts(h, &podsNow)
            if let machine { machineContacts(machine, h, &tracksNow, &grappleNow) }
            for i in pods.indices where pods[i].isFree { staticContacts(i, h, rack) }
            // Lowest first, so a pod on another stands on where that one is after its own contact.
            for i in pods.indices.sorted(by: { pods[$0].position.y < pods[$1].position.y }) where pods[i].isFree {
                supportContact(i, h, machine, rack)
            }
        }
        for i in pods.indices {
            pods[i].touchingTracks = tracksNow.contains(i)
            pods[i].touchingGrapple = grappleNow.contains(i)
            pods[i].touchingPods = Set(pods.indices.filter { podsNow.contains(Self.pair(i, $0)) })
        }
        blocked = machine.map { squeezed($0) } ?? false
    }

    private static func pair(_ a: Int, _ b: Int) -> Int { min(a, b) * 16 + max(a, b) }

    /// Open tines coming down over an upright pod guide it to their axis: at their top the pod may be `funnelRadius` off
    /// the axis, at 5 cm above it no more than the tines' fit; it moves at most `funnelSlope` times the descent.
    private mutating func funnel(_ m: MachineColliders) {
        let p = m.pose, before = m.poseBefore
        guard p.opening > Grapple.holdOpening + 0.02, Self.angle(p.axis, Point3(0, -1, 0)) <= Self.downCone, p.axis.y < -0.1 else { return }
        let fit = max(Grapple.fit(p.opening) - 0.005, 0), wide = Physics.funnelRadius
        for i in pods.indices where pods[i].isFree && pods[i].support != nil && pods[i].tilt < 0.2 {
            let c = pods[i].position, top = c.y + Pod.height / 2
            let tips = p.jaw.y - top, tipsBefore = before.jaw.y - top
            let descent = tipsBefore - tips
            guard descent > 0, tips > -0.02, tips < Physics.funnelHeight + 0.05 else { continue }
            let onAxis = p.jaw + p.axis * ((top - p.jaw.y) / p.axis.y)
            let e = c.flatDistance(to: onAxis)
            guard e <= wide + 0.02 else { continue }
            let u = min(max((tips - 0.05) / (Physics.funnelHeight - 0.05), 0), 1)
            let most = fit + (wide - fit) * u
            guard e > most else { continue }
            let move = min(e - most, Physics.funnelSlope * descent + 0.001)
            let toward = (onAxis - c).flat * (1 / max(e, 1e-12))
            pods[i].position = c + toward * move
        }
    }

    /// Closing tines push a pod that is between them to their axis, and tip it into line with a tilted grapple: as the
    /// jaws close it moves so that it always still fits (on the ground it slides and tips on its edge, never into it).
    private mutating func centreWhileClosing(_ m: MachineColliders) {
        let p = m.pose
        var before = p
        before.opening = m.poseBefore.opening
        guard p.opening < before.opening, p.opening >= Grapple.holdOpening - 1e-9 else { return }
        let up = p.axis * -1
        if closingOn == nil { closingOn = podInReach(before) }
        for i in pods.indices where pods[i].isFree && i == closingOn {
            // How far the jaws have closed from fully open to the hold: the pod is in line with the tines by half way.
            let k = min(max((1 - p.opening) / (1 - Grapple.holdOpening) * 2, 0), 1)
            let a0 = pods[i].axis
            var axis = a0 + (up - a0) * k
            axis = axis * (1 / max(axis.length, 1e-12))
            // Its centre on the grapple's axis (at its own place along it), lifted so it stays on the ground.
            var c = pods[i].position
            let along = (c - p.jaw).dot(p.axis)
            let onAxis = p.jaw + p.axis * along
            let e = c.flatDistance(to: onAxis), most = max(Grapple.fit(p.opening) - 0.001, 0)
            if e > most { c = c + (onAxis - c).flat * ((e - most) / e) }
            let shape = PodShape(centre: c, axis: axis)
            let floor = Self.onPad(c) ? Self.padHeight : 0
            if shape.lowest < floor { c.y += floor - shape.lowest }
            pods[i].position = c
            pods[i].setAxis(axis)
            pods[i].leanRateX = 0; pods[i].leanRateZ = 0
            pods[i].rightingDelay = 0.1                                      // held in the tines: no spring back
        }
    }

    /// Closing jaws with a pod in their way that they cannot hold: the largest opening at which a tine touches it (the
    /// jaws stall there); nil when none is in the way.
    public func tineStop(_ p: Grapple.Pose) -> Double? {
        let near = pods.indices.filter { pods[$0].state != .held && pods[$0].position.distance(to: p.jaw) < 1.6 }
        guard !near.isEmpty else { return nil }
        func touches(_ opening: Double) -> Bool {
            var q = p
            q.opening = opening
            let tines = q.capsules.filter { if case .head = $0.part { return false }; return true }
            for i in near {
                let pod = pods[i], axis = pod.axis
                for c in tines where Shapes.capsuleInCylinder(a: c.a, b: c.b, radius: c.radius, centre: pod.position, axis: axis) != nil { return true }
            }
            return false
        }
        if touches(p.opening) { return p.opening }
        guard touches(0) else { return nil }
        var lo = 0.0, hi = p.opening
        for _ in 0..<14 { let mid = (lo + hi) / 2; if touches(mid) { lo = mid } else { hi = mid } }
        return hi
    }

    /// The deepest any shape of the machine (boom, arm, the grapple's head, tines and links, and a held pod) is in a pod
    /// it does not hold (m).
    public func overlap(_ m: MachineColliders) -> Double {
        var worst = 0.0
        let held = heldIndex.map { pods[$0].shape }
        for (i, pod) in pods.enumerated() where pod.state != .held && i != justReleased {
            let axis = pod.axis
            for c in m.capsules {
                if let hit = Shapes.capsuleInCylinder(a: c.a, b: c.b, radius: c.radius, centre: pod.position, axis: axis) { worst = max(worst, hit.depth) }
            }
            if let held, held.centre.distance(to: pod.position) < 2 * 0.5 {
                for q in held.samples {
                    let s = Shapes.cylinderDistance(q, centre: pod.position, axis: axis, radius: Pod.radius, halfHeight: Pod.height / 2)
                    if s.distance < 0 { worst = max(worst, -s.distance) }
                }
            }
            _ = i
        }
        return worst
    }

    /// Gravity (exact for a constant pull), the speed and height caps, the lean and spin.
    private mutating func integrate(_ i: Int, _ h: Double) {
        let g = Self.gravity
        var p = pods[i]
        p.position = p.position + p.velocity * h - Point3(0, g * h * h / 2, 0)
        p.velocity.y -= g * h
        let speed = p.velocity.length
        if speed > Physics.speedCap { p.velocity = p.velocity * (Physics.speedCap / speed) }
        let top = Physics.ceiling - Pod.height / 2
        if p.position.y > top { p.position.y = top; p.velocity.y = min(p.velocity.y, 0) }
        if !p.position.isFinite || !p.velocity.isFinite { p.position = pods[i].position.isFinite ? pods[i].position : Self.starts[i]; p.velocity = .zero }
        // The lean: a damped spring back to upright (also in the air: a released tilted pod rights itself); a large
        // lean (from a tilted hold) is damped harder, so it rights itself without swinging over.
        let w = 2 * Double.pi * Physics.wobbleHz
        let z = p.tilt > Physics.maxLean ? Physics.rightingDamping : Physics.wobbleDamping
        if p.rightingDelay > 0 {
            p.rightingDelay = max(p.rightingDelay - h, 0)
        } else {
            p.leanRateX += (-w * w * p.leanX - 2 * z * w * p.leanRateX) * h
            p.leanRateZ += (-w * w * p.leanZ - 2 * z * w * p.leanRateZ) * h
        }
        if p.support != nil {
            let spin = abs(p.spinRate)
            p.spinRate = spin <= Physics.spinFriction * h ? 0 : p.spinRate - (p.spinRate > 0 ? 1 : -1) * Physics.spinFriction * h
        }
        p.leanX += p.leanRateX * h; p.leanZ += p.leanRateZ * h
        p.spin = Machine.wrap(p.spin + p.spinRate * h)
        pods[i] = p
    }

    /// A change of a pod's velocity by a contact: its top leans the other way.
    private mutating func kick(_ i: Int, _ dv: Point3) {
        pods[i].leanRateX -= Physics.leanPerSpeed * dv.x
        pods[i].leanRateZ -= Physics.leanPerSpeed * dv.z
    }

    /// Pod against pod. Two loose pods side to side: pushed apart, the momentum along the line between them shared
    /// (equal masses). A held pod (as itself, tilted or not) pushes a loose pod out and does not give. One loose pod
    /// above another is a support (`supportContact`).
    private mutating func podContacts(_ h: Double, _ touching: inout Set<Int>) {
        let r2 = 2 * Pod.radius, half = Pod.height / 2, tol = Physics.stepTolerance
        for i in pods.indices where pods[i].isFree {
            for j in pods.indices where j > i && pods[j].isFree {
                let a = pods[i].position, b = pods[j].position
                let d = a.flatDistance(to: b)
                guard d < r2 else { continue }
                if a.y - half >= b.y + half - tol || b.y - half >= a.y + half - tol { continue }
                let n = d > 1e-9 ? (b - a).flat * (1 / d) : Point3(1, 0, 0)
                pods[i].position = a - n * ((r2 - d) / 2)
                pods[j].position = b + n * ((r2 - d) / 2)
                let vn = (pods[j].velocity - pods[i].velocity).dot(n)
                if vn < 0 {
                    let impulse = -(1 + Physics.restitution) * vn / 2
                    let dvi = n * -impulse, dvj = n * impulse
                    pods[i].velocity = pods[i].velocity + dvi; pods[j].velocity = pods[j].velocity + dvj
                    kick(i, dvi); kick(j, dvj)
                    if !pods[i].touchingPods.contains(j), !touching.contains(Self.pair(i, j)), -vn >= Physics.eventSpeed {
                        physicsEvents.append(.podsCollided(pod: i, other: j, at: a + n * Pod.radius, speed: -vn))
                    }
                }
                touching.insert(Self.pair(i, j))
            }
        }
        guard let k = heldIndex else { return }
        let held = pods[k].shape, vk = pods[k].velocity
        for i in pods.indices where pods[i].isFree && pods[i].position.distance(to: held.centre) < 1.0 {
            var deepest: (depth: Double, normal: Point3)?
            for q in held.samples {
                let s = Shapes.cylinderDistance(q, centre: pods[i].position, axis: pods[i].axis, radius: Pod.radius, halfHeight: half)
                if s.distance < 0, deepest == nil || -s.distance > deepest!.depth { deepest = (-s.distance, s.normal) }
            }
            guard var hit = deepest else { continue }
            var push = hit.normal * -1
            if pods[i].support != nil, push.y < 0 {
                let side = push.flat, l = side.length
                guard l > 0.3 else { continue }
                push = side * (1 / l); hit.depth /= l
            }
            pods[i].position = pods[i].position + push * hit.depth
            let vrel = (pods[i].velocity - vk).dot(push)
            if vrel < 0 { let dv = push * (-(1 + Physics.restitution) * vrel); pods[i].velocity = pods[i].velocity + dv; kick(i, dv) }
            if !pods[i].touchingPods.contains(k), !touching.contains(Self.pair(i, k)), vrel < -Physics.eventSpeed {
                physicsEvents.append(.podsCollided(pod: i, other: k, at: pods[i].position + push * -Pod.radius, speed: -vrel))
            }
            touching.insert(Self.pair(i, k))
        }
    }

    /// The machine against the loose pods: the tracks and the house (both "tracks" in the events) push them out (and
    /// flick them: the tracks' own speed, with the bounce); the boom, the arm, the grapple's head, tines and links knock
    /// them. A pod pressed down onto what it stands on gives way only sideways; if it cannot, the shape stays in it and
    /// the site stops the machine (`blocked`).
    private mutating func machineContacts(_ m: MachineColliders, _ h: Double, _ tracksNow: inout Set<Int>, _ grappleNow: inout Set<Int>) {
        let e = Physics.restitution, half = Pod.height / 2, tol = Physics.stepTolerance
        for i in pods.indices where pods[i].isFree {
            for (box, isTracks) in [(m.tracks, true), (m.house, false)] {
                let p = pods[i].position
                guard p.y - half < box.top - tol, p.y + half > box.bottom, let hit = Shapes.circleInBox(p, Pod.radius, box) else { continue }
                pods[i].position = p + hit.normal * hit.depth
                let vb = box.velocity(at: hit.contact, m.seconds)
                let vrel = (pods[i].velocity - vb).dot(hit.normal)
                if vrel < 0 {
                    let dv = hit.normal * (-(1 + e) * vrel)
                    pods[i].velocity = pods[i].velocity + dv
                    kick(i, dv)
                }
                if !pods[i].touchingTracks, !tracksNow.contains(i), vrel < -Physics.eventSpeed {
                    physicsEvents.append(.podHitByTracks(pod: i, at: hit.contact, speed: -vrel))
                }
                tracksNow.insert(i)
                if isTracks { pushedByTracks = true }
            }
            for cap in m.capsules {
                let p = pods[i].position
                // The grapple meets a pod as it is drawn (tilted while it rights itself), so no tine is ever seen in it.
                guard let hit = Shapes.capsuleInCylinder(a: cap.a, b: cap.b, radius: cap.radius, centre: p, axis: pods[i].axis) else { continue }
                var push = hit.normal * -1, depth = hit.depth
                if pods[i].support != nil, push.y < 0 {
                    // Pressed down onto what it stands on: only the sideways part can move it.
                    let side = push.flat, l = side.length
                    guard l > 0.3 else { continue }
                    push = side * (1 / l); depth /= l
                }
                pods[i].position = p + push * depth
                let vc = cap.va + (cap.vb - cap.va) * hit.t
                let vrel = (pods[i].velocity - vc).dot(push)
                if vrel < 0 {
                    // No lean kick from the grapple: the pod's tilted shape is what the tines meet, and a kick would rock
                    // it back into them.
                    let dv = push * (-(1 + e) * vrel)
                    pods[i].velocity = pods[i].velocity + dv
                }
                if !pods[i].touchingGrapple, !grappleNow.contains(i), vrel < -Physics.eventSpeed {
                    physicsEvents.append(.podHitByGrapple(pod: i, at: cap.a + (cap.b - cap.a) * hit.t, speed: -vrel))
                }
                grappleNow.insert(i)
            }
        }
    }

    /// The lander's body, the rock, the rack and the site's edge: the pod is put back outside and its speed into them
    /// bounces.
    private mutating func staticContacts(_ i: Int, _ h: Double, _ rack: [MachineColliders.Box]) {
        let e = Physics.restitution, half = Pod.height / 2, tol = Physics.stepTolerance
        for (centre, radius, top) in [(Self.lander, Self.landerBodyRadius, Physics.landerTop), (Self.rock, Self.rockRadius, Self.rockHeight)] {
            let p = pods[i].position
            let d = p.flatDistance(to: centre), keep = radius + Pod.radius
            guard d < keep, p.y - half < top - tol else { continue }
            let n = d > 1e-9 ? (p - centre).flat * (1 / d) : Point3(1, 0, 0)
            pods[i].position = Point3(centre.x + n.x * keep, p.y, centre.z + n.z * keep)
            let vn = pods[i].velocity.dot(n)
            if vn < 0 { let dv = n * (-(1 + e) * vn); pods[i].velocity = pods[i].velocity + dv; kick(i, dv) }
        }
        for box in rack {
            let p = pods[i].position
            guard p.y - half < box.top - tol, p.y + half > box.bottom, let hit = Shapes.circleInBox(p, Pod.radius, box) else { continue }
            pods[i].position = p + hit.normal * hit.depth
            let vn = pods[i].velocity.dot(hit.normal)
            if vn < 0 { let dv = hit.normal * (-(1 + e) * vn); pods[i].velocity = pods[i].velocity + dv; kick(i, dv) }
        }
        let p = pods[i].position, edge = MachineLimits().siteRadius - Pod.radius
        let d = (p.x * p.x + p.z * p.z).squareRoot()
        if d > edge {
            let n = Point3(p.x / d, 0, p.z / d)
            pods[i].position = Point3(n.x * edge, p.y, n.z * edge)
            let vn = pods[i].velocity.dot(n)
            if vn > 0 { pods[i].velocity = pods[i].velocity - n * ((1 + e) * vn) }
        }
    }

    /// What a pod would stand on: the highest surface under it that is not above its bottom (by more than the step
    /// tolerance). Ground and pad and a pod's top near its axis hold it; the tops of the lander, the rock, the rack, the
    /// machine and a pod's top off centre do not (it slides off outwards).
    private func surface(under i: Int, _ machine: MachineColliders?, _ rack: [MachineColliders.Box]) -> (top: Double, kind: SiteEvent.Surface, stable: Bool, outward: Point3, velocity: Point3) {
        let p = pods[i].position, bottom = p.y - Pod.height / 2 + pods[i].sink, tol = Physics.stepTolerance
        let onPad = Self.onPad(p)
        var best = (top: onPad ? Self.padHeight : 0, kind: onPad ? SiteEvent.Surface.pad : .ground, stable: true, outward: Point3.zero, velocity: Point3.zero)
        for (j, other) in pods.enumerated() where j != i && other.isFree {
            let d = p.flatDistance(to: other.position), top = other.position.y + Pod.height / 2
            guard d < 2 * Pod.radius, top <= bottom + tol, top > best.top else { continue }
            let out = d > 1e-9 ? (p - other.position).flat * (1 / d) : Point3(1, 0, 0)
            best = (top, .pod, d < Physics.stackStable, out, other.velocity)
        }
        for (centre, radius, top, kind) in [(Self.lander, Self.landerBodyRadius, Physics.landerTop, SiteEvent.Surface.lander),
                                            (Self.rock, Self.rockRadius, Self.rockHeight, .rock)] {
            let d = p.flatDistance(to: centre)
            guard d < radius + Pod.radius, top <= bottom + tol, top > best.top else { continue }
            best = (top, kind, false, d > 1e-9 ? (p - centre).flat * (1 / d) : Point3(1, 0, 0), .zero)
        }
        var boxes = rack.map { ($0, SiteEvent.Surface.rack) }
        if let machine { boxes += [(machine.tracks, .machine), (machine.house, .machine)] }
        for (box, kind) in boxes {
            guard box.top <= bottom + tol, box.top > best.top, let hit = Shapes.circleInBox(p, Pod.radius, box) else { continue }
            best = (box.top, kind, false, hit.normal, .zero)
        }
        if !best.stable { best.top -= pods[i].sink }
        return best
    }

    /// Standing, landing and bouncing on the surface under it; friction or sliding off; coming to rest.
    private mutating func supportContact(_ i: Int, _ h: Double, _ machine: MachineColliders?, _ rack: [MachineColliders.Box]) {
        let g = Self.gravity, e = Physics.restitution, half = Pod.height / 2
        let s = surface(under: i, machine, rack)
        var p = pods[i]
        let bottom = p.position.y - half
        guard bottom <= s.top + 1e-9 else {
            p.support = nil; p.still = 0
            if p.atRest { p.state = .moving }
            pods[i] = p
            return
        }
        let wasInAir = p.support == nil
        let depth = s.top - bottom
        p.position.y = s.top + half
        var vy = p.velocity.y - s.velocity.y
        if vy < 0 {
            // The speed when it touched (it went `depth` too far in this sub-step); the energy is kept.
            let impact = max(vy * vy - 2 * g * depth, 0).squareRoot()
            let at = Point3(p.position.x, s.top, p.position.z)
            if wasInAir, impact >= Physics.eventSpeed { physicsEvents.append(.podLanded(pod: i, at: at, speed: impact, on: s.kind)) }
            vy = impact >= Physics.bounceBelow ? e * impact : 0
            if vy >= Physics.eventSpeed { physicsEvents.append(.podBounced(pod: i, at: at, speed: vy)) }
            // The impact's friction takes some of the slide; a straight drop still rocks it a little.
            if s.stable {
                let rel = (p.velocity - s.velocity).flat, l = rel.length
                let cut = min(Physics.friction * (1 + e) * impact, l)
                if l > 1e-12 {
                    let dv = rel * (-cut / l)
                    p.velocity = p.velocity + dv
                    p.leanRateX -= Physics.leanPerSpeed * dv.x; p.leanRateZ -= Physics.leanPerSpeed * dv.z
                }
            }
            let angle = p.spin + Double(i) * 2.1
            p.leanRateX += Physics.impactRock * impact * cos(angle); p.leanRateZ += Physics.impactRock * impact * sin(angle)
            p.velocity.y = s.velocity.y + vy
        }
        p.support = vy > 0 ? nil : s.kind
        if s.stable {
            let rel = (p.velocity - s.velocity).flat, l = rel.length, cut = Physics.friction * g * h
            let dv = l <= cut ? rel * -1 : rel * (-cut / l)
            p.velocity = p.velocity + dv
            if p.support != nil { p.leanRateX -= Physics.leanPerSpeed * dv.x; p.leanRateZ -= Physics.leanPerSpeed * dv.z }
            p.sink = 0
        } else if p.sink < Physics.slideSink {
            // Sliding off: the speed it gains outwards is paid for by sinking a little (it tips over the edge).
            let before = p.velocity.flat.dot(p.velocity.flat)
            p.velocity = p.velocity + s.outward * (Physics.slideOff * g * h)
            let gain = max((p.velocity.flat.dot(p.velocity.flat) - before) / 2 / g, 0)
            p.sink += gain; p.position.y -= gain
            p.leanRateX += s.outward.x * 3 * h; p.leanRateZ += s.outward.z * 3 * h
        }
        // At rest: slow, upright, on something that holds it, for a while.
        let slow = p.velocity.length < Physics.restSpeed && (p.velocity - s.velocity).length < Physics.restSpeed
        p.still = s.stable && p.support != nil && slow && p.tilt < Physics.restLean ? p.still + h : 0
        if p.atRest, p.still == 0, !slow || p.support == nil { p.state = .moving }
        pods[i] = p
        if pods[i].state == .moving, pods[i].still >= Physics.restTime { cameToRest(i) }
    }

    private mutating func cameToRest(_ i: Int) {
        let onPad = Self.onPad(pods[i].position)
        pods[i].velocity = .zero
        pods[i].state = onPad ? .loaded : .ground
        physicsEvents.append(.podAtRest(pod: i, at: pods[i].position, onPad: onPad))
        if onPad, !pods[i].restedOnPad { events.append(.loaded(loaded)) }
        else if !onPad, pods[i].thrown || pods[i].restedOnPad { events.append(.droppedOffPad) }
        pods[i].restedOnPad = onPad
        pods[i].thrown = false
    }

    /// Whether a loose pod is caught in the machine's tracks or house (not standing on them).
    private func squeezed(_ machine: MachineColliders) -> Bool {
        let half = Pod.height / 2, tol = Physics.stepTolerance, allowed = 0.03
        for pod in pods where pod.isFree {
            let p = pod.position
            for box in [machine.tracks, machine.house] where p.y - half < box.top - tol && p.y + half > box.bottom {
                if let hit = Shapes.circleInBox(p, Pod.radius, box), hit.depth > allowed { return true }
            }
        }
        return false
    }
}

/// A short message in the window (about 1.5 s, one at a time).
public struct Toast: Equatable, Sendable {
    public static let lifetime = 1.5
    public var text: String
    public var age = 0.0
}

/// The machine and the task together: what the window drives.
public struct Site: Sendable {
    public var machine = Machine()
    public private(set) var task = CargoTask()
    /// The task's clock: it starts at the first input or command and stops when the third pod comes to rest on the pad.
    public private(set) var clock = 0.0
    public private(set) var clockStarted = false
    public private(set) var toast: Toast?
    /// A limit word stays on its panel a little after the limit last stopped a motion, so it does not flicker.
    public static let limitHold = 0.3
    private var recentLimits: [Hand: (word: String, age: Double)] = [:]

    /// What happened in the last step, for the scene's effects (`SiteEvent`); the next step clears it.
    public private(set) var events: [SiteEvent] = []
    /// The machine's weight as the scene draws it (visual only: tilt, bounce, the tracks' speeds).
    public private(set) var visual = MachineVisual()
    private var lastMotion = MachineMotion()
    private var lastLimits: [String] = []
    private var lastTracks = (left: 0.0, right: 0.0)
    private var pushing = false

    public init() { machine.obstacles = CargoTask.obstacles }

    public mutating func step(arm: ArmInput, drive: DriveInput, seconds: Double) {
        let dt = min(max(seconds.isFinite ? seconds : 0, 0), 0.1)
        events = []
        if !arm.clamped.isZero || !drive.clamped.isZero { clockStarted = true }
        machine.obstacles = CargoTask.obstacles
        machine.carrying = task.holding
        machine.held = task.heldLoad
        // Closing jaws stop where the tines touch a pod: on one they can hold at the hold opening; on one they cannot
        // (it is not in its window), where they touch it (they stall: "Pod in the way").
        var stall: Double?
        if !task.holding, let goal = machine.openingGoal, goal < machine.state.opening {
            if task.closingOn != nil || task.podInReach(machine.pose) != nil { machine.gripStop = Grapple.holdOpening } else { stall = task.tineStop(machine.pose); machine.gripStop = stall }
        } else {
            machine.gripStop = nil
        }
        machine.trackDrag = pushing ? Physics.pushDrag : 0
        let saved = machine, savedTask = task
        let before = machine.state.opening
        let overlapBefore = task.overlap(MachineColliders(before: saved, after: saved, seconds: dt))
        machine.step(arm: arm, drive: drive, seconds: dt)
        let shapes = MachineColliders(before: saved, after: machine, seconds: dt)
        task.update(openingBefore: before, seconds: dt, machine: shapes)
        // Blocked: a pod caught by the tracks or the house, or a shape of the machine deeper in a pod than allowed and
        // deeper than before the step (a machine that is in one can always move out).
        let overlapAfter = task.overlap(shapes)
        if task.blocked || (overlapAfter > Physics.overlapAllowed && overlapAfter > overlapBefore + 1e-6) {
            // A shape of the machine would be in a pod that cannot give way (pressed onto the ground, in the rack, caught
            // against something): the machine stays where it was, its motions stopped, and the pods move on without it.
            machine = saved
            machine.halt("pod", arm: !arm.clamped.isZero || machine.homing != nil, drive: !drive.clamped.isZero)
            if machine.state.opening != before { machine.holdJaws(at: before) }
            task = savedTask
            task.update(openingBefore: machine.state.opening, seconds: dt, machine: MachineColliders(before: machine, after: machine, seconds: dt))
        }
        if task.events.contains(.gripped) { machine.holdJaws(at: Grapple.holdOpening) }
        if let stall, machine.openingGoal == nil, abs(machine.state.opening - stall) < 1e-9 { machine.notice("pod", arm: true) }
        pushing = task.pushedByTracks
        if clockStarted, task.sinceFinish == nil || task.sinceFinish == 0 { clock += dt }
        if var t = toast { t.age += dt; toast = t.age < Toast.lifetime ? t : nil }
        for event in task.events {
            switch event {
            case .gripped: toast = Toast(text: "Gripped")
            case .missed: toast = Toast(text: "Nothing in reach")
            case .droppedOffPad: toast = Toast(text: "Dropped beside the pad")
            case .loaded(let n): toast = Toast(text: "Loaded \(n) / \(task.pods.count)")
            }
        }
        for hand in Hand.allCases {
            let names = hand == .arm ? machine.state.armLimits : machine.state.driveLimits
            if let word = LimitWords.first(names) { recentLimits[hand] = (word, 0) }
            else if let r = recentLimits[hand] { recentLimits[hand] = r.age + dt < Self.limitHold ? (r.word, r.age + dt) : nil }
        }
        let released = task.physicsEvents.contains { if case .podReleased = $0 { return true }; return false }
        visual.update(machine: machine, before: lastMotion, gripped: task.events.contains(.gripped), released: released,
                      holding: task.holding, seconds: dt)
        collectEvents(dt)
    }

    /// The step's events: the task's, then the machine's (a hard stop, new limits, the tracks' speeds).
    private mutating func collectEvents(_ dt: Double) {
        events = task.physicsEvents
        let m = machine.motion, l = machine.limits, was = lastMotion
        if machine.homing == nil, dt > 0 {
            let reach = Machine.jaw(machine.state, machine.geometry).r
            let tracks = abs(was.forward) - abs(m.forward) - l.trackBrake * dt
            let cab = (abs(was.swing) - abs(m.swing) - l.swingAccel * dt) * reach
            let point = (was.out * was.out + was.up * was.up).squareRoot() - (m.out * m.out + m.up * m.up).squareRoot() - l.pointBrake * dt
            let lost = max(tracks, cab, point)
            if lost >= Self.hardStop { events.append(.stoppedHard(speed: lost)) }
        }
        for limit in machine.state.limits where !lastLimits.contains(limit) { events.append(.limitHit(limit)) }
        let now = (left: visual.leftTrack, right: visual.rightTrack)
        let started = (now.left != 0 || now.right != 0) != (lastTracks.left != 0 || lastTracks.right != 0)
        if started || abs(now.left - lastTracks.left) >= Self.trackStep || abs(now.right - lastTracks.right) >= Self.trackStep {
            events.append(.tracks(left: now.left, right: now.right))
            lastTracks = now
        }
        lastMotion = m
        lastLimits = machine.state.limits
    }

    /// A hard stop: the machine lost at least this much speed (m/s) in one step beyond its normal braking.
    public static let hardStop = 0.5
    /// A tracks event when either track's speed moved this much (m/s) since the last one.
    public static let trackStep = 0.25

    /// Another task's state: for tests and the window's pictures.
    public mutating func replaceTask(_ task: CargoTask) { self.task = task }

    public mutating func run(_ command: ExcavatorCommand) {
        if command == .home, task.finished {
            // After the task (also during the lift-off): everything back to the start.
            task.reset(); machine.restart(); clock = 0; clockStarted = false; toast = nil; recentLimits = [:]
            lastMotion = MachineMotion(); lastLimits = []; pushing = false; events = []
            return
        }
        if command == .grip || command == .release { clockStarted = true }
        // Grip while holding does nothing (the tines are already on the pod).
        if command == .grip, task.holding { return }
        if command == .grip, !task.holding, !machine.state.stopped, machine.state.opening < CargoTask.closedBelow {
            // Grip on closed jaws without a pod opens them: they cannot close round a pod they did not straddle.
            machine.run(.release)
            return
        }
        if command == .home, task.heldInSlot { task.letGoInSlot() }
        machine.run(command)
    }

    /// Commands that cannot run now, by the app's own names (the recipe's `appCommands`): Grip while a pod is held (on
    /// closed jaws without a pod it opens them), Release while the grapple is fully open, and both while the machine is
    /// stopped (they do nothing until Home).
    public var unavailable: [String] {
        if machine.state.stopped { return ["grip", "release"] }
        var list: [String] = []
        if task.holding { list.append("grip") }
        if machine.state.opening >= machine.limits.opening.upperBound - 1e-9 { list.append("release") }
        return list
    }

    /// The mode the device's screen can follow: `carrying` while a pod is held, else `empty`.
    public var context: String { task.holding ? "carrying" : "empty" }

    /// The machine block on the device: "Driving · 0.8 m/s" while the tracks move, "Turning" while they turn on the spot,
    /// else the jaw point, "Out 4.1 m · up 0.7 m".
    public var machineTitle: String {
        if machine.state.tracksMoving {
            // In steps of 0.5 m/s, so the device's block stays still while the speed only creeps.
            let speed = (machine.state.groundSpeed * 2).rounded() / 2
            return machine.state.groundSpeed < 0.05 ? "Turning" : "Driving · " + String(format: "%.1f", max(speed, 0.5)) + " m/s"
        }
        let jaw = Machine.jaw(machine.state, machine.geometry)
        return "Out " + String(format: "%.1f", jaw.r) + " m · up " + String(format: "%.1f", abs(jaw.h) < 0.05 ? 0 : jaw.h) + " m"
    }

    // MARK: What the window shows

    /// The pod that Grip would hold now (it glows), if any.
    public var podInReach: Int? { task.podInReach(machine.pose) }

    /// A pod is held and hangs over the pad.
    public var overPad: Bool {
        guard let i = task.heldIndex else { return false }
        return CargoTask.onPad(task.pods[i].position)
    }

    /// The drop line: from the jaws (or the held pod's bottom) straight down to what is under it; amber when it points at
    /// a pod (nothing held) or at the pad (holding).
    public var dropLine: (top: Point3, bottom: Double, amber: Bool) {
        let g = machine.grapplePoint
        if let i = task.heldIndex {
            let p = task.pods[i].position
            return (Point3(p.x, p.y - Pod.height / 2, p.z), task.groundHeight(under: p, except: i), overPad)
        }
        let overPod = task.pods.contains { $0.atRest && $0.position.flatDistance(to: g) <= CargoTask.gripRadius }
        return (g, task.groundHeight(under: g), overPod && !task.finished)
    }

    /// The hint line under the top row, following the task's state; nil when the task is done or the machine is stopped.
    public func hint(grip: String, release: String) -> String? {
        if task.finished || machine.state.stopped { return nil }
        if task.holding {
            if task.heldInSlot { return "Pull it straight out" }
            return overPad ? "Over the pad: press Release (\(release))" : "Carry it over the pad"
        }
        if podInReach != nil { return "In reach: press Grip (\(grip))" }
        // Only the grapple's angle is missing for a pod: say which way.
        let pose = machine.pose
        var straight = machine.state
        straight.side = 0
        let level = Machine.pose(straight, machine.geometry)
        for pod in task.pods where CargoTask.check(pod, pose) == .angle {
            // The side tilt alone is in the way when the grapple without it would be close enough to the pod's axis.
            let needed = pod.state == .racked ? Rack.out * -1 : Point3(0, -1, 0)
            let cone = pod.state == .racked ? CargoTask.slotCone : CargoTask.downCone
            if machine.state.side != 0, CargoTask.angle(level.axis, needed) <= cone { return "Straighten the grapple to grip it" }
            return pod.state == .racked ? "Tilt the grapple level to reach into the rack" : "Point the grapple down to grip it"
        }
        // Near the rack with a pod in it and the grapple not level.
        let phi = Machine.jaw(machine.state, machine.geometry).phi
        if task.pods.contains(where: { $0.state == .racked }), pose.jaw.flatDistance(to: Rack.front) < 2.5, abs(phi) > CargoTask.slotCone {
            return "Tilt the grapple level to reach into the rack"
        }
        return "Drive near a pod and lower the grapple onto it"
    }

    /// Why a hand's motion stops now, in a few words ("Full reach"), or nil.
    public func limitWord(_ hand: Hand) -> String? { recentLimits[hand]?.word }

    /// The finish line under the banner: "3 pods in 1:42".
    public var finishTime: String { "\(task.pods.count) pods in " + Self.clockText(clock) }

    public static func clockText(_ seconds: Double) -> String {
        let s = Int(max(seconds, 0).rounded(.down))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// Where the camera frames the finish: the lander, risen (nil before the task is done).
    public var finale: Point3? {
        guard task.finished else { return nil }
        return Point3(CargoTask.lander.x, task.landerHeight, CargoTask.lander.z)
    }
}

/// The few words a panel shows when a limit stops a motion.
public enum LimitWords {
    /// In the order they are shown when several stop motions at once.
    static let words: [(String, String)] = [("lander", "Lander in the way"), ("rock", "Rock in the way"), ("site", "Site edge"),
                                            ("ground", "Ground"), ("armTip", "Ground"), ("reach", "Full reach"),
                                            ("house", "Too close"), ("arm", "Too close"), ("boom", "Boom limit"), ("turn", "Rotation limit"),
                                            ("pod", "Pod in the way"), ("rack", "Rack in the way"), ("side", "Side tilt limit"),
                                            ("loadGround", "Load on the ground"), ("loadLander", "Load against the lander"),
                                            ("loadRock", "Load against the rock"), ("loadRack", "Load against the rack"),
                                            ("loadMachine", "Load against the machine")]

    public static func word(_ limit: String) -> String? { words.first { $0.0 == limit }?.1 }

    /// The word for the first of these limits that has one (the tilt joint's own limit has none: the position wins).
    public static func first(_ limits: [String]) -> String? {
        words.first { limits.contains($0.0) }?.1
    }
}

/// One row of a hand panel: the gesture, what it does (both ways in one text, naming its object once), and the two keys
/// (CONTROLS.md, "Window").
public struct HandRow: Equatable, Sendable {
    public var gesture: String
    /// "Grapple out / in", or "Not used".
    public var text: String
    /// The keys' axis and the sign of the first way's key; nil when the row is not used.
    public var axis: HandAxis?
    public var firstSign: Double
    public var used: Bool { axis != nil }

    public var keys: [UInt16] {
        guard let axis else { return [] }
        return [KeyboardHands.code(axis, sign: firstSign), KeyboardHands.code(axis, sign: -firstSign)].compactMap { $0 }
    }
}

/// The texts of a hand panel.
public enum HandLabels {
    public static func title(_ hand: Hand) -> String { hand == .arm ? "Arm" : "Drive" }

    public static func rows(_ hand: Hand) -> [HandRow] {
        switch hand {
        case .drive:
            return [HandRow(gesture: "Push or tilt", text: "Drive forward / back", axis: .drive, firstSign: 1),
                    HandRow(gesture: "Sideways", text: "Steer left / right", axis: .steer, firstSign: -1),
                    HandRow(gesture: "Twist", text: "Turn cab left / right", axis: .turnCab, firstSign: 1),
                    HandRow(gesture: "Lift / press", text: "Not used", axis: nil, firstSign: 1)]
        case .arm:
            return [HandRow(gesture: "Push / pull", text: "Grapple out / in", axis: .out, firstSign: 1),
                    HandRow(gesture: "Lift / press", text: "Grapple up / down", axis: .up, firstSign: 1),
                    HandRow(gesture: "Tilt", text: "Tilt grapple in / out", axis: .tilt, firstSign: 1),
                    HandRow(gesture: "Twist", text: "Rotate grapple left / right", axis: .rotate, firstSign: -1),
                    HandRow(gesture: "Tilt sideways", text: "Jaws left / right", axis: .side, firstSign: -1)]
        }
    }
}
