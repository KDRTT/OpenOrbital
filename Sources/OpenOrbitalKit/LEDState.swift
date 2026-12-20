import Foundation

/// What the two LEDs should show. The device takes one byte: bit 0 = blue ring, bit 1 = lock key LED
/// (measured 2026-10-17). There is no brightness, only on and off.
public struct LEDState: Equatable, Sendable {
    public enum Attention: Equatable, Sendable {
        case none
        /// Claude needs you (permission, input): the ring pulses until you answer.
        case waiting(since: TimeInterval)
        /// A response finished: the ring blinks three times.
        case celebrating(since: TimeInterval)
    }

    public var ringOn = true
    public var lockOn = false
    public var attention: Attention = .none
    /// The pulse can be switched off in the settings; the ring then just stays on.
    public var attentionEnabled = true

    public init() {}

    public static let pulseOn = 0.5, pulsePeriod = 0.9
    public static let blinkPeriod = 0.6, blinkCount = 3

    /// The byte to send at time `now`.
    public func mask(at now: TimeInterval) -> UInt8 {
        var ring = ringOn
        if attentionEnabled {
            switch attention {
            case .none: break
            case let .waiting(since):
                let phase = (now - since).truncatingRemainder(dividingBy: Self.pulsePeriod)
                ring = phase < Self.pulseOn
            case let .celebrating(since):
                let elapsed = now - since
                if elapsed < Self.blinkPeriod * Double(Self.blinkCount) {
                    ring = elapsed.truncatingRemainder(dividingBy: Self.blinkPeriod) < Self.blinkPeriod / 2
                }
            }
        }
        return (ring ? 1 : 0) | (lockOn ? 2 : 0)
    }
}
