import AppKit
import OpenOrbitalCore

/// Draws a line icon (Lucide's 24 grid, and an icon set's) with Core Graphics: round caps and joins, the block's line weight and colour.
public enum IconArtist {
    nonisolated(unsafe) private static var cache: [String: CGPath] = [:]
    private static let lock = NSLock()

    /// The parsed path of one SVG path string (cached: an icon is drawn every frame).
    static func parsed(_ data: String) -> CGPath? {
        lock.lock(); defer { lock.unlock() }
        if let path = cache[data] { return path }
        guard let path = SVGPath.path(data) else { return nil }
        if cache.count > 4000 { cache.removeAll() }
        cache[data] = path
        return path
    }

    /// Draws `icon` into `rect` (a square, in the context's own coordinates with y up, as AppKit's bitmap contexts are).
    /// Clipped to `rect`: an icon of a set may hold numbers up to ±96 on its 24 grid, and must never draw over the next
    /// tile. Returns false when nothing was drawn because the icon's picture is not made yet (the caller draws its
    /// fallback).
    ///
    /// An icon of a set (`IconLibrary` gave it a `pictureKey`) is drawn once into a picture of the box's pixel size and
    /// then copied, so no set can make every frame expensive. While a redraw of the device screen runs (`budget` is set),
    /// it makes at most the budget's count of new pictures; the rest wait for the next redraw. `pool` keeps the settings'
    /// pictures apart from the device screen's, so nothing the settings draw can push out what the screen needs. The
    /// built-in icons are drawn directly, as before.
    @discardableResult
    public static func draw(_ icon: LineIcon, in rect: CGRect, weight: LineWeight, colour: CGColor, context: CGContext,
                            pool: PicturePool = .device) -> Bool {
        guard icon.pictureKey != nil else {
            strokeAndFill(icon, in: rect, weight: weight, colour: colour, context: context)
            return true
        }
        switch picture(icon, in: rect, weight: weight, colour: colour, context: context, pool: pool) {
        case .ready(let picture):
            context.saveGState()
            context.clip(to: rect)
            context.draw(picture, in: rect)
            context.restoreGState()
            return true
        case .waiting:
            return false
        case .failed:
            if budget != nil { return false }                 // never stroke a set's icon on the device screen's frame
            strokeAndFill(icon, in: rect, weight: weight, colour: colour, context: context)
            return true
        }
    }

    /// Makes the icon's picture in another colour (the pressed look) in this redraw, after every icon drawn, if the budget
    /// has room left; else in a later redraw. Nothing outside a redraw of the device screen.
    public static func prepare(_ icon: LineIcon, in rect: CGRect, weight: LineWeight, colour: CGColor, context: CGContext,
                               pool: PicturePool = .device) {
        guard icon.pictureKey != nil, let budget, let made = maker(icon, in: rect, weight: weight, colour: colour, context: context, pool: pool)
        else { return }
        guard !isKept(made.key, pool: pool), budget.asked.insert(made.key).inserted else { return }
        budget.later { if !isKept(made.key, pool: pool) { _ = make(icon, made, pool: pool) } }
    }

    /// Where a picture is kept: the device screen's pictures, or the settings'.
    public enum PicturePool: Hashable, Sendable { case device, settings }

    /// How many new pictures one redraw of the device screen may make (each takes up to a few milliseconds; a frame takes
    /// 50). The renderer sets it for the length of one redraw.
    public static let picturesPerFrame = 3

    /// One redraw's allowance of new pictures. Not shared between threads: one redraw runs on one thread.
    public final class PictureBudget: @unchecked Sendable {
        public let limit: Int
        /// New pictures made in this redraw.
        public private(set) var made = 0
        /// A picture had to wait: the screen is not complete and wants another redraw.
        public private(set) var incomplete = false
        private var pending: [() -> Void] = []
        /// Pictures asked for in advance in this redraw (each once).
        var asked: Set<PictureKey> = []

        public init(limit: Int = IconArtist.picturesPerFrame) { self.limit = limit }

        /// True, counted, when one more picture may be made now.
        func take() -> Bool {
            guard made < limit else { incomplete = true; return false }
            made += 1
            return true
        }

        func later(_ work: @escaping () -> Void) { pending.append(work) }

        /// Runs the pictures asked for in advance while the budget lasts (call after drawing everything).
        public func finish() {
            while !pending.isEmpty {
                guard take() else { return }
                pending.removeFirst()()
            }
        }
    }

    /// The budget of the redraw in progress on this task (nil: no limit, as in the settings).
    @TaskLocal public static var budget: PictureBudget?

    /// What a picture of a set's icon is kept under: the icon's key (a hash of its set's id, its name and what it draws),
    /// its size in pixels, its weight and its colour.
    struct PictureKey: Hashable {
        var icon: Int
        var width: Int, height: Int
        var weight: LineWeight
        var colour: [CGFloat]
    }

    /// The kept pictures: at most `maxPictures`, at most `maxPictureBytes` of pixels; the least recently used go first.
    struct PictureCache {
        var entries: [PictureKey: (image: CGImage, bytes: Int, used: UInt64)] = [:]
        var bytes = 0
        var clock: UInt64 = 0

        mutating func get(_ key: PictureKey) -> CGImage? {
            guard let entry = entries[key] else { return nil }
            clock += 1
            entries[key]?.used = clock
            return entry.image
        }

        mutating func put(_ key: PictureKey, _ image: CGImage, bytes size: Int, maxCount: Int, maxBytes: Int) {
            if let old = entries.removeValue(forKey: key) { bytes -= old.bytes }
            while !entries.isEmpty, entries.count >= maxCount || bytes + size > maxBytes {
                guard let oldest = entries.min(by: { $0.value.used < $1.value.used }) else { break }
                entries.removeValue(forKey: oldest.key)
                bytes -= oldest.value.bytes
            }
            clock += 1
            entries[key] = (image, size, clock)
            bytes += size
        }
    }

    nonisolated(unsafe) private static var pictures: [PicturePool: PictureCache] = [:]
    static let maxPictures = 512
    static let maxPictureBytes = 8 * 1024 * 1024
    /// Pictures made, in all (tests count them).
    nonisolated(unsafe) private static var madeCount = 0

    /// How many pictures of set icons are kept, and their pixels' bytes (tests).
    static func pictureCount(_ pool: PicturePool = .device) -> Int { lock.lock(); defer { lock.unlock() }; return pictures[pool]?.entries.count ?? 0 }
    static func pictureBytes(_ pool: PicturePool = .device) -> Int { lock.lock(); defer { lock.unlock() }; return pictures[pool]?.bytes ?? 0 }
    static func hasPicture(_ key: PictureKey, pool: PicturePool = .device) -> Bool { isKept(key, pool: pool) }
    static var picturesMade: Int { lock.lock(); defer { lock.unlock() }; return madeCount }
    static func forgetPictures() { lock.lock(); pictures = [:]; lock.unlock() }

    private static func isKept(_ key: PictureKey, pool: PicturePool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pictures[pool]?.entries[key] != nil
    }

    enum Picture { case ready(CGImage), waiting, failed }

    /// A picture to make: its key, its pixel size and its colour in sRGB.
    struct Maker { var key: PictureKey; var width: Int; var height: Int; var colour: CGColor }

    static func maker(_ icon: LineIcon, in rect: CGRect, weight: LineWeight, colour: CGColor, context: CGContext,
                      pool: PicturePool) -> Maker? {
        let pixels = context.convertToDeviceSpace(rect).standardized.size
        guard pixels.width.isFinite, pixels.height.isFinite, let iconKey = icon.pictureKey else { return nil }
        let width = Int(pixels.width.rounded(.up)), height = Int(pixels.height.rounded(.up))
        guard width > 0, height > 0, width <= 512, height <= 512,
              let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = colour.converted(to: rgb, intent: .defaultIntent, options: nil),
              let components = converted.components else { return nil }
        return Maker(key: PictureKey(icon: iconKey, width: width, height: height, weight: weight, colour: components),
                     width: width, height: height, colour: converted)
    }

    /// The icon's kept picture; else, when the budget allows, made now; else waiting.
    static func picture(_ icon: LineIcon, in rect: CGRect, weight: LineWeight, colour: CGColor, context: CGContext,
                        pool: PicturePool) -> Picture {
        guard let made = maker(icon, in: rect, weight: weight, colour: colour, context: context, pool: pool) else { return .failed }
        lock.lock()
        let kept = pictures[pool, default: PictureCache()].get(made.key)
        lock.unlock()
        if let kept { return .ready(kept) }
        if let budget, !budget.take() { return .waiting }
        return make(icon, made, pool: pool).map { .ready($0) } ?? .failed
    }

    private static func make(_ icon: LineIcon, _ made: Maker, pool: PicturePool) -> CGImage? {
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: made.width, height: made.height, bitsPerComponent: 8, bytesPerRow: made.width * 4,
                                     space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        strokeAndFill(icon, in: CGRect(x: 0, y: 0, width: made.width, height: made.height), weight: made.key.weight,
                      colour: made.colour, context: bitmap)
        guard let image = bitmap.makeImage() else { return nil }
        lock.lock()
        pictures[pool, default: PictureCache()].put(made.key, image, bytes: made.width * made.height * 4, maxCount: maxPictures,
                                                    maxBytes: maxPictureBytes)
        madeCount += 1
        lock.unlock()
        return image
    }

    /// Strokes (and fills) the icon's paths into `rect`, clipped to it.
    /// A built-in icon with its line `pixels` wide whatever the box's size (a warning's triangle: 2.5 at 32, as the design).
    public static func draw(builtIn icon: LineIcon, in rect: CGRect, linePixels: CGFloat, colour: CGColor, context: CGContext) {
        strokeAndFill(icon, in: rect, lineWidth: linePixels * 24 / max(rect.width, 1), colour: colour, context: context)
    }

    private static func strokeAndFill(_ icon: LineIcon, in rect: CGRect, weight: LineWeight, colour: CGColor, context: CGContext) {
        strokeAndFill(icon, in: rect, lineWidth: CGFloat(weight.width), colour: colour, context: context)
    }

    private static func strokeAndFill(_ icon: LineIcon, in rect: CGRect, lineWidth: CGFloat, colour: CGColor, context: CGContext) {
        context.saveGState()
        context.clip(to: rect)
        let scale = rect.width / 24
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: scale, y: -scale)                      // the SVG's y points down
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(colour)
        context.setFillColor(colour)
        for data in icon.paths {
            let filled = data.hasPrefix("F")
            guard let path = parsed(filled ? String(data.dropFirst()) : data) else { continue }
            if filled { context.addPath(path); context.fillPath() }
            context.addPath(path)
            context.strokePath()
        }
        context.restoreGState()
    }

    /// The icon as a picture of `size` points (for the settings: the picker's grid, the library), drawn by the same code.
    public static func image(_ icon: LineIcon, size: CGFloat, weight: LineWeight = .regular, colour: NSColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(icon, in: rect, weight: weight, colour: colour.usingColorSpace(.deviceRGB)?.cgColor ?? colour.cgColor, context: context,
                 pool: .settings)
            return true
        }
    }
}
