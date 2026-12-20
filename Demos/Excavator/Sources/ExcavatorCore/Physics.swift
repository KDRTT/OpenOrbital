import Foundation

// The pods' physics, the machine's colliders, the events for effects and the machine's visual weight (CONTROLS.md,
// section 7, "Physics, as built"). Pure and deterministic: fixed steps, no clock, no randomness.

// MARK: Vectors

public extension Point3 {
    static let zero = Point3(0, 0, 0)
    static func + (a: Point3, b: Point3) -> Point3 { Point3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Point3, b: Point3) -> Point3 { Point3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: Point3, k: Double) -> Point3 { Point3(a.x * k, a.y * k, a.z * k) }
    func dot(_ b: Point3) -> Double { x * b.x + y * b.y + z * b.z }
    var length: Double { dot(self).squareRoot() }
    /// The part on the ground (y = 0).
    var flat: Point3 { Point3(x, 0, z) }
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

// MARK: Constants

/// Every constant of the physics, with its unit. CONTROLS.md, section 7, lists them.
public enum Physics {
    /// Sub-steps per frame for the pods (a frame is 1/60 s in play): 1/240 s each.
    public static let substeps = 4
    /// Bounce: the share of the speed into a surface that comes back.
    public static let restitution = 0.3
    /// Below this impact speed (m/s) a pod does not bounce: it stays on the surface.
    public static let bounceBelow = 0.2
    /// Sliding friction on the ground, the pad and a pod's top (Coulomb: the slide slows by μ·g).
    public static let friction = 0.6
    /// On a surface a pod cannot stand on (the lander's and the rock's tops, the machine, a pod's top when it lands off
    /// centre) it slides off outwards at this share of gravity.
    public static let slideOff = 0.6
    /// …until it has paid for that speed by sinking this far (m) into the edge (so it leaves at about 0.5 m/s at most).
    public static let slideSink = 0.08
    /// A pod stands on another only with its axis within this distance (m) of the lower pod's axis (its centre of mass
    /// over the lower pod's top); further out it slides off.
    public static let stackStable = Pod.radius
    /// How far (m) a pod may be into a surface below it and still be standing on it (else it is a side contact).
    public static let stepTolerance = 0.1
    /// At rest: slower than this (m/s) on a surface it can stand on, for `restTime` seconds.
    public static let restSpeed = 0.05, restTime = 0.3
    /// A released pod takes the jaws' velocity, at most this fast (m/s) along the ground and up/down.
    public static let throwCap = 4.0, throwCapUp = 2.0
    /// No pod is ever faster than this (m/s), nor higher than `ceiling` (m).
    public static let speedCap = 8.0, ceiling = 12.0
    /// A pod just released ignores the grapple for this long (s), so the opening jaws never knock it.
    public static let releaseClear = 0.5
    /// Impact and hit speeds (m/s) below this give no event.
    public static let eventSpeed = 0.15

    /// The wobble (visual only): a damped spring on the pod's lean, natural frequency (Hz) and damping ratio; a change of
    /// the base's velocity leans the top the other way (rad/s per m/s); a straight impact adds a small rock (rad/s per
    /// m/s of impact) so a drop never looks dead; the most a pod ever leans (rad).
    public static let wobbleHz = 1.2, wobbleDamping = 0.25, leanPerSpeed = 0.6, impactRock = 0.08, maxLean = 0.3
    /// A lean larger than `maxLean` (a pod let go tilted, up to lying) rights itself with this damping ratio, without
    /// swinging over; a pod comes to rest only when it leans less than `restLean` (rad).
    public static let rightingDamping = 0.8, restLean = 0.1
    /// A pod let go waits this long (s) before it starts to right itself: it drops clear of the opening tines first.
    public static let rightingDelay = 0.25
    /// A pod's spin about its own axis slows on a surface at this rate (rad/s²).
    public static let spinFriction = 3.0

    /// The machine's shapes for the pods (metres, in the tracks' or the house's frame: along = forward, across = right).
    public static let tracksHalfLength = 1.8, tracksHalfWidth = 1.3, tracksTop = 0.75
    public static let houseFront = 0.95, houseBack = 1.8, houseHalfWidth = 1.2, houseBottom = 0.95, houseTop = 2.0
    /// Capsule radii (m) of the boom and the arm. The grapple's head and tines are `Grapple`'s.
    public static let boomRadius = 0.25, armRadius = 0.2
    /// The funnel: open tines lowered over an upright pod guide it to the grapple's axis while it is within `funnelRadius`
    /// (m, axis to axis) and the tines' tips are between `funnelHeight` and 5 cm above its top; it moves at most
    /// `funnelSlope` m sideways per metre the tips come down.
    public static let funnelRadius = 0.45, funnelHeight = 0.25
    public static var funnelSlope: Double { (funnelRadius - 0.0) / (funnelHeight - 0.05) }
    /// A shape of the grapple in a pod deeper than this (m) after the pods have moved stops the machine (`pod`).
    public static let overlapAllowed = 0.001
    /// The lander's body for the pods: an upright cylinder of the body's radius up to this height (m); its top is a cone.
    public static let landerTop = 3.8
    /// Pushing a pod, the tracks lose this share of their speed.
    public static let pushDrag = 0.15
}

// MARK: Events

/// What happened in a step, for the scene's effects (dust, sounds, sparks). Read after `Site.step`; the next step clears it.
public enum SiteEvent: Equatable, Sendable {
    public enum Surface: String, Sendable { case ground, pad, pod, lander, rock, machine, rack }
    public enum LiftStage: String, Sendable { case loading, ignition, rising }

    /// A pod touched down (every touchdown from the air at ≥ 0.15 m/s): where (its bottom's centre), how fast it hit
    /// (m/s, ≥ 0), on what.
    case podLanded(pod: Int, at: Point3, speed: Double, on: Surface)
    /// It hopped off again at this speed (m/s, upwards).
    case podBounced(pod: Int, at: Point3, speed: Double)
    /// The tracks (or the house) or the grapple (jaws, head, arm, boom) started to touch a pod: where (the contact
    /// point), and the speed at which they met (m/s).
    case podHitByTracks(pod: Int, at: Point3, speed: Double)
    case podHitByGrapple(pod: Int, at: Point3, speed: Double)
    /// Two pods met (side to side) at this speed.
    case podsCollided(pod: Int, other: Int, at: Point3, speed: Double)
    /// A pod came to rest (on the pad or not).
    case podAtRest(pod: Int, at: Point3, onPad: Bool)
    /// The jaws closed: on this pod (gripped), or on nothing.
    case jawsClosed(onPod: Int?)
    /// A held pod was let go with this velocity (m/s); let go still in its slot, it slides back (velocity 0).
    case podReleased(pod: Int, velocity: Point3)
    /// A pod pulled out of its rack slot is clear of it (it moves freely with the grapple from now on).
    case podLeftRack(pod: Int)
    /// The tracks' speeds changed (they started, stopped, or either changed by 0.25 m/s since the last such event).
    case tracks(left: Double, right: Double)
    /// The lift-off's stages, once each.
    case liftOff(LiftStage)
    /// The machine lost this much speed (m/s) in one step: Stop, or a limit cutting a motion.
    case stoppedHard(speed: Double)
    /// A limit started to stop a motion (its name, as `MachineState.limits`).
    case limitHit(String)
}

// MARK: The machine's shapes

/// The machine as the pods meet it in one frame: two boxes (the tracks, the house) and four capsules (boom, arm, the
/// grapple's head, the jaws), each placed before and after the machine's step so a contact knows how fast the part moves.
public struct MachineColliders: Sendable {
    public struct Box: Sendable {
        /// Centre on the ground, angle (as `heading`), the range along (forward) and across (right), the heights.
        public var x, z, angle: Double
        public var alongMin, alongMax, across, bottom, top: Double
        /// The same box one frame before.
        public var before: (x: Double, z: Double, angle: Double)

        func local(_ p: Point3) -> (along: Double, across: Double) {
            let dx = p.x - x, dz = p.z - z
            return (dx * -sin(angle) + dz * -cos(angle), dx * cos(angle) + dz * -sin(angle))
        }
        func world(_ along: Double, _ across: Double, _ y: Double, before b: Bool = false) -> Point3 {
            let (cx, cz, a) = b ? before : (x, z, angle)
            return Point3(cx - sin(a) * along + cos(a) * across, y, cz - cos(a) * along - sin(a) * across)
        }
        /// The velocity of the box's point at `p` (m/s).
        func velocity(at p: Point3, _ dt: Double) -> Point3 {
            guard dt > 0 else { return .zero }
            let l = local(p)
            return (p - world(l.along, l.across, p.y, before: true)) * (1 / dt)
        }
    }

    public struct Capsule: Sendable {
        public var part: Grapple.Part
        public var a, b: Point3
        public var radius: Double
        /// The ends' velocities (m/s).
        public var va, vb: Point3
    }

    public var tracks: Box
    public var house: Box
    /// The boom, the arm, the grapple's head, tines and links.
    public var capsules: [Capsule]
    /// The grapple now and one frame before.
    public var pose, poseBefore: Grapple.Pose
    public var jawPoint: Point3 { pose.jaw }
    /// How fast the jaws turn about the vertical (rad/s, anticlockwise seen from above): the cab and the grapple's
    /// rotation together. A held pod turns with them.
    public var jawSpinRate: Double
    /// The frame's length (s).
    public var seconds: Double

    /// The shapes after a step, from the machine before and after it (`seconds` is the step's length).
    public init(before: Machine, after: Machine, seconds dt: Double) {
        let s = after.state, p = before.state, g = after.geometry
        let now = Machine.bodyBoxes(s), then = Machine.bodyBoxes(p)
        tracks = now.tracks; tracks.before = (then.tracks.x, then.tracks.z, then.tracks.angle)
        house = now.house; house.before = (then.house.x, then.house.z, then.house.angle)
        pose = Machine.pose(s, g); poseBefore = Machine.pose(p, g)
        seconds = dt
        func v(_ a: Point3, _ b: Point3) -> Point3 { dt > 0 ? (a - b) * (1 / dt) : .zero }
        var list: [Capsule] = []
        let arms = Machine.armCapsules(s, g), armsBefore = Machine.armCapsules(p, g)
        for (k, part) in [Grapple.Part.boom, .arm].enumerated() {
            list.append(Capsule(part: part, a: arms[k].a, b: arms[k].b, radius: arms[k].radius, va: v(arms[k].a, armsBefore[k].a), vb: v(arms[k].b, armsBefore[k].b)))
        }
        for (c, d) in zip(pose.capsules, poseBefore.capsules) {
            list.append(Capsule(part: c.part, a: c.a, b: c.b, radius: c.radius, va: v(c.a, d.a), vb: v(c.b, d.b)))
        }
        capsules = list
        let spin = Machine.wrap((s.heading + s.swing - s.turn) - (p.heading + p.swing - p.turn))
        jawSpinRate = dt > 0 ? spin / dt : 0
    }
}

// MARK: Shapes

enum Shapes {
    /// A circle (centre, radius) against a box in plan: how far it is in and the way out (on the ground), or nil.
    static func circleInBox(_ c: Point3, _ r: Double, _ box: MachineColliders.Box) -> (depth: Double, normal: Point3, contact: Point3)? {
        let l = box.local(c)
        let mid = (box.alongMin + box.alongMax) / 2, half = (box.alongMax - box.alongMin) / 2
        let a = l.along - mid, w = l.across
        let ca = min(max(a, -half), half), cw = min(max(w, -box.across), box.across)
        if ca != a || cw != w {
            let da = a - ca, dw = w - cw
            let d = (da * da + dw * dw).squareRoot()
            guard d < r, d > 1e-12 else { return nil }
            let n = (box.world(mid + ca + da / d, cw + dw / d, 0) - box.world(mid + ca, cw, 0))
            return (r - d, n, box.world(mid + ca, cw, c.y))
        }
        // The centre inside: out along the nearest side.
        let outA = half - abs(a), outW = box.across - abs(w)
        if outA < outW {
            let sign: Double = a < 0 ? -1 : 1
            let n = box.world(mid + sign, w, 0) - box.world(mid, w, 0)
            return (outA + r, n, box.world(mid + sign * half, w, c.y))
        }
        let sign: Double = w < 0 ? -1 : 1
        let n = box.world(a + mid, sign, 0) - box.world(a + mid, 0, 0)
        return (outW + r, n, box.world(mid + a, sign * box.across, c.y))
    }

    /// The signed distance from a point to an upright cylinder (centre, radius, half height), and the unit direction from
    /// the cylinder towards the point.
    static func cylinderDistance(_ q: Point3, centre c: Point3, radius r: Double, halfHeight hh: Double) -> (distance: Double, normal: Point3) {
        let d = q - c
        let rho = (d.x * d.x + d.z * d.z).squareRoot()
        let radial = rho > 1e-12 ? Point3(d.x / rho, 0, d.z / rho) : Point3(1, 0, 0)
        let dx = rho - r, dy = abs(d.y) - hh
        let up = Point3(0, d.y >= 0 ? 1 : -1, 0)
        if dx > 0, dy > 0 {
            let l = (dx * dx + dy * dy).squareRoot()
            return (l, radial * (dx / l) + up * (dy / l))
        }
        return dx > dy ? (dx, radial) : (dy, up)
    }
}

// MARK: The machine's weight, as the scene draws it

/// Visual state only: offsets a scene adds when it draws the machine, so it seems to have weight. The true kinematics,
/// the grapple point, grips and limits never see them. Every offset is a damped spring that settles to zero.
public struct MachineVisual: Equatable, Sendable {
    /// The chassis' tilt (radians), about a point on the ground under the tracks' centre, in the tracks' frame:
    /// `pitch` positive lifts the front (the way the tracks face), `roll` positive lifts the right side.
    public private(set) var pitch = 0.0, roll = 0.0
    /// Added to the boom's angle when drawing (radians, positive raises the boom).
    public private(set) var boomBounce = 0.0
    /// The tracks' speeds (m/s, positive forward), and how far each has run since the start (m), for the treads.
    public private(set) var leftTrack = 0.0, rightTrack = 0.0
    public private(set) var leftTravel = 0.0, rightTravel = 0.0
    /// Where the drawn jaw point is against the true one (m, world frame): the tilt and the bounce together. A scene that
    /// draws a held pod in the drawn jaws adds this to the pod's position.
    public private(set) var jawOffset = Point3.zero

    // The lean as a vector in the tracks' frame (the machine's top displaced to the right / forward, radians) and its rate.
    var leanRight = 0.0, leanForward = 0.0, leanRateRight = 0.0, leanRateForward = 0.0
    var bounceRate = 0.0

    /// Chassis: natural frequency (Hz), damping ratio, the most it tilts (rad). Tracks' acceleration: rad/s of lean rate
    /// per m/s of speed change, at most `chassisKick` rad/s a step. Turning: rad per m/s² of sideways acceleration. The
    /// cab's swing: rad per (rad/s² × m of reach). A held pod: rad per metre of reach.
    public static let chassisHz = 1.0, chassisDamping = 0.35, maxTilt = 0.05
    public static let accelLean = 0.26, chassisKick = 0.2, turnLean = 0.01, swingLean = 0.004, loadLean = 0.0023
    /// Boom: natural frequency (Hz), damping ratio, the most it bounces (rad); kicks (rad/s): a grip sags it, a release
    /// lifts it; a sudden stop of the grapple's up/down gives `stopBounce` rad/s per m/s lost beyond normal braking.
    public static let boomHz = 1.6, boomDamping = 0.12, maxBounce = 0.02, gripKick = -0.06, releaseKick = 0.08, stopBounce = 0.12

    public init() {}

    /// One step: the machine's speeds before and after it, whether a pod is held, and what happened.
    mutating func update(machine m: Machine, before: MachineMotion, gripped: Bool, released: Bool, holding: Bool, seconds dt: Double) {
        guard dt > 0 else { return }
        let s = m.state, after = m.motion, l = m.limits
        // The tracks.
        let half = m.geometry.trackGauge / 2
        let moving = s.tracksMoving
        leftTrack = moving ? after.forward - after.yaw * half : 0
        rightTrack = moving ? after.forward + after.yaw * half : 0
        leftTravel += leftTrack * dt; rightTravel += rightTrack * dt

        // The chassis: a kick from the tracks' change of speed, a spring towards what turning, the swing and the load ask.
        let w = 2 * Double.pi * Self.chassisHz, z = Self.chassisDamping
        let kick = max(min(-Self.accelLean * (after.forward - before.forward), Self.chassisKick), -Self.chassisKick)
        leanRateForward += kick
        let reach = Machine.jaw(s, m.geometry).r
        let sideways = after.forward * after.yaw                                  // towards the left when positive
        let alpha = (after.swing - before.swing) / dt
        // Turning to the left leans the top to the right (outwards). The swing's reaction leans the house to its right when
        // the cab speeds up to the left; a held pod leans it towards the load. The house's frame turned into the tracks'.
        let houseRight = Self.swingLean * alpha * reach
        let houseForward = holding ? Self.loadLean * reach : 0
        let cap = Self.maxTilt * 0.7
        let targetRight = max(min(Self.turnLean * sideways + houseRight * cos(s.swing) - houseForward * sin(s.swing), cap), -cap)
        let targetForward = max(min(houseRight * sin(s.swing) + houseForward * cos(s.swing), cap), -cap)
        leanRateRight += (w * w * (targetRight - leanRight) - 2 * z * w * leanRateRight) * dt
        leanRateForward += (w * w * (targetForward - leanForward) - 2 * z * w * leanRateForward) * dt
        leanRight += leanRateRight * dt; leanForward += leanRateForward * dt
        if abs(leanRight) > Self.maxTilt { leanRight = max(min(leanRight, Self.maxTilt), -Self.maxTilt); leanRateRight = 0 }
        if abs(leanForward) > Self.maxTilt { leanForward = max(min(leanForward, Self.maxTilt), -Self.maxTilt); leanRateForward = 0 }
        pitch = -leanForward; roll = -leanRight

        // The boom.
        let wb = 2 * Double.pi * Self.boomHz, zb = Self.boomDamping
        if gripped { bounceRate += Self.gripKick }
        if released { bounceRate += Self.releaseKick }
        let lost = abs(before.up) - abs(after.up) - l.pointBrake * dt
        if lost > 1e-9, before.up != 0 { bounceRate += Self.stopBounce * lost * (before.up > 0 ? 1 : -1) }
        bounceRate += (-wb * wb * boomBounce - 2 * zb * wb * bounceRate) * dt
        boomBounce += bounceRate * dt
        if abs(boomBounce) > Self.maxBounce { boomBounce = max(min(boomBounce, Self.maxBounce), -Self.maxBounce); bounceRate = 0 }
        jawOffset = Self.drawnJaw(s, m.geometry, pitch: pitch, roll: roll, bounce: boomBounce) - Machine.grapplePoint(s, m.geometry)
    }

    /// The jaw point as drawn: the boom raised by `bounce`, the whole machine tilted about the ground under the tracks' centre.
    static func drawnJaw(_ s: MachineState, _ g: MachineGeometry, pitch: Double, roll: Double, bounce: Double) -> Point3 {
        var bounced = s
        bounced.boom += bounce
        let p = Machine.grapplePoint(bounced, g) - Point3(s.x, 0, s.z)
        let h = s.heading
        let right = Point3(cos(h), 0, -sin(h)), back = Point3(sin(h), 0, cos(h))
        func rotate(_ v: Point3, about k: Point3, _ a: Double) -> Point3 {
            // Rodrigues: v cos a + (k × v) sin a + k (k·v)(1 − cos a).
            let cross = Point3(k.y * v.z - k.z * v.y, k.z * v.x - k.x * v.z, k.x * v.y - k.y * v.x)
            return v * cos(a) + cross * sin(a) + k * (k.dot(v) * (1 - cos(a)))
        }
        return rotate(rotate(p, about: back, roll), about: right, pitch) + Point3(s.x, 0, s.z)
    }
}
