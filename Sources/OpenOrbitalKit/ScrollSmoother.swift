import Foundation

/// One scroll event to post: pixels plus the trackpad-style phase fields apps use to animate smoothly.
public struct ScrollFrame: Equatable, Sendable {
    /// Values of the CGEvent scroll phase field (`kCGScrollPhase…`).
    public enum Phase: Int64, Sendable { case none = 0, began = 1, changed = 2, ended = 4 }
    /// Values of the CGEvent momentum phase field (`kCGMomentumScrollPhase…`).
    public enum Momentum: Int64, Sendable { case none = 0, begin = 1, `continue` = 2, end = 3 }

    /// Positive = content moves down (the same sign as a wheel turned away from you on a plain mouse).
    public var pixels: Int
    public var phase: Phase
    public var momentum: Momentum
}

/// Turns the CadMouse's wheel steps (stepwise, no phases) into a smooth, trackpad-like stream of pixel scroll events.
///
/// Feed every wheel step with `wheel(lines:now:)`, then call `tick(now:)` about 120 times a second while `isActive`.
/// A step is spread over a few frames with an exponential ease (`smoothness`); after the last step the stream ends with
/// `.ended` and, with `glide` on, a fast stroke continues as momentum, like the free-spinning wheel of a Logitech MX.
///
/// The momentum is a flywheel fitted to an MX Master 3S (scroll lab, 2026-12-03): a stroke of at least
/// `strokeNotches` notches at `strokeRate` notches/s or more hands the page speed it reached to a coast that slows
/// exponentially. A single short stroke coasts briefly (`shortTau`, it only rounds off the stop); a roll (a stroke
/// longer than `rollDuration`, or one that follows the last within `chainWindow`) coasts with `rollTau`. Notches the
/// same way during a coast keep it going without extra steps; one notch the other way stops it dead and is swallowed,
/// as are further notches that way for `brakeHold`, so braking never scrolls back. Pure: no events, no clock.
public struct ScrollSmoother: Sendable {
    /// The smallest distance one notch moves at speed 1 (macOS reports a slow notch as only 1–5 px).
    public var minimumPerNotch = 16.0
    /// Scales macOS's own (accelerated) pixel distance, so fast turns go further, like a plain mouse.
    public var gain = 2.0
    /// Multiplies the distance (0.25…4).
    public var speed = 1.0
    /// 0 = crisp (short ease), 1 = soft (long ease).
    public var smoothness = 0.5
    /// Keep moving after a fast stroke, slowing down (the flywheel).
    public var glide = false
    /// 0 short … 1 long: how long a roll keeps coasting (`rollTau` 0.15 … 0.65 s; 0.5 → 0.4 s, fitted to the MX).
    public var momentumLength = 0.5
    /// 0 = none … 1 = strong: the faster the wheel turns, the further each notch goes (macOS barely does this for
    /// the CadMouse: measured 2026-11-28, ~40–47 px per notch whether slow or fast).
    public var acceleration: Double {
        get { accelerator.acceleration }
        set { accelerator.acceleration = newValue }
    }
    public var reverse = false
    private var accelerator = WheelAccelerator()

    private enum State: Equatable { case idle, scrolling, momentum }
    private var state = State.idle
    private var pending = 0.0
    private var carry = 0.0
    private var velocity = 0.0
    private var lastInput: TimeInterval = 0
    /// The current stroke: notches no more than `strokeGap` apart, one direction (time, output pixels).
    private var stroke: [(time: TimeInterval, pixels: Double)] = []
    private var lastStrokeEnd: TimeInterval = -.infinity
    private var lastStrokeSign = 0.0
    private var chained = false
    private var coastTau = 0.1
    private var brakeUntil: TimeInterval = -.infinity
    private var brakeSign = 0.0
    private var lastTick: TimeInterval?
    private var sentBegin = false
    private var sentMomentumBegin = false
    /// Recent wheel input (time, pixels), for the glide speed: how fast the wheel was being turned.
    private var recent: [(time: TimeInterval, pixels: Double)] = []
    func accelerationFactor(basePixelsPerSecond v: Double) -> Double { accelerator.target(basePixelsPerSecond: v) }

    /// After the last wheel step, wait this long before ending the gesture (the wheel sends steps ~60 ms apart).
    static let quiet = 0.07
    /// Share of each notch posted at once, so the page moves the moment the wheel turns; the rest eases out.
    static let leadIn = 0.6
    /// Below this speed (px/s) the coast stops (5 px a frame at 120 Hz).
    static let minimumGlide = 600.0
    /// A safety cap on the coast (px/s) at speed 1. The coast never goes faster than the wheel was turned; Open
    /// Orbital's own fast notches reach ~40 000 px/s (the MX's free spin peaks at ~35 000 px/s in Chromium).
    static let maximumGlide = 60_000.0
    /// A gap longer than this ends a stroke (the CadMouse sends a stroke's notches 18–45 ms apart).
    static let strokeGap = 0.07
    /// A stroke that coasts: at least this many notches…
    static let strokeNotches = 5
    /// …at this rate (notches/s) or faster (the MX's quick swipe, which does not spin, is ~5 notches in 100 ms).
    static let strokeRate = 30.0
    /// A stroke this long (s) is a roll by itself.
    static let rollDuration = 0.25
    /// A stroke starting this soon (s) after the last fast one continues the roll.
    static let chainWindow = 0.4
    /// Coast time constant (s) after a single short stroke.
    static let shortTau = 0.1
    /// After a brake, notches the other way are swallowed this long (s).
    static let brakeHold = 0.2

    /// Coast time constant (s) after a roll.
    var rollTau: Double { 0.15 + 0.5 * min(max(momentumLength, 0), 1) }

    /// The page speed (px/s) the current stroke reached, or nil when it is no fast stroke.
    private var strokeSpeed: Double? {
        guard stroke.count >= Self.strokeNotches, let first = stroke.first, let last = stroke.last else { return nil }
        let duration = last.time - first.time
        guard duration > 0, Double(stroke.count - 1) / duration >= Self.strokeRate else { return nil }
        return recentStrokeSpeed
    }

    /// The page speed (px/s) over the stroke's last few notches (the speed it ends at, after acceleration built up).
    private var recentStrokeSpeed: Double? {
        let tail = stroke.suffix(Self.strokeNotches + 1)
        guard tail.count >= 2, let first = tail.first, let last = tail.last, last.time > first.time else { return nil }
        return abs(tail.dropFirst().map(\.pixels).reduce(0, +)) / (last.time - first.time)
    }

    /// The mean time between the current stroke's notches.
    private var strokeInterval: Double {
        guard stroke.count > 1, let first = stroke.first, let last = stroke.last else { return Self.quiet }
        return (last.time - first.time) / Double(stroke.count - 1)
    }

    private var coastLimit: Double { Self.maximumGlide * min(max(speed, 0.25), 4) }

    public init() {}

    public var isActive: Bool { state != .idle }

    /// Ease time constant in seconds.
    var tau: Double { 0.006 + 0.05 * min(max(smoothness, 0), 1) }

    /// One wheel event: `lines` and `pixels` as macOS reports them (pixels include its acceleration; same sign).
    /// Returns frames to post right away: the first part of this notch, after a momentum end if a glide was running.
    public mutating func wheel(lines: Int, pixels: Int = 0, now: TimeInterval) -> [ScrollFrame] {
        var out: [ScrollFrame] = []
        let direction = reverse ? -1.0 : 1.0
        let sign = ((lines != 0 ? lines : pixels) < 0 ? -1.0 : 1.0) * direction
        if now < brakeUntil && sign == brakeSign { return [] }   // still braking: never scroll back
        let distance = max(Double(abs(pixels)) * gain, Double(max(abs(lines), 1)) * minimumPerNotch)
        let factor = accelerator.factor(distance: distance, now: now)
        let pixels = sign * distance * factor * min(max(speed, 0.25), 4)
        if state == .momentum {
            if (velocity < 0) != (pixels < 0) {
                // The brake: one notch the other way stops the coast dead and is swallowed.
                state = .idle; velocity = 0; pending = 0; stroke = []; recent = []; chained = false
                brakeUntil = now + Self.brakeHold; brakeSign = sign
                return sentMomentumBegin ? [ScrollFrame(pixels: 0, phase: .none, momentum: .end)] : []
            }
            // The finger keeps the wheel spinning: no extra step, the coast takes the stroke's speed if that is faster.
            addToStroke(pixels, now: now)
            if let speed = recentStrokeSpeed {   // already coasting: two notches are enough to measure
                velocity = (pixels < 0 ? -1 : 1) * min(max(abs(velocity), speed), coastLimit)
            }
            lastInput = now
            return []
        }
        if state == .idle {
            state = .scrolling; sentBegin = false; carry = 0; velocity = 0; lastTick = now
        }
        if let last = recent.last, (last.pixels < 0) != (pixels < 0) { recent = []; pending = 0 }   // a turn the other way starts over
        recent.append((now, pixels))
        recent.removeAll { now - $0.time > Self.strokeGap }
        addToStroke(pixels, now: now)
        let immediate = pixels * Self.leadIn
        pending += pixels - immediate
        lastInput = now
        if let whole = whole(immediate) {
            out.append(ScrollFrame(pixels: whole, phase: sentBegin ? .changed : .began, momentum: .none))
            sentBegin = true
        }
        return out
    }

    /// Frames to post now.
    public mutating func tick(now: TimeInterval) -> [ScrollFrame] {
        guard state != .idle else { return [] }
        let dt = min(max(now - (lastTick ?? now), 0), 0.05)
        lastTick = now
        switch state {
        case .idle:
            return []
        case .scrolling:
            var out: [ScrollFrame] = []
            let step = dt > 0 ? pending * (1 - exp(-dt / tau)) : 0
            pending -= step
            if let pixels = whole(step) {
                out.append(ScrollFrame(pixels: pixels, phase: sentBegin ? .changed : .began, momentum: .none))
                sentBegin = true
            }
            // A fast stroke has ended once a notch is clearly overdue (under 2 of its own intervals), so the coast
            // takes over with hardly a dip; anything else ends after the usual quiet.
            let coastSpeed = glide && sentBegin ? strokeSpeed : nil
            let endGap = coastSpeed != nil ? min(max(1.8 * strokeInterval, 0.035), Self.quiet) : Self.quiet
            guard now - lastInput >= endGap else { return out }
            if let speed = coastSpeed, speed > Self.minimumGlide {
                // The stroke has ended: the coast takes over at once at the stroke's speed (what is left of the ease
                // goes out with it), so the page never slows down before it coasts.
                if sentBegin { out.append(ScrollFrame(pixels: 0, phase: .ended, momentum: .none)) }
                let duration = (stroke.last?.time ?? 0) - (stroke.first?.time ?? 0)
                velocity = ((stroke.last?.pixels ?? 1) < 0 ? -1 : 1) * min(speed, coastLimit)
                coastTau = chained || duration > Self.rollDuration ? rollTau : Self.shortTau
                lastStrokeEnd = stroke.last?.time ?? now; lastStrokeSign = velocity
                state = .momentum; sentMomentumBegin = false
                recent = []; stroke = []
            } else if abs(pending) < 1 {
                pending = 0
                if sentBegin { out.append(ScrollFrame(pixels: 0, phase: .ended, momentum: .none)) }
                state = .idle; chained = false
                recent = []; stroke = []
            }
            return out
        case .momentum:
            if let last = stroke.last, now - last.time > Self.strokeGap {   // a stroke during the coast has ended
                coastTau = rollTau; lastStrokeEnd = last.time; stroke = []
            }
            velocity *= exp(-dt / coastTau)
            if abs(velocity) < Self.minimumGlide {
                state = .idle; chained = false; stroke = []; pending = 0
                return sentMomentumBegin ? [ScrollFrame(pixels: 0, phase: .none, momentum: .end)] : []
            }
            let rest = dt > 0 ? pending * (1 - exp(-dt / tau)) : 0   // the end of the stroke's ease
            pending -= rest
            guard let pixels = whole(velocity * dt + rest) else { return [] }
            defer { sentMomentumBegin = true }
            return [ScrollFrame(pixels: pixels, phase: .none, momentum: sentMomentumBegin ? .continue : .begin)]
        }
    }

    /// Adds a notch to the current stroke, or starts a new one after a gap or a turn the other way.
    private mutating func addToStroke(_ pixels: Double, now: TimeInterval) {
        if let last = stroke.last, now - last.time > Self.strokeGap || (last.pixels < 0) != (pixels < 0) { stroke = [] }
        if stroke.isEmpty {
            // A stroke soon after a fast one, the same way (or during its coast), is a roll.
            chained = state == .momentum || (now - lastStrokeEnd < Self.chainWindow && (lastStrokeSign < 0) == (pixels < 0))
        }
        stroke.append((now, pixels))
    }

    /// Whole pixels of `amount`, keeping the remainder for the next frame.
    private mutating func whole(_ amount: Double) -> Int? {
        carry += amount
        let pixels = Int(carry.rounded(.towardZero))
        guard pixels != 0 else { return nil }
        carry -= Double(pixels)
        return pixels
    }
}


/// The faster the wheel turns, the further each notch goes. macOS barely does this for the CadMouse (measured
/// 2026-11-28: ~40–47 px per notch whether slow or fast); the MX gets it from its free-spinning wheel.
/// The factor builds up gradually so it never jumps. Pure.
public struct WheelAccelerator: Sendable {
    /// 0 = none … 1 = strong.
    public var acceleration = 0.7
    private var recent: [(time: TimeInterval, distance: Double)] = []
    private var factor = 1.0

    static let window = 0.2
    /// The factor moves this share of the way to the measured value per notch…
    static let blend = 0.4
    /// …and by at most this much.
    static let maximumStep = 0.4

    public init() {}

    /// Multiplier for a wheel speed: 1 below ~1000 px/s, rising (a little faster towards the top, like a Logitech MX)
    /// to 1 + 4 × acceleration at ~5000 px/s.
    public func target(basePixelsPerSecond v: Double) -> Double {
        let t = min(max((v - 1000) / 4000, 0), 1)
        return 1 + 4 * min(max(acceleration, 0), 1) * pow(t, 1.3)
    }

    /// Factor for this notch; `distance` is its size before acceleration.
    public mutating func factor(distance: Double, now: TimeInterval) -> Double {
        if let last = recent.last, now - last.time > Self.window { recent = []; factor = 1 }
        recent.append((now, distance))
        recent.removeAll { now - $0.time > Self.window }
        // Needs three notches over at least 40 ms: two notches that happen to arrive close together are no spin.
        let span = now - (recent.first?.time ?? now)
        if recent.count >= 3 && span >= 0.04 {
            let speed = recent.dropFirst().map(\.distance).reduce(0, +) / span
            let change = (target(basePixelsPerSecond: speed) - factor) * Self.blend
            factor += min(max(change, -Self.maximumStep), Self.maximumStep)
        }
        return factor
    }
}
