import Foundation
import Testing
@testable import ExcavatorCore

// The pods' physics, the machine's weight and the events (CONTROLS.md, section 7, "Physics, as built").

private let g = CargoTask.gravity
private let far = Point3(30, 5, 30)                                          // a grapple point far from everything

/// A task with pod 0 free at a place, moving; the others where they start.
private func task(pod0 at: Point3, velocity: Point3 = .zero) -> CargoTask {
    var t = CargoTask.onTheGround()
    t.pods[0].position = at
    t.pods[0].state = .moving
    t.pods[0].velocity = velocity
    return t
}

/// One frame of the task alone (no machine).
private func frame(_ t: inout CargoTask, _ dt: Double = 1 / 60) {
    t.update(grapple: far, openingBefore: 1, openingAfter: 1, seconds: dt)
}

private func steps(_ site: inout Site, _ arm: ArmInput = .zero, _ drive: DriveInput = .zero, seconds: Double) {
    for _ in 0..<Int((seconds * 60).rounded()) { site.step(arm: arm, drive: drive, seconds: 1 / 60) }
}

/// A site whose machine is put (not driven) so its grapple, at rest, stands over a point, facing −z.
private func site(over p: Point3, task: CargoTask = CargoTask.onTheGround(), dx: Double = 0) -> Site {
    var site = Site.grounded()
    site.replaceTask(task)
    var state = Machine.rest
    state.x = p.x + dx; state.z = p.z + Machine.jaw(state, MachineGeometry()).r
    site.machine = Machine(state: state)
    return site
}

/// The kinetic and potential energy of the free pods (per unit mass).
private func energy(_ t: CargoTask) -> Double {
    t.pods.filter { $0.state != .held }.reduce(0) { $0 + $1.velocity.dot($1.velocity) / 2 + g * $1.position.y }
}

/// A seeded generator (no clock, no system randomness).
private struct Seeded {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(UInt64(1) << 53)
    }
    mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

@Suite struct FallingTests {
    /// Dropped with its bottom 2 m up: it touches down after √(2·2/1.62) = 1.571 s at 2.546 m/s, hops 0.18 m (e² × 2) and
    /// 0.016 m, and is at rest within 3.3 s.
    @Test func fallTimeAndBounceHeightsInLunarGravity() {
        var t = task(pod0: Point3(0, 2 + Pod.height / 2, 0))
        var time = 0.0, firstTouch: Double?, impact = 0.0, peaks: [Double] = [], rising = false, peak = 0.0, last = t.pods[0].position.y
        var restAt: Double?
        while time < 6 {
            frame(&t); time += 1 / 60
            for e in t.physicsEvents { if case let .podLanded(_, _, speed, on) = e, firstTouch == nil { firstTouch = time; impact = speed; #expect(on == .ground) } }
            let y = t.pods[0].position.y
            if y > last { rising = true; peak = max(peak, y) } else if rising { peaks.append(peak - Pod.height / 2); rising = false; peak = 0 }
            last = y
            if restAt == nil, t.pods[0].atRest { restAt = time }
        }
        #expect(abs((firstTouch ?? 0) - (4 / g).squareRoot()) < 1 / 60 + 1e-9)
        #expect(abs(impact - (2 * g * 2).squareRoot()) < 1e-6)
        #expect(peaks.count >= 2 && abs(peaks[0] - 0.09 * 2) < 0.003 && abs(peaks[1] - 0.09 * 0.09 * 2) < 0.002)
        #expect((restAt ?? 99) < 3.3 && t.pods[0].state == .ground)
        #expect(abs(t.pods[0].position.y - Pod.height / 2) < 1e-12 && t.pods[0].velocity == .zero)
    }

    /// From any height up to 6 m, and thrown at up to 4 m/s, a pod is at rest within 7 s and upright soon after.
    @Test func comesToRestWithinBoundedTimeAndUpright() {
        for h in [0.2, 0.5, 1, 2, 4, 6] {
            for v in [0.0, 1.5, 4] {
                var t = task(pod0: Point3(-10, h + Pod.height / 2, 5), velocity: Point3(v, 0, -v / 2))
                var restAt: Double?
                for n in 1...(11 * 60) {
                    frame(&t)
                    if restAt == nil, t.pods[0].atRest { restAt = Double(n) / 60 }
                }
                #expect((restAt ?? 99) < 7, "h \(h) v \(v)")
                #expect((t.pods[0].leanX * t.pods[0].leanX + t.pods[0].leanZ * t.pods[0].leanZ).squareRoot() < 0.005)
            }
        }
    }

    /// The energy of free pods never grows: in flight it is kept (exact for a constant pull), bounces, friction and pods
    /// meeting take some.
    @Test func energyNeverIncreases() {
        var t = CargoTask.onTheGround()
        t.pods[0].position = Point3(-10, 3, 5); t.pods[0].velocity = Point3(2.5, 0, 0); t.pods[0].state = .moving
        t.pods[1].position = Point3(-6, 0.35, 5.1); t.pods[1].state = .ground
        t.pods[2].position = Point3(-8, 4, 5.3); t.pods[2].velocity = Point3(0.5, 1, 0); t.pods[2].state = .moving
        var e = energy(t), collided = false
        for _ in 0..<(10 * 60) {
            frame(&t)
            let now = energy(t)
            #expect(now <= e + 1e-9)
            e = now
            collided = collided || t.physicsEvents.contains { if case .podsCollided = $0 { return true }; return false }
        }
        #expect(collided)                                                       // the test did make them meet
    }

    /// A pod released at v m/s along the ground from 2 m (bottom) first lands v·√(2·2/g) away: 1.57 m a metre a second.
    @Test func aThrownPodsRange() {
        for v in [1.0, 2, 3, 4] {
            var t = task(pod0: Point3(0, 2 + Pod.height / 2, 0), velocity: Point3(v, 0, 0))
            var first: Point3?
            for _ in 0..<(6 * 60) {
                frame(&t)
                for e in t.physicsEvents { if case let .podLanded(_, at, _, _) = e, first == nil { first = at } }
            }
            #expect(abs((first?.x ?? 0) - v * (4 / g).squareRoot()) < v / 60 + 1e-6)
            // The landing's friction takes up to μ(1+e)·2.55 = 1.99 m/s of the slide; the rest slides on.
            #expect(t.pods[0].atRest && t.pods[0].position.x >= (first?.x ?? 0) - 1e-9)
        }
    }

    /// Released from the jaws, a pod takes their velocity (the cab's swing included), capped at 4 m/s.
    @Test func aReleaseInheritsTheJawsVelocity() {
        let pod = groundStart
        var s = site(over: pod)
        steps(&s, ArmInput(up: -1), seconds: 0.3)
        s.run(.grip); steps(&s, seconds: 0.6)
        #expect(s.task.holding)
        steps(&s, ArmInput(up: 1), seconds: 1.5)
        steps(&s, .zero, DriveInput(turnCab: 1), seconds: 1.2)                  // swinging at 0.9 rad/s
        let reach = Machine.jaw(s.machine.state, s.machine.geometry).r
        s.run(.release)
        var released: Point3?
        for _ in 0..<30 {
            s.step(arm: .zero, drive: DriveInput(turnCab: 1), seconds: 1 / 60)
            for e in s.events { if case let .podReleased(_, v) = e { released = v } }
        }
        let speed = (released?.flat.length) ?? 0
        #expect(abs(speed - min(0.9 * reach, Physics.throwCap)) < 0.05)
        #expect(s.task.pods[0].state == .moving)
    }
}

@Suite struct CountingTests {
    /// Loaded only when it rests on the pad: not while it lands and hops. The toast comes then.
    @Test func theCountOnlyAtRestOnThePad() {
        var s = Site.grounded()
        var t = CargoTask.onTheGround()
        t.pods[0].position = Point3(CargoTask.pad.x, 2, CargoTask.pad.z); t.pods[0].state = .moving; t.pods[0].thrown = true
        s.replaceTask(t)
        var landed = false, countedWhileMoving = false, toastAt: Double?, restAt: Double?
        for n in 1...(5 * 60) {
            s.step(arm: .zero, drive: .zero, seconds: 1 / 60)
            landed = landed || s.events.contains { if case .podLanded(_, _, _, .pad) = $0 { return true }; return false }
            if s.task.pods[0].state == .moving, s.task.loaded > 0 { countedWhileMoving = true }
            if toastAt == nil, s.toast?.text == "Loaded 1 / 3" { toastAt = Double(n) }
            if restAt == nil, s.events.contains(where: { if case .podAtRest(0, _, true) = $0 { return true }; return false }) { restAt = Double(n) }
        }
        #expect(landed && !countedWhileMoving && s.task.loaded == 1)
        #expect(toastAt != nil && toastAt == restAt)
    }

    /// A throw that lands on the pad and slides off counts as beside it.
    @Test func bouncingOffThePadIsBesideIt() {
        var s = Site.grounded()
        var t = CargoTask.onTheGround()
        t.pods[0].position = Point3(CargoTask.pad.x - 4.8, 2 + Pod.height / 2, CargoTask.pad.z); t.pods[0].state = .moving
        t.pods[0].velocity = Point3(4, 0, 0); t.pods[0].thrown = true
        s.replaceTask(t)
        var firstOn: SiteEvent.Surface?, toasts: [String] = []
        for _ in 0..<(8 * 60) {
            s.step(arm: .zero, drive: .zero, seconds: 1 / 60)
            for e in s.events { if case let .podLanded(_, _, _, on) = e, firstOn == nil { firstOn = on } }
            if let toast = s.toast, toast.age == 0 { toasts.append(toast.text) }
        }
        #expect(firstOn == .pad)
        #expect(s.task.pods[0].state == .ground && !CargoTask.onPad(s.task.pods[0].position) && s.task.loaded == 0)
        #expect(toasts == ["Dropped beside the pad"])
    }
}

@Suite struct StackingTests {
    /// Let go above another pod: near its axis it stays on top; off centre it slides off and lands beside it.
    @Test func onAndOffCentre() {
        for (offset, onTop) in [(0.0, true), (0.25, true), (0.5, false), (0.65, false)] {
            var t = CargoTask.onTheGround()
            let below = Point3(-10, Pod.height / 2, 5)
            t.pods[1].position = below; t.pods[1].state = .ground
            t.pods[0].position = Point3(below.x + offset, 2, below.z); t.pods[0].state = .moving
            for _ in 0..<(8 * 60) { frame(&t) }
            let p = t.pods[0].position
            #expect(t.pods[0].atRest && t.pods[1].atRest)
            if onTop {
                #expect(abs(p.y - (below.y + Pod.height)) < 1e-9 && p.flatDistance(to: below) < Physics.stackStable)
            } else {
                #expect(abs(p.y - Pod.height / 2) < 1e-9 && p.flatDistance(to: t.pods[1].position) >= 2 * Pod.radius - 1e-6)
            }
        }
    }

    /// Side by side, pods push apart and share their momentum along the line between them.
    @Test func podsShareMomentum() {
        var t = CargoTask.onTheGround()
        t.pods[0].position = Point3(-10, Pod.height / 2, 5); t.pods[0].velocity = Point3(1.5, 0, 0); t.pods[0].state = .moving
        t.pods[1].position = Point3(-9, Pod.height / 2, 5); t.pods[1].state = .ground
        var hit: Double?
        for _ in 0..<(4 * 60) {
            frame(&t)
            for e in t.physicsEvents { if case let .podsCollided(_, _, _, speed) = e { hit = speed } }
        }
        #expect(hit != nil && hit! > 0.5)
        #expect(t.pods[1].position.x > -9 + 0.05)                               // the other was pushed along
        #expect(t.pods[0].position.flatDistance(to: t.pods[1].position) >= 2 * Pod.radius - 1e-9)
        #expect(t.pods[0].atRest && t.pods[1].atRest)
    }
}

@Suite struct GrappleContactTests {
    let pod = groundStart

    /// A first-timer: the rest pose lifted 0.5 m, then full speed down over the pod, on its axis or up to 0.45 m off it,
    /// Grip. The open tines guide the pod to their axis as they come down (it moves only sideways, never further than it
    /// was off), no shape is ever in it, and it is held.
    @Test func theFunnelCentresAndGrips() {
        for dx in [0.0, 0.15, 0.30, 0.45] {
            var s = site(over: pod, dx: dx)
            steps(&s, ArmInput(up: 1), seconds: 0.7)
            var worst = 0.0, words: Set<String> = []
            for _ in 0..<120 {
                s.step(arm: ArmInput(up: -1), drive: .zero, seconds: 1 / 60)
                worst = max(worst, s.task.overlap(MachineColliders(before: s.machine, after: s.machine, seconds: 1 / 60)))
                if let w = s.limitWord(.arm) { words.insert(w) }
            }
            let p = s.task.pods[0].position
            #expect(abs(p.y - pod.y) < 1e-9 && p.flatDistance(to: pod) <= dx + 1e-9, "dx \(dx)")
            #expect(p.flatDistance(to: s.machine.grapplePoint) <= Grapple.fit(s.machine.state.opening) + 0.02, "dx \(dx)")
            #expect(worst <= Physics.overlapAllowed && !words.contains("Pod in the way"), "dx \(dx)")
            #expect(s.podInReach == 0, "dx \(dx)")
            s.run(.grip); steps(&s, seconds: 0.5)
            #expect(s.task.holding && s.machine.state.opening == Grapple.holdOpening, "dx \(dx) \(s.machine.state.opening) \(s.toast?.text ?? "") \(s.task.pods[0].position) \(s.machine.grapplePoint)")
        }
    }

    /// Beyond the funnel a tine lands on the pod: the grapple stops there ("Pod in the way"), never in it.
    @Test func beyondTheFunnelATineLandsOnIt() {
        var s = site(over: pod, dx: -0.6)                                       // a tine (at the grapple's right) over the pod
        steps(&s, ArmInput(up: 1), seconds: 0.7)
        var worst = 0.0, word: String?
        for _ in 0..<150 {
            s.step(arm: ArmInput(up: -1), drive: .zero, seconds: 1 / 60)
            worst = max(worst, s.task.overlap(MachineColliders(before: s.machine, after: s.machine, seconds: 1 / 60)))
            word = word ?? s.limitWord(.arm)
        }
        #expect(word == "Pod in the way" && worst <= Physics.overlapAllowed)
        #expect(s.task.pods[0].position == pod && s.podInReach == nil)
        #expect(s.machine.pose.lowest >= pod.y + Pod.height / 2 - 0.01)          // resting on its top
    }

    /// Closed jaws swept sideways into a pod knock it: it moves off at about the jaws' speed, with one event.
    @Test func closedJawsKnockAPod() {
        var s = site(over: pod, dx: -1.2)                                      // the jaws 1.2 m to its left
        s.run(.grip); steps(&s, seconds: 0.8)                                  // closed on nothing
        steps(&s, ArmInput(up: -1), seconds: 0.2)
        var hits = 0
        for _ in 0..<120 {
            s.step(arm: .zero, drive: DriveInput(turnCab: -1), seconds: 1 / 60) // the cab swings the jaws to the right
            hits += s.events.filter { if case .podHitByGrapple(0, _, _) = $0 { return true }; return false }.count
        }
        #expect(hits == 1)
        steps(&s, seconds: 6)
        #expect(s.task.pods[0].position.x > pod.x + 0.5 && s.task.pods[0].atRest)
    }

    /// Closed empty jaws lowered onto a pod rest on its top ("Pod in the way"); the pod stays. Grip opens them; lowered
    /// again they go round it, and Grip holds it.
    @Test func closedJawsRestOnAPodsTop() {
        var s = site(over: pod)
        steps(&s, ArmInput(up: 1), seconds: 1)                                  // above the pod
        s.run(.grip); steps(&s, seconds: 0.8)
        #expect(!s.task.holding && s.machine.state.opening == 0)
        steps(&s, ArmInput(up: -1), seconds: 2)
        #expect(abs(s.machine.grapplePoint.y - (pod.y + Pod.height / 2 + Grapple.tineRadius)) < 0.02)
        #expect(s.limitWord(.arm) == "Pod in the way" && s.task.pods[0].position == pod)
        s.run(.grip); steps(&s, seconds: 0.8)                                   // opens them
        #expect(s.machine.state.opening == 1 && !s.task.holding)
        steps(&s, ArmInput(up: 1), seconds: 0.4)
        steps(&s, ArmInput(up: -1), seconds: 1.5)
        s.run(.grip); steps(&s, seconds: 0.6)
        #expect(s.task.holding)
    }
}

@Suite struct TracksTests {
    private func machine(behind p: Point3, _ s: inout Site) {
        var state = Machine.rest
        state.x = p.x; state.z = p.z + 4; state.swing = .pi / 2                 // the arm turned away
        s.machine = Machine(state: state)
    }

    /// Slowly, the tracks push a pod ahead and lose a little speed doing it; at full speed they flick it ahead.
    @Test func pushAndFlick() {
        let pod = groundStart
        var slow = Site.grounded(); machine(behind: pod, &slow)
        var slowest = 1.0
        for n in 0..<(5 * 60) {
            slow.step(arm: .zero, drive: DriveInput(drive: 0.3), seconds: 1 / 60)
            if n > 60 { slowest = min(slowest, slow.machine.motion.forward / (0.3 * 2)) }
        }
        #expect(slowest < 0.95 && slowest > 0.85 - 1e-9)                        // up to 15 % slower while pushing
        let ahead = { (s: Site) -> Double in
            let p = s.task.pods[0].position, m = s.machine.state
            return (p.x - m.x) * -sin(m.heading) + (p.z - m.z) * -cos(m.heading)
        }
        #expect(ahead(slow) >= Physics.tracksHalfLength + Pod.radius - 0.03 && ahead(slow) < 2.6)

        var fast = Site.grounded(); machine(behind: pod, &fast)
        var top = 0.0, hits = 0
        for _ in 0..<(3 * 60) {
            fast.step(arm: .zero, drive: DriveInput(drive: 1), seconds: 1 / 60)
            top = max(top, fast.task.pods[0].velocity.length)
            hits += fast.events.filter { if case .podHitByTracks = $0 { return true }; return false }.count
        }
        #expect(top > 2.0 * 1.2)                                                // more than the tracks' own speed
        #expect(hits >= 1)
        steps(&fast, seconds: 4)
        #expect(ahead(fast) > Physics.tracksHalfLength + Pod.radius + 0.5 && fast.task.pods[0].atRest)
    }

    /// A pod pushed against the rock is never driven into: the tracks stop ("Pod in the way").
    @Test func aPodCaughtAgainstTheRockStopsTheTracks() {
        var s = Site.grounded()
        var t = CargoTask.onTheGround()
        let rock = CargoTask.rock
        t.pods[0].position = Point3(rock.x, Pod.height / 2, rock.z + CargoTask.rockRadius + Pod.radius + 0.05)
        s.replaceTask(t)
        var state = Machine.rest
        state.x = rock.x; state.z = t.pods[0].position.z + 2.3; state.swing = .pi / 2
        s.machine = Machine(state: state)
        var word: String?
        for _ in 0..<(4 * 60) {
            s.step(arm: .zero, drive: DriveInput(drive: 0.5), seconds: 1 / 60)
            word = word ?? s.limitWord(.drive)
            let p = s.task.pods[0].position
            #expect(p.flatDistance(to: rock) >= CargoTask.rockRadius + Pod.radius - 1e-6)
            let front = s.machine.state.z - Physics.tracksHalfLength
            #expect(p.z + Pod.radius <= front + 0.03 + 1e-9 || abs(p.x - s.machine.state.x) > Physics.tracksHalfWidth + Pod.radius - 0.03)
        }
        #expect(word == "Pod in the way" || word == "Rock in the way")
    }

    /// Left and right from drive and steer: straight both alike, steering while driving slows the inner track, on the
    /// spot they run opposite.
    @Test func trackSpeeds() {
        var s = Site.grounded()
        steps(&s, .zero, DriveInput(drive: 1), seconds: 2)
        #expect(abs(s.visual.leftTrack - 2) < 1e-9 && abs(s.visual.rightTrack - 2) < 1e-9)
        steps(&s, .zero, DriveInput(drive: 1, steer: 1), seconds: 2)         // steering right: the right track is inner
        #expect(abs(s.visual.leftTrack - 2) < 1e-6 && s.visual.rightTrack < 1.2 && s.visual.rightTrack > 0.9)
        var spin = Site.grounded()
        steps(&spin, .zero, DriveInput(steer: 1), seconds: 2)
        #expect(abs(spin.visual.leftTrack - 0.6) < 1e-6 && abs(spin.visual.rightTrack + 0.6) < 1e-6)
        #expect(spin.visual.leftTravel > 0.9 && spin.visual.rightTravel < -0.9)
        let m = spin.machine.trackSpeeds
        #expect(m.left == spin.visual.leftTrack && m.right == spin.visual.rightTrack)
    }
}

@Suite struct WeightTests {
    /// The chassis pitches back when the tracks speed up and forward when they brake, rolls in a turn, and every offset
    /// stays small and settles to zero.
    @Test func visualOffsetsSettleAndStayBounded() {
        var s = Site.grounded()
        var most = (tilt: 0.0, bounce: 0.0)
        func watch(_ s: Site) {
            most.tilt = max(most.tilt, abs(s.visual.pitch), abs(s.visual.roll))
            most.bounce = max(most.bounce, abs(s.visual.boomBounce))
        }
        var firstPitch = 0.0
        for n in 0..<30 { s.step(arm: .zero, drive: DriveInput(drive: 1), seconds: 1 / 60); watch(s); if n == 20 { firstPitch = s.visual.pitch } }
        #expect(firstPitch > 0.002)                                             // front up as it speeds up
        for _ in 0..<60 { s.step(arm: .zero, drive: DriveInput(drive: 1), seconds: 1 / 60); watch(s) }
        var braking = 0.0
        for _ in 0..<20 { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); watch(s); braking = min(braking, s.visual.pitch) }
        #expect(braking < -0.004)                                               // nose down while braking
        var roll = 0.0
        for _ in 0..<120 { s.step(arm: .zero, drive: DriveInput(drive: 1, steer: -1), seconds: 1 / 60); watch(s); roll = min(roll, s.visual.roll) }
        #expect(roll < -0.002)                                                  // a left turn leans it out: right side down
        // Swing, the arm, a Stop mid-motion, Home.
        for _ in 0..<60 { s.step(arm: ArmInput(out: 1, up: 1), drive: DriveInput(turnCab: 1), seconds: 1 / 60); watch(s) }
        s.run(.stop)
        for _ in 0..<60 { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); watch(s) }
        s.run(.home)
        for _ in 0..<(8 * 60) { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); watch(s) }
        #expect(most.tilt <= MachineVisual.maxTilt + 1e-12 && most.bounce <= MachineVisual.maxBounce + 1e-12)
        #expect(abs(s.visual.pitch) < 1e-3 && abs(s.visual.roll) < 1e-3 && abs(s.visual.boomBounce) < 1e-4)
        #expect(s.visual.jawOffset.length < 0.01)
    }

    /// A held pod at reach leans the machine towards it; its release lifts the boom a touch, then it settles.
    @Test func aLoadLeansAndItsReleaseLiftsTheBoom() {
        let pod = groundStart
        var s = site(over: pod)
        steps(&s, ArmInput(up: -1), seconds: 0.3)
        s.run(.grip); steps(&s, seconds: 0.2)
        var sag = 0.0
        for _ in 0..<30 { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); sag = min(sag, s.visual.boomBounce) }
        #expect(sag < -0.002)                                                   // the weight arrives
        steps(&s, ArmInput(up: 1), seconds: 1.5)
        steps(&s, seconds: 5)
        #expect(s.visual.pitch < -0.005 && s.visual.pitch > -MachineVisual.maxTilt)  // leaning towards the load
        s.run(.release)
        var lift = 0.0
        for _ in 0..<60 { s.step(arm: .zero, drive: .zero, seconds: 1 / 60); lift = max(lift, s.visual.boomBounce) }
        #expect(lift > 0.003)
        steps(&s, seconds: 8)
        #expect(abs(s.visual.pitch) < 1e-3 && abs(s.visual.boomBounce) < 1e-4)
        #expect(s.machine.grapplePoint == Machine.grapplePoint(s.machine.state))   // the true point never moves for looks
    }
}

@Suite struct EventTests {
    /// Each event comes once, in the step it happens.
    @Test func eventsOnceEachAtTheRightStep() {
        let pod = groundStart
        var s = site(over: pod)
        var all: [(Int, SiteEvent)] = []
        func record(_ n: Int) { all += s.events.map { (n, $0) } }
        var n = 0
        func go(_ seconds: Double, _ arm: ArmInput = .zero, _ drive: DriveInput = .zero) {
            for _ in 0..<Int((seconds * 60).rounded()) { s.step(arm: arm, drive: drive, seconds: 1 / 60); n += 1; record(n) }
        }
        go(0.3, ArmInput(up: -1))
        s.run(.grip)
        var closedAt = 0
        for _ in 0..<40 { let before = s.task.holding; s.step(arm: .zero, drive: .zero, seconds: 1 / 60); n += 1; record(n); if !before && s.task.holding { closedAt = n } }
        go(1.5, ArmInput(up: 1))
        go(1)
        s.run(.release)
        var releasedAt = 0
        for _ in 0..<40 { let before = s.task.holding; s.step(arm: .zero, drive: .zero, seconds: 1 / 60); n += 1; record(n); if before && !s.task.holding { releasedAt = n } }
        go(6)
        go(3, ArmInput(out: 1))                                                 // into full reach and held there
        let closed = all.filter { if case .jawsClosed(0) = $0.1 { return true }; return false }
        let released = all.filter { if case .podReleased = $0.1 { return true }; return false }
        let rest = all.filter { if case .podAtRest(0, _, _) = $0.1 { return true }; return false }
        let reach = all.filter { $0.1 == .limitHit("reach") }
        #expect(closed.count == 1 && closed[0].0 == closedAt)
        #expect(released.count == 1 && released[0].0 == releasedAt)
        #expect(rest.count == 1)
        #expect(reach.count == 1)
        let landed = all.filter { if case .podLanded(0, _, _, .ground) = $0.1 { return true }; return false }
        #expect(landed.count == 2 || landed.count == 3)                         // the drop and its hops
    }

    /// The lift-off's stages once each, in order, and the thrust over them.
    @Test func liftOffStagesAndThrust() {
        var t = CargoTask.picture(loaded: 3, since: 0)
        var stages: [SiteEvent.LiftStage] = [], thrust: [Double] = []
        for _ in 0..<(12 * 60) {
            frame(&t)
            for e in t.physicsEvents { if case let .liftOff(stage) = e { stages.append(stage) } }
            thrust.append(t.thrust)
        }
        #expect(stages == [.loading, .ignition, .rising])
        #expect(thrust.allSatisfy { $0 >= 0 && $0 <= 1 } && thrust.last == 1)
        #expect(CargoTask.thrust(since: CargoTask.loadingEnd - 0.01) == 0 && abs(CargoTask.thrust(since: CargoTask.riseStart) - CargoTask.idleThrust) < 1e-9)
        #expect(CargoTask.thrust(since: CargoTask.riseStart + 200) == 0)        // at the ceiling
    }
}

@Suite struct RobustnessTests {
    /// 200 seeded runs of 10 s each, every input (the side tilt too) and command at random, the pods and the machine
    /// placed at random near each other, the lander, the rock and the rack (with its pods in a third of the runs): no NaN,
    /// nothing outside the site, nothing in a keep-out, the rack, the machine or another pod, nothing too high, no shape of
    /// the grapple (head, tines, links) nor a held pod ever in a pod by more than 1 mm, and two runs of the same seed alike.
    @Test func randomRunsNeverBreakTheRules() {
        var worst = (pods: 0.0, machine: 0.0, grapple: 0.0)
        var seen: [String: Int] = [:]
        for run in 0..<200 {
            let a = play(seed: UInt64(run), worst: &worst, seen: &seen)
            if run % 50 == 0 { var other: [String: Int] = [:]; let b = play(seed: UInt64(run), worst: &worst, seen: &other); #expect(a == b) }
        }
        // Mid-step overlaps stay within a few centimetres (pod to pod, and the machine's push before a squeeze stops it).
        #expect(worst.pods < 0.03 && worst.machine < 0.04)
        // No shape of the grapple in a pod: a fast pod hitting a tine is pushed out within a frame (a few millimetres at
        // most, measured 1.8 mm); everything the machine does itself is stopped at 1 mm.
        #expect(worst.grapple < 0.003)
        print("worst overlaps: pods \(worst.pods), machine \(worst.machine), grapple \(worst.grapple); seen \(seen.sorted { $0.key < $1.key })")
        // The runs did meet everything.
        for kind in ["tracks", "grapple", "pods", "landed", "released", "rest", "lander", "rock", "rack"] { #expect((seen[kind] ?? 0) >= 5, "\(kind): \(seen[kind] ?? 0)") }
    }

    static let rackBox: MachineColliders.Box = {
        let b = Rack.block, cx = (b.min.x + b.max.x) / 2, cz = (b.min.z + b.max.z) / 2, hz = (b.max.z - b.min.z) / 2
        return MachineColliders.Box(x: cx, z: cz, angle: 0, alongMin: -hz, alongMax: hz, across: (b.max.x - b.min.x) / 2, bottom: 0, top: b.max.y, before: (cx, cz, 0))
    }()

    /// One run; returns the pods' end positions. `worst` collects the deepest overlaps seen (metres).
    private func play(seed: UInt64, worst: inout (pods: Double, machine: Double, grapple: Double), seen: inout [String: Int]) -> [Point3] {
        var rng = Seeded(state: seed &+ 0x9E3779B97F4A7C15)
        var s = Site.grounded()
        let centres = [Point3(0, 0, 0), Point3(7, 0, -9), Point3(9, 0, -3), Point3(5, 0, -15), Point3(13, 0, -9), Point3(-1.5, 0, -6.5)]
        let withRack = seed % 3 == 1
        let c = centres[Int(seed) % centres.count]
        var state = Machine.rest
        for _ in 0..<50 {
            state.x = c.x + rng.between(-3, 3); state.z = c.z + rng.between(-3, 3); state.heading = rng.between(-3, 3)
            state.swing = rng.between(-3, 3)
            if Machine(state: state).obstacleHit(state) == nil, s.machine.allowed(state) { break }
        }
        var machine = Machine(state: state); machine.obstacles = CargoTask.obstacles
        s.machine = machine
        var t = withRack ? CargoTask() : CargoTask.onTheGround()
        let colliders = MachineColliders(before: s.machine, after: s.machine, seconds: 1 / 60)
        for i in (withRack ? 2..<3 : 0..<3) {
            for _ in 0..<200 {
                let p = Point3(state.x + rng.between(-6, 6), Pod.height / 2 + (rng.next() < 0.3 ? rng.between(0, 3) : 0), state.z + rng.between(-6, 6))
                let clearOfPods = (0..<i).allSatisfy { t.pods[$0].position.flatDistance(to: p) >= 2 * Pod.radius + 0.01 }
                let clearOfMachine = [colliders.tracks, colliders.house].allSatisfy { Shapes.circleInBox(p, Pod.radius + 0.05, $0) == nil }
                let clearOfStatic = p.flatDistance(to: CargoTask.lander) > CargoTask.landerBodyRadius + Pod.radius + 0.05
                    && p.flatDistance(to: CargoTask.rock) > CargoTask.rockRadius + Pod.radius + 0.05
                    && Rack.block.distance(p) > Pod.radius * 1.5 + 0.05
                    && (0..<3).allSatisfy { t.pods[$0].isFree || t.pods[$0].position.distance(to: p) > 1.2 }
                var trial = t
                trial.pods[i].position = p; trial.pods[i].state = .moving
                if clearOfPods, clearOfMachine, clearOfStatic, trial.overlap(colliders) == 0 {
                    t.pods[i].position = p; t.pods[i].state = .moving
                    // Thrown about, often towards the lander or the rock.
                    let target = [CargoTask.lander, CargoTask.rock, Point3(state.x, 0, state.z), t.pods[0].position][Int(rng.next() * 4)]
                    let to = (target - p).flat, l = max(to.length, 1e-9)
                    t.pods[i].velocity = to * (rng.between(0, 4) / l) + Point3(rng.between(-1, 1), rng.between(0, 2), rng.between(-1, 1))
                    break
                }
            }
        }
        if seed % 3 == 0, t.overlap(colliders) == 0 {
            // Pod 0 starts in the closed jaws: the random releases throw it.
            var m = s.machine
            m.holdJaws(at: Grapple.holdOpening)                                // the tines on its side
            s.machine = m
            var held = t
            held.pods[0].position = m.grapplePoint; held.pods[0].state = .held; held.pods[0].velocity = .zero; held.pods[0].holdOffset = 0
            held.pods[0].slot = nil; held.pods[0].setAxis(m.pose.axis * -1)
            if held.overlap(MachineColliders(before: m, after: m, seconds: 1 / 60)) == 0, m.shapeHit(m.state) == nil { t = held; s.machine.held = t.heldLoad }
        }
        s.replaceTask(t)
        var arm = ArmInput.zero, drive = DriveInput.zero
        for frame in 0..<600 {
            if frame % 30 == 0 {
                arm = ArmInput(out: rng.between(-1, 1), up: rng.between(-1, 1), tilt: rng.next() < 0.3 ? rng.between(-1, 1) : 0,
                               rotate: rng.next() < 0.3 ? rng.between(-1, 1) : 0, side: rng.next() < 0.3 ? rng.between(-1, 1) : 0)
                drive = DriveInput(drive: rng.between(-1, 1), steer: rng.next() < 0.4 ? rng.between(-1, 1) : 0, turnCab: rng.next() < 0.5 ? rng.between(-1, 1) : 0)
                let r = rng.next()
                if r < 0.15 { s.run(.grip) } else if r < 0.3 { s.run(.release) } else if r < 0.32 { s.run(.stop) } else if r < 0.36 { s.run(.home) }
            }
            s.step(arm: arm, drive: drive, seconds: 1 / 60)
            check(s, &worst)
            for e in s.events {
                switch e {
                case .podHitByTracks: seen["tracks", default: 0] += 1
                case .podHitByGrapple: seen["grapple", default: 0] += 1
                case .podsCollided: seen["pods", default: 0] += 1
                case let .podLanded(_, _, _, on):
                    seen["landed", default: 0] += 1
                    if on == .lander || on == .rock { seen[on.rawValue, default: 0] += 1 }
                case .podReleased: seen["released", default: 0] += 1
                case .podAtRest: seen["rest", default: 0] += 1
                case .jawsClosed(let pod): if pod != nil { seen["gripped", default: 0] += 1 }
                default: break
                }
            }
            if s.machine.state.limits.contains("rack") || s.machine.state.limits.contains("loadRack") { seen["rack", default: 0] += 1 }
            for pod in s.task.pods where pod.state != .held {
                if pod.position.flatDistance(to: CargoTask.lander) < CargoTask.landerBodyRadius + Pod.radius + 0.02 { seen["lander", default: 0] += 1 }
                if pod.position.flatDistance(to: CargoTask.rock) < CargoTask.rockRadius + Pod.radius + 0.02 { seen["rock", default: 0] += 1 }
            }
        }
        return s.task.pods.map(\.position)
    }

    private func check(_ s: Site, _ worst: inout (pods: Double, machine: Double, grapple: Double)) {
        let m = s.machine.state
        #expect(m.x.isFinite && m.z.isFinite && m.boom.isFinite && m.arm.isFinite)
        let shapes = MachineColliders(before: s.machine, after: s.machine, seconds: 1 / 60)
        let half = Pod.height / 2, tol = Physics.stepTolerance
        worst.grapple = max(worst.grapple, s.task.overlap(shapes))
        for (i, pod) in s.task.pods.enumerated() {
            let p = pod.position
            #expect(p.isFinite && pod.velocity.isFinite)
            if s.task.sinceFinish != nil { continue }
            #expect((p.x * p.x + p.z * p.z).squareRoot() <= MachineLimits().siteRadius + 1e-9)
            #expect(p.y <= Physics.ceiling && p.y >= half - 1e-9)
            guard pod.isFree else { continue }
            if p.y - half < Rack.height - tol { #expect(Shapes.circleInBox(p, Pod.radius - 0.03, Self.rackBox) == nil) }
            for (centre, radius, top) in [(CargoTask.lander, CargoTask.landerBodyRadius, Physics.landerTop), (CargoTask.rock, CargoTask.rockRadius, CargoTask.rockHeight)]
            where p.y - half < top - tol {
                #expect(p.flatDistance(to: centre) >= radius + Pod.radius - 1e-6)
            }
            for box in [shapes.tracks, shapes.house] where p.y - half < box.top - tol && p.y + half > box.bottom {
                if let hit = Shapes.circleInBox(p, Pod.radius, box) { worst.machine = max(worst.machine, hit.depth) }
            }
            for (j, other) in s.task.pods.enumerated() where j > i && other.isFree {
                let q = other.position
                guard abs(p.y - q.y) < Pod.height - tol else { continue }
                let overlap = 2 * Pod.radius - p.flatDistance(to: q)
                worst.pods = max(worst.pods, overlap)
                if pod.atRest && other.atRest && s.task.sinceFinish == nil { #expect(overlap < 1e-6) }   // (the lift-off slides them by rule)
            }
        }
    }
}

@Suite struct PhysicsPlaytestTests {
    private func script(_ name: String) throws -> PlayScript {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../playtest/\(name)").standardized
        return try PlayScript.parse(try Data(contentsOf: url))
    }

    /// The throw: a swing of the cab and a release mid-swing; the pod flies, lands on the pad, hops and rests there.
    @Test func theThrowLandsOnThePad() throws {
        var play = Playtest(devices: 2)
        var pictures: [String] = []
        play.play(try script("throw.json")) { pictures.append($0.name) }
        #expect(pictures == ["start", "release", "in-flight", "bounce", "at-rest"])
        #expect(play.toasts == ["Gripped", "Loaded 1 / 3"])
        let released = play.events.compactMap { if case let .podReleased(0, v) = $0 { return v.flat.length }; return nil }
        #expect(released.count == 1 && released[0] > 2.5)
        let landings = play.events.compactMap { if case let .podLanded(0, _, _, on) = $0 { return on }; return nil }
        #expect(landings.first == .pad && play.events.contains { if case .podBounced(0, _, _) = $0 { return true }; return false })
        #expect(play.site.task.loaded == 1 && play.site.task.pods[0].state == .loaded)
        let lines = play.log.filter { !($0["events"] as? [[String: Any]] ?? []).isEmpty }
        #expect(!lines.isEmpty)
        let pods = play.log.last?["pods"] as? [[String: Any]]
        #expect(pods?[0]["atRest"] as? Bool == true && pods?[0]["vx"] as? Double == 0)
    }

    /// Same script, same run: the log with its events is identical.
    @Test func theThrowIsDeterministic() throws {
        var a = Playtest(devices: 2), b = Playtest(devices: 2)
        let s = try script("throw.json")
        a.play(s); b.play(s)
        #expect(a.logJSON == b.logJSON && a.events == b.events)
    }
}
