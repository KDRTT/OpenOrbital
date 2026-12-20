import Foundation

/// A point in the world. The frame is SceneKit's: x right, y up, z towards the camera at the start (the machine starts
/// facing −z). Metres.
public struct Point3: Equatable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }

    /// The distance on the ground (y left out).
    public func flatDistance(to p: Point3) -> Double { ((x - p.x) * (x - p.x) + (z - p.z) * (z - p.z)).squareRoot() }
    public func distance(to p: Point3) -> Double { (flatDistance(to: p) * flatDistance(to: p) + (y - p.y) * (y - p.y)).squareRoot() }
}

/// The machine's sizes, in metres. Made up, roughly a small excavator.
public struct MachineGeometry: Sendable {
    /// The boom's pivot: above the ground and ahead of the swing axis.
    public var boomPivotHeight = 1.4
    public var boomPivotForward = 0.5
    public var boom = 3.2
    public var arm = 2.4
    /// From the arm's tip to the point between the grapple's jaw tips.
    public var grapple = 0.9
    /// Between the two tracks' middles.
    public var trackGauge = 2.0
    public init() {}
}

/// A thing the machine may not enter: the lander and the big rock. A circle on the ground that the tracks' centre keeps
/// out of, and an upright cylinder the grapple's point (and a held pod) keeps out of.
public struct Obstacle: Equatable, Sendable {
    /// The limit's name when it stops a motion (`lander`, `rock`).
    public var name: String
    public var x, z: Double
    /// The grapple's point keeps this far from the axis, below `top`.
    public var radius: Double
    public var top: Double
    /// The tracks' centre keeps this far from the axis.
    public var trackRadius: Double

    public init(name: String, x: Double, z: Double, radius: Double, top: Double, trackRadius: Double) {
        self.name = name; self.x = x; self.z = z; self.radius = radius; self.top = top; self.trackRadius = trackRadius
    }
}

/// The joints' ranges and the machine's speeds at full deflection.
public struct MachineLimits: Sendable {
    static func deg(_ d: Double) -> Double { d * .pi / 180 }
    /// The boom above horizontal.
    public var boom = deg(-25)...deg(75)
    /// How far the arm is folded in from the boom's line: small is out, large is in.
    public var arm = deg(25)...deg(150)
    /// The grapple against the arm's line; less curls in, more dumps out.
    public var tilt = deg(-100)...deg(100)
    /// The grapple's side tilt (the second wrist axis): positive tilts it to the right.
    public var side = -0.70...0.70
    /// With no side-tilt input and the side tilt within this of centre, it eases to exactly 0 at `sideDetentSpeed`.
    public var sideDetent = deg(4), sideDetentSpeed = 0.2
    /// The grapple's turn about its own axis.
    public var turn = deg(-180)...deg(180)
    /// 0 closed … 1 open.
    public var opening = 0.0...1.0
    /// The lowest height of the jaw tips' point, and of the arm's tip.
    public var jawClearance = 0.05
    public var armTipClearance = 0.3
    /// The closest the grapple's point may come to the swing axis (the house is there).
    public var minReach = 1.6
    /// How far the machine may drive from the middle of the site.
    public var siteRadius = 45.0

    /// Joint speeds, radians a second: the cab's turn (it turns without end), the top speeds of boom and arm (a grapple
    /// move that asks more is slowed down whole, so its path stays straight), the grapple's tilt and turn; the jaws'
    /// opening per second.
    public var swingSpeed = 0.9, boomSpeed = 0.5, armSpeed = 0.7, tiltSpeed = 0.9, turnSpeed = 1.5, gripSpeed = 1.5, sideSpeed = 0.7
    /// The grapple point's speeds at full deflection, metres a second: out/in and up/down.
    public var outSpeed = 1.0, upSpeed = 0.8
    /// One track at full deflection, metres a second, and how much of a track's speed the steering takes (0.3: the
    /// machine spins on the spot at 0.6 rad/s).
    public var trackSpeed = 2.0, steerShare = 0.3

    /// Inertia: how fast each commanded speed may change, per second. Speeding up and slowing down where they differ.
    /// Stop freezes at once, whatever these say.
    public var pointAccel = 3.0, pointBrake = 4.0          // the grapple point, m/s²
    public var tiltAccel = 3.0, turnAccel = 3.0            // the grapple's tilt and turn, rad/s²
    public var swingAccel = 1.5                            // the cab, rad/s²
    public var trackAccel = 2.5, trackBrake = 4.0          // the tracks, m/s²
    public var steerAccel = 3.0                            // the tracks' turn, rad/s²
    public init() {}
}

/// The speeds the machine moves at now (inertia): what the hands ask is reached at the limits' accelerations.
public struct MachineMotion: Equatable, Sendable {
    /// The grapple point out and up (m/s), its angle φ (rad/s, positive lifts the jaws' line), its turn (rad/s).
    public var out = 0.0, up = 0.0, phi = 0.0, turn = 0.0
    /// The side tilt (rad/s, positive to the right).
    public var side = 0.0
    /// The cab (rad/s, positive turns left), the tracks forward (m/s) and their turn (rad/s, positive turns left).
    public var swing = 0.0, forward = 0.0, yaw = 0.0
    public init() {}
    public var isZero: Bool { self == MachineMotion() }

    /// One speed towards what is asked, at most `accel` (speeding up) or `brake` (slowing down or reversing) a second.
    static func approach(_ v: Double, _ target: Double, accel: Double, brake: Double, _ dt: Double) -> Double {
        let speedingUp = v == 0 || (v * target > 0 && abs(target) > abs(v))
        let step = (speedingUp ? accel : brake) * dt
        return v + min(max(target - v, -step), step)
    }
}

/// Everything that describes the machine now.
public struct MachineState: Equatable, Sendable {
    public var x = 0.0, z = 0.0
    /// The tracks' heading; positive turns left (anticlockwise seen from above). 0 faces −z.
    public var heading = 0.0
    /// The cab's turn on the tracks, −π…π: it turns without end, the angle wraps.
    public var swing = 0.0, boom = 0.0, arm = 0.0, tilt = 0.0, turn = 0.0, opening = 0.0
    /// The grapple's side tilt about the wrist (radians, positive to the right; `MachineLimits.side`).
    public var side = 0.0
    public var stopped = false
    /// The speed on the ground, metres a second (for the device's block), and whether the tracks move (also when
    /// turning on the spot).
    public var groundSpeed = 0.0
    public var tracksMoving = false
    /// What stopped a motion in the last frame: `ground`, `armTip`, `house`, `reach`, `boom`, `arm`, `tilt`, `turn`,
    /// `site`, `lander`, `rock`. `armLimits` are those of the arm hand's motions, `driveLimits` those of the drive hand's
    /// (the tracks and the cab); `limits` has both.
    public var limits: [String] = []
    public var armLimits: [String] = []
    public var driveLimits: [String] = []

    public init() {}
}

/// The machine: hands and time in, a new state out. Pure.
///
/// The arm hand moves the grapple's jaw point straight (out/in, up/down) and tilts the grapple about it; boom and arm
/// follow by two-link inverse kinematics in the house's vertical plane, read from the state every frame so nothing drifts.
/// A move that would pass a joint's limit, put the jaws below the ground, the arm's tip into the ground, the grapple into
/// the house or into an obstacle is cut at the edge, motion by motion, so the others still move; at the edge of the reach
/// and at the boom's limit the grapple slides along that edge. The drive hand drives the tracks arcade style (forward
/// plus steer, mixed into two tracks) and turns the cab. Every commanded speed is reached with inertia
/// (`MachineLimits`' accelerations); Stop freezes at once.
public struct Machine: Sendable {
    /// The rest pose: boom and arm as before, the grapple hanging plumb (its jaws pointing straight down).
    public static let rest: MachineState = {
        var s = MachineState()
        s.boom = 0.8; s.arm = 1.95; s.tilt = -Double.pi / 2 - (0.8 - 1.95); s.turn = 0; s.opening = 1.0
        return s
    }()
    /// The shortest Home.
    public static let homeTime = 1.0

    /// Home in progress: the pose it started from, how long it takes and how far it is (seconds).
    public struct Homing: Equatable, Sendable {
        public var from: MachineState
        public var duration: Double
        public var elapsed = 0.0
    }

    public let geometry: MachineGeometry
    public let limits: MachineLimits
    public private(set) var state: MachineState
    /// The speeds now.
    public private(set) var motion = MachineMotion()
    /// Where Grip or Release sends the grapple, in order: the only way it opens or closes (no movement of a cap does).
    public private(set) var openingGoals: [Double] = []
    public var openingGoal: Double? { openingGoals.first }
    public private(set) var homing: Homing?
    /// What the machine may not enter (the site sets them), and whether a pod hangs in the jaws (it is kept out too).
    public var obstacles: [Obstacle] = []
    public var carrying = false
    /// The pod in the jaws, if any (the site sets it): it is part of the machine's shape for the limits.
    public var held: HeldLoad?
    /// Closing jaws stop at this opening (the site sets it to the hold opening while a pod is between the tines).
    public var gripStop: Double?
    /// The share of the tracks' speed lost while they push a pod (0…1; the site sets it).
    public var trackDrag = 0.0

    public init(geometry: MachineGeometry = .init(), limits: MachineLimits = .init(), state: MachineState = Machine.rest) {
        self.geometry = geometry; self.limits = limits; self.state = state
    }

    // MARK: Kinematics

    /// The direction the house faces, as an angle like `heading`.
    public var facing: Double { state.heading + state.swing }

    /// In the house's vertical plane: how far ahead of the swing axis, and how high, for the arm's tip and the grapple.
    public static func plane(_ s: MachineState, _ g: MachineGeometry) -> (armTip: (r: Double, h: Double), grapple: (r: Double, h: Double)) {
        let boomTip = (r: g.boomPivotForward + g.boom * cos(s.boom), h: g.boomPivotHeight + g.boom * sin(s.boom))
        let armAngle = s.boom - s.arm
        let armTip = (r: boomTip.r + g.arm * cos(armAngle), h: boomTip.h + g.arm * sin(armAngle))
        let grappleAngle = armAngle + s.tilt
        return (armTip, (armTip.r + g.grapple * cos(grappleAngle), armTip.h + g.grapple * sin(grappleAngle)))
    }

    /// The jaw point in the house's plane and the grapple's angle φ to the horizontal (boom − arm + tilt; a curl lowers it).
    public static func jaw(_ s: MachineState, _ g: MachineGeometry) -> (r: Double, h: Double, phi: Double) {
        let p = plane(s, g).grapple
        return (p.r, p.h, s.boom - s.arm + s.tilt)
    }

    /// The joints that put the jaw point at (r, h) with the grapple at the angle φ; nil when it is out of reach. The arm
    /// folds down (the elbow above the line from the boom's pivot to the wrist).
    public static func solve(r: Double, h: Double, phi: Double, _ g: MachineGeometry) -> (boom: Double, arm: Double, tilt: Double)? {
        let dx = r - g.grapple * cos(phi) - g.boomPivotForward, dy = h - g.grapple * sin(phi) - g.boomPivotHeight
        guard let (boom, arm) = twoLink(dx, dy, g.boom, g.arm) else { return nil }
        return (boom, arm, phi - (boom - arm))
    }

    /// The same with the tilt joint held at `tilt`: arm and grapple are then one rigid link from the elbow to the jaws.
    public static func solve(r: Double, h: Double, tilt: Double, _ g: MachineGeometry) -> (boom: Double, arm: Double, tilt: Double)? {
        let lx = g.arm + g.grapple * cos(tilt), ly = g.grapple * sin(tilt)
        let link = (lx * lx + ly * ly).squareRoot(), offset = atan2(ly, lx)
        guard let (boom, fold) = twoLink(r - g.boomPivotForward, h - g.boomPivotHeight, g.boom, link) else { return nil }
        return (boom, fold + offset, tilt)
    }

    /// Two links of lengths `a` and `b` from the origin to (dx, dy): the first link's angle and the fold between them.
    private static func twoLink(_ dx: Double, _ dy: Double, _ a: Double, _ b: Double) -> (Double, Double)? {
        guard dx.isFinite, dy.isFinite else { return nil }
        let d2 = dx * dx + dy * dy
        let c = (d2 - a * a - b * b) / (2 * a * b)
        guard c >= -1 - 1e-12, c <= 1 + 1e-12 else { return nil }
        let fold = acos(min(max(c, -1), 1))
        let first = atan2(dy, dx) + atan2(b * sin(fold), a + b * cos(fold))
        guard first.isFinite, fold.isFinite else { return nil }
        return (first, fold)
    }

    /// The point between the grapple's jaw tips, in the world.
    public static func grapplePoint(_ s: MachineState, _ g: MachineGeometry = .init()) -> Point3 {
        pose(s, g).jaw
    }

    /// The grapple's place: the wrist, its axis (the tilt in the house's plane, then the side tilt about the wrist), the
    /// jaw point (on the axis, `grapple` from the wrist: the side tilt swings it about the wrist), the tines' frame.
    public static func pose(_ s: MachineState, _ g: MachineGeometry = .init()) -> Grapple.Pose {
        let wristPlane = plane(s, g).armTip
        let facing = s.heading + s.swing
        let forward = Point3(-sin(facing), 0, -cos(facing)), right = Point3(cos(facing), 0, -sin(facing)), up = Point3(0, 1, 0)
        let phi = s.boom - s.arm + s.tilt
        let inPlane = forward * cos(phi) + up * sin(phi)
        let axis = inPlane * cos(s.side) + right * sin(s.side)
        let wrist = Point3(s.x, 0, s.z) + forward * wristPlane.r + up * wristPlane.h
        return Grapple.Pose(wrist: wrist, axis: axis, jaw: wrist + axis * g.grapple,
                            across: right * cos(s.side) - inPlane * sin(s.side), normal: forward * -sin(phi) + up * cos(phi),
                            opening: s.opening, turn: s.turn)
    }

    public var pose: Grapple.Pose { Self.pose(state, geometry) }

    public var grapplePoint: Point3 { Self.grapplePoint(state, geometry) }

    /// Every joint in range, the jaws and the arm's tip above the ground, the grapple out of the house and the obstacles.
    public func allowed(_ s: MachineState) -> Bool { blocker(s) == nil }

    /// What a pose breaks first, or nil when it is allowed.
    func blocker(_ s: MachineState) -> String? {
        if !limits.turn.contains(s.turn) { return "turn" }
        if !limits.opening.contains(s.opening) { return "opening" }
        if !limits.boom.contains(s.boom) { return "boom" }
        if s.arm < limits.arm.lowerBound { return "reach" }                     // stretched out as far as it goes
        if s.arm > limits.arm.upperBound { return "arm" }
        if !limits.tilt.contains(s.tilt) { return "tilt" }
        let p = Self.plane(s, geometry)
        if p.grapple.h < limits.jawClearance { return "ground" }
        if p.armTip.h < limits.armTipClearance { return "armTip" }
        if p.grapple.r < limits.minReach { return "house" }
        if (s.x * s.x + s.z * s.z).squareRoot() > limits.siteRadius { return "site" }
        // An obstacle counts only when the pose now is clear of it: a machine that is in one (it never should be) can
        // still move out.
        if let hit = obstacleHit(s), obstacleHit(state) != hit { return hit }
        if abs(s.side) > limits.side.upperBound + 1e-12 { return "side" }
        if let hit = shapeHit(s), shapeHit(state) != hit { return hit }
        if let rail = held?.rail {
            let now = rail.violation(heldShape(state)), next = rail.violation(heldShape(s))
            if next > 1e-9, next > now + 1e-9 { return "rack" }
        }
        return nil
    }

    /// The obstacle a pose is in: the tracks' centre within its circle, or the grapple's point (with a held pod: the
    /// pod's whole cylinder below it) within its cylinder.
    public func obstacleHit(_ s: MachineState) -> String? {
        guard !obstacles.isEmpty else { return nil }
        let point = Self.grapplePoint(s, geometry)
        let extra = 0.0, below = 0.0
        for o in obstacles {
            let tracks = ((s.x - o.x) * (s.x - o.x) + (s.z - o.z) * (s.z - o.z)).squareRoot()
            if tracks < o.trackRadius { return o.name }
            let flat = ((point.x - o.x) * (point.x - o.x) + (point.z - o.z) * (point.z - o.z)).squareRoot()
            if flat < o.radius + extra, point.y - below < o.top { return o.name }
        }
        return nil
    }

    /// The pose with the jaw point at (r, h) and the grapple at φ, if allowed. When only the tilt joint's limit is in the
    /// way, the tilt stays at its limit and φ gives (the position wins over the angle). `why` names what is in the way.
    private func reach(_ r: Double, _ h: Double, _ phi: Double) -> (state: MachineState?, why: String?) {
        guard var joints = Self.solve(r: r, h: h, phi: phi, geometry) else { return (nil, "reach") }
        var why: String?
        if !limits.tilt.contains(joints.tilt) {
            let held = min(max(joints.tilt, limits.tilt.lowerBound), limits.tilt.upperBound)
            guard let other = Self.solve(r: r, h: h, tilt: held, geometry) else { return (nil, "reach") }
            joints = other
            why = "tilt"
        }
        var next = state
        next.boom = joints.boom; next.arm = joints.arm; next.tilt = joints.tilt
        if let blocked = blocker(next) { return (nil, blocked) }
        return (next, why)
    }

    /// With the boom held at its limit: the arm moves the grapple along its circle round the boom's tip, so the grapple
    /// still goes up/down or out/in at that edge (the other coordinate follows the circle). The grapple's angle is kept
    /// when the tilt joint allows it; at the tilt's limit the tilt is held and arm and grapple turn as one link. Nil when
    /// that cannot reach the point.
    private func alongBoomEdge(_ from: (r: Double, h: Double, phi: Double), dr: Double, dh: Double) -> MachineState? {
        let g = geometry
        let b = state.boom > (limits.boom.lowerBound + limits.boom.upperBound) / 2 ? limits.boom.upperBound : limits.boom.lowerBound
        let tip = (r: g.boomPivotForward + g.boom * cos(b), h: g.boomPivotHeight + g.boom * sin(b))
        /// The link from the boom's tip to the point that must reach (r, h): its length, and its angle against the arm.
        func solve(length: Double, offset: Double, point: (r: Double, h: Double)) -> Double? {
            let now = atan2(point.h - tip.h, point.r - tip.r)
            var candidates: [Double] = []
            if dh != 0 {
                let sine = (point.h + dh - tip.h) / length
                guard abs(sine) <= 1 else { return nil }
                candidates = [asin(sine), .pi - asin(sine)]
            } else {
                let cosine = (point.r + dr - tip.r) / length
                guard abs(cosine) <= 1 else { return nil }
                candidates = [acos(cosine), -acos(cosine)]
            }
            guard let goal = candidates.min(by: { abs(Self.wrap($0 - now)) < abs(Self.wrap($1 - now)) }) else { return nil }
            // No faster along the circle than the commanded speed: near the circle's tangent a small step in r or h
            // would otherwise swing the link a long way at once.
            let most = (abs(dr) + abs(dh)) / length
            let turn = Self.wrap(goal - now)
            return now + min(max(turn, -most), most) - offset
        }
        // The grapple's angle kept: the wrist moves on the arm's circle.
        let wrist = (r: from.r - g.grapple * cos(from.phi), h: from.h - g.grapple * sin(from.phi))
        var next = state
        next.boom = b
        if let alpha = solve(length: g.arm, offset: 0, point: wrist) {
            next.arm = b - alpha
            next.tilt = from.phi - alpha
        }
        if !limits.tilt.contains(next.tilt) || next.boom != b || next.arm == state.arm {
            // The tilt held at its limit: the jaws move on the circle of arm and grapple together.
            let t = min(max(state.tilt, limits.tilt.lowerBound), limits.tilt.upperBound)
            let lx = g.arm + g.grapple * cos(t), ly = g.grapple * sin(t)
            guard let alpha = solve(length: (lx * lx + ly * ly).squareRoot(), offset: atan2(ly, lx), point: (from.r, from.h)) else { return nil }
            next.arm = b - alpha
            next.tilt = t
        }
        return blocker(next) == nil ? next : nil
    }

    // MARK: Moving

    /// One frame: the two hands (already shaped, −1…1) for `seconds`.
    public mutating func step(arm: ArmInput, drive: DriveInput, seconds: Double) {
        let dt = min(max(seconds.isFinite ? seconds : 0, 0), 0.1)
        state.groundSpeed = 0
        state.tracksMoving = false
        state.limits = []; state.armLimits = []; state.driveLimits = []
        guard !state.stopped else { return }
        if let homing {
            advanceHome(homing, dt)
            return
        }
        let a = arm.clamped, d = drive.clamped, l = limits
        motion.out = MachineMotion.approach(motion.out, a.out * l.outSpeed, accel: l.pointAccel, brake: l.pointBrake, dt)
        motion.up = MachineMotion.approach(motion.up, a.up * l.upSpeed, accel: l.pointAccel, brake: l.pointBrake, dt)
        motion.phi = MachineMotion.approach(motion.phi, -a.tilt * l.tiltSpeed, accel: l.tiltAccel, brake: l.tiltAccel, dt)
        motion.turn = MachineMotion.approach(motion.turn, a.rotate * l.turnSpeed, accel: l.turnAccel, brake: l.turnAccel, dt)
        motion.side = MachineMotion.approach(motion.side, a.side * l.sideSpeed, accel: l.tiltAccel, brake: l.tiltAccel, dt)
        motion.swing = MachineMotion.approach(motion.swing, d.turnCab * l.swingSpeed, accel: l.swingAccel, brake: l.swingAccel, dt)
        // Arcade drive: left track = drive + k·steer, right = drive − k·steer, both scaled down together past 1.
        var left = d.drive + l.steerShare * d.steer, right = d.drive - l.steerShare * d.steer
        let biggest = max(abs(left), abs(right))
        if biggest > 1 { left /= biggest; right /= biggest }
        let forward = (left + right) / 2 * l.trackSpeed * (1 - min(max(trackDrag, 0), 1))
        let yaw = -(left - right) * l.trackSpeed / geometry.trackGauge          // steer right turns clockwise
        motion.forward = MachineMotion.approach(motion.forward, forward, accel: l.trackAccel, brake: l.trackBrake, dt)
        motion.yaw = MachineMotion.approach(motion.yaw, yaw, accel: l.steerAccel, brake: l.steerAccel, dt)

        moveGrapple(dt)
        moveSide(dt, input: a.side)
        if motion.turn != 0 {
            let wanted = state.turn + motion.turn * dt
            state.turn = min(max(wanted, l.turn.lowerBound), l.turn.upperBound)
            if !l.turn.contains(wanted) { note("turn", arm: true); motion.turn = 0 }
        }
        if motion.swing != 0 {
            var next = state
            next.swing = Self.wrap(state.swing + motion.swing * dt)
            if let blocked = blocker(next) { note(blocked, arm: false); motion.swing = 0 } else { state = next }
        }
        driveTracks(dt)
        if let goal = openingGoals.first {
            let step = l.gripSpeed * dt
            let next = min(max(state.opening + min(max(goal - state.opening, -step), step), l.opening.lowerBound), l.opening.upperBound)
            if let stop = gripStop, next < stop, state.opening >= stop - 1e-12 {
                // The tines meet a pod: they stop on it.
                state.opening = stop
                openingGoals = []
            } else {
                state.opening = next
                if abs(state.opening - goal) < 1e-9 { openingGoals.removeFirst() }
            }
        }
    }

    /// The side tilt at its speed; with no input near centre it eases to exactly 0 (the detent).
    private mutating func moveSide(_ dt: Double, input: Double) {
        var target: Double?
        if motion.side != 0 {
            target = state.side + motion.side * dt
        } else if input == 0, state.side != 0, abs(state.side) <= limits.sideDetent + 1e-12 {
            let step = limits.sideDetentSpeed * dt
            target = abs(state.side) <= step ? 0 : state.side - (state.side > 0 ? step : -step)
        }
        guard let wanted = target else { return }
        var next = state
        next.side = min(max(wanted, limits.side.lowerBound), limits.side.upperBound)
        if next.side != wanted { note("side", arm: true); motion.side = 0 }
        if let blocked = blocker(next) { note(blocked, arm: true); motion.side = 0 } else { state.side = next.side }
    }

    /// The tracks' and the house's boxes in a pose.
    static func bodyBoxes(_ s: MachineState) -> (tracks: MachineColliders.Box, house: MachineColliders.Box) {
        let P = Physics.self
        let tracks = MachineColliders.Box(x: s.x, z: s.z, angle: s.heading, alongMin: -P.tracksHalfLength, alongMax: P.tracksHalfLength,
                                          across: P.tracksHalfWidth, bottom: 0, top: P.tracksTop, before: (s.x, s.z, s.heading))
        let house = MachineColliders.Box(x: s.x, z: s.z, angle: s.heading + s.swing, alongMin: -P.houseBack, alongMax: P.houseFront,
                                         across: P.houseHalfWidth, bottom: P.houseBottom, top: P.houseTop, before: (s.x, s.z, s.heading + s.swing))
        return (tracks, house)
    }

    /// The boom's and the arm's capsules in a pose.
    static func armCapsules(_ s: MachineState, _ g: MachineGeometry) -> [(a: Point3, b: Point3, radius: Double)] {
        let facing = s.heading + s.swing
        func w(_ r: Double, _ h: Double) -> Point3 { Point3(s.x - sin(facing) * r, h, s.z - cos(facing) * r) }
        let tip = (r: g.boomPivotForward + g.boom * cos(s.boom), h: g.boomPivotHeight + g.boom * sin(s.boom))
        let wrist = plane(s, g).armTip
        return [(w(g.boomPivotForward, g.boomPivotHeight), w(tip.r, tip.h), Physics.boomRadius), (w(tip.r, tip.h), w(wrist.r, wrist.h), Physics.armRadius)]
    }

    /// The held pod's shape in a pose (nil when nothing is held).
    public func heldShape(_ s: MachineState) -> PodShape? {
        guard let held else { return nil }
        let p = Self.pose(s, geometry)
        return PodShape(centre: p.jaw - p.axis * held.offset, axis: p.axis * -1)
    }

    /// What the grapple's true shape, the arm, the machine's body and a held pod meet in a pose: the ground (`ground`),
    /// the rack (`rack`), and for the held pod `loadGround`, `loadLander`, `loadRock`, `loadRack`, `loadMachine`.
    func shapeHit(_ s: MachineState) -> String? {
        let p = Self.pose(s, geometry)
        if p.lowest < 0 { return "ground" }
        var shapes = p.capsules.map { (a: $0.a, b: $0.b, radius: $0.radius) }
        shapes += Self.armCapsules(s, geometry)
        for c in shapes {
            let ab = c.b - c.a, l2 = max(ab.dot(ab), 1e-12)
            let t = min(max((Rack.centre - c.a).dot(ab) / l2, 0), 1)
            guard (c.a + ab * t - Rack.centre).length < Rack.bound + c.radius else { continue }
            for box in Rack.boxes where Shapes.capsuleInBox(a: c.a, b: c.b, radius: c.radius, box) { return "rack" }
        }
        let body = Self.bodyBoxes(s)
        if Shapes.boxesOverlap(body.tracks, Rack.block) || Shapes.boxesOverlap(body.house, Rack.block) { return "rack" }
        guard let shape = heldShape(s) else { return nil }
        let floor = CargoTask.onPad(shape.centre) ? CargoTask.padHeight : 0
        if shape.lowest < floor - 1e-9 { return "loadGround" }
        let points = shape.samples
        for (name, centre, radius, top) in [("loadLander", CargoTask.lander, CargoTask.landerBodyRadius, Physics.landerTop),
                                            ("loadRock", CargoTask.rock, CargoTask.rockRadius, CargoTask.rockHeight)] {
            if points.contains(where: { $0.flatDistance(to: centre) < radius && $0.y < top }) { return name }
        }
        if held?.rail == nil, (shape.centre - Rack.centre).length < Rack.bound + 0.5 {
            for box in Rack.boxes where points.contains(where: { box.contains($0) }) { return "loadRack" }
        }
        for box in [body.tracks, body.house] {
            if points.contains(where: { q in
                guard q.y > box.bottom, q.y < box.top else { return false }
                let l = box.local(q)
                return l.along > box.alongMin && l.along < box.alongMax && abs(l.across) < box.across
            }) { return "loadMachine" }
        }
        return nil
    }

    /// Out, then up, then the tilt; each cut at the first thing in its way.
    private mutating func moveGrapple(_ dt: Double) {
        guard motion.out != 0 || motion.up != 0 || motion.phi != 0, dt > 0 else { return }
        var dr = motion.out * dt, dh = motion.up * dt, dphi = motion.phi * dt
        // Slower as a whole when boom or arm would pass their top speed, so the path stays straight.
        // Measured on the moves that can be made (the whole step, and each part alone): a part that a limit blocks would
        // otherwise slow down the others.
        let now = Self.jaw(state, geometry)
        var k = 0.0
        for (r, h, phi) in [(dr, dh, dphi), (dr, 0, 0), (0, dh, 0), (0, 0, dphi)] {
            guard let next = reach(now.r + r, now.h + h, now.phi + phi).state else { continue }
            k = max(k, abs(next.boom - state.boom) / (limits.boomSpeed * dt), abs(next.arm - state.arm) / (limits.armSpeed * dt))
        }
        if k > 1 { dr /= k; dh /= k; dphi /= k }
        for (index, delta) in [(dr, 0.0, 0.0), (0.0, dh, 0.0), (0.0, 0.0, dphi)].enumerated() where delta != (0, 0, 0) {
            let from = Self.jaw(state, geometry)
            func target(_ f: Double) -> (state: MachineState?, why: String?) {
                reach(from.r + delta.0 * f, from.h + delta.1 * f, from.phi + delta.2 * f)
            }
            let full = target(1)
            if let next = full.state {
                state = next
                if let why = full.why { note(why, arm: true) }
                continue
            }
            note(full.why ?? "reach", arm: true)
            // Up or down at the edge of the reach (stretched out, or folded in as far as it goes): slide along that edge,
            // keeping the wrist's distance from the boom's pivot, so the grapple still rises or sinks.
            if delta.1 != 0, full.why == "reach" || full.why == "arm" {
                let g = geometry
                let wrist = (r: from.r - g.grapple * cos(from.phi) - g.boomPivotForward, h: from.h - g.grapple * sin(from.phi) - g.boomPivotHeight)
                let moved = (r: wrist.r, h: wrist.h + delta.1)
                let scale = (wrist.r * wrist.r + wrist.h * wrist.h).squareRoot() / (moved.r * moved.r + moved.h * moved.h).squareRoot()
                if scale.isFinite, let next = reach(moved.r * scale + g.boomPivotForward + g.grapple * cos(from.phi),
                                                   moved.h * scale + g.boomPivotHeight + g.grapple * sin(from.phi), from.phi).state {
                    state = next
                    continue
                }
            }
            // Up/down or out/in at the boom's limit: slide along that edge, the arm doing the work.
            if delta.2 == 0, full.why == "boom", let next = alongBoomEdge(from, dr: delta.0, dh: delta.1) {
                state = next
                continue
            }
            // As far as it goes: the largest part of the step that is allowed; that motion's speed is gone.
            var lo = 0.0, hi = 1.0, best: MachineState?
            for _ in 0..<10 {
                let mid = (lo + hi) / 2
                if let next = target(mid).state { lo = mid; best = next } else { hi = mid }
            }
            if let best { state = best }
            switch index {
            case 0: motion.out = 0
            case 1: motion.up = 0
            default: motion.phi = 0
            }
        }
    }

    private mutating func note(_ limit: String, arm: Bool) {
        if !state.limits.contains(limit) { state.limits.append(limit) }
        if arm { if !state.armLimits.contains(limit) { state.armLimits.append(limit) } }
        else if !state.driveLimits.contains(limit) { state.driveLimits.append(limit) }
    }

    /// The tracks at their speeds. A step that would leave the site or enter an obstacle is not made; the turn alone is
    /// tried, so the machine can still turn away.
    private mutating func driveTracks(_ dt: Double) {
        guard motion.forward != 0 || motion.yaw != 0 else { return }
        state.tracksMoving = true
        var next = state
        next.heading = Self.wrap(state.heading + motion.yaw * dt)
        next.x -= sin(next.heading) * motion.forward * dt
        next.z -= cos(next.heading) * motion.forward * dt
        if let blocked = blocker(next) {
            note(blocked, arm: false)
            motion.forward = 0
            var turned = state
            turned.heading = next.heading
            if blocker(turned) == nil { state.heading = turned.heading } else { motion.yaw = 0 }
        } else {
            state.x = next.x; state.z = next.z; state.heading = next.heading
            state.groundSpeed = abs(motion.forward)
        }
    }

    public static func wrap(_ angle: Double) -> Double { atan2(sin(angle), cos(angle)) }

    /// Home's pose after `progress` (0…1) of its time: each joint eases (slow start, slow end) from where it was to rest;
    /// the cab the short way round. The jaws never go under the ground: when the blend would, the jaw point is lifted.
    func homePose(_ from: MachineState, _ progress: Double) -> MachineState {
        let t = min(max(progress, 0), 1)
        let e = t * t * (3 - 2 * t)
        let r = Self.rest
        var s = state
        s.swing = Self.wrap(from.swing + Self.wrap(r.swing - from.swing) * e)
        s.boom = from.boom + (r.boom - from.boom) * e
        s.arm = from.arm + (r.arm - from.arm) * e
        s.tilt = from.tilt + (r.tilt - from.tilt) * e
        s.turn = from.turn + (r.turn - from.turn) * e
        s.side = from.side + (r.side - from.side) * e
        let p = Self.plane(s, geometry)
        let low = limits.jawClearance + 0.05
        if p.grapple.h < low || p.armTip.h < limits.armTipClearance {
            let jaw = Self.jaw(s, geometry)
            let lift = max(low - p.grapple.h, limits.armTipClearance + 0.05 - p.armTip.h, 0)
            if let j = Self.solve(r: jaw.r, h: jaw.h + lift, phi: jaw.phi, geometry) {
                s.boom = j.boom; s.arm = j.arm; s.tilt = j.tilt
            }
        }
        return s
    }

    /// How long Home takes from a pose: the slowest joint at its own top speed (an ease's peak is 1.5 × its mean), at
    /// least `homeTime`.
    func homeDuration(from s: MachineState) -> Double {
        let r = Self.rest, l = limits
        let slowest = [abs(Self.wrap(r.swing - s.swing)) / l.swingSpeed, abs(r.boom - s.boom) / l.boomSpeed,
                       abs(r.arm - s.arm) / l.armSpeed, abs(r.tilt - s.tilt) / l.tiltSpeed, abs(r.turn - s.turn) / l.turnSpeed,
                       abs(r.side - s.side) / l.sideSpeed].max() ?? 0
        return max(Self.homeTime, 1.5 * slowest)
    }

    private mutating func advanceHome(_ h: Homing, _ dt: Double) {
        var h = h
        h.elapsed = min(h.elapsed + dt, h.duration)
        state = homePose(h.from, h.elapsed / h.duration)
        homing = h.elapsed < h.duration ? h : nil
    }

    // MARK: Commands

    /// Grip, Release, Home and Stop; View belongs to the window (it changes the camera, not the machine).
    public mutating func run(_ command: ExcavatorCommand) {
        switch command {
        case .stop:
            state.stopped = true; openingGoals = []; homing = nil; motion = MachineMotion()
        case .home:
            // Back to the rest pose, each joint at its own pace; clears a stop. The grapple keeps its opening, so it
            // drops nothing.
            state.stopped = false; openingGoals = []; motion = MachineMotion()
            homing = Homing(from: state, duration: homeDuration(from: state))
        case .grip:
            guard !state.stopped else { return }
            openingGoals = [0]
        case .release:
            guard !state.stopped else { return }
            openingGoals = [1]
        case .view:
            break
        }
    }

    /// Grip on closed jaws: open them to `to` and close them again (about 0.4 s), so a grip made too early is never a
    /// dead end.
    public mutating func regrip(to opening: Double) {
        guard !state.stopped else { return }
        openingGoals = [opening, 0]
    }

    /// The tracks' speeds now (m/s, positive forward): steering while driving slows the inner track.
    public var trackSpeeds: (left: Double, right: Double) {
        let half = geometry.trackGauge / 2
        return (motion.forward - motion.yaw * half, motion.forward + motion.yaw * half)
    }

    /// A pod is caught between the machine and something that does not give, or a shape of the grapple would be in a pod:
    /// the site puts the machine back where it was (this is called on that copy), and the motions of the hands that were
    /// moving lose their speed (Home stops). The limit is named `pod`.
    public mutating func halt(_ limit: String, arm: Bool = false, drive: Bool = true) {
        if drive { motion.forward = 0; motion.yaw = 0; motion.swing = 0 }
        if arm { motion.out = 0; motion.up = 0; motion.phi = 0; motion.turn = 0; motion.side = 0; homing = nil }
        state.groundSpeed = 0; state.tracksMoving = false
        state.limits = []; state.armLimits = []; state.driveLimits = []
        if arm || !drive { note(limit, arm: true) }
        if drive { note(limit, arm: false) }
    }

    /// A limit the site found (the jaws stalled on a pod).
    public mutating func notice(_ limit: String, arm: Bool) { note(limit, arm: arm) }

    /// The jaws stop where they are (a pod was let go back into its slot, or gripped): no Grip or Release pending.
    public mutating func holdJaws(at opening: Double) {
        state.opening = min(max(opening, limits.opening.lowerBound), limits.opening.upperBound)
        openingGoals = []
    }

    /// Back to the start: the machine where it began, at rest (Home after the task is done).
    public mutating func restart() {
        state = Self.rest; motion = MachineMotion(); openingGoals = []; homing = nil
    }
}

/// A pod held in the jaws, as the machine's limits see it: its centre on the grapple's axis, `offset` from the jaw point
/// towards the head; while it is still in its rack slot, the rail it may only slide along.
public struct HeldLoad: Equatable, Sendable {
    public var offset: Double
    public var rail: Rail?
    public init(offset: Double, rail: Rail? = nil) { self.offset = offset; self.rail = rail }
}

/// A rack slot for the pod that is still in it: the pod moves only along the slot (out, or back in up to its seat), its
/// centre within a loose fit of the slot's axis and its own axis within `cone` of it. `violation` measures how far a
/// pose is outside that (0 inside); a motion that makes it larger is stopped (`rack`).
public struct Rail: Equatable, Sendable {
    public var seat: Point3
    public var out: Point3
    public static let lateral = 0.30, vertical = 0.12, cone = 25 * Double.pi / 180
    /// The play across grows by this much per metre the pod is out.
    public static let widening = 0.6
    /// Out by this much the pod is clear of the slot (its whole length inside, and 5 cm).
    public static let clear = Pod.height - Rack.sticksOut + 0.05
    public init(seat: Point3, out: Point3) { self.seat = seat; self.out = out }

    /// How far the pod is out of its seat along the slot (m).
    public func along(_ c: Point3) -> Double { (c - seat).dot(out) }

    public func violation(_ shape: PodShape?) -> Double {
        guard let shape else { return 0 }
        let d = shape.centre - seat, along = d.dot(out)
        let off = d - out * along
        let flat = Point3(off.x, 0, off.z).length
        let angle = acos(min(max(shape.axis.dot(out), -1), 1))
        // Across, the slot is looser the further out the pod is (less of it is still inside).
        let across = Self.lateral + Self.widening * max(along, 0)
        return max(-along - 0.02, 0) + max(abs(off.y) - Self.vertical, 0) + max(flat - across, 0) + max(angle - Self.cone, 0) * 0.5
    }
}
