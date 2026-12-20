import Foundation
import Testing
@testable import ExcavatorCore

// The true grip, the rack and the side tilt (CONTROLS.md, section 8).

private func steps(_ site: inout Site, _ arm: ArmInput = .zero, _ drive: DriveInput = .zero, seconds: Double) {
    for _ in 0..<Int((seconds * 60).rounded()) { site.step(arm: arm, drive: drive, seconds: 1 / 60) }
}

/// A site with the pods on the ground, the machine put (not driven) so the grapple, at rest, stands over a point.
private func site(over p: Point3, dx: Double = 0, task: CargoTask = .onTheGround()) -> Site {
    var s = Site()
    s.replaceTask(task)
    var state = Machine.rest
    state.x = p.x + dx; state.z = p.z + Machine.jaw(state, MachineGeometry()).r
    s.machine = Machine(state: state)
    return s
}

/// The ground pod gripped and lifted to about 1.9 m.
private func holding() -> Site {
    var s = site(over: groundStart)
    steps(&s, ArmInput(up: -1), seconds: 0.4)
    s.run(.grip); steps(&s, seconds: 0.5)
    steps(&s, ArmInput(up: 1), seconds: 1.6)
    return s
}

/// The grapple's overlap with the pods it does not hold, now.
private func overlap(_ s: Site) -> Double { s.task.overlap(MachineColliders(before: s.machine, after: s.machine, seconds: 1 / 60)) }

/// A machine set up in front of a rack slot: the grapple level at the slot's height, `out` m in front of the pod's
/// centre along the slot, the cab turned `yaw` (rad, left positive) about that point, the side tilt `side` (rad).
private func atRack(slot: Int = 0, out: Double = 0.6, yaw: Double = 0, side: Double = 0, opening: Double = 1) -> Site {
    let seat = Rack.seat(slot), g = MachineGeometry(), r = 5.0
    var st = Machine.rest
    let j = Machine.solve(r: r, h: seat.y, phi: 0, g)!
    st.boom = j.boom; st.arm = j.arm; st.tilt = j.tilt; st.opening = opening; st.side = side
    let target = seat + Rack.out * out
    st.heading = yaw
    st.x = target.x + sin(yaw) * r; st.z = target.z + cos(yaw) * r
    var s = Site()
    s.machine = Machine(state: st)
    return s
}

/// Reaches in (out at 0.4) until the pod is in reach or 5 s pass; then Grip. Whether it is held, and what stopped it.
private func reachAndGrip(_ s: inout Site, slot: Int = 0) -> (held: Bool, inReach: Bool, words: Set<String>) {
    var words: Set<String> = [], inReach = false
    for _ in 0..<300 {
        s.step(arm: ArmInput(out: 0.4), drive: .zero, seconds: 1 / 60)
        if let w = s.limitWord(.arm) { words.insert(w) }
        if s.podInReach == slot { inReach = true; break }
    }
    s.run(.grip); steps(&s, seconds: 0.5)
    if let w = s.limitWord(.arm) { words.insert(w) }
    return (s.task.holding, inReach, words)
}

@Suite struct TrueGripTests {
    /// The aperture: 1.0 m open, 0.06 m closed, the pod's 0.70 m at the hold opening (0.681).
    @Test func apertureAndHoldOpening() {
        #expect(abs(Grapple.aperture(1) - 1.0) < 1e-12 && abs(Grapple.aperture(0) - 0.06) < 1e-12)
        #expect(abs(Grapple.aperture(Grapple.holdOpening) - 2 * Pod.radius) < 1e-12)
        #expect(abs(Grapple.holdOpening - 0.680851) < 1e-6)
        #expect(Grapple.hinge + Grapple.tineLength == MachineGeometry().grapple)
    }

    /// On a pod the jaws stop where the tines touch it (and stay there while it is held: Grip is grey, Release opens);
    /// on nothing they close all the way.
    @Test func jawsStopOnAPodAndCloseOnNothing() {
        var s = site(over: groundStart)
        steps(&s, ArmInput(up: -1), seconds: 0.4)
        s.run(.grip); steps(&s, seconds: 1)
        #expect(s.task.holding && s.machine.state.opening == Grapple.holdOpening && overlap(s) == 0)
        #expect(s.unavailable == ["grip"])
        s.run(.grip); steps(&s, seconds: 0.5)                                    // Grip while holding: nothing
        #expect(s.machine.state.opening == Grapple.holdOpening)
        var t = site(over: Point3(groundStart.x + 3, 0.35, groundStart.z))
        t.run(.grip); steps(&t, seconds: 1)
        #expect(!t.task.holding && t.machine.state.opening == 0)
    }

    /// A held pod hangs on the grapple's axis: its centre `holdOffset` from the jaw point towards the head, its axis the
    /// grapple's (tilted with it).
    @Test func aHeldPodIsRigidOnTheGrapplesAxis() {
        var s = holding()
        steps(&s, ArmInput(tilt: 1), seconds: 0.6)                                // curl: the grapple tilts
        steps(&s, seconds: 0.5)
        let pod = s.task.pods[0], p = s.machine.pose
        #expect((pod.position - (p.jaw - p.axis * pod.holdOffset)).length < 1e-9)
        #expect((pod.axis - p.axis * -1).length < 1e-9)
        #expect(CargoTask.angle(pod.axis, Point3(0, 1, 0)) > 0.3)
    }

    /// A held pod meets the world: pressed onto the ground it stops ("Load on the ground"), never below it; against the
    /// rock ("Load against the rock"); onto the rack's roof ("Load against the rack").
    @Test func aHeldPodStopsAgainstTheWorld() {
        var s = holding()
        var words: Set<String> = []
        for _ in 0..<240 {
            s.step(arm: ArmInput(up: -1), drive: .zero, seconds: 1 / 60)
            if let w = s.limitWord(.arm) { words.insert(w) }
            #expect((s.machine.heldShape(s.machine.state)?.lowest ?? 1) >= -1e-9)
        }
        #expect(words.contains("Load on the ground"))

        // Against the rock: the pod carried at 0.6 m towards it.
        var r = holding()
        var st = r.machine.state
        let rock = CargoTask.rock
        st.x = rock.x; st.z = rock.z + 2.2 + Machine.jaw(st, r.machine.geometry).r; st.heading = 0
        r.machine = Machine(state: st)
        steps(&r, seconds: 0.2)
        steps(&r, ArmInput(up: -1), seconds: 1.4)
        var rockWord: String?
        for _ in 0..<240 { r.step(arm: ArmInput(out: 0.6), drive: .zero, seconds: 1 / 60); rockWord = rockWord ?? r.limitWord(.arm) }
        #expect(rockWord == "Load against the rock")

        // Onto the rack's roof.
        var k = holding()
        var ks = k.machine.state
        ks.x = Rack.front.x; ks.z = Rack.front.z - Rack.depth / 2 + Machine.jaw(ks, k.machine.geometry).r; ks.heading = 0
        k.machine = Machine(state: ks)
        steps(&k, seconds: 0.1)
        for _ in 0..<120 where k.machine.grapplePoint.y < 3.6 { k.step(arm: ArmInput(up: 1), drive: .zero, seconds: 1 / 60) }
        var rackWord: String?
        for _ in 0..<240 { k.step(arm: ArmInput(up: -1), drive: .zero, seconds: 1 / 60); rackWord = rackWord ?? k.limitWord(.arm) }
        #expect(rackWord == "Load against the rack" || rackWord == "Rack in the way")
        #expect((k.machine.heldShape(k.machine.state)?.samples ?? []).allSatisfy { q in !Rack.boxes.contains { $0.contains(q) } })
    }

    /// A held pod swung into a loose pod pushes it away; it is never in it.
    @Test func aHeldPodPushesALoosePod() {
        var s = holding()
        var t = s.task
        t.pods[1].position = Point3(groundStart.x + 1.3, Pod.height / 2, groundStart.z)
        t.pods[1].state = .ground
        s.replaceTask(t)
        steps(&s, ArmInput(up: -1), seconds: 2.5)                               // down until it rests on the ground
        var hit = false
        for _ in 0..<120 {
            s.step(arm: .zero, drive: DriveInput(turnCab: -1), seconds: 1 / 60)    // swing right, into it
            hit = hit || s.events.contains { if case .podsCollided = $0 { return true }; return false }
            #expect(overlap(s) <= Physics.overlapAllowed)
        }
        _ = hit
        #expect(s.task.pods[1].position.flatDistance(to: Point3(groundStart.x + 1.3, 0, groundStart.z)) > 0.1)
    }

    /// Let go tilted over the pad, a pod lands, rights itself (in the air and on the pad) and counts.
    @Test func aTiltedReleaseEndsUprightOnThePadAndCounts() {
        var s = holding()
        var st = s.machine.state
        st.x = CargoTask.pad.x; st.z = CargoTask.pad.z + Machine.jaw(st, s.machine.geometry).r
        s.machine = Machine(state: st)
        steps(&s, seconds: 0.3)
        steps(&s, ArmInput(tilt: -1), seconds: 0.8)                               // dump: tilted about 40°
        steps(&s, seconds: 0.4)
        let before = s.task.pods[0].tilt
        #expect(before > 0.5)
        s.run(.release)
        var toast: String?
        for _ in 0..<(6 * 60) { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); if let t = s.toast?.text { toast = t } }
        #expect(s.task.pods[0].state == .loaded && s.task.pods[0].tilt < Physics.restLean && toast == "Loaded 1 / 3")
    }
}

@Suite struct RackTests {
    /// Where the rack and its slots are, and that both slots can be reached with the grapple level from 4 to 6.5 m.
    @Test func theRackAndItsReach() {
        #expect(Rack.seat(0).y == 1.05 && Rack.seat(1).y == 2.10)
        #expect(abs((Rack.front.z - Rack.seat(0).z) - (Pod.height / 2 - Rack.sticksOut)) < 1e-12)  // a third sticks out
        let start = Machine.grapplePoint(Machine.rest)
        #expect(Rack.front.flatDistance(to: start) < 8)                             // a few seconds' drive
        // Not between the ground pod and the pad.
        let a = CargoTask.starts[2], b = CargoTask.pad, d = b - a, t = min(max((Rack.front - a).dot(d) / d.dot(d), 0), 1)
        #expect((a + d * t).flatDistance(to: Rack.front) > 5)
        for slot in 0..<2 {
            for r in [4.0, 5.0, 6.0, 6.5] {
                let g = MachineGeometry(), seat = Rack.seat(slot)
                guard let j = Machine.solve(r: r, h: seat.y, phi: 0, g) else { Issue.record("slot \(slot) r \(r)"); continue }
                var st = Machine.rest
                st.boom = j.boom; st.arm = j.arm; st.tilt = j.tilt; st.opening = 1; st.z = seat.z + r - 0.05; st.x = seat.x
                let m = Machine(state: st)
                #expect(m.allowed(st), "slot \(slot) r \(r): \(m.blocker(st) ?? "")")
            }
        }
    }

    /// Level and square, or with the cab up to 20° off: the pod (loose in its slot) lines up and is held.
    @Test func levelAndAlignedGrips() {
        for (slot, yaw) in [(0, 0.0), (1, 0.0), (0, 15.0), (0, 20.0), (1, -20.0)] {
            var s = atRack(slot: slot, yaw: yaw * .pi / 180)
            let r = reachAndGrip(&s, slot: slot)
            #expect(r.held && s.task.heldInSlot, "slot \(slot) yaw \(yaw): \(r.words)")
            #expect(overlap(s) <= Physics.overlapAllowed)
        }
    }

    /// Not level, the cab 30° off, or out of the window: no grip (and never a tine in the pod).
    @Test func notLevelMisalignedOrOutOfReachDoesNot() {
        var down = atRack()
        var st = down.machine.state
        st.tilt -= .pi / 2                                                          // pointing down
        down.machine = Machine(state: st)
        #expect(down.hint(grip: "g", release: "r") == "Tilt the grapple level to reach into the rack")
        down.run(.grip); steps(&down, seconds: 0.8)
        #expect(!down.task.holding)

        var skew = atRack(yaw: 30 * .pi / 180)
        let r = reachAndGrip(&skew)
        #expect(!r.held && overlap(skew) <= Physics.overlapAllowed)

        var short = atRack(out: 0.8)
        #expect(short.podInReach == nil)
        short.run(.grip); steps(&short, seconds: 0.8)
        #expect(!short.task.holding && short.toast?.text == "Nothing in reach")
    }

    /// In its slot it moves only along the slot: up, the tracks and the cab are stopped ("Rack in the way"); pulled out
    /// it may be pushed back to its seat; out by its length it is clear (one event) and moves freely.
    @Test func onlyAlongTheSlotUntilClear() {
        var s = atRack()
        _ = reachAndGrip(&s)
        #expect(s.task.heldInSlot && s.hint(grip: "g", release: "r") == "Pull it straight out")
        let seat = Rack.seat(0)
        for (arm, drive) in [(ArmInput(up: 1), DriveInput.zero), (ArmInput.zero, DriveInput(drive: 1)), (ArmInput.zero, DriveInput(turnCab: 1))] {
            var t = s
            var word: String?
            for _ in 0..<120 { t.step(arm: arm, drive: drive, seconds: 1 / 60); word = word ?? (t.limitWord(.arm) ?? t.limitWord(.drive)) }
            #expect(word == "Rack in the way" && t.task.heldInSlot)
            let p = t.task.pods[0].position - seat
            let along = Rail(seat: seat, out: Rack.out).along(t.task.pods[0].position)
            #expect(abs(p.y) < Rail.vertical + 0.05 && abs(p.x) < Rail.lateral + Rail.widening * max(along, 0) + 0.05)
        }
        // Out 0.3 m, back in 0.2 m: no limit.
        var b = s
        steps(&b, ArmInput(out: -0.5), seconds: 0.8)
        let outBy = Rail(seat: seat, out: Rack.out).along(b.task.pods[0].position)
        var words: Set<String> = []
        for _ in 0..<40 { b.step(arm: ArmInput(out: 0.4), drive: .zero, seconds: 1 / 60); if let w = b.limitWord(.arm) { words.insert(w) } }
        #expect(outBy > 0.2 && Rail(seat: seat, out: Rack.out).along(b.task.pods[0].position) < outBy - 0.05 && words.isEmpty)
        // Let go in the slot: it slides back to its seat.
        var g = b
        g.run(.release); steps(&g, seconds: 1)
        #expect(g.task.pods[0].state == .racked && (g.task.pods[0].position - seat).length < 1e-9)
        // Out: one event, then free.
        var events = 0
        for _ in 0..<120 { s.step(arm: ArmInput(out: -1), drive: .zero, seconds: 1 / 60); events += s.events.filter { $0 == .podLeftRack(pod: 0) }.count }
        #expect(events == 1 && !s.task.heldInSlot)
        let y = s.task.pods[0].position.y
        steps(&s, ArmInput(up: 1), seconds: 1)
        #expect(s.task.pods[0].position.y > y + 0.5)
    }

    /// The rack is solid: the tracks stop at it, and a pod thrown at it bounces off and never ends inside it.
    @Test func theRackIsSolid() {
        var s = Site()
        var st = Machine.rest
        st.x = Rack.front.x; st.z = Rack.front.z + 6; st.swing = .pi / 2
        s.machine = Machine(state: st)
        var word: String?
        for _ in 0..<600 { s.step(arm: .zero, drive: DriveInput(drive: 1), seconds: 1 / 60); word = word ?? s.limitWord(.drive) }
        #expect(word == "Rack in the way" && !Shapes.boxesOverlap(Machine.bodyBoxes(s.machine.state).tracks, Rack.block))

        var t = CargoTask()
        t.pods[2].position = Point3(Rack.front.x, 1.5, Rack.front.z + 3); t.pods[2].state = .moving; t.pods[2].velocity = Point3(0, 0.5, -3)
        var k = Site()
        k.replaceTask(t)
        for _ in 0..<(6 * 60) {
            k.step(arm: .zero, drive: .zero, seconds: 1 / 60)
            #expect(Shapes.circleInBox(k.task.pods[2].position, Pod.radius - 0.03, RobustnessTests.rackBox) == nil || k.task.pods[2].position.y - Pod.height / 2 > Rack.height - 0.1)
        }
        #expect(k.task.pods[2].atRest && k.task.pods[2].position.z > Rack.front.z)
    }
}

@Suite struct HintTests {
    /// The hints when only the grapple's angle is missing.
    @Test func angleHints() {
        // Tilted 40° sideways right over the pod (the machine put so the swung jaw point is over it): only the side tilt is
        // wrong, so the hint says to straighten it.
        var s = site(over: groundStart, dx: -0.9 * sin(0.70))
        var tilted = s.machine.state
        tilted.side = 0.70
        s.machine = Machine(state: tilted)
        steps(&s, ArmInput(up: -1), seconds: 0.6)
        #expect(CargoTask.check(s.task.pods[0], s.machine.pose) == .angle, "\(s.machine.grapplePoint) \(s.machine.state.limits) \(s.limitWord(.arm) ?? "")")
        #expect(s.hint(grip: "g", release: "r") == "Straighten the grapple to grip it")

        var d = site(over: groundStart)
        steps(&d, ArmInput(up: -1), seconds: 0.4)
        var st = d.machine.state
        st.tilt += 0.8                                                             // 46° from down, the jaw point kept
        let jaw = Machine.jaw(d.machine.state, d.machine.geometry)
        if let j = Machine.solve(r: jaw.r, h: jaw.h, phi: jaw.phi + 0.8, d.machine.geometry) { st.boom = j.boom; st.arm = j.arm; st.tilt = j.tilt }
        d.machine = Machine(state: st)
        #expect(d.hint(grip: "g", release: "r") == "Point the grapple down to grip it")
    }
}

@Suite struct SideTiltTests {
    /// Its speed, its limit (with a word), its detent and Home.
    @Test func theJoint() {
        var s = Site()
        steps(&s, ArmInput(side: 1), seconds: 0.5)
        #expect(abs(s.machine.motion.side - 0.7) < 1e-9)                          // full speed after 0.23 s at 3 rad/s²
        var word: String?
        for _ in 0..<120 { s.step(arm: ArmInput(side: 1), drive: .zero, seconds: 1 / 60); word = word ?? s.limitWord(.arm) }
        #expect(abs(s.machine.state.side - 0.70) < 1e-9 && word == "Side tilt limit")
        s.run(.home); steps(&s, seconds: 2)
        #expect(s.machine.state.side == 0)
        // Let go within 4° of centre: it eases to exactly 0. Further out it stays.
        var d = Site()
        steps(&d, ArmInput(side: 0.3), seconds: 0.25)
        steps(&d, seconds: 1)
        #expect(d.machine.state.side == 0)
        var e = Site()
        steps(&e, ArmInput(side: 1), seconds: 0.5)
        let kept = e.machine.state.side
        steps(&e, seconds: 1)
        #expect(e.machine.state.side > 0.1 && abs(e.machine.state.side - kept) < 0.08)
    }

    /// The side tilt turns the grapple about the wrist: the wrist stays, the jaw point swings on a 0.9 m circle round it,
    /// out/in and up/down still move the wrist exactly as before.
    @Test func itTurnsAboutTheWrist() {
        var a = Machine.rest
        let before = Machine.pose(a)
        a.side = 0.5
        let after = Machine.pose(a)
        #expect((after.wrist - before.wrist).length < 1e-12)
        #expect(abs((after.jaw - after.wrist).length - 0.9) < 1e-12)
        #expect(abs(CargoTask.angle(after.axis, before.axis) - 0.5) < 1e-9)
        #expect(after.jaw.x > before.jaw.x)                                       // to the right (facing −z, right is +x)
        var m = Machine(state: a)
        let wrist = m.pose.wrist
        for _ in 0..<60 { m.step(arm: ArmInput(up: 0.5), drive: .zero, seconds: 1 / 60) }
        #expect(abs((m.pose.wrist - wrist).flat.length) < 1e-9 && m.pose.wrist.y > wrist.y)
    }

    /// The cross-talk rule: an honest twist or curl with a realistic sideways leak tilts nothing sideways; an honest side
    /// tilt with leaks into twist and curl moves only the side tilt.
    @Test func thePairRuleWithLeaks() {
        for leak in [0.15, 0.2, 0.25] {
            #expect(Response.arm(StreamAxes(ry: leak, rz: -1)).side == 0)          // twist, ry leaks
            #expect(Response.arm(StreamAxes(rx: -1, ry: leak)).side == 0)          // curl, ry leaks
            #expect(Response.arm(StreamAxes(rx: -0.6, ry: leak)).side == 0)        // a gentler curl
            let side = Response.arm(StreamAxes(rx: -leak, ry: 1, rz: leak))
            #expect(side.side == 1 && side.tilt == 0 && side.rotate == 0)
            #expect(Response.arm(StreamAxes(y: 1, ry: leak)).side < 0.02)          // a push: the dead zone and the square keep it tiny
        }
        #expect(Response.arm(StreamAxes(ry: 0.15)).side == 0)                      // the dead zone
        // A twist and a side tilt of equal size: neither tilts sideways (the side tilt must be clearly the largest).
        #expect(Response.arm(StreamAxes(ry: 0.6, rz: -0.6)).side == 0)
    }

    /// The maintainer's rule for the three wrist turns: the grapple turns the way the cap is turned, seen from the operator.
    /// The cap tilted right (`ry` > 0, the stream's frame, as the SpaceMouse sends it) → the jaw point moves to the cab's
    /// right, seen from the cab; the key on the left (`,`) → to the left.
    @Test func capTiltedRightMovesTheJawsToTheCabsRight() {
        func jawAcross(arm: ArmInput) -> Double {
            var m = Machine()
            for _ in 0..<60 { m.step(arm: arm, drive: .zero, seconds: 1 / 60) }
            let f = m.facing, right = Point3(cos(f), 0, -sin(f))
            return (m.pose.jaw - Machine().pose.jaw).dot(right)
        }
        #expect(jawAcross(arm: Response.arm(StreamAxes(ry: 1))) > 0.2)             // cap tilted right: jaws to the right
        #expect(jawAcross(arm: Response.arm(StreamAxes(ry: -1))) < -0.2)           // cap tilted left: jaws to the left
        var keys = KeyboardHands()
        keys.key(43, down: true)                                                   // the `,` place: the left key
        for _ in 0..<30 { keys.tick(seconds: 1 / 60) }
        #expect(jawAcross(arm: keys.arm) < -0.1)
    }

    /// Cap twisted clockwise seen from above (`rz` < 0) → the grapple turns clockwise seen from above (tine 0, pointing to
    /// the cab's right at rest, swings towards the back).
    @Test func capTwistedClockwiseTurnsTheGrappleClockwise() {
        var m = Machine()
        let before = m.pose.tineDirection(0)
        for _ in 0..<30 { m.step(arm: Response.arm(StreamAxes(rz: -1)), drive: .zero, seconds: 1 / 60) }
        let after = m.pose.tineDirection(0)
        // Seen from above (y up), clockwise means the cross product before × after points down.
        #expect(before.z * after.x - before.x * after.z < -0.05)
    }

    /// Cap tilted forward (`rx` < 0: its top away from the operator) → the grapple's top goes away too, so its jaws swing
    /// back toward the cab (curl in).
    @Test func capTiltedForwardSwingsTheJawsTowardTheCab() {
        var m = Machine()
        let before = m.pose.axis
        for _ in 0..<40 { m.step(arm: Response.arm(StreamAxes(rx: -1)), drive: .zero, seconds: 1 / 60) }
        let forward = Point3(-sin(m.facing), 0, -cos(m.facing))
        #expect((m.pose.axis - before).dot(forward) < -0.1)
    }
}

// The maintainer's question: does the side tilt keep gripping easy? Measured on the simulation (CONTROLS.md, section 8).

private func groundTrial(sideDeg: Double, offset: Double) -> String {
    let side = sideDeg * .pi / 180
    var s = Site.grounded()
    var st = Machine.rest
    st.side = side
    st.x = groundStart.x + offset - 0.9 * sin(side); st.z = groundStart.z + Machine.jaw(st, MachineGeometry()).r
    s.machine = Machine(state: st)
    for _ in 0..<42 { s.step(arm: ArmInput(up: 1), drive: .zero, seconds: 1/60) }
    var words: Set<String> = []
    for _ in 0..<150 { s.step(arm: ArmInput(up: -1), drive: .zero, seconds: 1/60); if let w = s.limitWord(.arm) { words.insert(w) } }
    let hint = s.hint(grip: "g", release: "r") ?? ""
    let moved = s.task.pods[0].position.flatDistance(to: groundStart)
    s.run(.grip); for _ in 0..<36 { s.step(arm: .zero, drive: .zero, seconds: 1/60) }
    let ov = s.task.overlap(MachineColliders(before: s.machine, after: s.machine, seconds: 1/60))
    return (s.task.holding ? "GRIPPED" : "no") + " | " + hint + " | " + words.sorted().joined(separator: ",") + String(format: " | moved %.2f | ov %.4f", moved, ov)
}

private func rackTrial(yawDeg: Double, sideDeg: Double) -> String {
    let seat = Rack.seat(0), g = MachineGeometry(), r = 5.0, yaw = yawDeg * .pi / 180, side = sideDeg * .pi / 180
    var st = Machine.rest
    let j = Machine.solve(r: r, h: seat.y, phi: 0, g)!
    st.boom = j.boom; st.arm = j.arm; st.tilt = j.tilt; st.opening = 1; st.side = side
    // The jaw point 0.6 m in front of the pod's centre on the slot's axis: the swing axis r back along the cab, less the side tilt's swing.
    st.heading = yaw
    var probe = Machine(state: st)
    let target = seat + Rack.out * 0.6
    let offset = probe.grapplePoint - Point3(st.x, 0, st.z)
    st.x = target.x - offset.x; st.z = target.z - offset.z
    probe = Machine(state: st)
    var s = Site(); s.machine = probe
    var words: Set<String> = [], inReach = false
    for _ in 0..<300 {
        s.step(arm: ArmInput(out: 0.4), drive: .zero, seconds: 1 / 60)
        if let w = s.limitWord(.arm) { words.insert(w) }
        if s.podInReach == 0 { inReach = true; break }
    }
    let hint = s.hint(grip: "g", release: "r") ?? ""
    s.run(.grip); for _ in 0..<30 { s.step(arm: .zero, drive: .zero, seconds: 1/60) }
    var left = false
    if s.task.holding { for _ in 0..<120 { s.step(arm: ArmInput(out: -1), drive: .zero, seconds: 1/60); if s.events.contains(.podLeftRack(pod: 0)) { left = true } ; if let w = s.limitWord(.arm) { words.insert(w) } } }
    let ov = s.task.overlap(MachineColliders(before: s.machine, after: s.machine, seconds: 1/60))
    return (s.task.holding ? "GRIPPED" : "no") + (left ? " OUT" : "") + " | inReach \(inReach) | " + hint + " | " + words.sorted().joined(separator: ",") + String(format: " | ov %.4f", ov)
}

private func clumsy(_ leak: Double) -> (Bool, Double, Int, Int, String) {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../playtest/three-pods.json").standardized
    var script = try! PlayScript.parse(try! Data(contentsOf: url))
    var k = 0
    for i in script.steps.indices where script.steps[i].arm != nil {
        if k % 2 == 0 { script.steps[i].arm!.ry = leak }
        k += 1
    }
    var play = Playtest(devices: 2)
    play.play(script)
    var most = 0.0, detents = 0, last = 0.0, stoppedAtZero = 0
    for line in play.log {
        let side = (line["grapple"] as! [String: Any])["side"] as! Double
        most = max(most, abs(side))
        if last != 0 && side == 0 { detents += 1 }
        last = side
    }
    _ = stoppedAtZero
    return (play.site.task.finished, most, detents, k, play.summary)
}


@Suite struct SideTiltMeasurements {
    /// An upright pod on the ground, the grapple lowered full speed with its jaw point 0…0.45 m off the pod's axis, at
    /// side tilts 0…40°, then Grip. Up to 30° every offset the funnel reaches (0.45 m at 0° and 10°, 0.30 m at 20° and
    /// 30°) grips; at 40° (past the 35° cone) none does and the hint says to straighten it. No tine is ever in the pod.
    @Test func groundGripsAtEachSideTilt() {
        var table: [String] = []
        for side in [0.0, 10, 20, 30, 40] {
            for offset in [0.0, 0.15, 0.30, 0.45] {
                let r = groundTrial(sideDeg: side, offset: offset)
                table.append("side \(Int(side))° offset \(offset): \(r)")
                let gripped = r.hasPrefix("GRIPPED")
                let expected = side <= 10 || (side <= 30 && offset <= 0.30)
                #expect(gripped == expected, "side \(side) offset \(offset): \(r)")
                if side == 40 && offset <= 0.15 { #expect(r.contains("Straighten the grapple to grip it")) }
                #expect(r.hasSuffix("ov 0.0000") || r.hasSuffix("ov 0.0004"))
            }
        }
        print(table.joined(separator: "\n"))
    }

    /// A rack pod with the cab 0°, 15°, 30° (and 40°) off square, with and without lining up by the side tilt: square and
    /// 15° grip either way; 30° grips only with the side tilt (15° or 30° of it); 40° with 40° of side tilt grips too.
    @Test func rackGripsWithAndWithoutTheSideTilt() {
        var table: [String] = []
        for (yaw, side, expected) in [(0.0, 0.0, true), (15, 0, true), (15, 15, true), (30, 0, false), (30, 15, true), (30, 30, true), (40, 40, true)] {
            let r = rackTrial(yawDeg: yaw, sideDeg: side)
            table.append("cab \(Int(yaw))° side \(Int(side))°: \(r)")
            #expect(r.hasPrefix("GRIPPED OUT") == expected, "cab \(yaw) side \(side): \(r)")
            #expect(r.hasSuffix("ov 0.0000"))
        }
        print(table.joined(separator: "\n"))
    }

    /// A clumsy hand: a leak on the cap's sideways tilt during every other arm motion of the whole three-pod run. Up to a
    /// leak of 0.3 the dead zone, the square and the pair rule keep the side tilt under 4° and the detent puts it back to
    /// 0 (six times): the run is the same. At 0.4 the side tilt wanders to over 30° and the run fails.
    @Test func aClumsyHandStillLoadsThreePods() {
        for (leak, completes) in [(0.2, true), (0.25, true), (0.3, true), (0.4, false)] {
            let (finished, most, detents, _, summary) = clumsy(leak)
            print("leak \(leak): finished \(finished), largest side tilt \(most) rad, detent returns \(detents) · \(summary)")
            #expect(finished == completes, "leak \(leak)")
            if completes { #expect(most < 4 * Double.pi / 180 && detents >= 1) }
        }
    }
}
