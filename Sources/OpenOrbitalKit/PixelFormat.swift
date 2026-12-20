import Foundation

/// Gain per colour channel. The Enterprise screen leans blue on mixed colours; this is a first, simple
/// correction (measured by eye on 2026-10-16). A curve per channel is still to do.
public struct ColorCorrection: Sendable, Equatable {
    public var red = 1.0, green = 0.78, blue = 0.42
    public init() {}
    public init(red: Double, green: Double, blue: Double) { self.red = red; self.green = green; self.blue = blue }
}

public enum PixelFormat {
    /// RGBA bytes (row 0 = top) to the screen's 16-bit format: bits 0–4 red, 5–10 green, 11–15 blue.
    /// A real zero would be "transparent" in partial-update mode, so black is written as 1.
    public static func bgr565(rgba: UnsafeBufferPointer<UInt8>, correction: ColorCorrection = ColorCorrection()) -> [UInt16] {
        let count = rgba.count / 4
        var out = [UInt16](repeating: 0, count: count)
        for i in 0..<count {
            let r = min(255, Int(Double(rgba[i * 4]) * correction.red))
            let g = min(255, Int(Double(rgba[i * 4 + 1]) * correction.green))
            let b = min(255, Int(Double(rgba[i * 4 + 2]) * correction.blue))
            let value = UInt16((b >> 3) << 11 | (g >> 2) << 5 | (r >> 3))
            out[i] = value == 0 ? 1 : value
        }
        return out
    }
}
