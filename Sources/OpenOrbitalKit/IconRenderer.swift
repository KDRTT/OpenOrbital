import AppKit

/// Draws simple square command icons (Claude orange, white glyph).
/// Note: 3DxWare stores these but did not draw PNG data on the Enterprise display
/// (2026-10-16); which format it does draw is milestone M2.
public enum IconRenderer {
    static let orange = (red: 0.85, green: 0.47, blue: 0.34)

    public static func png(glyph: String, size: Int = 128) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let side = CGFloat(size)
        NSColor(calibratedRed: orange.red, green: orange.green, blue: orange.blue, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: side - 8, height: side - 8),
                     xRadius: side * 0.19, yRadius: side * 0.19).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: side * 0.44),
            .foregroundColor: NSColor.white,
        ]
        let text = glyph as NSString
        let textSize = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (side - textSize.width) / 2, y: (side - textSize.height) / 2),
                  withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Usage tile: big percentage and a bar that fills with it. Red from 90 %.
    public static func usagePNG(percent: Int?, size: Int = 128) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let side = CGFloat(size)
        NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: side - 8, height: side - 8),
                     xRadius: side * 0.19, yRadius: side * 0.19).fill()

        let value = percent.map { min(max($0, 0), 100) }
        let accent = (value ?? 0) >= 90
            ? NSColor(calibratedRed: 0.90, green: 0.25, blue: 0.22, alpha: 1)
            : NSColor(calibratedRed: orange.red, green: orange.green, blue: orange.blue, alpha: 1)

        let barRect = NSRect(x: side * 0.16, y: side * 0.17, width: side * 0.68, height: side * 0.12)
        NSColor(calibratedWhite: 0.32, alpha: 1).setFill()
        NSBezierPath(roundedRect: barRect, xRadius: barRect.height / 2, yRadius: barRect.height / 2).fill()
        if let value, value > 0 {
            var filled = barRect
            filled.size.width = max(barRect.height, barRect.width * CGFloat(value) / 100)
            accent.setFill()
            NSBezierPath(roundedRect: filled, xRadius: barRect.height / 2, yRadius: barRect.height / 2).fill()
        }

        let text = (value.map { "\($0)%" } ?? "--") as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: side * 0.36),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (side - textSize.width) / 2, y: side * 0.40), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Same icon as SVG. The glyph is drawn as text plus a white bar, so something
    /// shows even if the SVG renderer skips text.
    public static func svg(glyph: String, size: Int = 128) -> Data {
        let s = size
        let escaped = glyph
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let fill = String(format: "#%02X%02X%02X",
                          Int(orange.red * 255), Int(orange.green * 255), Int(orange.blue * 255))
        let svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(s)" height="\(s)" viewBox="0 0 \(s) \(s)">
          <rect x="4" y="4" width="\(s - 8)" height="\(s - 8)" rx="\(s / 5)" fill="\(fill)"/>
          <rect x="\(s / 4)" y="\(s * 3 / 4)" width="\(s / 2)" height="\(s / 16)" fill="#FFFFFF"/>
          <text x="\(s / 2)" y="\(s * 5 / 8)" font-family="Helvetica" font-weight="bold"
                font-size="\(s * 7 / 16)" fill="#FFFFFF" text-anchor="middle">\(escaped)</text>
        </svg>
        """
        return Data(svg.utf8)
    }
}
