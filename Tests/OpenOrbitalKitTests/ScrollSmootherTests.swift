import Testing
@testable import OpenOrbitalKit

struct ScrollSmootherTests {
    /// Runs the smoother at 120 Hz, feeding wheel steps at the given times, until it is idle.
    private func run(_ smoother: inout ScrollSmoother, steps: [(time: Double, lines: Int)], limit: Double = 5) -> [ScrollFrame] {
        var frames: [ScrollFrame] = []
        var pendingSteps = steps
        var now = 0.0
        while now < limit {
            while let next = pendingSteps.first, next.time <= now {
                frames += smoother.wheel(lines: next.lines, now: now)
                pendingSteps.removeFirst()
            }
            frames += smoother.tick(now: now)
            if pendingSteps.isEmpty && !smoother.isActive { break }
            now += 1.0 / 120
        }
        return frames
    }

    @Test func oneNotchBecomesASmoothGestureOfAboutOneLine() {
        var smoother = ScrollSmoother(); smoother.glide = false; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        let frames = run(&smoother, steps: [(0, 1)])
        #expect(frames.first?.phase == .began)
        #expect(frames.last?.phase == .ended)
        #expect(frames.filter { $0.pixels != 0 }.count > 3)   // spread over several frames, not one jump
        #expect(frames.first!.pixels >= 15)                    // but the page moves at once: no lag
        #expect(abs(frames.map(\.pixels).reduce(0, +) - 40) <= 2)
        #expect(!smoother.isActive)
    }

    @Test func reverseAndSpeedChangeDirectionAndDistance() {
        var smoother = ScrollSmoother(); smoother.glide = false; smoother.minimumPerNotch = 40; smoother.acceleration = 0; smoother.reverse = true; smoother.speed = 2
        let total = run(&smoother, steps: [(0, 1)]).map(\.pixels).reduce(0, +)
        #expect(abs(total + 80) <= 2)
    }

    @Test func aQuickSeriesOfNotchesIsOneGesture() {
        var smoother = ScrollSmoother(); smoother.glide = false; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        let frames = run(&smoother, steps: [(0, 1), (0.06, 1), (0.12, 1), (0.18, 1)])
        #expect(frames.filter { $0.phase == .began }.count == 1)
        #expect(frames.filter { $0.phase == .ended }.count == 1)
        #expect(abs(frames.map(\.pixels).reduce(0, +) - 160) <= 4)
    }

    /// A fast stroke: six notches 25 ms apart (40 notches/s), 3 lines each.
    private let fastStroke: [(time: Double, lines: Int)] = (0..<6).map { (Double($0) * 0.025, 3) }

    @Test func aFastStrokeCoastsAndEnds() {
        var smoother = ScrollSmoother(); smoother.glide = true; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        let frames = run(&smoother, steps: fastStroke)
        let momentum = frames.filter { $0.momentum != .none }
        #expect(momentum.first?.momentum == .begin)
        #expect(momentum.last?.momentum == .end)
        #expect(frames.map(\.pixels).reduce(0, +) > 720 + 200)   // coasts past the wheel distance (6 × 120 px)
        #expect(!smoother.isActive)
    }

    @Test func aSlowStrokeDoesNotCoast() {
        var smoother = ScrollSmoother(); smoother.glide = true; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        let frames = run(&smoother, steps: (0..<6).map { (Double($0) * 0.06, 3) })   // 17 notches/s
        #expect(!frames.contains { $0.momentum != .none })
    }

    @Test func aRollCoastsLongerThanAShortStroke() {
        func coast(_ steps: [(time: Double, lines: Int)]) -> Double {
            var smoother = ScrollSmoother(); smoother.glide = true; smoother.minimumPerNotch = 40; smoother.acceleration = 0
            var frames: [ScrollFrame] = []
            var pendingSteps = steps
            var now = 0.0, began: Double?, ended: Double?
            while now < 5 {
                while let next = pendingSteps.first, next.time <= now { frames += smoother.wheel(lines: next.lines, now: now); pendingSteps.removeFirst() }
                let out = smoother.tick(now: now)
                if began == nil, out.contains(where: { $0.momentum == .begin }) { began = now }
                if out.contains(where: { $0.momentum == .end }) { ended = now }
                if pendingSteps.isEmpty && !smoother.isActive { break }
                now += 1.0 / 120
            }
            return (ended ?? 0) - (began ?? 0)
        }
        let short = coast(fastStroke)
        let roll = coast((0..<16).map { (Double($0) * 0.025, 3) })   // 0.375 s: a roll by itself
        #expect(short > 0)
        #expect(roll > short * 2)
    }

    @Test func sameWayNotchesDuringTheCoastKeepItGoingWithoutSteps() {
        var smoother = ScrollSmoother(); smoother.glide = true; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        _ = run(&smoother, steps: fastStroke, limit: 0.25)
        #expect(smoother.isActive)
        #expect(smoother.wheel(lines: 3, now: 0.26).isEmpty)   // swallowed: the coast carries the page
        #expect(smoother.isActive)
    }

    @Test func aNotchTheOtherWayBrakesAndNeverScrollsBack() {
        var smoother = ScrollSmoother(); smoother.glide = true; smoother.minimumPerNotch = 40; smoother.acceleration = 0
        let frames = run(&smoother, steps: fastStroke, limit: 0.25)
        #expect(frames.contains { $0.momentum == .begin })
        #expect(smoother.wheel(lines: -1, now: 0.26) == [ScrollFrame(pixels: 0, phase: .none, momentum: .end)])
        #expect(!smoother.isActive)                               // stopped dead
        #expect(smoother.wheel(lines: -1, now: 0.30).isEmpty)     // the rest of the flick back is swallowed
        #expect(smoother.tick(now: 0.31).isEmpty)
        let later = smoother.wheel(lines: -1, now: 0.6)            // after the hold the wheel works again
        #expect(later.first?.phase == .began)
        #expect((later.first?.pixels ?? 0) < 0)
    }

    @Test func macOSAccelerationCarriesThroughWithAFloorForSlowNotches() {
        var smoother = ScrollSmoother(); smoother.glide = false
        #expect(abs(run(&smoother, steps: [(0, 1)]).map(\.pixels).reduce(0, +) - 16) <= 2)   // slow notch → the floor
        var fast = ScrollSmoother(); fast.glide = false; fast.acceleration = 0
        var frames = fast.wheel(lines: 3, pixels: 40, now: 0)
        var now = 0.0
        while fast.isActive && now < 2 { now += 1.0 / 120; frames += fast.tick(now: now) }
        #expect(abs(frames.map(\.pixels).reduce(0, +) - 80) <= 2)   // 40 px × gain 2
    }

    @Test func glideIsOffByDefaultAndNeedsAFlick() {
        #expect(!ScrollSmoother().glide)
        var smoother = ScrollSmoother(); smoother.glide = true
        let frames = run(&smoother, steps: [(0, 1), (0.06, 1)])   // two notches are no flick
        #expect(!frames.contains { $0.momentum != .none })
    }

    @Test func fasterTurningGoesFurtherPerNotch() {
        // Ten notches of 45 px from macOS: slowly (100 ms apart) and fast (15 ms apart).
        func total(gap: Double) -> Int {
            var smoother = ScrollSmoother(); smoother.glide = false
            var frames: [ScrollFrame] = []
            var now = 0.0
            for i in 0..<10 { frames += smoother.wheel(lines: 4, pixels: 45, now: Double(i) * gap) }
            now = 10 * gap
            while smoother.isActive && now < 5 { now += 1.0 / 120; frames += smoother.tick(now: now) }
            return frames.map(\.pixels).reduce(0, +)
        }
        let slow = total(gap: 0.1), fast = total(gap: 0.015)
        #expect(abs(slow - 900) <= 20)            // 10 × 45 × gain 2 = 900 px/s at this pace: below the threshold
        #expect(Double(fast) > Double(slow) * 1.4)
        #expect(ScrollSmoother().accelerationFactor(basePixelsPerSecond: 0) == 1)
        #expect(abs(ScrollSmoother().accelerationFactor(basePixelsPerSecond: 10_000) - 3.8) < 0.001)
    }

    @Test func accelerationRampsWithoutJumps() {
        // A spin with uneven timing (two notches 4 ms apart): the distance per notch may only grow step by step.
        var smoother = ScrollSmoother(); smoother.glide = false; smoother.acceleration = 1; smoother.smoothness = 0
        let times = [0.0, 0.03, 0.034, 0.06, 0.08, 0.1, 0.104, 0.12, 0.14, 0.16, 0.18, 0.2]
        var perNotch: [Double] = []
        var before = 0
        var now = 0.0
        var all: [ScrollFrame] = []
        for t in times {
            while now < t { all += smoother.tick(now: now); now += 1.0 / 240 }
            let sumBefore = all.map(\.pixels).reduce(0, +)
            all += smoother.wheel(lines: 4, pixels: 45, now: t)
            perNotch.append(Double(all.map(\.pixels).reduce(0, +) - sumBefore))   // the immediate share (60 %)
            before = sumBefore
        }
        _ = before
        for (a, b) in zip(perNotch, perNotch.dropFirst()) { #expect(b <= a * 1.45 + 1) }
        #expect(perNotch.last! > perNotch.first! * 1.5)   // and it does speed up
    }
}
