import AppKit
import OpenOrbitalCore

/// Draws a built block. The device's screen renderer and the block editor's preview both call this, so the preview
/// shows what the device will show (docs/history/PLAN-app-layouts.md, "Building your own blocks").
public enum BlockArtist {
    /// A display key on the device: 100 × 68 pixels, 4 apart.
    public static let keyWidth: CGFloat = 100, keyHeight: CGFloat = 68, keyGap: CGFloat = 4
    /// The screen's background (the renderer's 0.05 white).
    public static let screenBackground = NSColor(calibratedWhite: 0.05, alpha: 1)

    /// The rectangle `keys` neighbouring keys cover, at the origin.
    public static func size(keys: Int) -> CGSize {
        CGSize(width: CGFloat(keys) * keyWidth + CGFloat(max(keys - 1, 0)) * keyGap, height: keyHeight)
    }

    static func colour(_ c: BlockColour) -> NSColor { NSColor(deviceRed: c.red, green: c.green, blue: c.blue, alpha: 1) }

    /// Relative luminance, to pick text that reads on a filled (pressed) tile.
    static func isLight(_ c: BlockColour) -> Bool { 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue > 0.6 }

    /// Draws the block into `rect`, in AppKit coordinates (y up) of the current graphics context. `pressed`: a key of the
    /// block is held; `active`: its "active when" holds.
    /// `hint`: a shortcut shown small in the top right corner (a module's key, "E", "⌘Z").
    /// `pool`: where the pictures of a set's icons are kept (`.settings` for the editor's previews, so they never push out
    /// the device screen's).
    /// `pulse`: for a block whose tile pulses, how bright its background is now, from 0 (its own) to 1 (the brighter one,
    /// drawn steadily with "Reduce motion" and in the editor). Nothing else changes.
    public static func draw(_ block: BuiltBlock, in rect: CGRect, pressed: Bool, active: Bool, hint: String? = nil, icons: IconLibrary = .current,
                            pool: IconArtist.PicturePool = .device, pulse: Double = 1) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let radius = CGFloat(block.corners)
        let filled = pressed && block.pressedLook == .fill
        let fill = filled ? block.iconColour : block.pulsedBackground(pulse)
        colour(fill).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        // One outline, on the block's own shape: active (2 px, text colour) or pressed (outline look) win over the tile's.
        var outline: (width: CGFloat, colour: BlockColour)?
        if block.outline > 0 { outline = (CGFloat(block.outline), block.outlineColour) }
        if pressed && block.pressedLook == .outline { outline = (2, block.iconColour) }
        if active { outline = (2, filled ? (isLight(fill) ? BlockColour(red: 0, green: 0, blue: 0) : .white) : block.textColour) }
        if let outline {
            let inset = outline.width / 2
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset),
                                    xRadius: max(radius - inset, 0), yRadius: max(radius - inset, 0))   // concentric
            path.lineWidth = outline.width
            colour(outline.colour).setStroke()
            path.stroke()
        }

        let onFill: BlockColour? = filled ? (isLight(fill) ? BlockColour(red: 0.05, green: 0.05, blue: 0.05) : .white) : nil
        let iconColour = colour(onFill ?? block.iconColour)
        let textColour = colour(onFill ?? block.textColour)
        let pad: CGFloat = 8
        let side = CGFloat(block.iconSize)
        let font = NSFont.systemFont(ofSize: CGFloat(block.textSize.points), weight: block.textBold ? .bold : .regular)
        let showIcon = block.textPlace != .textOnly && block.icon != .none
        let label = block.label

        if let hint, !hint.isEmpty {
            let small = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let size = (hint as NSString).size(withAttributes: [.font: small])
            draw(hint, at: CGPoint(x: rect.maxX - pad - size.width, y: rect.maxY - pad + 2 - size.height), font: small,
                 colour: textColour.withAlphaComponent(0.6))
        }

        switch block.textPlace {
        case .below:
            if showIcon {
                let top = label.isEmpty ? rect.midY + side / 2 : rect.maxY - pad
                let x = label.isEmpty ? rect.midX - side / 2 : rect.minX + pad
                drawIcon(block, in: CGRect(x: x, y: top - side, width: side, height: side), colour: iconColour, pressed: filled, icons: icons, pool: pool, cg: cg)
            }
            if !label.isEmpty {
                let fitted = fit(label, font: font, width: rect.width - 2 * pad)
                let y = showIcon ? rect.minY + pad - 2 : rect.midY - fitted.height / 2
                draw(fitted.text, at: CGPoint(x: rect.minX + pad, y: y), font: fitted.font, colour: textColour)
            }
        case .beside:
            var x = rect.minX + pad
            if showIcon {
                drawIcon(block, in: CGRect(x: x, y: rect.midY - side / 2, width: side, height: side), colour: iconColour, pressed: filled, icons: icons, pool: pool, cg: cg)
                x += side + 6
            }
            if !label.isEmpty {
                let fitted = fit(label, font: font, width: rect.maxX - pad - x)
                draw(fitted.text, at: CGPoint(x: x, y: rect.midY - fitted.height / 2), font: fitted.font, colour: textColour)
            }
        case .textOnly:
            let fitted = fit(label, font: font, width: rect.width - 2 * pad)
            draw(fitted.text, at: CGPoint(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2), font: fitted.font, colour: textColour)
        }
    }

    /// `pressed`: the icon is drawn in its pressed colour (the filled look). A set's icon whose picture is not made yet
    /// shows the dashed square for this redraw; one drawn in its normal colour asks for its pressed picture in advance, so a
    /// press shows it at once.
    private static func drawIcon(_ block: BuiltBlock, in box: CGRect, colour: NSColor, pressed: Bool, icons: IconLibrary,
                                 pool: IconArtist.PicturePool, cg: CGContext) {
        switch block.icon {
        case .none: break
        case .line(let name):
            guard let icon = icons.icon(named: name) else { drawMissingIcon(in: box, colour: colour, cg: cg); return }
            if !IconArtist.draw(icon, in: box, weight: block.iconWeight, colour: colour.cgColor, context: cg, pool: pool) {
                drawMissingIcon(in: box, colour: colour, cg: cg)
            }
            if !pressed, block.pressedLook == .fill {
                let onFill = isLight(block.iconColour) ? BlockColour(red: 0.05, green: 0.05, blue: 0.05) : .white
                IconArtist.prepare(icon, in: box, weight: block.iconWeight, colour: self.colour(onFill).cgColor, context: cg, pool: pool)
            }
        case .letters(let letters):
            let weight: NSFont.Weight = block.iconWeight == .bold ? .heavy : (block.iconWeight == .thin ? .regular : .bold)
            let font = NSFont.systemFont(ofSize: box.height * (letters.count > 2 ? 0.55 : 0.75), weight: weight)
            let fitted = fit(letters, font: font, width: box.width * 1.6)
            draw(fitted.text, at: CGPoint(x: box.minX, y: box.midY - fitted.height / 2), font: fitted.font, colour: colour)
        }
    }

    /// An icon this version can't find (an icon set switched off or removed, a built-in name it does not have): a dashed
    /// square in its place, so the block shows that something is missing.
    private static func drawMissingIcon(in box: CGRect, colour: NSColor, cg: CGContext) {
        cg.saveGState()
        let inset = box.width * 0.12
        let square = box.insetBy(dx: inset, dy: inset)
        cg.setStrokeColor(colour.withAlphaComponent(0.6).cgColor)
        cg.setLineWidth(max(1, box.width / 16))
        cg.setLineDash(phase: 0, lengths: [max(2, box.width / 8), max(2, box.width / 10)])
        cg.addPath(CGPath(roundedRect: square, cornerWidth: box.width / 8, cornerHeight: box.width / 8, transform: nil))
        cg.strokePath()
        cg.restoreGState()
    }

    /// The text on one line in `width`: the font made smaller (down to 10 points), then cut with "…".
    static func fit(_ text: String, font: NSFont, width: CGFloat) -> (text: String, font: NSFont, width: CGFloat, height: CGFloat) {
        var size = font.pointSize
        var current = font
        func measure(_ s: String, _ f: NSFont) -> CGSize { (s as NSString).size(withAttributes: [.font: f]) }
        while measure(text, current).width > width, size > 10 {
            size -= 1
            current = NSFont(descriptor: font.fontDescriptor, size: size) ?? NSFont.systemFont(ofSize: size)
        }
        var shown = text
        while measure(shown, current).width > width, shown.count > 1 { shown = String(shown.dropLast(2)) + "…" }
        let measured = measure(shown, current)
        return (shown, current, measured.width, measured.height)
    }

    private static func draw(_ text: String, at point: CGPoint, font: NSFont, colour: NSColor) {
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: colour])
    }

    // MARK: The editor's preview

    /// The block as the device shows it: drawn at device pixels on the screen's background (16-bit colour, as the screen
    /// gets it, but without the screen's colour correction). RGBA bytes, row 0 at the top.
    public static func pixels(_ block: BuiltBlock, pressed: Bool = false, active: Bool = false, icons: IconLibrary = .current)
        -> (width: Int, height: Int, rgba: [UInt8]) {
        let size = size(keys: block.size)
        let width = Int(size.width), height = Int(size.height)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: width * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return (0, 0, []) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        screenBackground.setFill()
        NSRect(x: 0, y: 0, width: size.width, height: size.height).fill()
        draw(block, in: CGRect(origin: .zero, size: size), pressed: pressed, active: active, icons: icons, pool: .settings)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return (0, 0, []) }
        var bytes = Array(UnsafeBufferPointer(start: data, count: width * height * 4))
        for i in stride(from: 0, to: bytes.count, by: 4) {               // the screen's 5-6-5 bits
            bytes[i] &= 0xF8; bytes[i + 1] &= 0xFC; bytes[i + 2] &= 0xF8; bytes[i + 3] = 255
        }
        return (width, height, bytes)
    }

    /// `pixels` as a picture for SwiftUI (show it with `.interpolation(.none)` so the device's pixels stay sharp).
    public static func previewImage(_ block: BuiltBlock, pressed: Bool = false, active: Bool = false) -> NSImage {
        let picture = pixels(block, pressed: pressed, active: active)
        guard picture.width > 0,
              let provider = CGDataProvider(data: Data(picture.rgba) as CFData),
              let image = CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return NSImage(size: NSSize(width: 100, height: 68)) }
        return NSImage(cgImage: image, size: NSSize(width: picture.width, height: picture.height))
    }
}
