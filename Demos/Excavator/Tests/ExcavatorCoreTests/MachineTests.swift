import Foundation
import Testing
@testable import ExcavatorCore

@Suite struct HandTests {
    /// The stream's frame (x right, y away, z up; rx positive = tilted back, ry positive = tilted right, rz positive =
    /// twisted anticlockwise) to each hand, axis by axis, both signs.
    @Test func armSigns() {
        #expect(Response.arm(StreamAxes(y: 1)) == ArmInput(out: 1))              // push away: out
        #expect(Response.arm(StreamAxes(y: -1)) == ArmInput(out: -1))
        #expect(Response.arm(StreamAxes(z: 1)) == ArmInput(up: 1))               // lift: up
        #expect(Response.arm(StreamAxes(z: -1)) == ArmInput(up: -1))
        #expect(Response.arm(StreamAxes(rx: -1)) == ArmInput(tilt: 1))           // tilted forward: curl (tilt in)
        #expect(Response.arm(StreamAxes(rx: 1)) == ArmInput(tilt: -1))
        #expect(Response.arm(StreamAxes(rz: -1)) == ArmInput(rotate: 1))         // clockwise: rotate right
        #expect(Response.arm(StreamAxes(rz: 1)) == ArmInput(rotate: -1))
        #expect(Response.arm(StreamAxes(x: 1)).isZero)                           // a slide sideways: not used
        #expect(Response.arm(StreamAxes(ry: 1)) == ArmInput(side: 1))            // the cap tilted right: the jaws go to the cab's right
        #expect(Response.arm(StreamAxes(ry: -1)) == ArmInput(side: -1))
        #expect(ArmInput(cap: StreamAxes(y: 0.5, z: 0.2, rx: -0.3, rz: 0.4)) == ArmInput(out: 0.5, up: 0.2, tilt: 0.3, rotate: -0.4))
    }

    @Test func driveSigns() {
        #expect(Response.drive(StreamAxes(y: 1)) == DriveInput(drive: 1))
        #expect(Response.drive(StreamAxes(rx: -1)) == DriveInput(drive: 1))      // tilt forward drives too
        #expect(Response.drive(StreamAxes(rx: 1)) == DriveInput(drive: -1))
        #expect(Response.drive(StreamAxes(x: 1)) == DriveInput(steer: 1))        // slide right: steer right
        #expect(Response.drive(StreamAxes(ry: -1)) == DriveInput(steer: -1))     // tilt left: steer left
        #expect(Response.drive(StreamAxes(rz: 1)) == DriveInput(turnCab: 1))     // anticlockwise: cab left
        #expect(Response.drive(StreamAxes(rz: -1)) == DriveInput(turnCab: -1))
        #expect(Response.drive(StreamAxes(z: 1)).isZero)                         // lift: not used
    }

    @Test func deadZonesAndSlowStart() {
        #expect(Response.shape(0.1, deadZone: Response.slideDeadZone) == 0)
        #expect(Response.arm(StreamAxes(y: 0.1, z: -0.1, rx: 0.12, rz: 0.15)).isZero)          // each inside its own dead zone
        #expect(!Response.arm(StreamAxes(y: 0.11)).isZero && !Response.arm(StreamAxes(rz: 0.16)).isZero)
        #expect(Response.arm(StreamAxes(rz: 0.14)).isZero && Response.drive(StreamAxes(rx: 0.11, ry: 0.11)).isZero)
        let half = Response.shape(0.55, deadZone: 0.1)
        #expect(half > 0.2 && half < 0.3)                                        // slower than linear in the middle
        #expect(Response.shape(-0.55, deadZone: 0.1) == -half)
        #expect(Response.shape(4, deadZone: 0.1) == 1 && Response.shape(-4, deadZone: 0.1) == -1)   // clamped after the user's speed
        #expect(Response.shape(.nan, deadZone: 0.1) == 0 && Response.shape(.infinity, deadZone: 0.1) == 0)
    }

    /// Arm: push/pull and tilt are a pair, the larger wins and the other is zeroed. Lift and twist are free.
    @Test func armPairRule() {
        let pushed = Response.arm(StreamAxes(y: 0.8, z: 0.5, rx: -0.4, rz: -0.5))
        #expect(pushed.out > 0 && pushed.tilt == 0 && pushed.up > 0 && pushed.rotate > 0)
        let tilted = Response.arm(StreamAxes(y: 0.3, rx: -0.7))
        #expect(tilted.out == 0 && tilted.tilt > 0)
    }

    /// Drive: a slide and the tilt the same way mean the same; the larger counts, never the sum.
    @Test func driveSameDirectionRule() {
        let both = Response.drive(StreamAxes(y: 0.6, rx: -0.6))
        #expect(both.drive == Response.drive(StreamAxes(y: 0.6)).drive)
        #expect(Response.drive(StreamAxes(y: 0.3, rx: -0.8)).drive == Response.drive(StreamAxes(rx: -0.8)).drive)
        #expect(Response.drive(StreamAxes(x: 0.9, ry: 0.4)).steer == Response.drive(StreamAxes(x: 0.9)).steer)
        #expect(Response.drive(StreamAxes(x: 0.5, ry: -0.9)).steer == Response.drive(StreamAxes(ry: -0.9)).steer)   // the larger, with its sign
    }

    @Test func keysRampToFullInAThirdOfASecond() {
        var keys = KeyboardHands()
        keys.key(13, down: true)                                                 // W
        #expect(keys.drive.drive == 0)
        keys.tick(seconds: 0.15)
        #expect(abs(keys.drive.drive - 0.5) < 1e-9)
        keys.tick(seconds: 0.5)
        #expect(keys.drive == DriveInput(drive: 1))
        keys.key(34, down: true); keys.key(31, down: true); keys.key(35, down: true)   // I, O, P
        keys.tick(seconds: 1)
        #expect(keys.arm == ArmInput(out: 1, up: 1, rotate: 1))
        keys.key(13, down: false)
        #expect(keys.drive.isZero)                                               // let go at once
        keys.key(0, down: true); keys.key(2, down: true); keys.tick(seconds: 1)  // A and D together: nothing
        #expect(keys.drive.steer == 0)
        keys.key(49, down: true); keys.key(48, down: true); keys.key(126, down: true)   // space, tab, an arrow: not hand keys
        keys.releaseAll()
        #expect(keys.arm.isZero && keys.drive.isZero)
    }

    @Test func keyClusters() {
        let expected: [(String, UInt16, HandAxis, Double)] = [
            ("drive.forward", 13, .drive, 1), ("drive.back", 1, .drive, -1), ("drive.left", 0, .steer, -1), ("drive.right", 2, .steer, 1),
            ("drive.cabLeft", 12, .turnCab, 1), ("drive.cabRight", 14, .turnCab, -1),
            ("arm.out", 34, .out, 1), ("arm.in", 40, .out, -1), ("arm.tiltIn", 38, .tilt, 1), ("arm.tiltOut", 37, .tilt, -1),
            ("arm.rotateLeft", 32, .rotate, -1), ("arm.rotateRight", 31, .rotate, 1), ("arm.up", 35, .up, 1), ("arm.down", 41, .up, -1),
            ("arm.sideLeft", 43, .side, -1), ("arm.sideRight", 47, .side, 1)]
        #expect(KeyboardHands.bindings.count == expected.count)
        for (role, code, axis, sign) in expected {
            #expect(KeyboardHands.code(role: role) == code && KeyboardHands.code(axis, sign: sign) == code)
        }
        let codes = KeyboardHands.bindings.map(\.code)
        #expect(Set(codes).count == codes.count)                                 // unique
        // None is space, tab, H, esc, C, R or an arrow.
        #expect(Set(codes).isDisjoint(with: [49, 48, 4, 53, 8, 15, 123, 124, 125, 126]))
        #expect(Set(KeyboardHands.bindings.map(\.role)).count == codes.count)
    }

    @Test func deviceToRoleAndSwap() {
        let e = "spaceMouseEnterprise", w = "spaceMouseWireless"
        var hands = HandAssignment()
        #expect(hands.assign([e, w]) == [.arm: e, .drive: w])                   // the first is the arm
        #expect(hands.assign([w]) == [.arm: w])                                 // one device: the arm, the keyboard drives
        #expect(hands.assign([]) == [:])
        hands.swap([e, w])
        #expect(hands.assign([e, w]) == [.drive: e, .arm: w])
        #expect(hands.stored == [e: .drive, w: .arm])                           // kept by id
        #expect(hands.assign([w, e]) == [.drive: e, .arm: w])                   // whatever the order
        let clash = HandAssignment(stored: [e: .drive, w: .drive])
        #expect(clash.assign([e, w]) == [.drive: e, .arm: w])
        #expect(HandAssignment().assign(["a", "b", "c"]) == [.arm: "a", .drive: "b"])
        // The first version's stored sides: right was the arm's device, left the other; unknown values are ignored.
        let old = HandAssignment(storedValues: [e: "left", w: "right", "x": "iso"])
        #expect(old.stored == [e: .drive, w: .arm])
        #expect(HandAssignment(storedValues: old.storedValues) == old)
    }

    @Test func controlsAddTheKeyboardToTheCaps() {
        var keys = KeyboardHands()
        keys.key(13, down: true); keys.tick(seconds: 1)                          // W on the keyboard
        let caps = ["a": StreamAxes(y: 1, rx: -0.2), "d": StreamAxes(rz: 1)]
        let both = Controls.read(assigned: [.arm: "a", .drive: "d"], speed: { caps[$0] ?? .zero }, keyboard: keys)
        #expect(both.arm == ArmInput(out: 1) && both.drive == DriveInput(drive: 1, turnCab: 1))
        let one = Controls.read(assigned: [.arm: "d"], speed: { caps[$0] ?? .zero }, keyboard: keys)
        #expect(one.arm == ArmInput(rotate: -1) && one.drive == DriveInput(drive: 1) && one.driveDevice == nil)
    }

    @Test func panelTexts() {
        #expect(HandLabels.title(.arm) == "Arm" && HandLabels.title(.drive) == "Drive")
        let drive = HandLabels.rows(.drive), arm = HandLabels.rows(.arm)
        #expect(drive.map(\.gesture) == ["Push or tilt", "Sideways", "Twist", "Lift / press"])
        #expect(drive[2].text == "Turn cab left / right" && drive[2].keys == [12, 14])
        #expect(!drive[3].used && drive[3].text == "Not used")
        #expect(arm.map(\.gesture) == ["Push / pull", "Lift / press", "Tilt", "Twist", "Tilt sideways"])
        #expect(arm[4].text == "Jaws left / right" && arm[4].keys == [43, 47])
        #expect(arm[1].keys == [35, 41] && arm[2].text == "Tilt grapple in / out" && arm[0].text == "Grapple out / in" && arm[3].text == "Rotate grapple left / right" && arm[3].keys == [32, 31])
    }
}

@Suite struct ArmKinematicsTests {
    let g = MachineGeometry(), limits = MachineLimits()

    /// Inverse then forward kinematics give the same point and angle, over the whole working area.
    @Test func roundTrip() throws {
        var checked = 0
        for boom in stride(from: limits.boom.lowerBound, through: limits.boom.upperBound, by: 0.1) {
            for arm in stride(from: limits.arm.lowerBound, through: limits.arm.upperBound, by: 0.1) {
                for tilt in stride(from: -1.0, through: 1.0, by: 0.5) {
                    var s = MachineState(); s.boom = boom; s.arm = arm; s.tilt = tilt
                    let jaw = Machine.jaw(s, g)
                    let j = try #require(Machine.solve(r: jaw.r, h: jaw.h, phi: jaw.phi, g))
                    #expect(abs(j.boom - boom) < 1e-9 && abs(j.arm - arm) < 1e-9 && abs(j.tilt - tilt) < 1e-9)
                    let k = try #require(Machine.solve(r: jaw.r, h: jaw.h, tilt: tilt, g))
                    #expect(abs(k.boom - boom) < 1e-9 && abs(k.arm - arm) < 1e-9)
                    checked += 1
                }
            }
        }
        #expect(checked > 500)
        #expect(Machine.solve(r: 30, h: 0, phi: 0, g) == nil)                    // out of reach
        #expect(Machine.solve(r: .nan, h: 0, phi: 0, g) == nil)
    }

    private func run(_ machine: inout Machine, _ arm: ArmInput, seconds: Double, check: (MachineState) -> Void = { _ in }) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            machine.step(arm: arm, drive: .zero, seconds: 1 / 60)
            check(machine.state)
        }
    }

    @Test func pushOutKeepsTheHeightAndTheAngle() {
        var machine = Machine()
        let start = Machine.jaw(machine.state, g)
        run(&machine, ArmInput(out: 1), seconds: 1)
        run(&machine, .zero, seconds: 0.5)
        let end = Machine.jaw(machine.state, g)
        // 1 m/s out, reached at 3 m/s² and lost at 4 m/s²: 1 − 1/6 + 1/8 m.
        #expect(abs(end.r - start.r - (1 - 1.0 / 6 + 1.0 / 8)) < 0.02)
        #expect(abs(end.h - start.h) < 0.01 && abs(end.phi - start.phi) < 1e-6) // straight, and the grapple's angle kept
        run(&machine, ArmInput(out: -1), seconds: 1)
        #expect(abs(Machine.jaw(machine.state, g).h - start.h) < 0.01)
    }

    @Test func liftKeepsTheReach() {
        var machine = Machine()
        let start = Machine.jaw(machine.state, g)
        run(&machine, ArmInput(up: 1), seconds: 1)
        run(&machine, .zero, seconds: 0.5)
        let end = Machine.jaw(machine.state, g)
        // 0.8 m/s, with inertia: 0.8 − 0.8²/6 + 0.8²/8 m.
        #expect(abs(end.h - start.h - (0.8 - 0.64 / 6 + 0.64 / 8)) < 0.02 && abs(end.r - start.r) < 0.01 && abs(end.phi - start.phi) < 1e-6)
    }

    @Test func tiltTurnsAboutTheJawPoint() {
        var machine = Machine()
        let start = Machine.jaw(machine.state, g)
        run(&machine, ArmInput(tilt: 1), seconds: 0.5)                           // curl: φ goes down
        let end = Machine.jaw(machine.state, g)
        #expect(end.phi < start.phi - 0.25 && abs(end.r - start.r) < 1e-6 && abs(end.h - start.h) < 1e-6)
        let tilt = machine.state.tilt
        run(&machine, ArmInput(tilt: -1), seconds: 1)
        #expect(machine.state.tilt > tilt)                                       // dump
    }

    @Test func atTheReachEdgeOutStopsAndUpStillMoves() {
        var machine = Machine()
        run(&machine, ArmInput(out: 1), seconds: 10)
        let edge = Machine.jaw(machine.state, g)
        #expect(machine.state.limits.contains("reach") || machine.state.limits.contains("ground") || machine.state.limits.contains("armTip"))
        run(&machine, ArmInput(out: 1), seconds: 1)
        #expect(abs(Machine.jaw(machine.state, g).r - edge.r) < 1e-6)            // it stays at the edge
        run(&machine, ArmInput(out: 1, up: 1), seconds: 0.5)
        let up = Machine.jaw(machine.state, g)
        #expect(up.h > edge.h + 0.2)                                             // up still works, sliding along the edge
    }

    @Test func atTheGroundDownStops() {
        var machine = Machine()
        run(&machine, ArmInput(up: -1), seconds: 5)
        let low = Machine.jaw(machine.state, g)
        #expect(abs(low.h - limits.jawClearance) < 0.01)
        #expect(machine.state.limits.contains("ground"))
        run(&machine, ArmInput(out: 1, up: -1), seconds: 0.5)                    // out still works along the ground
        let further = Machine.jaw(machine.state, g)
        #expect(further.r > low.r + 0.3 && further.h >= limits.jawClearance - 1e-9)
    }

    @Test func theTiltLimitLetsTheAngleGive() {
        var machine = Machine()
        run(&machine, ArmInput(tilt: -1), seconds: 3)                            // dump to the limit
        #expect(abs(machine.state.tilt - limits.tilt.upperBound) < 1e-6)
        let start = Machine.jaw(machine.state, g)
        run(&machine, ArmInput(up: 1), seconds: 0.5)
        let end = Machine.jaw(machine.state, g)
        #expect(end.h > start.h + 0.3)                                           // the position wins
        #expect(machine.state.tilt <= limits.tilt.upperBound + 1e-9)
    }

    @Test func neverOutsideTheLimitsNeverNaN() {
        let values = [-1.0, -0.5, 0, 0.7, 1]
        var seed = 0
        for out in values { for up in values { for tilt in [-1.0, 0, 1] {
            var machine = Machine()
            seed += 1
            run(&machine, ArmInput(out: out, up: up, tilt: tilt, rotate: 1), seconds: 4) { s in
                let p = Machine.plane(s, g)
                #expect(s.boom.isFinite && s.arm.isFinite && s.tilt.isFinite)
                #expect(p.grapple.h >= limits.jawClearance - 1e-9 && p.armTip.h >= limits.armTipClearance - 1e-9 && p.grapple.r >= limits.minReach - 1e-9)
                #expect(limits.boom.contains(s.boom) && limits.arm.contains(s.arm) && limits.tilt.contains(s.tilt) && limits.turn.contains(s.turn))
            }
            // And back the other way, from wherever it got to.
            run(&machine, ArmInput(out: -out, up: -up, tilt: -tilt), seconds: 4) { s in
                #expect(Machine(state: s).allowed(s))
            }
        } } }
    }

    @Test func jointSpeedsStayWithinTheTop() {
        var machine = Machine()
        run(&machine, ArmInput(up: -1), seconds: 3)                              // low and close in: the joints work hard here
        for arm in [ArmInput(out: -1, up: 1), ArmInput(out: 1, up: 1), ArmInput(out: -1)] {
            var last = machine.state
            run(&machine, arm, seconds: 1) { s in
                #expect(abs(s.boom - last.boom) <= limits.boomSpeed / 60 + 1e-6 && abs(s.arm - last.arm) <= limits.armSpeed / 60 + 1e-6)
                last = s
            }
        }
    }

    @Test func rotateTurnsTheGrapple() {
        var machine = Machine()
        run(&machine, ArmInput(rotate: 1), seconds: 0.5)
        #expect(abs(machine.state.turn - 0.375) < 0.03)                          // towards 1.5 rad/s at 3 rad/s²
        run(&machine, ArmInput(rotate: 1), seconds: 5)
        #expect(machine.state.turn == limits.turn.upperBound && machine.state.limits == ["turn"])
    }

    @Test func nothingDriftsAtRest() {
        var machine = Machine()
        run(&machine, ArmInput(out: 0.5, up: 0.3), seconds: 1)
        run(&machine, .zero, seconds: 0.5)                                       // it comes to rest (inertia)
        let held = machine.state
        run(&machine, .zero, seconds: 5)
        #expect(machine.state == held)
    }
}

@Suite struct DriveTests {
    private func driven(_ drive: DriveInput, seconds: Double) -> (MachineState, MachineState) {
        var machine = Machine()
        let before = machine.state
        for _ in 0..<Int(seconds * 60) { machine.step(arm: .zero, drive: drive, seconds: 1 / 60) }
        return (before, machine.state)
    }

    @Test func forwardAndBack() {
        var (a, b) = driven(DriveInput(drive: 1), seconds: 1)
        // 2 m/s straight ahead (−z), reached at 2.5 m/s²: 2 − 2²/5 m in the first second.
        #expect(abs(b.z - (a.z - 1.2)) < 0.03 && abs(b.x) < 1e-9 && b.heading == a.heading)
        #expect(b.boom == a.boom && b.arm == a.arm && b.swing == a.swing)
        (a, b) = driven(DriveInput(drive: -0.5), seconds: 1)
        #expect(b.z > a.z)
    }

    @Test func steerOnTheSpot() {
        let (a, b) = driven(DriveInput(steer: 1), seconds: 1)
        #expect(abs(b.heading - (a.heading - (0.6 - 0.36 / 6))) < 0.02)          // right: clockwise, 0.6 rad/s at 3 rad/s²
        #expect(abs(b.x) < 1e-9 && abs(b.z) < 1e-9 && b.tracksMoving && b.groundSpeed == 0)
        #expect(driven(DriveInput(steer: -1), seconds: 1).1.heading > 0)         // left: anticlockwise
    }

    @Test func steerWhileDrivingMakesAnArc() {
        let (_, b) = driven(DriveInput(drive: 1, steer: 1), seconds: 1)
        #expect(b.heading < 0 && b.x > 0 && b.z < 0)                            // forward and round to the right
        let (_, r) = driven(DriveInput(drive: -1, steer: 1), seconds: 1)
        #expect(r.heading < 0 && r.z > 0)                                       // reversing: steer right still turns clockwise
    }

    @Test func twistTurnsTheCab() {
        let (a, b) = driven(DriveInput(turnCab: 1), seconds: 1)
        #expect(abs(b.swing - (0.9 - 0.81 / 3)) < 0.02 && b.heading == a.heading && b.x == a.x)   // left, 0.9 rad/s at 1.5 rad/s², tracks stay
        // No end stop: it turns all the way round, the angle wrapped to −π…π.
        let (_, round) = driven(DriveInput(turnCab: -1), seconds: 10)
        #expect(abs(round.swing) <= .pi && round.limits.isEmpty)
    }

    @Test func theMachineStaysOnTheSite() {
        let (_, b) = driven(DriveInput(drive: -1), seconds: 60)                 // backwards, away from the rack
        #expect((b.x * b.x + b.z * b.z).squareRoot() <= MachineLimits().siteRadius + 1e-9)
        #expect(b.limits == ["site"])
    }
}

@Suite struct MachineTests {
    @Test func stopFreezesUntilHome() {
        var machine = Machine()
        machine.run(.stop)
        let frozen = machine.state
        machine.step(arm: ArmInput(out: 1), drive: DriveInput(drive: 1), seconds: 0.1)
        machine.run(.grip); machine.run(.release)
        machine.step(arm: .zero, drive: .zero, seconds: 0.1)
        #expect(machine.state == frozen)
        machine.run(.home)
        #expect(!machine.state.stopped)
        machine.step(arm: ArmInput(out: 1), drive: .zero, seconds: 0.05)
        #expect(machine.state.arm == Machine.rest.arm)                           // homing: the hands wait
    }

    @Test func homeEasesEachJointBackAtItsOwnPace() {
        var machine = Machine()
        for _ in 0..<20 { machine.step(arm: ArmInput(out: 1, up: 1, tilt: 1, rotate: 1), drive: DriveInput(turnCab: 1), seconds: 0.05) }
        #expect(machine.state.arm != Machine.rest.arm)
        machine.run(.home)
        let duration = try! #require(machine.homing).duration
        #expect(duration >= Machine.homeTime)
        var last = machine.state
        var frames = 0
        while machine.homing != nil, frames < 600 {
            machine.step(arm: ArmInput(out: 1), drive: .zero, seconds: 1 / 60)                 // the hands wait
            let s = machine.state, l = machine.limits
            #expect(abs(s.boom - last.boom) <= l.boomSpeed / 60 + 1e-9 && abs(s.arm - last.arm) <= l.armSpeed / 60 + 1e-9)
            #expect(abs(Machine.wrap(s.swing - last.swing)) <= l.swingSpeed / 60 + 1e-9)
            last = s; frames += 1
        }
        #expect(abs(Double(frames) / 60 - duration) < 0.05)
        let s = machine.state, r = Machine.rest
        #expect(abs(s.swing - r.swing) < 1e-9 && abs(s.boom - r.boom) < 1e-9 && abs(s.arm - r.arm) < 1e-9
                && abs(s.tilt - r.tilt) < 1e-9 && abs(s.turn - r.turn) < 1e-9)
        #expect(machine.allowed(Machine.rest))
    }

    @Test func gripAndReleaseAloneMoveTheJaws() {
        var machine = Machine()
        machine.run(.grip)
        for _ in 0..<20 { machine.step(arm: ArmInput(rotate: -1), drive: DriveInput(turnCab: 1), seconds: 0.05) }   // twists do not open it
        #expect(machine.state.opening == 0 && machine.openingGoal == nil)
        machine.run(.release)
        for _ in 0..<20 { machine.step(arm: .zero, drive: .zero, seconds: 0.05) }
        #expect(machine.state.opening == 1)
        machine.run(.view)                                                      // the window's: the machine does nothing
        #expect(machine.openingGoal == nil && machine.state.opening == 1)
    }

    @Test func stopFreezesAGripInProgress() {
        var machine = Machine()
        machine.run(.grip)
        for _ in 0..<5 { machine.step(arm: .zero, drive: .zero, seconds: 0.05) }
        let partway = machine.state.opening
        #expect(partway > 0 && partway < 1)
        machine.run(.stop)
        for _ in 0..<20 { machine.step(arm: .zero, drive: .zero, seconds: 0.05) }
        #expect(machine.state.opening == partway && machine.openingGoal == nil)
    }

    @Test func forwardKinematics() {
        var s = MachineState()
        s.boom = 0; s.arm = .pi / 2; s.tilt = 0                                  // boom level, arm straight down
        let g = MachineGeometry()
        let p = Machine.plane(s, g)
        #expect(abs(p.armTip.r - (g.boomPivotForward + g.boom)) < 1e-9 && abs(p.armTip.h - (g.boomPivotHeight - g.arm)) < 1e-9)
        s.swing = .pi / 2                                                        // cab turned left: the grapple is at −x
        let point = Machine.grapplePoint(s, g)
        #expect(abs(point.x + (g.boomPivotForward + g.boom)) < 1e-9 && abs(point.z) < 1e-9)
    }
}

@Suite struct TaskTests {
    /// A site whose grapple stands right above a point, by moving the machine there (the machine is put, not driven).
    private func site(grappleAt target: Point3) -> Site {
        var site = Site.grounded()
        var state = site.machine.state
        let reach = Machine.plane(state, site.machine.geometry).grapple.r
        state.x = target.x; state.z = target.z + reach                         // facing −z, the grapple ahead
        site.machine = Machine(state: state)
        return site
    }

    /// Lowers the boom until the grapple's point is at the height.
    private func lower(_ site: inout Site, to height: Double) {
        while site.machine.grapplePoint.y > height {
            let before = site.machine.state
            site.step(arm: ArmInput(up: -0.5), drive: .zero, seconds: 0.05)
            if site.machine.state == before { break }
        }
    }

    private func close(_ site: inout Site) { site.run(.grip); for _ in 0..<20 { site.step(arm: .zero, drive: .zero, seconds: 0.05) } }
    private func open(_ site: inout Site) { site.run(.release); for _ in 0..<20 { site.step(arm: .zero, drive: .zero, seconds: 0.05) } }
    private func settle(_ site: inout Site) { for _ in 0..<200 { site.step(arm: .zero, drive: .zero, seconds: 0.05) } }

    @Test func closingNearAPodHoldsIt() {
        let pod = groundStart
        var s = site(grappleAt: pod)
        for _ in 0..<20 { s.step(arm: ArmInput(up: 1), drive: .zero, seconds: 0.05) }   // up
        close(&s)                                                              // too high above it: nothing
        #expect(!s.task.holding)
        open(&s)
        lower(&s, to: pod.y + 0.1)
        #expect(s.unavailable == ["release"] && s.context == "empty")           // fully open
        close(&s)
        #expect(s.task.holding && s.task.pods[0].state == .held)
        #expect(s.unavailable == ["grip"] && s.context == "carrying")           // fully closed
        // It follows the grapple, its centre on the grapple's axis at its hold offset.
        s.step(arm: ArmInput(up: 1), drive: .zero, seconds: 0.5)
        let p = s.machine.pose
        #expect((s.task.pods[0].position - (p.jaw - p.axis * s.task.pods[0].holdOffset)).length < 1e-9)
        #expect(s.machine.state.opening == Grapple.holdOpening)                 // the jaws stopped on it
    }

    @Test func droppedOffThePadItFallsSlowlyAndLiesThere() {
        let pod = groundStart
        var s = site(grappleAt: pod)
        lower(&s, to: pod.y + 0.1)
        close(&s)
        for _ in 0..<30 { s.step(arm: ArmInput(up: 1), drive: .zero, seconds: 0.05) }   // lift
        let height = s.task.pods[0].position.y
        #expect(height > 1.3, "\(height)")
        s.run(.release)
        for _ in 0..<5 { s.step(arm: .zero, drive: .zero, seconds: 0.05) }   // the jaws open past the hold
        guard s.task.pods[0].state == .moving else { Issue.record("not falling"); return }
        // Lunar gravity: after 0.5 s it has fallen about 0.2 m, not 1.2 m.
        for _ in 0..<10 { s.step(arm: .zero, drive: .zero, seconds: 0.05) }
        #expect(s.task.pods[0].position.y > height - 0.4)
        settle(&s)
        #expect(s.task.pods[0].state == .ground && abs(s.task.pods[0].position.y - Pod.height / 2) < 1e-9)
        #expect(s.task.loaded == 0)
    }

    @Test func threeOnThePadLiftOffAndHomeStartsAgain() {
        var s = Site.grounded()
        for index in 0..<3 {
            let pod = s.task.pods[index].position
            // Put the machine at the pod, take it, then carry it over the pad and drop it.
            var t = site(grappleAt: pod)
            t = Self.with(t, task: s.task)
            lower(&t, to: pod.y + 0.1)
            close(&t)
            #expect(t.task.pods[index].state == .held, "pod \(index) \(t.machine.grapplePoint) \(t.task.pods[index].position) \(t.machine.state.limits) \(t.machine.state.opening)")
            for _ in 0..<20 { t.step(arm: ArmInput(up: 1), drive: .zero, seconds: 0.05) }
            var moved = t.machine.state
            let reach = Machine.plane(moved, t.machine.geometry).grapple.r
            let spot = Point3(CargoTask.pad.x + Double(index - 1) * 1.6, 0, CargoTask.pad.z + 1.5)
            moved.x = spot.x; moved.z = spot.z + reach
            t.machine = Machine(state: moved)
            for _ in 0..<3 { t.step(arm: .zero, drive: .zero, seconds: 0.05) }   // after the jump, still: no throw
            open(&t)
            settle(&t)
            #expect(t.task.pods[index].state == .loaded)
            #expect(abs(t.task.pods[index].position.y - (Pod.height / 2 + CargoTask.padHeight)) < 1e-9 || t.task.finished)
            s = t
        }
        #expect(s.task.loaded == 3 && s.task.finished)
        settle(&s)
        #expect(s.task.landerHeight > 10)                                     // lifted off
        s.run(.home)
        #expect(s.task == CargoTask() && s.task.pods[0].state == .racked && s.task.pods[1].state == .racked)  // back in the rack
    }

    @Test func gripIsGreyOnlyWhileHoldingAndReleaseWhenFullyOpen() {
        var s = Site()
        #expect(s.unavailable == ["release"] && s.context == "empty")           // at rest the grapple is fully open
        close(&s)
        #expect(s.unavailable.isEmpty && !s.task.holding)                       // a missed grip: Grip and Release both work
        open(&s)
        #expect(s.unavailable == ["release"])
        s.run(.grip)
        s.step(arm: .zero, drive: .zero, seconds: 0.05)
        #expect(s.unavailable.isEmpty)                                         // on the way
    }

    @Test func machineBlockText() {
        var s = Site()
        #expect(s.machineTitle == "Out 3.7 m · up 0.6 m")
        for _ in 0..<40 { s.step(arm: .zero, drive: DriveInput(drive: 0.5), seconds: 0.05) }
        #expect(s.machineTitle == "Driving · 1.0 m/s")
        s.step(arm: .zero, drive: .zero, seconds: 0.05)
        #expect(s.machineTitle == "Driving · 1.0 m/s")                          // slowing down: still in its 0.5 m/s step
        for _ in 0..<40 { s.step(arm: .zero, drive: .zero, seconds: 0.05) }
        #expect(s.machineTitle.hasPrefix("Out "))
        for _ in 0..<10 { s.step(arm: .zero, drive: DriveInput(steer: 1), seconds: 0.05) }
        #expect(s.machineTitle == "Turning")                                    // on the spot
        #expect(s.machineTitle.count <= 24)
    }

    /// The test carries the task from one placed machine to the next.
    private static func with(_ site: Site, task: CargoTask) -> Site {
        var copy = site
        copy.replaceTask(task)
        return copy
    }
}
