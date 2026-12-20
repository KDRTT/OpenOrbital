import AppKit

/// The app's icon, drawn in code like everything else in this demo (no picture files in the repository): an amber
/// excavator on the Moon holding a cargo pod, the Earth low over a curved horizon, on the macOS icon tile.
/// `-make-icon <folder>` writes `AppIcon.iconset` there (make-app.sh turns it into `AppIcon.icns`); at launch the app
/// also sets it as the Dock icon, so `swift run Excavator` shows it too. The pictures: design/app-icon.png.
enum AppIcon {
    /// How much is drawn: real Mac icons drop details and thicken parts at small sizes.
    enum Detail { case full, medium, small }

    /// Where things sit, on Apple's 1024 grid (y down; the tile is 824 × 824 at 100, 100).
    struct Layout {
        var detail: Detail
        var horizonY: CGFloat          // the horizon's highest point (at the middle)
        var horizonRadius: CGFloat     // the Moon's curve
        var groundY: CGFloat           // where the tracks stand
        var machineX: CGFloat          // the middle of the tracks
        var machineScale: CGFloat
        var earth: CGPoint
        var earthRadius: CGFloat
        var stars: Bool
        var craters: Bool

        /// The icon's layout for a size in pixels.
        static func forPixels(_ pixels: Int) -> Layout {
            if pixels <= 32 {
                // Small: no stars or craters, a bigger machine, the Earth larger behind the boom.
                return Layout(detail: .small, horizonY: 620, horizonRadius: 2600, groundY: 836, machineX: 372, machineScale: 1.1,
                              earth: CGPoint(x: 604, y: 300), earthRadius: 150, stars: false, craters: false)
            }
            return Layout(detail: pixels <= 128 ? .medium : .full, horizonY: 600, horizonRadius: 2600, groundY: 806,
                          machineX: 410, machineScale: 0.98, earth: CGPoint(x: 600, y: 330), earthRadius: 125,
                          stars: pixels > 128, craters: true)
        }
    }

    // The demo's palette (DESIGN.md, Tokens).
    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }
    private static let amber = color(0xF2A93B), amberShade = color(0xC9862C), amberDeep = color(0xA86D22)
    private static let machineDark = color(0x26282C), track = color(0x17181B), glass = color(0x0E0F12)
    private static let pod = color(0xC4C7CC), podBand = color(0x868B92)
    private static let ground = color(0x5E6166), groundFar = color(0x4A4D52), groundNear = color(0x686B70)
    private static let crater = color(0x4A4D52), craterRim = color(0x7A7D82)
    private static let earthBlue = color(0x3D7BD9)

    // MARK: - Files

    /// The ten PNGs `iconutil` expects, by file name and pixel size.
    static let iconsetFiles: [(name: String, pixels: Int)] = [16, 32, 128, 256, 512].flatMap { size in
        [("icon_\(size)x\(size).png", size), ("icon_\(size)x\(size)@2x.png", size * 2)]
    }

    /// `-make-icon <folder>`: writes `<folder>/AppIcon.iconset` and quits; otherwise sets the Dock icon.
    @MainActor
    static func launch(_ app: NSApplication) {
        if let folder = UserDefaults.standard.string(forKey: "make-icon") {
            do {
                let set = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("AppIcon.iconset", isDirectory: true)
                try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
                for file in iconsetFiles { try png(pixels: file.pixels).write(to: set.appendingPathComponent(file.name)) }
                print(set.path)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("excavator: cannot write the icon set: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        app.applicationIconImage = image()
    }

    /// The icon as an image with a drawing for each size, as an .icns has.
    static func image() -> NSImage {
        let image = NSImage(size: NSSize(width: 512, height: 512))
        for pixels in [16, 32, 64, 128, 256, 512, 1024] {
            guard let picture = cgImage(pixels: pixels) else { continue }
            let rep = NSBitmapImageRep(cgImage: picture)
            rep.size = image.size
            image.addRepresentation(rep)
        }
        return image
    }

    struct DrawingFailed: Error {}

    static func png(pixels: Int, layout: Layout? = nil) throws -> Data {
        guard let picture = cgImage(pixels: pixels, layout: layout),
              let data = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { throw DrawingFailed() }
        return data
    }

    static func cgImage(pixels: Int, layout: Layout? = nil) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(in: context, pixels: CGFloat(pixels), layout: layout ?? .forPixels(pixels))
        return context.makeImage()
    }

    // MARK: - Drawing

    /// The tile's outline: a rounded square with continuous corners (each corner a quarter superellipse, so the curve
    /// eases out of the straight edge like Apple's icon shape).
    static func tile(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let reach = radius * 1.528, n: CGFloat = 4
        // Corners clockwise from top-right in a y-down space: centre of the corner's box and its signs.
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.maxX - reach, y: rect.minY + reach), 1, -1), (CGPoint(x: rect.maxX - reach, y: rect.maxY - reach), 1, 1),
            (CGPoint(x: rect.minX + reach, y: rect.maxY - reach), -1, 1), (CGPoint(x: rect.minX + reach, y: rect.minY + reach), -1, -1),
        ]
        for (index, (centre, sx, sy)) in corners.enumerated() {
            for step in 0...24 {
                // From the edge before the corner to the edge after it.
                var t = CGFloat(step) / 24 * .pi / 2
                if index % 2 == 0 { t = .pi / 2 - t }
                let x = pow(cos(t), 2 / n), y = pow(sin(t), 2 / n)
                let point = CGPoint(x: centre.x + sx * reach * x, y: centre.y + sy * reach * y)
                if index == 0 && step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        path.closeSubpath()
        return path
    }

    static func draw(in context: CGContext, pixels: CGFloat, layout: Layout) {
        let scale = pixels / 1024
        context.saveGState()
        // A y-down space on the 1024 grid.
        context.translateBy(x: 0, y: pixels)
        context.scaleBy(x: scale, y: -scale)
        let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
        let outline = tile(tileRect, radius: 185)

        // The soft shadow below the tile (shadow offsets are in device space, y up).
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 26 * scale, color: color(0x000000, 0.5))
        context.addPath(outline)
        context.setFillColor(color(0x000000))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(outline)
        context.clip()
        drawScene(in: context, layout: layout)
        context.restoreGState()

        // Light along the top edge and a hairline all round, so the black tile keeps its shape on a dark Dock.
        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.addPath(outline)
        context.setLineWidth(layout.detail == .small ? 24 : 10)
        context.replacePathWithStrokedPath()
        context.clip()
        let edge = CGGradient(colorsSpace: nil, colors: [color(0xFFFFFF, 0.42), color(0xFFFFFF, 0.10), color(0xFFFFFF, 0.06)] as CFArray,
                              locations: [0, 0.3, 1])!
        context.drawLinearGradient(edge, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
        context.restoreGState()
        context.restoreGState()
    }

    private static func drawScene(in context: CGContext, layout: Layout) {
        // Sky: black, a breath lighter at the top.
        let sky = CGGradient(colorsSpace: nil, colors: [color(0x16181D), color(0x000000)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: layout.horizonY), options: [.drawsAfterEndLocation])

        if layout.stars {
            let stars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (210, 210, 5, 0.9), (330, 160, 3.5, 0.6), (470, 250, 4, 0.75), (560, 150, 3, 0.5), (860, 200, 4.5, 0.8),
                (180, 380, 3.5, 0.55), (850, 470, 3, 0.5), (290, 470, 3, 0.45), (610, 420, 3.5, 0.6), (900, 330, 3, 0.4),
            ]
            for (x, y, r, a) in stars {
                context.setFillColor(color(0xFFFFFF, a))
                context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
        }

        drawEarth(in: context, layout: layout)

        // The ground: a disc far below, so the horizon curves; lighter towards the viewer.
        let centre = CGPoint(x: 512, y: layout.horizonY + layout.horizonRadius)
        let groundPath = CGPath(ellipseIn: CGRect(x: centre.x - layout.horizonRadius, y: centre.y - layout.horizonRadius,
                                                  width: 2 * layout.horizonRadius, height: 2 * layout.horizonRadius), transform: nil)
        // A far ridge behind the plain, low and soft.
        if layout.detail != .small {
            let ridge = CGMutablePath()
            ridge.move(to: CGPoint(x: 80, y: layout.horizonY + 30))
            ridge.addCurve(to: CGPoint(x: 330, y: layout.horizonY - 6), control1: CGPoint(x: 160, y: layout.horizonY - 6),
                           control2: CGPoint(x: 250, y: layout.horizonY - 22))
            ridge.addCurve(to: CGPoint(x: 560, y: layout.horizonY + 10), control1: CGPoint(x: 420, y: layout.horizonY + 8),
                           control2: CGPoint(x: 480, y: layout.horizonY + 14))
            ridge.addLine(to: CGPoint(x: 560, y: layout.horizonY + 60))
            ridge.addLine(to: CGPoint(x: 80, y: layout.horizonY + 60))
            ridge.closeSubpath()
            context.addPath(ridge)
            context.setFillColor(color(0x3F4247))
            context.fillPath()
        }
        context.saveGState()
        context.addPath(groundPath)
        context.clip()
        let plain = CGGradient(colorsSpace: nil, colors: [groundFar, ground, groundNear] as CFArray, locations: [0, 0.35, 1])!
        context.drawLinearGradient(plain, start: CGPoint(x: 512, y: layout.horizonY), end: CGPoint(x: 512, y: 924), options: [])
        // The rim of the world: a thin light line where the sun grazes the far plain.
        context.addPath(groundPath)
        context.setStrokeColor(color(0xFFFFFF, layout.detail == .small ? 0.0 : 0.16))
        context.setLineWidth(6)
        context.strokePath()

        if layout.craters {
            drawCrater(in: context, centre: CGPoint(x: 630, y: 866), width: 180)
        }

        // The machine's long shadow: the sun is low on the left.
        context.saveGState()
        context.translateBy(x: layout.machineX, y: layout.groundY)
        context.scaleBy(x: layout.machineScale, y: layout.machineScale)
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: -1.15, d: 0.15, tx: 0, ty: 0))
        context.setAlpha(0.6)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        drawMachine(in: context, detail: layout.detail, silhouette: color(0x000000))
        context.endTransparencyLayer()
        context.restoreGState()
        context.restoreGState()

        context.saveGState()
        context.translateBy(x: layout.machineX, y: layout.groundY)
        context.scaleBy(x: layout.machineScale, y: layout.machineScale)
        drawMachine(in: context, detail: layout.detail, silhouette: nil)
        context.restoreGState()
    }

    private static func drawEarth(in context: CGContext, layout: Layout) {
        let r = layout.earthRadius, c = layout.earth
        let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        context.saveGState()
        // A faint glow.
        if layout.detail != .small {
            context.setShadow(offset: .zero, blur: r * 0.5, color: color(0x3D7BD9, 0.45))
        }
        context.setFillColor(earthBlue)
        context.fillEllipse(in: disc)
        context.restoreGState()
        context.saveGState()
        context.addEllipse(in: disc)
        context.clip()
        // Lit from the left like the ground: a lighter limb on the left, night on the right.
        let light = CGGradient(colorsSpace: nil, colors: [color(0x7FB0F2, 0.9), color(0x3D7BD9, 0)] as CFArray, locations: [0, 1])!
        context.drawRadialGradient(light, startCenter: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.35), startRadius: 0,
                                   endCenter: CGPoint(x: c.x - r * 0.45, y: c.y - r * 0.35), endRadius: r * 1.1, options: [])
        context.setFillColor(color(0x000000, 0.55))
        context.fillEllipse(in: disc.offsetBy(dx: r * 0.55, dy: 0).insetBy(dx: -r * 0.02, dy: -r * 0.2))
        context.restoreGState()
    }

    private static func drawCrater(in context: CGContext, centre: CGPoint, width: CGFloat) {
        let h = width * 0.3
        let rect = CGRect(x: centre.x - width / 2, y: centre.y - h / 2, width: width, height: h)
        context.setFillColor(craterRim)
        context.fillEllipse(in: rect.offsetBy(dx: width * 0.03, dy: h * 0.12))
        context.setFillColor(crater)
        context.fillEllipse(in: rect)
        // The far inner wall catches the low sun.
        context.saveGState()
        context.addEllipse(in: rect)
        context.clip()
        context.setFillColor(color(0x34363A))
        context.fillEllipse(in: rect.offsetBy(dx: width * 0.12, dy: h * 0.18))
        context.restoreGState()
    }

    /// The excavator in profile, facing right, in its own units: the tracks' middle at x 0, the ground at y 0, y up is negative.
    /// With `silhouette` every part is filled with that one colour (for the shadow).
    private static func drawMachine(in context: CGContext, detail: Detail, silhouette: CGColor?) {
        func fill(_ c: CGColor) { context.setFillColor(silhouette ?? c) }
        func stroke(_ c: CGColor) { context.setStrokeColor(silhouette ?? c) }
        let small = detail == .small
        let shading = silhouette == nil

        // The boom rises from behind the cab; the arm hangs from its tip; the pod hangs in the grapple.
        let foot = CGPoint(x: -20, y: -176), knee = CGPoint(x: 150, y: -430), tip = CGPoint(x: 300, y: -462)
        let wrist = CGPoint(x: 410, y: -262)
        let podRect = CGRect(x: 364, y: -214, width: 92, height: 106)

        // Tracks.
        let tracks = CGRect(x: -175, y: -70, width: 350, height: 70)
        fill(track)
        context.addPath(CGPath(roundedRect: tracks, cornerWidth: 35, cornerHeight: 35, transform: nil))
        context.fillPath()
        if shading && !small {
            fill(machineDark)
            for x in stride(from: -125 as CGFloat, through: 125, by: 62.5) {
                context.fillEllipse(in: CGRect(x: x - 19, y: -54, width: 38, height: 38))
            }
            fill(color(0x3A3D42))
            for x in stride(from: -125 as CGFloat, through: 125, by: 62.5) {
                context.fillEllipse(in: CGRect(x: x - 7, y: -42, width: 14, height: 14))
            }
        }

        // Boom (behind the cab).
        context.setLineJoin(.round)
        context.setLineCap(.round)
        stroke(amber)
        context.setLineWidth(small ? 70 : 58)
        context.move(to: foot)
        context.addLine(to: knee)
        context.addLine(to: tip)
        context.strokePath()
        if shading {
            // The underside in shade.
            stroke(amberShade)
            context.setLineWidth(small ? 16 : 13)
            let off: CGFloat = small ? 27 : 22
            context.move(to: CGPoint(x: foot.x + off, y: foot.y + off * 0.1))
            context.addLine(to: CGPoint(x: knee.x + off * 0.75, y: knee.y + off * 0.85))
            context.addLine(to: CGPoint(x: tip.x - 6, y: tip.y + off))
            context.strokePath()
        }

        // House with counterweight.
        let house = CGMutablePath()
        house.move(to: CGPoint(x: -192, y: -74))
        house.addLine(to: CGPoint(x: -192, y: -184))
        house.addLine(to: CGPoint(x: 112, y: -184))
        house.addLine(to: CGPoint(x: 150, y: -140))
        house.addLine(to: CGPoint(x: 150, y: -74))
        house.closeSubpath()
        fill(amber)
        context.addPath(house)
        context.fillPath()
        let weight = CGPath(roundedRect: CGRect(x: -214, y: -176, width: 64, height: 96), cornerWidth: 18, cornerHeight: 18, transform: nil)
        fill(amberDeep)
        context.addPath(weight)
        context.fillPath()
        if shading {
            fill(amberShade)
            context.fill(CGRect(x: -150, y: -100, width: 300, height: 26))
            if detail == .full {
                // Louvres on the engine cover.
                context.setFillColor(color(0x000000, 0.22))
                for i in 0..<3 { context.fill(CGRect(x: -128 + CGFloat(i) * 30, y: -160, width: 16, height: 42)) }
            }
        }

        // Cab, at the front, in front of the boom's foot.
        let cab = CGMutablePath()
        cab.move(to: CGPoint(x: 6, y: -184))
        cab.addLine(to: CGPoint(x: 6, y: -312))
        cab.addLine(to: CGPoint(x: 84, y: -312))
        cab.addLine(to: CGPoint(x: 122, y: -246))
        cab.addLine(to: CGPoint(x: 122, y: -184))
        cab.closeSubpath()
        fill(amber)
        context.addPath(cab)
        context.fillPath()
        if shading {
            let inset: CGFloat = small ? 20 : 15
            let window = CGMutablePath()
            window.move(to: CGPoint(x: 6 + inset, y: -312 + inset))
            window.addLine(to: CGPoint(x: 84 - inset * 0.4, y: -312 + inset))
            window.addLine(to: CGPoint(x: 122 - inset, y: -246 + inset * 0.3))
            window.addLine(to: CGPoint(x: 122 - inset, y: small ? -214 : -206))
            window.addLine(to: CGPoint(x: 6 + inset, y: small ? -214 : -206))
            window.closeSubpath()
            fill(glass)
            context.addPath(window)
            context.fillPath()
            if !small {
                context.saveGState()
                context.addPath(window)
                context.clip()
                context.setStrokeColor(color(0xFFFFFF, 0.16))
                context.setLineWidth(12)
                context.move(to: CGPoint(x: 30, y: -200))
                context.addLine(to: CGPoint(x: 80, y: -310))
                context.strokePath()
                context.restoreGState()
            }
        }

        // Arm, a shade darker than the boom so the two read apart.
        stroke(amberShade)
        context.setLineWidth(small ? 46 : 36)
        context.move(to: tip)
        context.addLine(to: wrist)
        context.strokePath()
        if shading && !small {
            fill(machineDark)
            context.fillEllipse(in: CGRect(x: tip.x - 14, y: tip.y - 14, width: 28, height: 28))
            fill(color(0x868B92))
            context.fillEllipse(in: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10))
        }

        // The pod, lit from the left.
        let podPath = CGPath(roundedRect: podRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
        fill(pod)
        context.addPath(podPath)
        context.fillPath()
        if shading {
            context.saveGState()
            context.addPath(podPath)
            context.clip()
            fill(podBand)
            context.fill(CGRect(x: podRect.minX, y: podRect.midY - (small ? 10 : 8), width: podRect.width, height: small ? 20 : 16))
            context.setFillColor(color(0x000000, 0.22))
            context.fill(CGRect(x: podRect.maxX - podRect.width * 0.3, y: podRect.minY, width: podRect.width * 0.3, height: podRect.height))
            if !small {
                context.setFillColor(color(0xFFFFFF, 0.4))
                context.fill(CGRect(x: podRect.minX + 13, y: podRect.minY + 12, width: 10, height: podRect.height - 24))
            }
            context.restoreGState()
        }

        // The grapple: a hub and two jaws round the pod.
        fill(machineDark)
        context.addPath(CGPath(roundedRect: CGRect(x: wrist.x - 24, y: wrist.y - 6, width: 48, height: small ? 36 : 30),
                               cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.fillPath()
        stroke(machineDark)
        context.setLineWidth(small ? 22 : 16)
        for side in [-1, 1] as [CGFloat] {
            context.move(to: CGPoint(x: wrist.x + side * 14, y: wrist.y + 16))
            context.addQuadCurve(to: CGPoint(x: wrist.x + side * 56, y: podRect.midY + 12),
                                 control: CGPoint(x: wrist.x + side * 60, y: podRect.minY - 4))
            context.addLine(to: CGPoint(x: wrist.x + side * 38, y: podRect.maxY - 18))
            context.strokePath()
        }
    }
}
