import Foundation

// The grapple's true shape (its head and three tines), the cargo rack, and the shape tests on them (CONTROLS.md,
// section 8). The scene draws exactly these shapes; the physics and the machine's limits use them.

/// The grapple: a head on the wrist and three tines round the grapple's axis. Lengths in metres along the axis, measured
/// from the wrist (the arm's tip) towards the jaw point.
public enum Grapple {
    /// The head: a capsule (a cylinder with round ends) of this radius on the axis, from `headTop` (above the wrist) to
    /// the wrist; its lowest point is `hinge` below the wrist, where the tines hang from.
    public static let headRadius = 0.15, headTop = -0.05
    public static var hinge: Double { headRadius }
    /// Each tine: a capsule of radius `tineRadius`, parallel to the axis, from the hinge plane to the jaw plane
    /// (`tineLength` long), at `tineOffset(opening)` from the axis; a link (the same radius) joins it to the head at the
    /// hinge plane, from `linkFrom` out to the tine. The three stand at 120° apart.
    public static let tineRadius = 0.04, tineLength = 0.75, tines = 3, linkFrom = 0.1
    /// The clear width between the tines (the diameter of the circle they leave free round the axis): `closedAperture`
    /// closed, `openAperture` fully open, straight in between.
    public static let closedAperture = 0.06, openAperture = 1.0
    public static func aperture(_ opening: Double) -> Double {
        closedAperture + (openAperture - closedAperture) * min(max(opening, 0), 1)
    }
    /// The distance of each tine's centre line from the axis.
    public static func tineOffset(_ opening: Double) -> Double { aperture(opening) / 2 + tineRadius }
    /// The opening at which the tines touch a pod's side (the aperture is the pod's diameter): the jaws stop there on a
    /// pod and stay there while it is held. Only on nothing do they close further.
    public static let holdOpening = (2 * Pod.radius - closedAperture) / (openAperture - closedAperture)
    /// How far a pod's axis may be from the grapple's axis and still be between the tines (0 at the hold opening).
    public static func fit(_ opening: Double) -> Double { aperture(opening) / 2 - Pod.radius }
    /// A held pod's centre lies on the grapple's axis, this far from the jaw point towards the head (fixed for each
    /// grip, chosen at the grip within this range; negative: beyond the jaw point).
    public static let holdOffsets = -0.15...0.38

    public enum Part: Equatable, Sendable { case boom, arm, head, tine(Int), link(Int) }

    /// The grapple's place in the world in one pose.
    public struct Pose: Equatable, Sendable {
        /// The wrist (arm's tip), the axis (unit, wrist → jaw point), the jaw point.
        public var wrist, axis, jaw: Point3
        /// Two unit vectors across the axis: `across` (the house's right, turned by the side tilt) and `normal` (in the
        /// house's plane, square to the axis). Tine k stands in the direction cos a·across + sin a·normal, a = k·120° − turn.
        public var across, normal: Point3
        public var opening, turn: Double

        public func tineDirection(_ k: Int) -> Point3 {
            let a = Double(k) * 2 * Double.pi / Double(Grapple.tines) - turn
            return across * cos(a) + normal * sin(a)
        }
        /// Tine k from the hinge plane to its tip.
        public func tine(_ k: Int) -> (top: Point3, tip: Point3) {
            let out = tineDirection(k) * Grapple.tineOffset(opening)
            return (wrist + axis * Grapple.hinge + out, jaw + out)
        }
        public func link(_ k: Int) -> (inner: Point3, outer: Point3) {
            let d = tineDirection(k), h = wrist + axis * Grapple.hinge
            return (h + d * Grapple.linkFrom, h + d * Grapple.tineOffset(opening))
        }
        /// The head's and the tines' capsules.
        public var capsules: [(part: Part, a: Point3, b: Point3, radius: Double)] {
            var list: [(Part, Point3, Point3, Double)] = [(.head, wrist + axis * Grapple.headTop, wrist, Grapple.headRadius)]
            for k in 0..<Grapple.tines {
                let t = tine(k), l = link(k)
                list.append((.tine(k), t.top, t.tip, Grapple.tineRadius))
                list.append((.link(k), l.inner, l.outer, Grapple.tineRadius))
            }
            return list
        }
        /// The lowest point of the head and the tines.
        public var lowest: Double {
            capsules.map { min($0.a.y, $0.b.y) - $0.radius }.min() ?? jaw.y
        }
    }
}

/// The cargo rack: an open shelf with two slots, one above the other, each holding a pod lying on its side with its front
/// end sticking out. It is square to the world: its front faces +z (towards the start), across is +x.
public enum Rack {
    /// The middle of its front edge on the ground.
    public static let front = Point3(-1.5, 0, -11)
    /// The slots' axis, out of the front (unit).
    public static let out = Point3(0, 0, 1)
    /// As a heading (the machine's convention: the direction (−sin h, 0, −cos h)): the front faces heading π.
    public static let heading = Double.pi
    /// The slots' axes' heights (the lower, the upper), and how much of a pod sticks out of the front.
    public static let slotHeights = [1.05, 2.10]
    public static let sticksOut = Pod.height / 3
    /// The pods' place in a slot: the centre, `sticksOut` out of the front.
    public static func seat(_ slot: Int) -> Point3 {
        Point3(front.x, slotHeights[slot], front.z + sticksOut - Pod.height / 2)
    }
    /// The slots' mouths are open this deep (m) for the tines; the cradles behind hold the pods.
    public static let mouth = 0.25
    /// Width, depth and height of the whole rack.
    public static let width = 1.9, depth = 0.9, height = 2.95

    /// A box, square to the world.
    public struct Box: Equatable, Sendable {
        public var name: String
        public var min, max: Point3
        public func contains(_ p: Point3, margin: Double = 0) -> Bool {
            p.x > min.x - margin && p.x < max.x + margin && p.y > min.y - margin && p.y < max.y + margin && p.z > min.z - margin && p.z < max.z + margin
        }
        /// The distance from a point to the box (0 inside).
        public func distance(_ p: Point3) -> Double {
            let dx = Swift.max(min.x - p.x, 0, p.x - max.x), dy = Swift.max(min.y - p.y, 0, p.y - max.y), dz = Swift.max(min.z - p.z, 0, p.z - max.z)
            return (dx * dx + dy * dy + dz * dz).squareRoot()
        }
    }

    /// A box from the rack's own measures: across (+x), depth (into the rack, −z), height.
    static func box(_ name: String, across: ClosedRange<Double>, depth: ClosedRange<Double>, y: ClosedRange<Double>) -> Box {
        Box(name: name, min: Point3(front.x + across.lowerBound, y.lowerBound, front.z - depth.upperBound),
            max: Point3(front.x + across.upperBound, y.upperBound, front.z - depth.lowerBound))
    }

    /// The rack's parts, in the world: what the scene draws and what the grapple, the arm, a held pod and the machine meet.
    public static let boxes: [Box] = [
        box("left wall", across: -0.95 ... -0.75, depth: 0...depth, y: 0...height),
        box("right wall", across: 0.75...0.95, depth: 0...depth, y: 0...height),
        box("back", across: -0.75...0.75, depth: 0.8...depth, y: 0...height),
        box("roof", across: -0.75...0.75, depth: 0...0.8, y: 2.85...height),
        box("base", across: -0.75...0.75, depth: 0...0.8, y: 0...0.40),
        box("lower cradle", across: -0.75...0.75, depth: mouth...0.8, y: 0.40...0.70),
        box("shelf", across: -0.75...0.75, depth: mouth...0.8, y: 1.52...1.75),
    ]
    /// The whole rack as one block: what loose pods and the tracks meet (no pod can be thrown into a slot).
    public static let block = box("rack", across: -0.95...0.95, depth: 0...depth, y: 0...height)
    /// The centre of the rack and a radius round everything in it, for quick tests.
    static let centre = Point3(front.x, height / 2, front.z - depth / 2)
    static let bound = 1.9
}

/// A held pod's shape in the world, and points on it for the shape tests.
public struct PodShape: Equatable, Sendable {
    public var centre: Point3
    /// From its bottom to its top (unit).
    public var axis: Point3

    /// Points on its surface: both end rims, the middle ring, both end centres.
    public var samples: [Point3] {
        let (u, v) = Shapes.across(axis)
        var list: [Point3] = []
        for k in 0..<12 {
            let a = Double(k) * Double.pi / 6
            let ring = (u * cos(a) + v * sin(a)) * Pod.radius
            for along in [-Pod.height / 2, 0, Pod.height / 2] { list.append(centre + axis * along + ring) }
        }
        list.append(centre + axis * (Pod.height / 2)); list.append(centre - axis * (Pod.height / 2))
        return list
    }

    /// Its lowest point's height.
    public var lowest: Double {
        let c = min(abs(axis.y), 1), s = (1 - c * c).squareRoot()
        return centre.y - Pod.height / 2 * c - Pod.radius * s
    }
}

extension Shapes {
    /// Two unit vectors square to a unit vector and to each other.
    static func across(_ a: Point3) -> (Point3, Point3) {
        let helper = abs(a.y) < 0.9 ? Point3(0, 1, 0) : Point3(1, 0, 0)
        var u = Point3(helper.y * a.z - helper.z * a.y, helper.z * a.x - helper.x * a.z, helper.x * a.y - helper.y * a.x)
        u = u * (1 / max(u.length, 1e-12))
        let v = Point3(a.y * u.z - a.z * u.y, a.z * u.x - a.x * u.z, a.x * u.y - a.y * u.x)
        return (u, v)
    }

    /// The signed distance from a point to a cylinder of any axis, and the unit direction from it towards the point.
    static func cylinderDistance(_ q: Point3, centre c: Point3, axis: Point3, radius r: Double, halfHeight hh: Double) -> (distance: Double, normal: Point3) {
        let d = q - c
        let along = d.dot(axis)
        let radialVector = d - axis * along
        let rho = radialVector.length
        let radial = rho > 1e-12 ? radialVector * (1 / rho) : Shapes.across(axis).0
        let dx = rho - r, dy = abs(along) - hh
        let up = axis * (along >= 0 ? 1 : -1)
        if dx > 0, dy > 0 {
            let l = (dx * dx + dy * dy).squareRoot()
            return (l, radial * (dx / l) + up * (dy / l))
        }
        return dx > dy ? (dx, radial) : (dy, up)
    }

    /// How deep a capsule is in a cylinder (0 when apart), where along the capsule (0…1), and the unit direction from the
    /// cylinder towards the capsule there. Sampled every 3 cm along the capsule.
    static func capsuleInCylinder(a: Point3, b: Point3, radius: Double, centre: Point3, axis: Point3) -> (depth: Double, t: Double, normal: Point3)? {
        let ab = b - a, length = ab.length
        // Far apart: no contact (a pod's corners are within 0.5 m of its centre).
        let along = length > 1e-12 ? min(max((centre - a).dot(ab) / (length * length), 0), 1) : 0
        guard (a + ab * along - centre).length < radius + 0.5 else { return nil }
        let n = max(2, Int(length / 0.03) + 1)
        var best: (distance: Double, normal: Point3, t: Double)?
        for k in 0..<n {
            let t = Double(k) / Double(n - 1)
            let s = cylinderDistance(a + ab * t, centre: centre, axis: axis, radius: Pod.radius, halfHeight: Pod.height / 2)
            if best == nil || s.distance < best!.distance { best = (s.distance, s.normal, t) }
        }
        guard let b = best, b.distance < radius else { return nil }
        return (radius - b.distance, b.t, b.normal)
    }

    /// Whether a capsule touches a box (sampled every 3 cm).
    static func capsuleInBox(a: Point3, b: Point3, radius: Double, _ box: Rack.Box) -> Bool {
        let ab = b - a, n = max(2, Int(ab.length / 0.03) + 1)
        for k in 0..<n where box.distance(a + ab * (Double(k) / Double(n - 1))) < radius { return true }
        return false
    }

    /// Two boxes in plan (a machine's box and a world-square one) overlap (separating axes).
    static func boxesOverlap(_ m: MachineColliders.Box, _ r: Rack.Box) -> Bool {
        let mid = (m.alongMin + m.alongMax) / 2, half = (m.alongMax - m.alongMin) / 2
        let c = m.world(mid, 0, 0)
        let f = Point3(-sin(m.angle), 0, -cos(m.angle)), rt = Point3(cos(m.angle), 0, -sin(m.angle))
        let rc = Point3((r.min.x + r.max.x) / 2, 0, (r.min.z + r.max.z) / 2), rh = ((r.max.x - r.min.x) / 2, (r.max.z - r.min.z) / 2)
        let d = rc - c
        for axis in [f, rt, Point3(1, 0, 0), Point3(0, 0, 1)] {
            let projM = half * abs(f.dot(axis)) + m.across * abs(rt.dot(axis))
            let projR = rh.0 * abs(axis.x) + rh.1 * abs(axis.z)
            if abs(d.dot(axis)) >= projM + projR { return false }
        }
        return true
    }
}
