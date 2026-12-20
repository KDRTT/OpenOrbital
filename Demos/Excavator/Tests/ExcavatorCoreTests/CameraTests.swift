import Foundation
import Testing
@testable import ExcavatorCore

@Suite struct OrbitCameraTests {
    private func settled(_ s: MachineState = MachineState()) -> OrbitCamera {
        var c = OrbitCamera(); c.update(s, seconds: 0); return c
    }

    @Test func defaultViewIsFromTheSideAndAboveLookingAtTheWork() {
        let p = settled(Machine.rest).pose
        // Behind and to the right (the machine faces −z, the cab's window is on its left), well above.
        #expect(p.position.x > 8 && p.position.z > 5 && p.position.y > 8)
        #expect(abs(OrbitCamera.defaultYaw - 0.9) < 1e-9 && abs(OrbitCamera.defaultPitch - 0.6) < 1e-9 && OrbitCamera.defaultDistance == 20)
        #expect(p.target.z < 0)                                                 // looks ahead of the tracks, at the work
        #expect(p.fieldOfView == 50)
    }

    @Test func pitchAndDistanceStayInTheirLimits() {
        var c = settled()
        c.drag(dx: 0, dy: 100_000)
        #expect(c.pitch == OrbitCamera.pitchRange.upperBound)
        c.drag(dx: 0, dy: -1_000_000)
        #expect(c.pitch == OrbitCamera.pitchRange.lowerBound)
        c.zoom(by: 1000); #expect(c.distance == 45)
        c.zoom(by: 0.0001); #expect(c.distance == 7)
        c.zoom(by: .nan); c.zoom(by: -2); c.zoom(by: 0); #expect(c.distance == 7)
        c.drag(dx: .infinity, dy: .nan); #expect(c.pitch == OrbitCamera.pitchRange.lowerBound)
    }

    @Test func yawWrapsAllTheWayRound() {
        var c = settled()
        let start = c.yaw
        for _ in 0..<1000 { c.drag(dx: 10, dy: 0) }
        #expect(c.yaw > -Double.pi && c.yaw <= Double.pi)
        c = settled()
        c.drag(dx: 2 * .pi / OrbitCamera.radiansPerPoint, dy: 0)                // one full turn comes back
        #expect(abs(c.yaw - start) < 1e-9)
    }

    @Test func dragRightBringsTheCameraToTheLeft() {
        var c = settled()
        c.drag(dx: 50, dy: 0)
        #expect(c.pose.position.x < settled().pose.position.x)
    }

    @Test func neverUnderTheGround() {
        var c = settled()
        for pitchDrag in [-1e6, 0, 1e6] {
            for d in [0.0001, 1, 1000] {
                c.zoom(by: d); c.drag(dx: 37, dy: pitchDrag)
                #expect(c.pose.position.y >= OrbitCamera.minimumHeight)
            }
        }
        c.drag(dx: 0, dy: -1e6); c.zoom(by: 1e-6)
        #expect(c.pose.position.y > 1)                                          // the lowest pitch still looks over the ground
    }

    @Test func resetEasesBackAndADragCancelsIt() {
        var c = settled()
        c.drag(dx: 300, dy: 80); c.zoom(by: 0.4)
        c.reset()
        #expect(c.returning)
        c.update(MachineState(), seconds: 0.05)
        #expect(c.returning && c.distance != OrbitCamera.defaultDistance)       // smooth, not a jump
        for _ in 0..<200 { c.update(MachineState(), seconds: 0.05) }
        #expect(c == { var d = OrbitCamera(); d.update(MachineState(), seconds: 0); return d }())
        c.drag(dx: 40, dy: 0); c.reset(); c.drag(dx: 1, dy: 0)
        #expect(!c.returning)
    }

    @Test func followKeepsTheOffset() {
        var s = MachineState()
        var c = settled(s)
        c.drag(dx: 120, dy: 30); c.zoom(by: 0.7)
        let before = c.pose
        s.x = 8; s.z = -5                                                       // the machine drives; heading unchanged
        for _ in 0..<300 { c.update(s, seconds: 0.05) }
        let after = c.pose
        #expect(abs((after.position.x - after.target.x) - (before.position.x - before.target.x)) < 1e-6)
        #expect(abs((after.position.z - after.target.z) - (before.position.z - before.target.z)) < 1e-6)
        #expect(abs(after.position.y - before.position.y) < 1e-9)
        #expect(abs(after.target.x - before.target.x - 8) < 1e-3)
    }

    @Test func followIsSmoothAndTurnsWithTheCab() {
        var s = Machine.rest
        var c = settled(s)
        let before = c.pose
        s.swing = 2                                                             // the cab turns
        c.update(s, seconds: 0.05)
        #expect(c.followHeading > 0 && c.followHeading < 0.5 && c.yaw == OrbitCamera.defaultYaw)   // the view turns with it, smoothly…
        #expect(c.pose.target != before.target)                                 // …and its centre follows the grapple, smoothly
        let goal = Machine.grapplePoint(s)
        #expect(c.pose.target.flatDistance(to: before.target) < 0.5 * c.pose.target.flatDistance(to: goal) + 2)
        s.x = 10
        c.update(s, seconds: 0.05)
        #expect(c.followX > 0 && c.followX < 10)
    }

    @Test func turningTheTracksTurnsTheCameraTheShortWay() {
        var s = MachineState()
        s.heading = 3.0
        var c = settled(s)
        s.heading = -3.0                                                        // 0.28 rad the short way over ±π
        c.update(s, seconds: 0.05)
        #expect(abs(c.followHeading) > 2.9)
    }

    /// The view follows the cab's direction in the world: the tracks turning under a cab that keeps its world direction
    /// turn nothing; the cab turned half round puts the camera half round too, so it is behind the cab again.
    @Test func followsTheCabsWorldHeadingNotTheTracks() {
        var s = Machine.rest
        var c = settled(s)
        s.heading = 1; s.swing = -1                                             // tracks turn, cab keeps its world direction
        for _ in 0..<100 { c.update(s, seconds: 0.05) }
        #expect(abs(c.followHeading) < 1e-6)
        s.heading = 0; s.swing = .pi                                            // the cab faces backwards
        for _ in 0..<200 { c.update(s, seconds: 0.05) }
        #expect(abs(abs(c.followHeading) - .pi) < 1e-3)
        // From behind and to the side of the cab: the grapple is farther from the eye than the tracks are.
        let eye = c.pose.position
        #expect(eye.flatDistance(to: Machine.grapplePoint(s)) > eye.flatDistance(to: Point3(s.x, 0, s.z)))
    }

    /// Calm, never a whip: while the cab swings at its top speed the view trails it by under 35° and never turns faster
    /// than the cab; after the swing stops it catches up within 3 s, without overshooting.
    @Test func aCabSwingTurnsTheViewCalmly() {
        var s = Machine.rest
        var c = settled(s)
        var last = c.followHeading
        for _ in 0..<120 {                                                      // 2 s at 0.9 rad/s
            s.swing = Machine.wrap(s.swing + 0.9 / 60)
            c.update(s, seconds: 1 / 60)
            #expect(abs(Machine.wrap(c.followHeading - last)) <= 0.9 / 60 + 1e-9)
            last = c.followHeading
        }
        #expect(abs(Machine.wrap(s.swing - c.followHeading)) < 35 * Double.pi / 180)
        var behind = Machine.wrap(s.swing - c.followHeading)
        for _ in 0..<180 {
            c.update(s, seconds: 1 / 60)
            let gap = Machine.wrap(s.swing - c.followHeading)
            #expect(gap >= -1e-9 && gap <= behind + 1e-9)                       // no overshoot
            behind = gap
        }
        #expect(abs(behind) < 0.03)
    }
}

@Suite struct CabViewTests {
    @Test func eyeIsInTheCabAndTurnsWithTheHouse() {
        var s = MachineState()
        let e0 = CabView.eye(s)
        #expect(abs(e0.x - CabView.eyeRight) < 1e-9 && abs(e0.z - -CabView.eyeForward) < 1e-9 && e0.y == CabView.eyeHeight)
        s.swing = .pi / 2                                                       // the house turned left: its left side is now at the back
        let e1 = CabView.eye(s)
        #expect(abs(e1.x - -CabView.eyeForward) < 1e-9)
        #expect(abs(e1.z - -CabView.eyeRight) < 1e-9)                           // x was left (−0.72): now behind (+z)
        #expect(e1.z > 0)
    }

    @Test func eyeTravelsWithTheMachine() {
        var s = MachineState()
        s.x = 5; s.z = -3; s.heading = 0.7
        let a = CabView.eye(s)
        s.x += 2; s.z += 1
        let b = CabView.eye(s)
        #expect(abs(b.x - a.x - 2) < 1e-9 && abs(b.z - a.z - 1) < 1e-9 && a.y == b.y)
    }

    @Test func looksForwardAlongTheBoomAndDown() {
        var s = MachineState()
        let d = CabView().direction(s)
        #expect(d.z < -0.85 && d.y < 0 && d.x > 0)                              // ahead (−z), down, slightly towards the boom (right)
        #expect(abs(d.x * d.x + d.y * d.y + d.z * d.z - 1) < 1e-9)
        s.swing = .pi / 2
        let t = CabView().direction(s)
        #expect(t.x < -0.85)                                                    // the house faces left now: the gaze follows
    }

    @Test func lookingAroundIsLimitedAndCentres() {
        var v = CabView()
        v.drag(dx: 1e6, dy: -1e6)
        #expect(v.yaw == CabView.yawRange.upperBound && v.pitch == CabView.pitchRange.upperBound)
        v.drag(dx: -1e9, dy: 1e9)
        #expect(v.yaw == CabView.yawRange.lowerBound && v.pitch == CabView.pitchRange.lowerBound)
        v.centre()
        for _ in 0..<200 { v.update(seconds: 0.05) }
        #expect(v == CabView())
    }
}

@Suite struct CameraRigTests {
    @Test func toggleSwitchesBetweenOutsideAndCab() {
        var r = CameraRig()
        let s = MachineState()
        #expect(r.mode == .outside && r.pose(s).fieldOfView == 50)
        r.toggle()
        #expect(r.mode == .cab && r.pose(s).fieldOfView == CabView.fieldOfView && r.pose(s).position == CabView.eye(s))
        r.toggle()
        #expect(r.mode == .outside)
    }

    @Test func dragAndResetGoToTheCameraInUse() {
        var r = CameraRig()
        r.drag(dx: 100, dy: 0)
        #expect(r.orbit.yaw != OrbitCamera.defaultYaw && r.cab.yaw == 0)
        r.set(.cab)
        r.drag(dx: 100, dy: 0)
        let yaw = r.orbit.yaw
        #expect(r.cab.yaw > 0 && r.orbit.yaw == yaw)
        r.zoom(by: 0.2)
        #expect(r.orbit.distance == OrbitCamera.defaultDistance)                // zoom does nothing in the cab
        r.reset()
        for _ in 0..<200 { r.update(MachineState(), seconds: 0.05) }
        #expect(r.cab == CabView())
    }

    @Test func enteringTheCabLooksStraightAhead() {
        var r = CameraRig()
        r.set(.cab); r.drag(dx: 200, dy: 100); r.set(.outside); r.set(.cab)
        #expect(r.cab == CabView())
    }
}

/// The horizon stays level: the camera's right vector has no vertical part, in both views, for every view the mouse can
/// give, wherever the machine stands and turns, and while a reset eases back.
@Suite struct HorizonTests {
    private func level(_ pose: CameraPose) {
        let a = pose.axes
        #expect(abs(a.right.y) < 1e-12)
        #expect(a.up.y > 0)                                                     // never upside down
        let dot = a.right.x * a.back.x + a.right.y * a.back.y + a.right.z * a.back.z
        #expect(abs(dot) < 1e-9)
        let length = (a.right.x * a.right.x + a.right.z * a.right.z).squareRoot()
        #expect(abs(length - 1) < 1e-9)
        // The camera looks at its target: −back points from the eye to the target.
        let d = (pose.target.x - pose.position.x, pose.target.y - pose.position.y, pose.target.z - pose.position.z)
        let n = (d.0 * d.0 + d.1 * d.1 + d.2 * d.2).squareRoot()
        #expect(abs(d.0 / n + a.back.x) < 1e-9 && abs(d.1 / n + a.back.y) < 1e-9 && abs(d.2 / n + a.back.z) < 1e-9)
    }

    @Test func outsideAtEveryYawPitchAndHeading() {
        for heading in stride(from: -3.0, through: 3.0, by: 1.0) {
            var s = MachineState(); s.heading = heading; s.x = heading * 3; s.swing = -heading / 2
            for yaw in stride(from: -Double.pi, through: Double.pi, by: 0.4) {
                for pitch in [0.0, 0.07, 0.3, 0.9, 1.4, 1.48, 2.0] {
                    var rig = CameraRig()
                    rig.place(yaw: yaw, pitch: pitch, distance: 6 + abs(yaw) * 10)
                    rig.update(s, seconds: 0)
                    level(rig.pose(s))
                }
            }
        }
    }

    @Test func whileDrivingAndEasingBack() {
        var rig = CameraRig()
        var machine = Machine()
        rig.drag(dx: 300, dy: -50)
        rig.reset()
        for _ in 0..<240 {
            machine.step(arm: .zero, drive: DriveInput(drive: 1, steer: 0.7, turnCab: 1), seconds: 1 / 60)
            rig.update(machine.state, seconds: 1 / 60)
            level(rig.pose(machine.state))
        }
    }

    @Test func inTheCabLookingAroundWhileTheCabTurns() {
        var rig = CameraRig(mode: .cab)
        var s = MachineState()
        for dx in stride(from: -20_000.0, through: 20_000, by: 2500) {
            for dy in stride(from: -10_000.0, through: 10_000, by: 2500) {
                rig.drag(dx: dx, dy: dy)
                for swing in stride(from: -3.0, through: 3.0, by: 0.75) {
                    s.swing = swing; s.heading = swing / 3
                    level(rig.pose(s))
                }
            }
        }
    }
}
