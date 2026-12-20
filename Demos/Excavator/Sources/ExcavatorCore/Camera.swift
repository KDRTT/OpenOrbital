import Foundation

/// Where the camera is, what it looks at and how wide it sees (vertical field of view, degrees).
public struct CameraPose: Equatable, Sendable {
    public var position: Point3
    public var target: Point3
    public var fieldOfView: Double

    /// The camera's axes in the world, built from position and target with the world's up (0, 1, 0), so it never rolls:
    /// `right` is always level and the horizon stays level. `back` points from the target to the eye (the camera looks
    /// along −back, as SceneKit's cameras look along their −z).
    public var axes: (right: (x: Double, y: Double, z: Double), up: (x: Double, y: Double, z: Double), back: (x: Double, y: Double, z: Double)) {
        var b = (x: position.x - target.x, y: position.y - target.y, z: position.z - target.z)
        let length = (b.x * b.x + b.y * b.y + b.z * b.z).squareRoot()
        if length > 1e-9, length.isFinite { b = (b.x / length, b.y / length, b.z / length) } else { b = (0, 0, 1) }
        // right = up × back, with up = (0, 1, 0): (b.z, 0, −b.x). Straight down or up has no heading: keep facing −z.
        var r = (x: b.z, y: 0.0, z: -b.x)
        let flat = (r.x * r.x + r.z * r.z).squareRoot()
        if flat > 1e-6 { r = (r.x / flat, 0, r.z / flat) } else { r = (1, 0, 0) }
        // up = back × right
        let u = (x: b.y * r.z - b.z * r.y, y: b.z * r.x - b.x * r.z, z: b.x * r.y - b.y * r.x)
        return (r, u, b)
    }
}

/// The outside camera: it orbits the WORK, a point between the tracks and the grapple, and follows the machine. Pure:
/// the view only feeds it mouse movements.
///
/// **Frame of reference: the cab's heading in the world** (the tracks' heading plus the cab's turn), followed smoothly
/// (`headingLag`), because the arm's controls are the cab's: from behind and to the side of the cab, pushing the arm cap
/// away moves the grapple away from the viewer and "jaws right" is the screen's right, at every cab angle. Tracks turning
/// under a cab that keeps its world direction turn nothing. `yaw` is the angle from "straight behind the cab"; positive
/// puts the camera to the cab's right. The orbit's centre is `workShare` of the way from the
/// tracks to the grapple's point on the ground, followed quickly (`centreLag`), so the grapple stays in view when the cab
/// turns. The eye never comes closer than `clearance` to the tracks' centre.
public struct OrbitCamera: Equatable, Sendable {
    /// From the side and above: to the right of the boom (the cab's window is on the left), looking down at the work.
    public static let defaultYaw = 0.9
    public static let defaultPitch = 0.6                // about 34°
    public static let defaultDistance = 20.0
    /// From just above the ground to nearly straight down.
    public static let pitchRange = (4.0 * Double.pi / 180)...(85.0 * Double.pi / 180)
    public static let distanceRange = 7.0...45.0
    /// The orbit's centre: this share of the way from the tracks to the grapple, this high.
    public static let workShare = 0.6
    public static let pivotHeight = 1.0
    /// Time constants of the following: the centre, and the cab's world heading. 0.6 s: at the cab's top speed (0.9 rad/s)
    /// the view trails it by about 30°, so a swing reads as the cab turning in a calmer world, and a swing that stops is
    /// caught up in about 2 s without overshoot (first order, never a whip).
    public static let centreLag = 0.4, headingLag = 0.6
    /// The camera never goes lower than this, nor closer than `clearance` to the tracks' centre (on the ground).
    public static let minimumHeight = 0.6
    public static let clearance = 5.0
    /// Radians of turn for one point of drag.
    public static let radiansPerPoint = 0.008
    /// The finish: how long the view takes to frame the lander, from where, and how far up it follows it.
    public static let finaleTime = 3.5, finaleDistance = 26.0, finaleEyeHeight = 3.0, finaleFollowUp = 30.0
    /// The finish looks this far above the lander, so the lander sits below the window's banner.
    public static let finaleLookAbove = 4.0

    /// Turns left/right, wrapped to −π…π. 0 is behind the cab.
    public private(set) var yaw = OrbitCamera.defaultYaw
    public private(set) var pitch = OrbitCamera.defaultPitch
    public private(set) var distance = OrbitCamera.defaultDistance
    /// Reset in progress: the view eases back to the default until the user drags again.
    public private(set) var returning = false

    /// The followed tracks (smoothed), the cab's world heading (smoothed), and the orbit's centre on the ground.
    public private(set) var followX = 0.0, followZ = 0.0, followHeading = 0.0
    public private(set) var centreX = 0.0, centreZ = 0.0
    /// The finish: how far the view has gone to the lander (0…1), and the place it frames it from.
    public private(set) var finale = 0.0
    private var finaleEye: Point3?
    private var finaleTarget: Point3?
    private var ready = false

    public init() {}

    static func wrap(_ a: Double) -> Double { atan2(sin(a), cos(a)) }

    /// A drag of the mouse: `dx` points to the right, `dy` points down. Grabbing the scene: dragging right brings the
    /// camera round to the left; dragging down lifts the camera.
    public mutating func drag(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        returning = false
        yaw = Self.wrap(yaw - dx * Self.radiansPerPoint)
        pitch = min(max(pitch + dy * Self.radiansPerPoint, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
    }

    /// Scroll or pinch: a factor above 1 moves away, below 1 comes closer.
    public mutating func zoom(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        returning = false
        distance = min(max(distance * factor, Self.distanceRange.lowerBound), Self.distanceRange.upperBound)
    }

    /// Brings the default view back, smoothly (see `update`).
    public mutating func reset() { returning = true }

    /// Puts the view at a place, as if the mouse had put it there (for pictures and playtests); limits as for a drag.
    public mutating func place(yaw: Double? = nil, pitch: Double? = nil, distance: Double? = nil) {
        returning = false
        if let yaw, yaw.isFinite { self.yaw = Self.wrap(yaw) }
        if let pitch, pitch.isFinite { self.pitch = min(max(pitch, Self.pitchRange.lowerBound), Self.pitchRange.upperBound) }
        if let distance, distance.isFinite { self.distance = min(max(distance, Self.distanceRange.lowerBound), Self.distanceRange.upperBound) }
    }

    /// Follows the machine and the work; eases the view back when a reset is under way; at the finish (`lander` is the
    /// lander's place, risen) eases to frame the lander and follows it up a little, until `lander` is nil again.
    public mutating func update(_ s: MachineState, grapple: Point3, lander: Point3? = nil, seconds: Double) {
        let dt = seconds.isFinite ? min(max(seconds, 0), 0.1) : 0
        let k = ready && dt > 0 ? 1 - exp(-dt / Self.centreLag) : 1
        let kh = ready && dt > 0 ? 1 - exp(-dt / Self.headingLag) : 1
        followX += (s.x - followX) * k
        followZ += (s.z - followZ) * k
        let cabHeading = s.heading + s.swing
        followHeading = Self.wrap(followHeading + Self.wrap(cabHeading - followHeading) * kh)
        let work = (x: s.x + (grapple.x - s.x) * Self.workShare, z: s.z + (grapple.z - s.z) * Self.workShare)
        centreX += (work.x - centreX) * k
        centreZ += (work.z - centreZ) * k
        ready = true

        if let lander {
            if finaleEye == nil {
                let eye = normalPose.position
                var a = atan2(eye.z - lander.z, eye.x - lander.x)
                if !a.isFinite { a = 0 }
                finaleEye = Point3(lander.x + cos(a) * Self.finaleDistance, Self.finaleEyeHeight, lander.z + sin(a) * Self.finaleDistance)
            }
            finaleTarget = Point3(lander.x, 2.5 + Self.finaleLookAbove + min(lander.y, Self.finaleFollowUp), lander.z)
            finale = dt > 0 ? min(finale + dt / Self.finaleTime, 1) : finale
        } else if finale > 0 {
            finale = max(finale - dt / 1.0, 0)
            if finale == 0 { finaleEye = nil; finaleTarget = nil }
        }

        guard returning else { return }
        let r = 1 - exp(-dt * 6)
        yaw = Self.wrap(yaw + Self.wrap(Self.defaultYaw - yaw) * r)
        pitch += (Self.defaultPitch - pitch) * r
        distance += (Self.defaultDistance - distance) * r
        if abs(Self.wrap(Self.defaultYaw - yaw)) < 1e-3, abs(Self.defaultPitch - pitch) < 1e-3, abs(Self.defaultDistance - distance) < 1e-2 {
            yaw = Self.defaultYaw; pitch = Self.defaultPitch; distance = Self.defaultDistance; returning = false
        }
    }

    /// Follows a machine, its grapple where its pose puts it.
    public mutating func update(_ s: MachineState, seconds: Double) { update(s, grapple: Machine.grapplePoint(s), seconds: seconds) }

    /// The orbit's centre now.
    public var pivot: Point3 { Point3(centreX, Self.pivotHeight, centreZ) }

    /// The orbit's pose, before the finish's framing.
    var normalPose: CameraPose {
        let c = pivot
        let around = followHeading + yaw
        let flat = distance * cos(pitch)
        var eye = Point3(c.x + sin(around) * flat, max(c.y + distance * sin(pitch), Self.minimumHeight), c.z + cos(around) * flat)
        // Never into the machine: pushed out from the tracks' centre, on the ground's plane.
        let dx = eye.x - followX, dz = eye.z - followZ, d = (dx * dx + dz * dz).squareRoot()
        if d < Self.clearance {
            let a = d > 1e-6 ? atan2(dz, dx) : around - .pi / 2
            eye.x = followX + cos(a) * Self.clearance
            eye.z = followZ + sin(a) * Self.clearance
        }
        return CameraPose(position: eye, target: c, fieldOfView: 50)
    }

    public var pose: CameraPose {
        let p = normalPose
        guard finale > 0, let eye = finaleEye, let target = finaleTarget else { return p }
        let e = finale * finale * (3 - 2 * finale)
        func mix(_ a: Point3, _ b: Point3) -> Point3 { Point3(a.x + (b.x - a.x) * e, a.y + (b.y - a.y) * e, a.z + (b.z - a.z) * e) }
        return CameraPose(position: mix(p.position, eye), target: mix(p.target, target), fieldOfView: 50)
    }
}

/// The view from the cab: the operator's eye in the house, looking along the boom a little down.
public struct CabView: Equatable, Sendable {
    /// The eye in the house's frame: to the left of the boom, in the cab, ahead of its middle.
    public static let eyeRight = -1.0, eyeForward = 0.25, eyeHeight = 3.1
    /// Looks down at the work, a little to the right, so the boom runs up the picture's right side instead of covering
    /// its middle.
    public static let basePitch = -0.42, baseYaw = 0.2
    public static let fieldOfView = 60.0
    public static let yawRange = (-60.0 * Double.pi / 180)...(60.0 * Double.pi / 180)
    public static let pitchRange = (-35.0 * Double.pi / 180)...(25.0 * Double.pi / 180)

    /// How far the operator has looked away from the boom: positive yaw is to the right, positive pitch is up.
    public private(set) var yaw = 0.0, pitch = 0.0
    public private(set) var returning = false

    public init() {}

    /// A drag looks around: right looks right, down looks down.
    public mutating func drag(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        returning = false
        yaw = min(max(yaw + dx * OrbitCamera.radiansPerPoint, Self.yawRange.lowerBound), Self.yawRange.upperBound)
        pitch = min(max(pitch - dy * OrbitCamera.radiansPerPoint, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
    }

    public mutating func centre() { returning = true }
    mutating func snapCentre() { yaw = 0; pitch = 0; returning = false }

    public mutating func update(seconds: Double) {
        guard returning else { return }
        let r = 1 - exp(-min(max(seconds.isFinite ? seconds : 0, 0), 0.1) * 6)
        yaw -= yaw * r; pitch -= pitch * r
        if abs(yaw) < 1e-3, abs(pitch) < 1e-3 { snapCentre() }
    }

    /// The eye, in the world: the house's turn and the tracks' travel carry it.
    public static func eye(_ s: MachineState) -> Point3 {
        let f = s.heading + s.swing
        let forward = (x: -sin(f), z: -cos(f))
        let right = (x: cos(f), z: -sin(f))
        return Point3(s.x + forward.x * eyeForward + right.x * eyeRight, eyeHeight, s.z + forward.z * eyeForward + right.z * eyeRight)
    }

    /// The unit direction of the gaze in the world.
    public func direction(_ s: MachineState) -> (x: Double, y: Double, z: Double) {
        let a = s.heading + s.swing - (Self.baseYaw + yaw)                    // positive angles turn left, looking right turns back
        let p = Self.basePitch + pitch
        return (-sin(a) * cos(p), sin(p), -cos(a) * cos(p))
    }

    public func pose(_ s: MachineState) -> CameraPose {
        let e = Self.eye(s), d = direction(s)
        return CameraPose(position: e, target: Point3(e.x + d.x * 10, e.y + d.y * 10, e.z + d.z * 10), fieldOfView: Self.fieldOfView)
    }
}

public enum ViewMode: String, Sendable { case outside, cab }

/// Both cameras and which one is on. The drag, scroll and reset of the window go here.
public struct CameraRig: Equatable, Sendable {
    public private(set) var mode = ViewMode.outside
    public private(set) var orbit = OrbitCamera()
    public private(set) var cab = CabView()
    /// Whether the user has moved each camera yet (the window's hint stays until then).
    public private(set) var movedOutside = false, movedCab = false

    public init(mode: ViewMode = .outside) { self.mode = mode }

    /// The hint under the view switch, until the camera in use has been moved once.
    public func hint(reset: String) -> String? {
        switch mode {
        case .outside: return movedOutside ? nil : "Drag: orbit · Scroll: zoom · \(reset): reset"
        case .cab: return movedCab ? nil : "Drag: look around"
        }
    }

    public mutating func set(_ mode: ViewMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        if mode == .cab { cab.snapCentre() }
    }
    public mutating func toggle() { set(mode == .outside ? .cab : .outside) }

    public mutating func drag(dx: Double, dy: Double) {
        if mode == .outside { orbit.drag(dx: dx, dy: dy); movedOutside = true } else { cab.drag(dx: dx, dy: dy); movedCab = true }
    }
    /// Zoom does nothing in the cab.
    public mutating func zoom(by factor: Double) { if mode == .outside { orbit.zoom(by: factor); movedOutside = true } }
    public mutating func reset() { if mode == .outside { orbit.reset() } else { cab.centre() } }
    public mutating func place(yaw: Double? = nil, pitch: Double? = nil, distance: Double? = nil) {
        orbit.place(yaw: yaw, pitch: pitch, distance: distance)
    }

    /// Follows the machine; `grapple` is the grapple's point (the work), `lander` the lander's place at the finish.
    public mutating func update(_ s: MachineState, grapple: Point3? = nil, lander: Point3? = nil, seconds: Double) {
        orbit.update(s, grapple: grapple ?? Machine.grapplePoint(s), lander: lander, seconds: seconds)
        cab.update(seconds: seconds)
    }

    /// Follows the site: the work, and the finish.
    public mutating func update(_ site: Site, seconds: Double) {
        update(site.machine.state, grapple: site.machine.grapplePoint, lander: site.finale, seconds: seconds)
    }

    public func pose(_ s: MachineState) -> CameraPose { mode == .outside ? orbit.pose : cab.pose(s) }
}
