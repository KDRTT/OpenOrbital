import Foundation
import Testing
@testable import ExcavatorCore

// The rules built after the three reviews (docs/history/PLAN-excavator-demo.md, "What the three reviews found and what was built").

private func run(_ machine: inout Machine, _ arm: ArmInput = .zero, _ drive: DriveInput = .zero, seconds: Double) {
    for _ in 0..<Int((seconds * 60).rounded()) { machine.step(arm: arm, drive: drive, seconds: 1 / 60) }
}

private func run(_ site: inout Site, _ arm: ArmInput = .zero, _ drive: DriveInput = .zero, seconds: Double) {
    for _ in 0..<Int((seconds * 60).rounded()) { site.step(arm: arm, drive: drive, seconds: 1 / 60) }
}

/// A site with the machine put (not driven) so its grapple, at rest, stands over a point, facing −z.
private func site(grappleOver p: Point3, task: CargoTask = .onTheGround()) -> Site {
    var site = Site()
    site.replaceTask(task)
    var state = Machine.rest
    state.x = p.x; state.z = p.z + Machine.jaw(state, MachineGeometry()).r
    site.machine = Machine(state: state)
    return site
}

/// Moves the grapple's point straight down or up to a height, slowly enough that inertia does not overshoot much.
private func lower(_ site: inout Site, to height: Double) {
    for _ in 0..<2000 {
        let y = site.machine.grapplePoint.y
        if abs(y - height) < 0.01, site.machine.motion.up == 0 { return }
        let gap = height - y
        site.step(arm: ArmInput(up: max(min(gap * 2, 1), -1) * (abs(gap) < 0.01 ? 0 : 1)), drive: .zero, seconds: 1 / 60)
    }
}

@Suite struct InertiaTests {
    @Test func aShortTapMovesAFewCentimetres() {
        var machine = Machine()
        let start = Machine.jaw(machine.state, machine.geometry)
        run(&machine, ArmInput(out: 1), seconds: 0.1)
        run(&machine, seconds: 1)
        let moved = Machine.jaw(machine.state, machine.geometry).r - start.r
        #expect(moved > 0.015 && moved < 0.05)
        #expect(machine.motion.isZero)
    }

    @Test func aSmallDeflectionStillReachesItsSpeed() {
        var machine = Machine()
        run(&machine, ArmInput(out: 0.2), seconds: 1)
        #expect(abs(machine.motion.out - 0.2) < 1e-9)
        var tracks = Machine()
        run(&tracks, .zero, DriveInput(drive: 0.1), seconds: 1)
        #expect(abs(tracks.motion.forward - 0.2) < 1e-9)
    }

    @Test func speedsChangeAtTheirAccelerations() {
        var machine = Machine()
        machine.step(arm: ArmInput(out: 1, up: -1, tilt: 1, rotate: 1), drive: DriveInput(drive: 1, turnCab: 1), seconds: 0.1)
        let m = machine.motion, l = machine.limits
        #expect(abs(m.out - l.pointAccel * 0.1) < 1e-9 && abs(m.up + l.pointAccel * 0.1) < 1e-9)
        #expect(abs(m.phi + l.tiltAccel * 0.1) < 1e-9 && abs(m.turn - l.turnAccel * 0.1) < 1e-9)
        #expect(abs(m.swing - l.swingAccel * 0.1) < 1e-9 && abs(m.forward - l.trackAccel * 0.1) < 1e-9)
        run(&machine, ArmInput(out: 1), DriveInput(drive: 1), seconds: 2)
        machine.step(arm: .zero, drive: .zero, seconds: 0.1)                    // slowing down is quicker
        #expect(abs(machine.motion.out - (l.outSpeed - l.pointBrake * 0.1)) < 1e-9)
        #expect(abs(machine.motion.forward - (l.trackSpeed - l.trackBrake * 0.1)) < 1e-9)
        #expect(abs(MachineMotion.approach(0, 1, accel: 3, brake: 4, 0.1) - 0.3) < 1e-12)
        #expect(abs(MachineMotion.approach(0.5, -1, accel: 3, brake: 4, 0.1) - 0.1) < 1e-12)   // reversing brakes first
    }

    @Test func stopFreezesAtOnce() {
        var machine = Machine()
        run(&machine, ArmInput(out: 1), DriveInput(drive: 1, turnCab: 1), seconds: 1)
        machine.run(.stop)
        #expect(machine.motion.isZero)
        run(&machine, seconds: 1 / 60)
        let frozen = machine.state
        run(&machine, ArmInput(out: 1), DriveInput(drive: 1), seconds: 1)
        #expect(machine.state == frozen && frozen.stopped)
    }
}

@Suite struct WorkspaceTests {
    let g = MachineGeometry(), limits = MachineLimits()

    @Test func theLimitsAreWider() {
        #expect(abs(limits.boom.upperBound - 1.309) < 1e-3)
        #expect(abs(limits.tilt.upperBound - 100 * Double.pi / 180) < 1e-12 && limits.tilt.lowerBound == -limits.tilt.upperBound)
    }

    /// The reviewer's study (`ik.py`): the highest the grapple's point can be at a reach, with the grapple at −66°.
    @Test func theHighestPointAtEachReach() {
        let machine = Machine()
        let phi = -66 * Double.pi / 180
        for (r, expected) in [(2.5, 1.40), (3.0, 1.65), (3.5, 2.08), (4.0, 4.90)] {
            var best = -1.0
            for cm in 5..<800 {
                let h = Double(cm) / 100
                guard let j = Machine.solve(r: r, h: h, phi: phi, g) else { continue }
                var s = MachineState(); s.boom = j.boom; s.arm = j.arm; s.tilt = j.tilt
                if machine.allowed(s) { best = max(best, h) }
            }
            #expect(abs(best - expected) < 0.1, "reach \(r): \(best)")
        }
    }

    /// At the boom's upper limit "up" still moves (the arm slides the grapple along that edge), and then "in" moves.
    @Test func upThenInAtTheBoomLimit() {
        var machine = Machine()
        var frames = 0
        while !machine.state.limits.contains("boom"), frames < 600 {
            machine.step(arm: ArmInput(up: 1), drive: .zero, seconds: 1 / 60); frames += 1
        }
        #expect(frames < 600)
        let atLimit = Machine.jaw(machine.state, g)
        run(&machine, ArmInput(up: 1), seconds: 0.5)                             // up goes on along the boom's edge
        #expect(abs(machine.state.boom - limits.boom.upperBound) < 0.01)
        let top = Machine.jaw(machine.state, g)
        #expect(top.h > atLimit.h + 0.2 && top.h > 3)                           // well above the old dead corner
        run(&machine, ArmInput(out: -1), seconds: 1)
        let inward = Machine.jaw(machine.state, g)
        #expect(inward.r < top.r - 0.1)                                         // it moves in, along the arc round the boom's tip
    }

    @Test func theCabTurnsWithoutEnd() {
        var machine = Machine()
        var turned = 0.0, last = machine.state.swing
        for _ in 0..<600 {
            machine.step(arm: .zero, drive: DriveInput(turnCab: 1), seconds: 1 / 60)
            #expect(abs(machine.state.swing) <= .pi + 1e-12)
            turned += Machine.wrap(machine.state.swing - last); last = machine.state.swing
        }
        #expect(turned > 2 * .pi && machine.state.limits.isEmpty)                // more than a whole turn, no end stop
        #expect(machine.limits.swingSpeed == 0.9)
    }

    @Test func spinOnTheSpotAtPointSixRadiansASecond() {
        var machine = Machine()
        run(&machine, .zero, DriveInput(steer: 1), seconds: 2)
        #expect(abs(machine.motion.yaw + 0.6) < 1e-9)
    }

    @Test func homeTakesTheCabTheShortWay() {
        var s = Machine.rest
        s.swing = -2.8
        var machine = Machine(state: s)
        machine.run(.home)
        var last = machine.state.swing
        run(&machine, seconds: 0.2)
        #expect(machine.state.swing > last)                                     // towards 0 the short way, upwards
        while machine.homing != nil { last = machine.state.swing; run(&machine, seconds: 1 / 60) }
        #expect(abs(machine.state.swing) < 1e-9 && last <= 1e-9)
    }

    @Test func theRestPoseHangsPlumbAlsoAfterHome() {
        #expect(abs(Machine.jaw(Machine.rest, g).phi + .pi / 2) < 1e-12)
        var machine = Machine()
        run(&machine, ArmInput(out: 1, up: 1, tilt: 1), seconds: 1)
        machine.run(.home)
        run(&machine, seconds: 6)
        #expect(machine.homing == nil && abs(Machine.jaw(machine.state, g).phi + .pi / 2) < 1e-9)
    }

    @Test func homeNeverPutsTheJawsUnderTheGround() {
        var machine = Machine()
        run(&machine, ArmInput(out: 1, up: -1), seconds: 4)                      // low and far out
        run(&machine, ArmInput(tilt: 1), seconds: 2)
        machine.run(.home)
        while machine.homing != nil {
            run(&machine, seconds: 1 / 60)
            let p = Machine.plane(machine.state, g)
            #expect(p.grapple.h >= limits.jawClearance - 1e-9 && p.armTip.h >= limits.armTipClearance - 1e-9)
        }
    }
}

@Suite struct ArmPairTests {
    @Test func aTiltCountsOnlyWhenClearlyLargerThanThePush() {
        // Shaped: push 0.55 → 0.25, tilt 0.6 → 0.30: not 1.5 × the push, so the push wins.
        #expect(Response.arm(StreamAxes(y: 0.55, rx: -0.6)) == ArmInput(out: Response.shape(0.55, deadZone: 0.1)))
        // Tilt 0.7 → 0.41 against push 0.5 → 0.20: the tilt wins, the push is dropped.
        #expect(Response.arm(StreamAxes(y: 0.5, rx: -0.7)) == ArmInput(tilt: Response.shape(0.7, deadZone: 0.12)))
        #expect(Response.arm(StreamAxes(rx: -0.5)).tilt > 0)                    // a tilt alone counts
    }
}

@Suite struct GripTests {
    let pod = groundStart

    /// The window of an upright pod: the jaw point between its centre − 0.30 m and its centre + 0.15 m, within the tines'
    /// fit of its axis (open jaws), the grapple's axis within 35° of straight down.
    @Test func theGripWindow() {
        let p = Pod(position: pod, state: .ground)
        let fit = Grapple.fit(1) + 0.02                                         // fully open: 0.15 m, and 2 cm
        func at(_ dx: Double, _ dy: Double, opening: Double = 1) -> GripCheck { CargoTask.check(p, CargoTask.plumb(at: Point3(pod.x + dx, pod.y + dy, pod.z), opening: opening)) }
        #expect(at(fit - 0.001, 0) == .ok && at(fit + 0.001, 0) == .place)
        #expect(at(0, -0.29) == .ok && at(0, -0.31) == .place)
        #expect(at(0, 0.14) == .ok && at(0, 0.16) == .place)
        #expect(at(0, 0, opening: Grapple.holdOpening) == .place)                // not open enough to straddle it
        var tilted = CargoTask.plumb(at: pod, opening: 1)
        tilted.axis = Point3(sin(0.6), -cos(0.6), 0)                            // 34°: still down enough
        #expect(CargoTask.check(p, tilted) == .ok)
        tilted.axis = Point3(sin(0.62), -cos(0.62), 0)                          // 35.5°
        #expect(CargoTask.check(p, tilted) == .angle)
    }

    @Test func inReachUsesTheSameRuleAndTheHintFollows() {
        var s = site(grappleOver: pod)
        lower(&s, to: 1.6)
        #expect(s.podInReach == nil)
        #expect(s.hint(grip: "space", release: "⇧ space") == "Drive near a pod and lower the grapple onto it")
        #expect(s.dropLine.amber)                                               // over a pod: the line is amber…
        lower(&s, to: pod.y + 0.1)
        #expect(s.podInReach == 0)                                              // …and in the window it is in reach
        #expect(s.hint(grip: "space", release: "⇧ space") == "In reach: press Grip (space)")
    }

    @Test func closingTooEarlyIsNeverADeadEnd() {
        var s = site(grappleOver: pod)
        lower(&s, to: 1.6)                                                     // too high
        s.run(.grip)
        run(&s, seconds: 0.8)
        #expect(!s.task.holding && s.machine.state.opening == 0 && s.toast?.text == "Nothing in reach")
        #expect(s.unavailable.isEmpty)                                          // Grip is not grey on empty closed jaws
        s.run(.grip)                                                           // on closed empty jaws: it opens them
        run(&s, seconds: 0.8)
        #expect(!s.task.holding && s.machine.state.opening == 1)
        lower(&s, to: pod.y + 0.1)                                              // the open tines come down round it
        s.run(.grip)
        run(&s, seconds: 0.5)
        #expect(s.task.holding && s.toast?.text == "Gripped")
        #expect(s.unavailable == ["grip"])                                      // grey while holding
    }

    @Test func aGrippedPodMovesIntoTheJaws() {
        var s = site(grappleOver: pod)
        lower(&s, to: pod.y + 0.1)
        s.run(.grip)
        var seated: [Double] = []
        for _ in 0..<40 {
            s.step(arm: .zero, drive: .zero, seconds: 1 / 60)
            if s.task.holding { seated.append(s.task.pods[0].seat) }
        }
        #expect(seated.first ?? 1 < 0.2 && seated.last == 1)
        #expect(seated.count >= 9)                                              // 0.15 s at 60 Hz
        #expect(s.task.pods[0].position.flatDistance(to: s.machine.grapplePoint) < 1e-9)
    }
}

@Suite struct LandingTests {
    @Test func aPodLandsOnAnotherNeverInIt() {
        var task = CargoTask.onTheGround()
        let below = task.pods[0].position
        var s = site(grappleOver: task.pods[1].position, task: task)
        lower(&s, to: task.pods[1].position.y + 0.1)
        s.run(.grip); run(&s, seconds: 0.6)
        #expect(s.task.holding)
        lower(&s, to: 2.2)
        // Carry it over the first pod (put the machine there; the held pod comes along).
        var state = s.machine.state
        state.x = below.x + 0.2; state.z = below.z + Machine.jaw(state, s.machine.geometry).r
        s.machine = Machine(state: state)
        run(&s, seconds: 0.2)
        s.run(.release); run(&s, seconds: 4)
        task = s.task
        #expect(task.pods[1].state == .ground)
        #expect(abs(task.pods[1].position.y - (below.y + Pod.height)) < 1e-9)  // on top of it
        #expect(s.toast?.text == "Dropped beside the pad" || s.toast == nil)
    }

    @Test func neverInsideTheLander() {
        let inside = Point3(CargoTask.lander.x + 0.2, 3, CargoTask.lander.z)
        let out = CargoTask.outOfLander(inside)
        #expect(out.flatDistance(to: CargoTask.lander) >= CargoTask.landerBodyRadius + Pod.radius - 1e-9)
        #expect(CargoTask.outOfLander(CargoTask.pad) == CargoTask.pad)
    }

    @Test func theLayout() {
        #expect(!CargoTask.onPad(CargoTask.lander))
        // The lander's feet (1.8 m from its axis) stand clear of the pad.
        #expect(CargoTask.lander.flatDistance(to: CargoTask.pad) - 1.8 > CargoTask.padRadius)
        for start in CargoTask.starts {
            let d = start.flatDistance(to: CargoTask.pad)
            #expect(d >= 6 && d <= 9)
            #expect(start.flatDistance(to: Machine.grapplePoint(Machine.rest)) > 2)       // none in reach at the start
        }
        // The third pod lies behind the rock, close enough that the grapple must come over it.
        #expect(CargoTask.starts[2].flatDistance(to: CargoTask.rock) < 1.6)
        #expect(CargoTask.starts.count == 3)
    }
}

@Suite struct KeepOutTests {
    @Test func theTracksCannotDriveIntoTheLander() {
        var s = Site()
        var state = Machine.rest
        state.x = CargoTask.lander.x; state.z = CargoTask.lander.z + 6     // facing −z, the lander straight ahead
        s.machine = Machine(state: state)
        var word: String?
        for _ in 0..<600 {
            s.step(arm: .zero, drive: DriveInput(drive: 1), seconds: 1 / 60)
            word = word ?? s.limitWord(.drive)
        }
        let d = (s.machine.state.x - CargoTask.lander.x, s.machine.state.z - CargoTask.lander.z)
        #expect((d.0 * d.0 + d.1 * d.1).squareRoot() >= 3.6 - 1e-9)
        #expect(word == "Lander in the way")
    }

    @Test func theGrappleCannotEnterTheLander() {
        var s = Site()
        var state = Machine.rest
        state.x = CargoTask.lander.x; state.z = CargoTask.lander.z + 5.5   // the grapple 1.8 m short of the lander's axis
        s.machine = Machine(state: state)
        var word: String?
        for _ in 0..<240 {
            s.step(arm: ArmInput(out: 1), drive: .zero, seconds: 1 / 60)
            word = word ?? s.limitWord(.arm)
        }
        #expect(s.machine.grapplePoint.flatDistance(to: CargoTask.lander) >= 1.3 - 1e-6)
        #expect(word == "Lander in the way")
        // Lifted above it, it may pass over.
        for _ in 0..<600 { s.step(arm: ArmInput(up: 1), drive: .zero, seconds: 1 / 60) }
        #expect(s.machine.grapplePoint.y > 4.1)
    }

    @Test func theTracksPushAPodInsteadOfDrivingThroughIt() {
        var s = Site.grounded()
        var state = Machine.rest
        let pod = groundStart
        state.x = pod.x + 0.3; state.z = pod.z + 4; state.swing = .pi / 2          // the arm turned away
        s.machine = Machine(state: state)
        run(&s, .zero, DriveInput(drive: 1), seconds: 3)
        run(&s, seconds: 4)                                                      // it slides on, then rests
        let p = s.task.pods[0].position
        let ahead = (p.x - s.machine.state.x) * -sin(s.machine.state.heading) + (p.z - s.machine.state.z) * -cos(s.machine.state.heading)
        #expect(s.task.pods[0].state == .ground)
        #expect(ahead >= 1.8 + Pod.radius - 1e-6)                               // in front of the tracks, not under them
        #expect(p.z < pod.z - 1)                                                // pushed along
    }
}

@Suite struct FinishTests {
    @Test func liftOffTimingAndCeiling() {
        #expect(CargoTask.landerHeight(rising: 0) == 0)
        #expect(abs(CargoTask.landerHeight(rising: 3) - 3.6) < 1e-9)            // 0.8 m/s² for 3 s
        #expect(abs(CargoTask.landerHeight(rising: 4) - (3.6 + 2.4 + 1.5)) < 1e-9)
        #expect(CargoTask.landerHeight(rising: 1000) == 400)
    }

    @Test func thePodsGoToTheLandersSideThenRiseWithIt() {
        var task = CargoTask.picture(loaded: 3, since: 0)
        let onPad = task.pods.map(\.position)
        func at(_ t: Double) -> CargoTask { var copy = task; copy.update(grapple: Point3(0, 5, 0), openingBefore: 1, openingAfter: 1, seconds: 0); return { var c = copy; var left = t; while left > 0 { c.update(grapple: Point3(0, 5, 0), openingBefore: 1, openingAfter: 1, seconds: min(left, 0.05)); left -= 0.05 }; return c }() }
        let waiting = at(1.4)
        #expect(waiting.landerHeight == 0 && waiting.pods.map(\.position) == onPad)
        let sliding = at(CargoTask.liftDelay + 0.7)                              // on the way, no jump
        #expect(sliding.pods[0].position.flatDistance(to: onPad[0]) > 0.3 && sliding.pods[0].position.flatDistance(to: CargoTask.landerSide(0)) > 0.3)
        #expect(sliding.liftStage == .loading && sliding.thrust == 0)
        let loaded = at(CargoTask.loadingEnd + 0.05)
        for i in 0..<3 { #expect(loaded.pods[i].position.flatDistance(to: CargoTask.landerSide(i)) < 1e-6) }
        #expect(loaded.landerHeight == 0 && loaded.liftStage == .ignition && loaded.thrust > 0 && loaded.thrust < CargoTask.idleThrust)
        let rising = at(CargoTask.riseStart + 3.0)
        #expect(rising.liftStage == .rising && abs(rising.thrust - 0.6) < 1e-9)
        #expect(abs(rising.landerHeight - 3.6) < 0.05)
        for i in 0..<3 { #expect(abs(rising.pods[i].position.y - (CargoTask.landerSide(i).y + rising.landerHeight)) < 1e-9) }
        task = at(200)
        #expect(task.landerHeight == 400)
    }

    @Test func homeAfterTheFinishStartsAgainAlsoDuringLiftOff() {
        var s = Site()
        s.replaceTask(.picture(loaded: 3, since: 3))
        var state = s.machine.state; state.x = 7; state.z = -3; state.heading = 1
        s.machine = Machine(state: state)
        s.run(.home)
        #expect(s.task == CargoTask() && s.machine.state == Machine.rest && s.clock == 0 && !s.clockStarted)
    }

    @Test func theClockStartsAtTheFirstInputAndStopsAtTheFinish() {
        var s = Site()
        run(&s, seconds: 2)
        #expect(s.clock == 0)
        run(&s, ArmInput(up: 0.5), seconds: 1)
        #expect(abs(s.clock - 1) < 1e-6)
        s.replaceTask(.picture(loaded: 3, since: 0))
        run(&s, seconds: 2)
        #expect(abs(s.clock - 1) < 1e-6)
        #expect(Site.clockText(102) == "1:42" && Site.clockText(5.9) == "0:05")
        #expect(s.finishTime == "3 pods in 0:01")
        #expect(s.hint(grip: "space", release: "⇧ space") == nil)
        #expect(s.finale != nil && Site().finale == nil)
    }
}

@Suite struct FeedbackTests {
    @Test func hintsForEachState() {
        let pad = CargoTask.pad
        var s = site(grappleOver: groundStart)
        lower(&s, to: groundStart.y + 0.1)
        s.run(.grip); run(&s, seconds: 0.6)
        lower(&s, to: 2)
        #expect(s.hint(grip: "space", release: "⇧ space") == "Carry it over the pad")
        #expect(!s.overPad && !s.dropLine.amber)
        var state = s.machine.state
        state.x = pad.x; state.z = pad.z + Machine.jaw(state, s.machine.geometry).r
        s.machine = Machine(state: state)
        run(&s, seconds: 0.3)
        #expect(s.overPad && s.dropLine.amber)
        #expect(s.hint(grip: "space", release: "⇧ space") == "Over the pad: press Release (⇧ space)")
        s.run(.release); run(&s, seconds: 0.3)
        #expect(s.toast == nil || s.toast?.text == "Gripped")                   // still falling
        run(&s, seconds: 2.0)
        #expect(s.task.loaded == 0)                                             // landed and hopping: not counted yet
        run(&s, seconds: 0.9)                                                  // a slow fall in lunar gravity, two hops, at rest
        #expect(s.toast?.text == "Loaded 1 / 3" && s.task.loaded == 1)
        run(&s, seconds: 1.6)
        #expect(s.toast == nil)                                                 // gone after about 1.5 s
        s.run(.stop)
        #expect(s.hint(grip: "space", release: "⇧ space") == nil)
    }

    @Test func limitWords() {
        #expect(LimitWords.word("reach") == "Full reach" && LimitWords.word("house") == "Too close" && LimitWords.word("arm") == "Too close")
        #expect(LimitWords.word("boom") == "Boom limit" && LimitWords.word("ground") == "Ground" && LimitWords.word("armTip") == "Ground")
        #expect(LimitWords.word("site") == "Site edge" && LimitWords.word("lander") == "Lander in the way")
        #expect(LimitWords.word("tilt") == nil)                                  // the position wins: nothing stops
        var s = Site()
        var seen: Set<String> = []
        for _ in 0..<600 { s.step(arm: ArmInput(out: 1), drive: .zero, seconds: 1 / 60); if let w = s.limitWord(.arm) { seen.insert(w) } }
        #expect(seen.contains("Full reach") || seen.contains("Ground"))
        run(&s, seconds: 0.5)
        #expect(s.limitWord(.arm) == nil)                                       // only while it lasts
        for _ in 0..<600 { s.step(arm: ArmInput(out: -1), drive: .zero, seconds: 1 / 60); if let w = s.limitWord(.arm) { seen.insert(w) } }
        #expect(seen.contains("Too close"))
    }
}

@Suite struct WorkCameraTests {
    @Test func theCentreIsTheWork() {
        var s = Machine.rest
        s.swing = .pi / 2
        var c = OrbitCamera()
        c.update(s, seconds: 0)
        let g = Machine.grapplePoint(s)
        #expect(abs(c.pivot.x - 0.6 * g.x) < 1e-9 && abs(c.pivot.z - 0.6 * g.z) < 1e-9)
        // Smoothed: a new place is reached by about 63 % after 0.4 s.
        s.swing = -.pi / 2
        for _ in 0..<24 { c.update(s, seconds: 1 / 60) }
        let goal = 0.6 * Machine.grapplePoint(s).x
        #expect(abs((c.pivot.x - 0.6 * g.x) / (goal - 0.6 * g.x) - (1 - exp(-1))) < 0.03)
    }

    @Test func theHeadingFollowsSmoothly() {
        var s = Machine.rest
        var c = OrbitCamera(); c.update(s, seconds: 0)
        s.heading = 1                                                            // the cab's world heading turns with the tracks
        for _ in 0..<36 { c.update(s, seconds: 1 / 60) }                         // 0.6 s: one time constant
        #expect(abs(c.followHeading - (1 - exp(-1))) < 0.03)
    }

    @Test func theEyeNeverEntersTheMachine() {
        for swing in [0.0, 1.5, 3.1, -1.5] {
            var s = Machine.rest; s.swing = swing; s.x = 3; s.z = -2
            var c = OrbitCamera(); c.update(s, seconds: 0)
            for yaw in stride(from: -3.1, through: 3.1, by: 0.4) {
                for pitch in [0.05, 0.6, 1.4] {
                    c.place(yaw: yaw, pitch: pitch, distance: 0)
                    let e = c.pose.position
                    #expect(e.flatDistance(to: Point3(s.x, 0, s.z)) >= OrbitCamera.clearance - 1e-9 || e.y > 4)
                }
            }
        }
    }

    @Test func theFinishFramesTheLanderAndHomeGivesTheViewBack() {
        var s = Machine.rest
        var c = OrbitCamera(); c.update(s, seconds: 0)
        let normal = c.pose
        let lander = CargoTask.lander
        for _ in 0..<60 { c.update(s, grapple: Machine.grapplePoint(s), lander: lander, seconds: 1 / 60) }
        #expect(c.finale > 0.2 && c.finale < 0.4)                               // 3.5 s to frame it
        for _ in 0..<240 { c.update(s, grapple: Machine.grapplePoint(s), lander: lander, seconds: 1 / 60) }
        #expect(c.finale == 1 && c.pose.target.flatDistance(to: lander) < 1e-9)
        let low = c.pose.target.y
        for _ in 0..<60 { c.update(s, grapple: Machine.grapplePoint(s), lander: Point3(lander.x, 20, lander.z), seconds: 1 / 60) }
        #expect(c.pose.target.y > low + 15)                                     // it tilts up with the lift-off
        for _ in 0..<60 { c.update(s, grapple: Machine.grapplePoint(s), lander: Point3(lander.x, 300, lander.z), seconds: 1 / 60) }
        #expect(c.pose.target.y < 2.5 + OrbitCamera.finaleLookAbove + OrbitCamera.finaleFollowUp + 1e-9)       // then stays
        s = Machine.rest
        for _ in 0..<90 { c.update(s, seconds: 1 / 60) }
        #expect(c.finale == 0 && c.pose == normal)
    }

    @Test func theHintStaysUntilTheCameraMoved() {
        var rig = CameraRig()
        #expect(rig.hint(reset: "R") == "Drag: orbit · Scroll: zoom · R: reset")
        rig.zoom(by: 0.9)
        #expect(rig.hint(reset: "R") == nil)
        rig.set(.cab)
        #expect(rig.hint(reset: "R") == "Drag: look around")
        rig.drag(dx: 3, dy: 0)
        #expect(rig.hint(reset: "R") == nil)
        #expect(CabView.fieldOfView == 60)
    }
}

@Suite struct StreamGrantTests {
    private let full = #"{"t":"hello","stream":2,"granted":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true,"devices":true},"devices":[]}"#
    private let movementOnly = #"{"t":"hello","stream":2,"granted":{"axes":["x","y","z","rx","ry","rz"],"keys":false,"rate":60,"blocks":false,"devices":true},"devices":[]}"#

    @Test func theParserReadsTheGrants() {
        var parser = StreamParser()
        _ = parser.feed(Data((movementOnly + "\n").utf8))
        #expect(parser.grants == StreamGrants())
        _ = parser.feed(Data((full + "\n").utf8))
        #expect(parser.grants == .all)
    }

    /// Movement only (the recipe is not added): a long run with a changing state sends nothing, so Open Orbital never
    /// refuses a line and never closes the connection for it.
    @Test func movementOnlySendsNothingButTheHello() {
        var box = Outbox()
        var site = Site()
        var sent: [String] = []
        for frame in 0..<(60 * 60) {
            let t = Double(frame) / 60
            site.step(arm: ArmInput(out: sin(t)), drive: DriveInput(drive: cos(t * 0.7), turnCab: 0.3), seconds: 1 / 60)
            if frame % 300 == 0 { site.run(frame % 600 == 0 ? .grip : .release) }
            box.set("context", StreamLines.context([site.context]))
            box.set("unavailable", StreamLines.unavailable(site.unavailable))
            box.set("cargo", StreamLines.cargo(loaded: site.task.loaded, of: 3))
            box.set("machine", StreamLines.machine(title: site.machineTitle, stopped: false), every: 0.5)
            sent += box.due(now: t, grants: StreamGrants())
        }
        #expect(sent.isEmpty)
    }

    @Test func withTheFullGrantTheLinesComeAndALaterGrantSendsTheState() {
        var box = Outbox()
        box.set("context", StreamLines.context(["carrying"]))
        box.set("cargo", StreamLines.cargo(loaded: 1, of: 3))
        #expect(box.due(now: 0, grants: StreamGrants()).isEmpty)
        #expect(box.due(now: 1, grants: StreamGrants(keys: false, blocks: true)) == [StreamLines.cargo(loaded: 1, of: 3)])
        box.resendAll()                                                        // a second answer…
        #expect(box.due(now: 2, grants: .all) == [StreamLines.context(["carrying"]), StreamLines.cargo(loaded: 1, of: 3)])  // …that grants keys too
        #expect(StreamGrants(keys: true).allows(StreamLines.unavailable([])) && !StreamGrants(keys: true).allows(StreamLines.cargo(loaded: 0, of: 3)))
    }

    @Test func theMachineBlockAtMostTwiceASecond() {
        var box = Outbox()
        var count = 0
        for frame in 0..<600 {
            box.set("machine", StreamLines.machine(title: "Out \(frame) m", stopped: false), every: 0.5)
            count += box.due(now: Double(frame) / 60).count
        }
        #expect(count <= 21)
    }

    @MainActor
    @Test func aLimitByeBacksOffTenSeconds() {
        let limit = StreamInput.retry(after: "limit")
        #expect(limit.delay == 10 && limit.reason == "Open Orbital closed the connection (too many messages)")
        #expect(StreamInput.retry(after: nil).delay == 2 && StreamInput.retry(after: "quit").delay == 2)
        var parser = StreamParser()
        #expect(parser.feed(Data(#"{"t":"bye","why":"limit"}"#.utf8 + Data("\n".utf8))) == [.goodbye("limit")])
    }
}
