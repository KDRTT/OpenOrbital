import AppKit
import OpenOrbitalCore
import OpenOrbitalDrawing

/// One of the six session tiles (keys 1–3 and 7–9).
public struct SessionTile: Equatable, Sendable {
    public var title: String
    public var working: Bool
    public var needsYou: Bool
    /// The session that is open in the Claude app right now (inferred from the most recent focus).
    public var current: Bool
    public init(title: String, working: Bool = false, needsYou: Bool = false, current: Bool = false) {
        self.title = title; self.working = working; self.needsYou = needsYou; self.current = current
    }
}

/// What the standalone screen shows.
public struct ScreenState: Equatable, Sendable {
    public var claudeInFront = false
    public var usagePercent: Int?
    /// Display keys (1...12) that are held down right now.
    public var pressed: Set<Int> = []
    /// What the last key or event said ("Rotation locked", "SolidCraft is not connected"). The Claude screens show it in
    /// their status tile; every other screen shows it in a strip for a few seconds (`noteBanner`).
    public var note: String = "" { didSet { noteSerial &+= 1; noteConfirms = false } }
    /// The note only says that a key worked ("⌘Z", "Next"): the status tile shows it, no strip covers the lower keys for it.
    public private(set) var noteConfirms = false
    /// Sets the note of a key that worked. Everything the user should see on any screen goes to `note` itself.
    public mutating func confirm(_ text: String) { note = text; noteConfirms = true }
    /// Counts every note that was set, also the same text again, so a repeated note shows its strip again.
    public var noteSerial = 0
    /// The note's strip is shown now (set by the controller for `ScreenRenderer.noteBannerSeconds` after a note, only on a
    /// screen without a status tile).
    public var noteBanner = false
    /// A warning (W02 in the design file, "Device warnings"): an orange frame round the screen and the lower row as a banner
    /// with the problem and its fix, for `ScreenRenderer.noteBannerSeconds` (`warningShown`, set by the controller).
    public var warning: ScreenWarning? { didSet { warningSerial &+= 1 } }
    public var warningSerial = 0
    public var warningShown = false
    /// Name of the app the device is locked into, or nil.
    public var lockedAppName: String?
    /// Six keys show the newest Claude sessions (and usage moves to keys 10–11) instead of the action tiles and the usage gauge.
    /// Voice input is recording (key 6 shows Stop and turns red).
    public var recording = false
    /// "Pro", "Max", … of the account the Claude app is on.
    public var planName: String?
    /// The limit the usage number is about, when known; `.weekly` is named on the tile.
    public var usageWindow: UsageWindow?
    /// Alternates while a chat waits for you, so its tile blinks.
    public var blink = false
    /// How bright the pulsing tiles of built blocks are now (`BuiltBlock.pulse`), from 0 (their own background) to 1 (the
    /// brighter one). The controller steps it on the screen's beat while such a tile shows, and holds it at 1 otherwise and
    /// with "Reduce motion" on (`StandaloneController.pulseLevel`).
    public var pulse: Double = 1
    public var showSessions = false
    public var sessions: [SessionTile] = []
    /// The layer whose screen is shown (`claude`, `music`, a recipe's layer id); "" before any.
    public var page: String = ""
    /// The default screen of `page`, from its provider; nil for a layer without one (an empty screen).
    public var defaultScreen: Layout?
    public var media = NowPlaying()
    /// How many chats wait for you (shown as a blue frame on the media screen, where the chat tiles are hidden).
    public var chatsNeedingYou = 0
    /// The Mac is locked (lock screen, screen saver with password, another user): the screen shows only that, and no
    /// key or cap movement does anything until it is unlocked.
    public var macLocked = false
    /// Seconds since the Mac locked, in steps (drives the lock animation and the slow drift).
    public var lockClock: Double = 0
    /// What the screen shows and its keys do; nil for the built-in screen of `page`.
    public var layout: Layout?
    /// Blocks that stay over every screen.
    public var pinned: [Block] = []
    /// The app the device works with (the one in front, or the one it is locked into): built blocks that are active
    /// while their app is in front read it.
    public var frontApp: String?
    /// SolidCraft's rotation lock is on (its module draws its key as locked).
    public var rotationLocked = false
    /// Modules of recipes switched off, set aside or removed, with the recipe's name: their blocks and commands show as
    /// unavailable.
    public var unavailable: [String: String] = [:]
    /// The keys of the recipes' commands that the recipe module draws, by command id (`RecipeModule` keeps it up to date).
    public var recipeKeys: [String: RecipeKey] = [:]
    /// Commands whose app says they can't start now: their keys are drawn grey.
    public var greyCommands: Set<String> = []
    /// The recipes' blocks of commands, by kind: for each size, the command of each key in reading order.
    public var recipeBlocks: [String: [Int: [String]]] = [:]
    /// The blocks an app fills over the motion stream, by kind: the label each shows while its app says nothing.
    public var liveBlocks: [String: String] = [:]
    /// What the connected apps show in them now.
    public var liveValues: [String: StreamShow] = [:]
    /// The labels of the commands their provider draws itself (Claude's), as shown in the chosen language, by command id.
    /// Kept up to date by the controller; a command not in it shows its built-in English label.
    public var providerLabels: [String: String] = [:]
    public init() {}

    /// The layout in use (the one set, or the shown layer's default screen) with the pinned blocks on it.
    public var screenLayout: Layout {
        LayoutResolver.withPinned(layout ?? defaultScreen ?? Layout(id: page, name: "", device: DeviceKind.spaceMouseEnterprise.settingsKey), pinned)
    }

    /// The name of the unavailable recipe a block needs (its kind's module, or the module of a one-key command), if any.
    /// A plain action block counts only when its key runs a recipe's command; a built block and any other kind without a
    /// dot never consult the module table.
    public func unavailableRecipe(of block: Block) -> String? {
        guard !unavailable.isEmpty else { return nil }
        let owner: String
        if block.kind == Block.actionKind {
            guard let key = block.keys.first, case .command(let id) = block.action(for: key) else { return nil }
            owner = id
        } else {
            owner = block.kind
        }
        guard !Block.reservedKinds.contains(owner), let dot = owner.firstIndex(of: "."), dot != owner.startIndex else { return nil }
        let module = String(owner[..<dot])
        guard !Block.reservedKinds.contains(module) else { return nil }
        return unavailable[module]
    }
}

/// Draws the 640×150 screen with AppKit and converts it to the device's pixel format.
public enum ScreenRenderer {
    static let orange = NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    /// Same blue as the LED ring: "this chat needs you".
    static let attentionBlue = NSColor(calibratedRed: 0.12, green: 0.45, blue: 1.0, alpha: 1)
    /// The room for the texts of the locked screen: from the lock to the screen's edge, less the slow drift.
    static let lockTextWidth: CGFloat = 352
    static let red = NSColor(calibratedRed: 0.90, green: 0.25, blue: 0.22, alpha: 1)

    public static func render(_ state: ScreenState, correction: ColorCorrection = ColorCorrection()) -> [UInt16] {
        renderFrame(state, correction: correction).pixels
    }

    /// One redraw: the pixels, and whether every icon of a set was drawn. A redraw makes at most
    /// `IconArtist.picturesPerFrame` new pictures of a set's icons (each costs up to a few milliseconds); an icon whose
    /// picture waits shows the dashed square, and `complete` is false so the caller draws again soon. Built-in icons are
    /// always drawn.
    public static func renderFrame(_ state: ScreenState, correction: ColorCorrection = ColorCorrection(),
                                   budget: IconArtist.PictureBudget = IconArtist.PictureBudget()) -> (pixels: [UInt16], complete: Bool) {
        let pixels = IconArtist.$budget.withValue(budget) {
            let pixels = renderPixels(state, correction: correction)
            budget.finish()
            return pixels
        }
        return (pixels, !budget.incomplete)
    }

    private static func renderPixels(_ state: ScreenState, correction: ColorCorrection) -> [UInt16] {
        let width = ScreenLayout.width, height = ScreenLayout.height
        guard let rep = bitmap(state, scale: 1), let data = rep.bitmapData else { return [UInt16](repeating: 1, count: width * height) }
        return PixelFormat.bgr565(rgba: UnsafeBufferPointer(start: data, count: width * height * 4), correction: correction)
    }

    /// The screen as a picture (docs/history/DESIGN-mcp.md 3.12): the same drawing as the device's, before it is turned into the
    /// device's pixels, at `scale` pixels per pixel of the device. Draws every icon, however long that takes.
    static func image(_ state: ScreenState, scale: Int) -> NSBitmapImageRep? {
        let budget = IconArtist.PictureBudget(limit: .max)
        return IconArtist.$budget.withValue(budget) { bitmap(state, scale: scale) }
    }

    private static func bitmap(_ state: ScreenState, scale: Int) -> NSBitmapImageRep? {
        let width = ScreenLayout.width * scale, height = ScreenLayout.height * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        if scale != 1 { context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale)) }
        draw(state, height: CGFloat(ScreenLayout.height))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// The locked screen. `t` is the time since the Mac locked: the padlock appears open with its shackle swung out,
    /// turns it in, snaps it shut with a small rebound and a ring, then the text fades in. Afterwards everything drifts
    /// slowly and dims, so nothing sits still on the panel (against burn-in). Only the lock, the text and a dim glow
    /// show: no chat titles or media.
    private static func drawMacLocked(t: Double, height: CGFloat) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let width = CGFloat(ScreenLayout.width)
        func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
        func easeOut(_ v: Double) -> Double { 1 - pow(1 - clamp(v), 3) }
        func easeInOut(_ v: Double) -> Double { let x = clamp(v); return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
        func easeIn(_ v: Double) -> Double { let x = clamp(v); return x * x }

        // Slow drift and dimming (burn-in protection); none during the first seconds.
        let drift = clamp((t - 2) / 4)
        let dx = CGFloat(22 * sin(2 * .pi * t / 97) * drift), dy = CGFloat(6 * sin(2 * .pi * t / 71) * drift)
        let dim = 1 - 0.35 * clamp((t - 60) / 120)

        // A few faint dots drifting slowly to the left behind the lock (solid colours: gradients band on this panel).
        let dotAlpha = 0.22 * clamp((t - 1.5) / 1.5) * dim
        if dotAlpha > 0 {
            for i in 0..<14 {
                let seed = Double(i)
                let speed = 4 + (seed * 7).truncatingRemainder(dividingBy: 5)                  // points a second
                let x = (seed * 97 + 640 - t * speed).truncatingRemainder(dividingBy: 680)
                let y = 12 + (seed * 53).truncatingRemainder(dividingBy: 126) + 4 * sin(t / 9 + seed)
                let size: CGFloat = i % 3 == 0 ? 3 : 2
                cg.setFillColor(NSColor(calibratedWhite: 0.55, alpha: CGFloat(dotAlpha)).cgColor)
                cg.fillEllipse(in: CGRect(x: CGFloat(x < 0 ? x + 680 : x) - 20, y: CGFloat(y), width: size, height: size))
            }
        }

        // Padlock geometry (AppKit origin bottom left).
        let textShown = easeOut((t - 1.55) / 0.45)
        let lockX = width / 2 - 120 * CGFloat(easeInOut((t - 1.25) / 0.4)) + dx   // moves left to make room for the text
        let bodyW: CGFloat = 60, bodyH: CGFloat = 46
        let bodyRect = CGRect(x: lockX - bodyW / 2, y: height / 2 - 40 + dy, width: bodyW, height: bodyH)
        let appear = easeOut(t / 0.35)
        let scale = CGFloat(0.85 + 0.15 * appear)

        // Shackle: raised and swung out (mirrored about its left leg), turns in, drops, rebounds a little.
        let swing = cos(.pi * (1 - easeInOut((t - 0.45) / 0.5)))          // −1 … 1
        var lift: Double = 15
        if t > 0.95 { lift = 15 * (1 - easeIn((t - 0.95) / 0.17)) }
        if t > 1.12 { lift = 2.6 * sin(.pi * clamp((t - 1.12) / 0.3)) }
        let legGap: CGFloat = 36, legW: CGFloat = 8.5
        let leftLeg = bodyRect.minX + (bodyW - legGap) / 2
        let legBottom = bodyRect.maxY - 1 + CGFloat(lift)   // round caps just reach under the body
        let legTop = bodyRect.maxY + 14 + CGFloat(lift)

        cg.saveGState()
        // Fade the lock as one solid piece: the shackle's legs run into the body and must never show through it.
        cg.setAlpha(CGFloat(appear * dim))
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        cg.translateBy(x: bodyRect.midX, y: bodyRect.midY)
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -bodyRect.midX, y: -bodyRect.midY)

        let shackle = CGMutablePath()
        shackle.move(to: CGPoint(x: leftLeg, y: legBottom))
        shackle.addLine(to: CGPoint(x: leftLeg, y: legTop))
        shackle.addArc(center: CGPoint(x: leftLeg + legGap / 2, y: legTop), radius: legGap / 2, startAngle: .pi, endAngle: 0, clockwise: true)
        shackle.addLine(to: CGPoint(x: leftLeg + legGap, y: legBottom))
        cg.saveGState()
        cg.translateBy(x: leftLeg, y: 0)
        cg.scaleBy(x: CGFloat(abs(swing) < 0.14 ? (swing < 0 ? -0.14 : 0.14) : swing), y: 1)
        cg.translateBy(x: -leftLeg, y: 0)
        cg.addPath(shackle)
        cg.setLineWidth(legW); cg.setLineCap(.round)
        cg.setStrokeColor(NSColor(calibratedWhite: 0.78, alpha: 1).cgColor)
        cg.strokePath()
        cg.restoreGState()

        let body = CGPath(roundedRect: bodyRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        cg.addPath(body); cg.setFillColor(orange.cgColor); cg.fillPath()
        // Keyhole.
        let hole = CGPoint(x: bodyRect.midX, y: bodyRect.midY + 3)
        cg.setFillColor(NSColor(calibratedWhite: 0.05, alpha: 1).cgColor)
        cg.fillEllipse(in: CGRect(x: hole.x - 5, y: hole.y - 5, width: 10, height: 10))
        cg.fill(CGRect(x: hole.x - 2, y: hole.y - 14, width: 4, height: 11))
        cg.endTransparencyLayer()
        cg.restoreGState()

        // The click: a ring that widens and fades.
        let ring = clamp((t - 1.12) / 0.45)
        if ring > 0, ring < 1 {
            let radius = CGFloat(38 + 40 * easeOut(ring))
            cg.setStrokeColor(orange.withAlphaComponent(CGFloat(0.55 * (1 - ring))).cgColor)
            cg.setLineWidth(2)
            cg.strokeEllipse(in: CGRect(x: bodyRect.midX - radius, y: bodyRect.midY + 6 - radius, width: radius * 2, height: radius * 2))
        }

        guard textShown > 0 else { return }
        let textAlpha = CGFloat(textShown * dim)
        // The text has the room right of the lock, less the drift; a longer translation shrinks, then ends with "…".
        let titleLine = TitleFitter.singleLine(tr("device.lock.title", "Mac locked"), width: lockTextWidth, sizes: [34, 30, 26, 22, 20], weight: .semibold)
        let hintLine = TitleFitter.singleLine(tr("device.lock.hint", "Unlock the Mac to use the SpaceMouse"), width: lockTextWidth, sizes: [17, 16, 15, 14, 13, 12])
        let title = NSAttributedString(string: titleLine.text, attributes: [
            .font: NSFont.systemFont(ofSize: titleLine.size, weight: .semibold), .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: textAlpha)])
        let hint = NSAttributedString(string: hintLine.text, attributes: [
            .font: NSFont.systemFont(ofSize: hintLine.size, weight: .regular), .foregroundColor: NSColor(calibratedWhite: 0.6, alpha: textAlpha)])
        let textX = bodyRect.maxX + 34 + CGFloat(8 * (1 - textShown))
        title.draw(at: NSPoint(x: textX, y: height / 2 + 4 + dy))
        hint.draw(at: NSPoint(x: textX, y: height / 2 - hint.size().height - 6 + dy))
    }

    // Layout rectangles use a top-left origin; AppKit's bitmap context has its origin bottom left.
    private static func flipped(_ rect: CGRect, _ height: CGFloat) -> NSRect {
        NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func draw(_ state: ScreenState, height: CGFloat) {
        NSColor(calibratedWhite: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: CGFloat(ScreenLayout.width), height: height).fill()
        if state.macLocked { drawMacLocked(t: state.lockClock, height: height); return }
        let layout = state.screenLayout
        for block in layout.blocks where block.hasValidShape { draw(block, state: state, height: height) }
        if state.warningShown, let warning = state.warning { drawWarning(warning, height: height) }
        else if state.noteBanner, !state.note.isEmpty, !showsNote(layout) { noteBanner(state.note, height: height) }
    }

    /// How long a note's strip stays on a screen without a status tile.
    public static let noteBannerSeconds: TimeInterval = 3

    /// The warning colours of the design (`screen/warning`, `screen/warning-tint`, `screen/label`).
    static let warningColour = NSColor(srgbRed: 0xF5 / 255.0, green: 0xA5 / 255.0, blue: 0x24 / 255.0, alpha: 1)
    static let warningTint = NSColor(srgbRed: 0x3A / 255.0, green: 0x2A / 255.0, blue: 0x0E / 255.0, alpha: 1)
    static let warningLabel = NSColor(srgbRed: 0xD9 / 255.0, green: 0xD9 / 255.0, blue: 0xD9 / 255.0, alpha: 1)

    /// W02: a 4-pixel orange frame inside the screen's edge, and the lower row (y 74–146, x 4–636) as a banner: the
    /// triangle (32, line 2.5), 16 apart, the title (18 semibold, line 24) and the fix (14, line 18), centred, 20 in from
    /// the sides. The upper row stays and keeps working.
    private static func drawWarning(_ warning: ScreenWarning, height: CGFloat) {
        let width = CGFloat(ScreenLayout.width)
        let banner = flipped(CGRect(x: 4, y: 74, width: width - 8, height: 72), height)
        warningTint.setFill()
        let path = NSBezierPath()
        let r: CGFloat = 4
        path.move(to: NSPoint(x: banner.minX, y: banner.maxY))
        path.line(to: NSPoint(x: banner.maxX, y: banner.maxY))
        path.line(to: NSPoint(x: banner.maxX, y: banner.minY + r))
        path.appendArc(withCenter: NSPoint(x: banner.maxX - r, y: banner.minY + r), radius: r, startAngle: 0, endAngle: 270, clockwise: true)
        path.line(to: NSPoint(x: banner.minX + r, y: banner.minY))
        path.appendArc(withCenter: NSPoint(x: banner.minX + r, y: banner.minY + r), radius: r, startAngle: 270, endAngle: 180, clockwise: true)
        path.close()
        path.fill()
        // The frame, 4 pixels inside the screen's edge.
        warningColour.setFill()
        let outer = NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height))
        outer.append(NSBezierPath(rect: NSRect(x: 4, y: 4, width: width - 8, height: height - 8)))
        outer.windingRule = .evenOdd
        outer.fill()
        // The triangle.
        let iconBox = CGRect(x: banner.minX + 20, y: banner.midY - 16, width: 32, height: 32)
        if let icon = IconLibrary.current.icon(named: "triangle-alert"), let cg = NSGraphicsContext.current?.cgContext {
            IconArtist.draw(builtIn: icon, in: iconBox, linePixels: 2.5, colour: warningColour.cgColor, context: cg)
        }
        // Title and fix, 24 + 18 high together, centred on the banner.
        let textX = iconBox.maxX + 16, textWidth = banner.maxX - 20 - textX
        let title = TitleFitter.singleLine(warning.title, width: textWidth, sizes: [18, 17, 16, 15, 14], weight: .semibold)
        let fix = TitleFitter.singleLine(warning.fix, width: textWidth, sizes: [14, 13, 12, 11])
        let top = banner.midY + 21                                   // top of the 42-pixel block
        let titleFont = NSFont.systemFont(ofSize: title.size, weight: .semibold), fixFont = NSFont.systemFont(ofSize: fix.size)
        func line(_ text: String, font: NSFont, colour: NSColor, lineTop: CGFloat, lineHeight: CGFloat) {
            let y = lineTop - lineHeight / 2 - (font.ascender + font.descender) / 2   // centre the glyphs in the line
            text.draw(at: NSPoint(x: textX, y: y + font.descender), withAttributes: [.font: font, .foregroundColor: colour])
        }
        line(title.text, font: titleFont, colour: warningColour, lineTop: top, lineHeight: 24)
        line(fix.text, font: fixFont, colour: warningLabel, lineTop: top - 24, lineHeight: 18)
    }

    /// The note on any other screen (blocks, Music, a recipe's screen): a strip along the bottom, over the lower keys, for
    /// `noteBannerSeconds`.
    private static func noteBanner(_ text: String, height: CGFloat) {
        let r = flipped(CGRect(x: 6, y: height - 44, width: CGFloat(ScreenLayout.width) - 12, height: 38), height)
        NSColor(calibratedWhite: 0.12, alpha: 0.96).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        orange.setStroke()
        let outline = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
        outline.lineWidth = 2
        outline.stroke()
        let line = TitleFitter.singleLine(text, width: r.width - 28, sizes: [18, 17, 16, 15, 14, 13, 12], weight: .semibold)
        let font = NSFont.systemFont(ofSize: line.size, weight: .semibold)
        let width = (line.text as NSString).size(withAttributes: [.font: font]).width
        line.text.draw(at: NSPoint(x: r.midX - width / 2, y: r.midY - (font.ascender - font.descender) / 2),
                       withAttributes: [.font: font, .foregroundColor: NSColor.white])
    }

    /// The rectangle a block covers: its keys' cells joined.
    static func rect(of block: Block) -> CGRect {
        block.keys.compactMap(ScreenLayout.cell(forKey:)).reduce(CGRect.null) { $0.union($1) }
    }

    /// One block, by its kind. A kind this version doesn't know draws nothing.
    private static func draw(_ block: Block, state: ScreenState, height: CGFloat) {
        if let recipe = state.unavailableRecipe(of: block) {
            // Its recipe is switched off: each key says so and does nothing.
            for key in block.keys {
                tile(ScreenLayout.cell(forKey: key)!, label: tr("device.tile.recipeOff", "{recipe} off", ["recipe": recipe]), glyph: "⊘", active: false,
                     pressed: state.pressed.contains(key), height: height)
            }
            return
        }
        switch block.kind {
        case Block.actionKind:
            guard let key = block.keys.first else { return }
            if case .command(let id) = block.action(for: key), let face = state.recipeKeys[id] {
                recipeKey(face, rect: ScreenLayout.cell(forKey: key)!, label: block.labels[key], pressed: state.pressed.contains(key),
                          grey: state.greyCommands.contains(id), height: height)
                return
            }
            let face = face(of: block.action(for: key), state: state)
            tile(ScreenLayout.cell(forKey: key)!, label: block.labels[key] ?? face.label, glyph: face.glyph, active: face.active,
                 pressed: state.pressed.contains(key), height: height)
        case "claude.chats":
            for (index, key) in block.keys.enumerated() {
                sessionTile(ScreenLayout.cell(forKey: key)!, tile: index < state.sessions.count ? state.sessions[index] : nil,
                            pressed: state.pressed.contains(key), blink: state.blink, height: height)
            }
        case "claude.voice":
            guard let key = block.keys.first else { return }
            tile(ScreenLayout.cell(forKey: key)!, label: state.recording ? tr("device.tile.stopVoice", "Stop voice") : tr("device.tile.voice", "Voice"), glyph: state.recording ? "■" : "◉",
                 active: true, pressed: state.pressed.contains(key), height: height, alert: state.recording)
        case "claude.usageAndStatus": compactUsageStatus(rect(of: block), state: state, height: height)
        case "claude.usage": usageTile(rect(of: block), percent: state.usagePercent, state: state, height: height)
        case "claude.status": statusTile(rect(of: block), state: state, height: height)
        case "music.nowPlaying": nowPlaying(rect(of: block), state: state, height: height)
        case Block.builtKind:
            guard let built = block.built else { return }
            let pressed = block.keys.contains(where: state.pressed.contains)
            BlockArtist.draw(built, in: flipped(rect(of: block), height), pressed: pressed,
                             active: built.isActive(frontApp: state.frontApp, musicPlaying: state.media.availability == .playing),
                             pulse: pulses(block, in: state.screenLayout) ? state.pulse : 1)
            // A command its app says can't start now: the same grey veil as a recipe's key.
            if case .command(let id) = built.action, state.greyCommands.contains(id), !pressed { veil(rect(of: block), height: height) }
        case let kind where state.liveBlocks[kind] != nil:
            liveBlock(rect(of: block), label: state.liveBlocks[kind]!, show: state.liveValues[kind],
                      pressed: block.keys.contains(where: state.pressed.contains), height: height)
        default:
            // A recipe's block of commands: one tile per key, each its command's key.
            guard let keys = state.recipeBlocks[block.kind], let commands = block.commands(from: keys) else { return }
            for (key, id) in commands {
                guard let face = state.recipeKeys[id] else { continue }
                recipeKey(face, rect: ScreenLayout.cell(forKey: key)!, label: nil, pressed: state.pressed.contains(key),
                          grey: state.greyCommands.contains(id), height: height)
            }
        }
    }

    /// One key of a recipe's command (its own tile, or one key of a recipe's block): drawn as a built block.
    private static func recipeKey(_ key: RecipeKey, rect: CGRect, label: String?, pressed: Bool, grey: Bool, height: CGFloat) {
        var face = key.face
        if let label { face.label = label }
        BlockArtist.draw(face, in: flipped(rect, height), pressed: pressed, active: false, hint: key.hint)
        guard grey, !pressed else { return }
        veil(rect, height: height)
    }

    /// The screen's own background over a key that can't act now: every colour, icon and text fades alike, and stays
    /// readable.
    private static func veil(_ rect: CGRect, height: CGFloat) {
        NSColor(calibratedWhite: 0.05, alpha: 0.65).setFill()
        flipped(rect, height).fill(using: .sourceOver)
    }

    /// True for a built block whose tile pulses and that is among the first `LayoutValidator.maxPulsing` such blocks of the
    /// screen (a screen of the settings may hold more: those stay steady and bright).
    static func pulses(_ block: Block, in layout: Layout) -> Bool {
        guard block.built?.pulse == true else { return false }
        return LayoutValidator.pulsingBlocks(layout.blocks).contains(block)
    }

    /// What a one-key action tile shows: the command's label and glyph, and whether it can act now.
    static func face(of action: Action, state: ScreenState) -> (label: String, glyph: String, active: Bool) {
        let media = state.media, available = media.availability != .notRunning
        // A stored action a layout from outside could not hold does nothing when pressed: it looks unavailable.
        if action != .builtIn, action != .nothing, !LayoutValidator.isRunnable(action) { return (tr("device.tile.unavailable", "Unavailable"), "⊘", false) }
        switch action {
        case .command(let id) where id.hasPrefix("music."):
            switch id {
            case "music.previous": return (tr("device.tile.previous", "Previous"), "⏮", available)
            case "music.playpause": return (media.isPlaying ? tr("device.tile.pause", "Pause") : tr("device.tile.play", "Play"), media.isPlaying ? "❚❚" : "▶", true)
            case "music.next": return (tr("device.tile.next", "Next"), "⏭", available)
            case "music.volumedown": return (tr("device.tile.volumeDown", "Vol −"), "−", available)
            case "music.volumeup": return (tr("device.tile.volumeUp", "Vol +"), "+", available)
            case "music.open": return (tr("device.tile.music", "Music"), "♫", true)
            default: return (id, "•", false)
            }
        case .command(let id):
            guard let command = ClaudeCommands.command(withID: id) else { return (id, "•", false) }
            return (state.providerLabels[id] ?? command.label, command.glyph, state.claudeInFront)
        case .keystroke(let keys, _): return (keys, "⌘", true)
        case .media(let key): return (key.label, "♫", true)
        case .open(let thing): return (thing, "↗", true)
        case .showLayer(let id): return (id, "▦", true)
        case .system(let action): return (systemLabel(action), "⏻", true)
        case .builtIn, .nothing: return ("", "", false)
        }
    }

    /// A system action's short name for a key: the settings' name ("Hand back to 3DxWare") is wider than a key.
    private static func systemLabel(_ action: SystemAction) -> String {
        switch action {
        case .lockMac: tr("device.tile.lockMac", "Lock Mac")
        case .sleepDisplay: tr("device.tile.sleepDisplay", "Sleep display")
        case .handBack: tr("device.tile.handBack", "Hand back")
        }
    }

    /// A key's label in the size it is drawn: one line of the key's width, smaller when it is long, then cut with "…".
    static func tileLabel(_ label: String, width: CGFloat = 100) -> (text: String, size: CGFloat) {
        TitleFitter.singleLine(label, width: width - 2, sizes: [15, 14, 13, 12, 11], weight: .semibold)
    }

    private static func tile(_ rect: CGRect, label: String, glyph: String, active: Bool, pressed: Bool, height: CGFloat, alert: Bool = false) {
        let r = flipped(rect, height)
        let fill = alert ? red : (pressed ? orange : NSColor(calibratedWhite: active ? 0.20 : 0.11, alpha: 1))
        fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let tint = (pressed || alert) ? NSColor.white : (active ? orange : NSColor(calibratedWhite: 0.4, alpha: 1))
        center(glyph, in: NSRect(x: r.minX, y: r.midY - 4, width: r.width, height: r.height / 2 + 4),
               font: .boldSystemFont(ofSize: 30), color: tint)
        let line = tileLabel(label, width: r.width)
        center(line.text, in: NSRect(x: r.minX, y: r.minY + 2, width: r.width, height: 22),
               font: .systemFont(ofSize: line.size, weight: .semibold), color: (pressed || alert) ? .white : NSColor(calibratedWhite: 0.85, alpha: 1))
    }

    /// "Claude Max usage"; "Claude Ultra weekly" when the number is the weekly limit.
    static func usageCaption(_ state: ScreenState) -> String {
        if state.usageWindow == .weekly { return state.planName.map { tr("device.usage.captionWeekly", "Claude {plan} weekly", ["plan": $0]) } ?? tr("device.usage.captionWeeklyNoPlan", "Claude weekly usage") }
        return state.planName.map { tr("device.usage.caption", "Claude {plan} usage", ["plan": $0]) } ?? tr("device.usage.captionNoPlan", "Claude usage")
    }

    private static func usageTile(_ rect: CGRect, percent: Int?, state: ScreenState, height: CGFloat) {
        let r = flipped(rect, height)
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let value = percent.map { min(max($0, 0), 100) }
        let accent = (value ?? 0) >= 90 ? red : orange
        let text = value.map { "\($0)%" } ?? "--"
        text.draw(at: NSPoint(x: r.minX + 12, y: r.minY + 22),
                  withAttributes: [.font: NSFont.boldSystemFont(ofSize: 34), .foregroundColor: NSColor.white])
        let caption = TitleFitter.singleLine(usageCaption(state), width: r.width - 128, sizes: [14, 13, 12, 11])
        caption.text.draw(at: NSPoint(x: r.minX + 120, y: r.minY + 36),
                            withAttributes: [.font: NSFont.systemFont(ofSize: caption.size), .foregroundColor: NSColor(calibratedWhite: 0.7, alpha: 1)])
        let bar = NSRect(x: r.minX + 12, y: r.minY + 10, width: r.width - 24, height: 10)
        NSColor(calibratedWhite: 0.30, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 5, yRadius: 5).fill()
        if let value, value > 0 {
            var filled = bar
            filled.size.width = max(bar.height, bar.width * CGFloat(value) / 100)
            accent.setFill()
            NSBezierPath(roundedRect: filled, xRadius: 5, yRadius: 5).fill()
        }
    }

    private static func statusTile(_ rect: CGRect, state: ScreenState, height: CGFloat) {
        let r = flipped(rect, height)
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let title: String
        if let locked = state.lockedAppName { title = tr("device.status.locked", "Locked: {app}", ["app": locked]) }
        else { title = state.claudeInFront ? tr("device.status.claudeInFront", "Claude is in front") : tr("device.status.claudeNotInFront", "Claude is not in front") }
        let titleLine = TitleFitter.singleLine(title, width: r.width - 24, sizes: [17, 16, 15, 14, 13, 12], weight: .bold)
        titleLine.text.draw(at: NSPoint(x: r.minX + 12, y: r.maxY - 30),
                            withAttributes: [.font: NSFont.systemFont(ofSize: titleLine.size, weight: .bold),
                                             .foregroundColor: (state.claudeInFront || state.lockedAppName != nil) ? orange : NSColor(calibratedWhite: 0.7, alpha: 1)])
        let note = !state.note.isEmpty ? state.note : (state.lockedAppName != nil ? tr("device.status.pressLockAgain", "Press LOCK again to release") : tr("device.status.ownModeTilt", "Own mode · tilt scrolls"))
        let noteLine = TitleFitter.singleLine(note, width: r.width - 24, sizes: [14, 13, 12, 11])
        noteLine.text.draw(at: NSPoint(x: r.minX + 12, y: r.minY + 12),
                           withAttributes: [.font: NSFont.systemFont(ofSize: noteLine.size), .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1)])
    }

    // MARK: Live blocks (the motion stream's `show`)

    /// A block its app fills: the title (else the block's label), the value with its unit, the line, and the level as a bar.
    /// Without a message, after the app left: the label and "–". Every text is plain text, made to fit and never parsed.
    /// Version 2 of the stream adds a tone, which colours the bar, the title and the icon (and nothing else) from a fixed
    /// palette, and an installed icon drawn small before the title (one that is not installed draws nothing). A block one
    /// key wide that shows a value and no line draws the value large, to be read at arm's length.
    private static func liveBlock(_ rect: CGRect, label: String, show: StreamShow?, pressed: Bool, height: CGFloat) {
        let r = flipped(rect, height)
        NSColor(calibratedWhite: pressed ? 0.24 : 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let left = r.minX + 10, width = r.width - 20
        let toneColour = (show?.tone ?? .neutral).colour.map { NSColor(deviceRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
        func draw(_ text: String, sizes: [CGFloat], weight: NSFont.Weight, colour: NSColor, top: CGFloat, indent: CGFloat = 0) {
            let fitted = TitleFitter.singleLine(text, width: width - indent, sizes: sizes, weight: weight)
            fitted.text.draw(at: NSPoint(x: left + indent, y: r.maxY - top - fitted.size * 1.2),
                             withAttributes: [.font: NSFont.systemFont(ofSize: fitted.size, weight: weight), .foregroundColor: colour])
        }
        let content = LiveBlockText(label: label, show: show)
        let titleColour = toneColour ?? NSColor(calibratedWhite: 0.7, alpha: 1)
        var indent: CGFloat = 0
        if let name = show?.icon, let icon = IconLibrary.current.icon(named: name), let cg = NSGraphicsContext.current?.cgContext {
            let side = liveIconSide
            // A set's icon whose picture waits draws nothing in this redraw; the frame is drawn again soon.
            _ = IconArtist.draw(icon, in: CGRect(x: left, y: r.maxY - 5 - side, width: side, height: side), weight: .bold,
                                colour: titleColour.cgColor, context: cg)
            indent = side + 4
        }
        draw(content.title, sizes: [13, 12, 11], weight: .semibold, colour: titleColour, top: 4, indent: indent)
        if let main = content.main {
            let large = rect.width <= BlockArtist.keyWidth && show?.value != nil && content.line == nil
            draw(main, sizes: large ? liveLargeSizes : [22, 20, 18, 16, 14, 12], weight: .bold, colour: NSColor(calibratedWhite: 1, alpha: 1), top: large ? 20 : 19)
        }
        if let line = content.line { draw(line, sizes: [12, 11], weight: .regular, colour: NSColor(calibratedWhite: 0.65, alpha: 1), top: 44) }
        guard let level = show?.level else { return }
        let bar = NSRect(x: left, y: r.minY + 4, width: width, height: 5)
        NSColor(calibratedWhite: 0.30, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        guard level > 0 else { return }
        var filled = bar
        filled.size.width = max(bar.height, bar.width * CGFloat(min(level, 1)))
        (toneColour ?? orange).setFill()
        NSBezierPath(roundedRect: filled, xRadius: 2.5, yRadius: 2.5).fill()
    }

    /// The side of a live block's icon, in device pixels.
    static let liveIconSide: CGFloat = 13
    /// The sizes a one-key live block's value is tried in (about the usage tile's number).
    static let liveLargeSizes: [CGFloat] = [30, 28, 26, 24, 22, 20, 18, 16, 14, 12]

    // MARK: media screen (V2)

    private static func mediaTime(_ seconds: Int) -> String { String(format: "%d:%02d", max(seconds, 0) / 60, max(seconds, 0) % 60) }

    /// Now playing: cover, title, artist, album, progress and volume.
    private static func nowPlaying(_ panel: CGRect, state: ScreenState, height: CGFloat) {
        if panel.height < 100 { nowPlayingRow(panel, state: state, height: height); return }
        let media = state.media
        let p = flipped(panel, height)
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        let shape = NSBezierPath(roundedRect: p, xRadius: 10, yRadius: 10)
        shape.fill()
        if state.chatsNeedingYou > 0 {                      // the chat tiles are hidden here: a blue frame says a chat needs you
            attentionBlue.setStroke()
            let border = NSBezierPath(roundedRect: p.insetBy(dx: 1.5, dy: 1.5), xRadius: 9, yRadius: 9)
            border.lineWidth = 3
            border.stroke()
        }
        // Cover
        let art = NSRect(x: p.minX + 10, y: p.minY + 10, width: p.height - 20, height: p.height - 20)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: art, xRadius: 8, yRadius: 8).addClip()
        if let data = media.artwork, let image = NSImage(data: data) {
            image.draw(in: art, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            NSColor(calibratedWhite: 0.24, alpha: 1).setFill(); art.fill()
            center("♫", in: art, font: .systemFont(ofSize: 56, weight: .regular), color: NSColor(calibratedWhite: 0.45, alpha: 1))
        }
        NSGraphicsContext.restoreGraphicsState()

        let textX = art.maxX + 12, textWidth = p.maxX - 10 - textX
        func left(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, top: CGFloat) {
            text.draw(at: NSPoint(x: textX, y: p.maxY - top - size * 1.2),
                      withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
        }
        switch media.availability {
        case .notRunning, .stopped:
            let title = TitleFitter.singleLine(media.availability == .notRunning ? tr("device.music.notRunning", "Music is not running")
                : tr("device.music.nothingPlaying", "Nothing playing"), width: textWidth, sizes: [16, 15, 14, 13, 12, 11], weight: .semibold)
            left(title.text, size: title.size, weight: .semibold, color: NSColor(calibratedWhite: 0.9, alpha: 1), top: 40)
            let hint = TitleFitter.singleLine(tr("device.music.pressPlay", "Press Play to start"), width: textWidth)
            left(hint.text, size: hint.size, weight: .regular, color: NSColor(calibratedWhite: 0.55, alpha: 1), top: 66)
        case .paused, .playing:
            let fitted = TitleFitter.fit(media.title, width: textWidth, height: 46)
            var top: CGFloat = 12
            for line in fitted.lines {
                left(line, size: fitted.fontSize, weight: .bold, color: .white, top: top); top += fitted.lineHeight
            }
            let artist = TitleFitter.singleLine(media.artist, width: textWidth, sizes: [14, 13, 12])
            left(artist.text, size: artist.size, weight: .regular, color: orange, top: 62)
            let album = TitleFitter.singleLine(media.album, width: textWidth, sizes: [12, 11, 10])
            left(album.text, size: album.size, weight: .regular, color: NSColor(calibratedWhite: 0.55, alpha: 1), top: 82)
            let bar = NSRect(x: textX, y: p.minY + 26, width: textWidth, height: 6)
            NSColor(calibratedWhite: 0.30, alpha: 1).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
            if media.duration > 0 {
                var filled = bar
                filled.size.width = max(bar.height, bar.width * CGFloat(min(media.position, media.duration)) / CGFloat(media.duration))
                orange.setFill()
                NSBezierPath(roundedRect: filled, xRadius: 3, yRadius: 3).fill()
            }
            let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                                       .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1)]
            mediaTime(media.position).draw(at: NSPoint(x: textX, y: p.minY + 8), withAttributes: small)
            let total = (media.duration > 0 ? mediaTime(media.duration) : "--:--") as NSString
            total.draw(at: NSPoint(x: bar.maxX - total.size(withAttributes: small).width, y: p.minY + 8), withAttributes: small)
            if let volume = media.volume {
                let text = tr("device.music.volume", "Vol {volume}%", ["volume": String(volume)]) as NSString
                text.draw(at: NSPoint(x: bar.midX - text.size(withAttributes: small).width / 2, y: p.minY + 8), withAttributes: small)
            }
        }
    }

    /// Now playing in one row of keys (1, 2 or 3): the cover, and with room for it the title, the artist and the progress.
    private static func nowPlayingRow(_ panel: CGRect, state: ScreenState, height: CGFloat) {
        let media = state.media
        let p = flipped(panel, height)
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: p, xRadius: 8, yRadius: 8).fill()
        let side = p.height - 12
        let art = NSRect(x: p.minX + 6, y: p.minY + 6, width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: art, xRadius: 4, yRadius: 4).addClip()           // concentric: 8 outside, 6 apart
        if let data = media.artwork, let image = NSImage(data: data) {
            image.draw(in: art, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            NSColor(calibratedWhite: 0.24, alpha: 1).setFill(); art.fill()
            center("♫", in: art, font: .systemFont(ofSize: 26, weight: .regular), color: NSColor(calibratedWhite: 0.45, alpha: 1))
        }
        NSGraphicsContext.restoreGraphicsState()
        let textX = art.maxX + 8, textWidth = p.maxX - 8 - textX
        guard textWidth >= 40 else { return }
        let title: String, detail: String
        switch media.availability {
        case .notRunning: (title, detail) = (tr("device.music.notRunning", "Music is not running"), "")
        case .stopped: (title, detail) = (tr("device.music.nothingPlaying", "Nothing playing"), "")
        case .paused, .playing: (title, detail) = (media.title, media.artist)
        }
        let titleLine = TitleFitter.singleLine(title, width: textWidth, sizes: [15, 14, 13, 12], weight: .bold)
        titleLine.text.draw(at: NSPoint(x: textX, y: p.maxY - 8 - titleLine.size * 1.2),
                            withAttributes: [.font: NSFont.systemFont(ofSize: titleLine.size, weight: .bold), .foregroundColor: NSColor.white])
        let detailLine = TitleFitter.singleLine(detail, width: textWidth, sizes: [12, 11])
        detailLine.text.draw(at: NSPoint(x: textX, y: p.maxY - 26 - detailLine.size * 1.2),
                             withAttributes: [.font: NSFont.systemFont(ofSize: detailLine.size), .foregroundColor: orange])
        guard media.duration > 0 else { return }
        let bar = NSRect(x: textX, y: p.minY + 10, width: textWidth, height: 4)
        NSColor(calibratedWhite: 0.30, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
        var filled = bar
        filled.size.width = max(bar.height, bar.width * CGFloat(min(media.position, media.duration)) / CGFloat(media.duration))
        orange.setFill()
        NSBezierPath(roundedRect: filled, xRadius: 2, yRadius: 2).fill()
    }

    /// A session tile: up to three lines of title, a marker at the top (orange dot = working, red = waits for you).
    private static func sessionTile(_ rect: CGRect, tile: SessionTile?, pressed: Bool, blink: Bool, height: CGFloat) {
        let r = flipped(rect, height)
        // Only the open chat is orange. A chat that waits for you has a solid blue border (like the LED ring) until you
        // open it or answer it, and its fill pulses softly blue. A press lights the tile up briefly.
        let fill: NSColor
        if tile == nil { fill = NSColor(calibratedWhite: 0.08, alpha: 1) }
        else if tile!.current { fill = orange }
        else if tile!.needsYou && blink { fill = NSColor(calibratedRed: 0.10, green: 0.20, blue: 0.40, alpha: 1) }
        else { fill = NSColor(calibratedWhite: pressed ? 0.38 : 0.17, alpha: 1) }
        fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        guard let tile else { return }
        if tile.needsYou {
            attentionBlue.setStroke()
            let border = NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: 7, yRadius: 7)
            border.lineWidth = 3
            border.stroke()
        }
        let onColour = tile.current
        let textColor: NSColor = (pressed || onColour) ? .white : NSColor(calibratedWhite: 0.92, alpha: 1)
        // Room for the title: under the marker row at the top, 5 px from the sides.
        let area = NSRect(x: r.minX + 5, y: r.minY + 4, width: r.width - 10, height: r.height - 26)
        let fitted = TitleFitter.fit(tile.title, width: area.width, height: area.height)
        let total = CGFloat(fitted.lines.count) * fitted.lineHeight
        var top = area.maxY - (area.height - total) / 2
        for line in fitted.lines {
            top -= fitted.lineHeight
            center(line, in: NSRect(x: area.minX, y: top, width: area.width, height: fitted.lineHeight),
                   font: .systemFont(ofSize: fitted.fontSize, weight: .semibold), color: textColor)
        }
        let marker: (String, NSColor)? = tile.needsYou ? (tr("device.chat.needsYou", "needs you"), attentionBlue) : (tile.working ? (tr("device.chat.working", "working"), orange) : nil)
        if let (text, color) = marker {
            let dot = NSRect(x: r.minX + 10, y: r.maxY - 18, width: 9, height: 9)
            (onColour ? NSColor.white : color).setFill()
            NSBezierPath(ovalIn: dot).fill()
            let line = TitleFitter.singleLine(text, width: r.maxX - 5 - (dot.maxX + 5), sizes: [12, 11, 10, 9])
            line.text.draw(at: NSPoint(x: dot.maxX + 5, y: r.maxY - 21),
                           withAttributes: [.font: NSFont.systemFont(ofSize: line.size), .foregroundColor: onColour ? NSColor.white : color])
        }
    }

    /// Keys 10–11 while the chats take over the left block: usage on top, status line under it.
    private static func compactUsageStatus(_ rect: CGRect, state: ScreenState, height: CGFloat) {
        let r = flipped(rect, height)
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        let value = state.usagePercent.map { min(max($0, 0), 100) }
        let accent = (value ?? 0) >= 90 ? red : orange
        (value.map { "\($0)%" } ?? "--").draw(
            at: NSPoint(x: r.minX + 12, y: r.maxY - 42),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: NSColor.white])
        let status: String
        if let locked = state.lockedAppName { status = tr("device.status.locked", "Locked: {app}", ["app": locked]) }
        else { status = state.claudeInFront ? tr("device.usage.claudeInFront", "Claude in front") : tr("device.usage.claudeNotInFront", "Claude not in front") }
        let note = !state.note.isEmpty ? state.note
            : state.usageWindow == .weekly ? (state.planName.map { tr("device.usage.planWeekly", "{plan} plan · weekly", ["plan": $0]) } ?? tr("device.usage.weeklyNoPlan", "weekly usage"))
            : (state.planName.map { tr("device.usage.planUsage", "{plan} plan · usage", ["plan": $0]) } ?? tr("device.usage.usageOwnMode", "usage · own mode"))
        // The text column right of the percentage; it never leaves the tile (the Send key is next to it).
        let textX = r.minX + 88, textWidth = r.maxX - 8 - textX
        let statusLine = TitleFitter.singleLine(status, width: textWidth, weight: .semibold)
        statusLine.text.draw(at: NSPoint(x: textX, y: r.maxY - 30),
                             withAttributes: [.font: NSFont.systemFont(ofSize: statusLine.size, weight: .semibold), .foregroundColor: accent])
        let noteLine = TitleFitter.singleLine(note, width: textWidth)
        noteLine.text.draw(at: NSPoint(x: textX, y: r.maxY - 48),
                           withAttributes: [.font: NSFont.systemFont(ofSize: noteLine.size), .foregroundColor: NSColor(calibratedWhite: 0.65, alpha: 1)])
        let bar = NSRect(x: r.minX + 12, y: r.minY + 8, width: r.width - 24, height: 8)
        NSColor(calibratedWhite: 0.30, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
        if let value, value > 0 {
            var filled = bar
            filled.size.width = max(bar.height, bar.width * CGFloat(value) / 100)
            accent.setFill()
            NSBezierPath(roundedRect: filled, xRadius: 4, yRadius: 4).fill()
        }
    }

    private static func center(_ text: String, in rect: NSRect, font: NSFont, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
    }
}
