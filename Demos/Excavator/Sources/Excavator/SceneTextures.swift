import AppKit
import CoreGraphics
import Foundation
import simd

/// Noise and a seeded random generator: pure and deterministic, so every run and every picture draws the same Moon.
enum Noise {
    @inline(__always) static func hash(_ x: Int32, _ y: Int32, _ seed: UInt32) -> Float {
        var h = UInt32(bitPattern: x) &* 0x8DA6_B343 ^ UInt32(bitPattern: y) &* 0xD816_3841 ^ seed &* 0xCB1A_B31F
        h = (h ^ (h >> 13)) &* 0x5BD1_E995
        h ^= h >> 15
        return Float(h & 0xFF_FFFF) / Float(0xFF_FFFF)
    }

    @inline(__always) static func hash3(_ x: Int32, _ y: Int32, _ z: Int32, _ seed: UInt32) -> Float {
        hash(x &+ z &* 7919, y &- z &* 104_729, seed &+ UInt32(bitPattern: z) &* 0x27D4_EB2D)
    }

    /// Value noise that repeats every `period` cells (a large period for noise that does not need to tile).
    static func value(_ x: Float, _ y: Float, period p: Int32, seed: UInt32) -> Float {
        let xf = floorf(x), yf = floorf(y)
        let fx = x - xf, fy = y - yf
        var xi = Int32(xf) % p; if xi < 0 { xi += p }
        var yi = Int32(yf) % p; if yi < 0 { yi += p }
        let xj = (xi + 1) % p, yj = (yi + 1) % p
        let u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy)
        let a = hash(xi, yi, seed), b = hash(xj, yi, seed), c = hash(xi, yj, seed), d = hash(xj, yj, seed)
        let top = a + (b - a) * u, bottom = c + (d - c) * u
        return top + (bottom - top) * v
    }

    /// Fractal noise, 0…1, tiling every `period` base cells.
    static func fbm(_ x: Float, _ y: Float, period: Int32, octaves: Int, seed: UInt32, gain: Float = 0.5) -> Float {
        var sum: Float = 0, amp: Float = 0.5, norm: Float = 0, f: Float = 1, p = period
        for o in 0..<octaves {
            sum += amp * value(x * f, y * f, period: p, seed: seed &+ UInt32(o) &* 101)
            norm += amp; amp *= gain; f *= 2; p *= 2
        }
        return sum / norm
    }

    /// 3D value noise (no tiling), for rocks.
    static func value3(_ p: SIMD3<Float>, seed: UInt32) -> Float {
        let i = floor(p), f = p - i
        let u = f * f * (3 - 2 * f)
        let x = Int32(i.x), y = Int32(i.y), z = Int32(i.z)
        func h(_ a: Int32, _ b: Int32, _ c: Int32) -> Float { hash3(x + a, y + b, z + c, seed) }
        let x00 = h(0, 0, 0) + (h(1, 0, 0) - h(0, 0, 0)) * u.x, x10 = h(0, 1, 0) + (h(1, 1, 0) - h(0, 1, 0)) * u.x
        let x01 = h(0, 0, 1) + (h(1, 0, 1) - h(0, 0, 1)) * u.x, x11 = h(0, 1, 1) + (h(1, 1, 1) - h(0, 1, 1)) * u.x
        let y0 = x00 + (x10 - x00) * u.y, y1 = x01 + (x11 - x01) * u.y
        return y0 + (y1 - y0) * u.z
    }

    /// Tileable cellular noise: distance to the nearest and second nearest feature point (in cells), and the nearest
    /// cell's random value.
    static func cells(_ x: Float, _ y: Float, period p: Int32, seed: UInt32) -> (f1: Float, f2: Float, id: Float) {
        let xi = Int32(floorf(x)), yi = Int32(floorf(y))
        var f1: Float = 9, f2: Float = 9, id: Float = 0
        for dy in -1...1 {
            for dx in -1...1 {
                let cx = xi + Int32(dx), cy = yi + Int32(dy)
                var wx = cx % p; if wx < 0 { wx += p }
                var wy = cy % p; if wy < 0 { wy += p }
                let px = Float(cx) + hash(wx, wy, seed), py = Float(cy) + hash(wx, wy, seed &+ 17)
                let d = ((px - x) * (px - x) + (py - y) * (py - y)).squareRoot()
                if d < f1 { f2 = f1; f1 = d; id = hash(wx, wy, seed &+ 31) } else if d < f2 { f2 = d }
            }
        }
        return (f1, f2, id)
    }
}

/// SplitMix64: a small, fast, seeded generator.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0…1.
    mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * unit() }
}

/// A pixel buffer filled in parallel. `@unchecked Sendable`: each row is written by one worker only.
final class PixelRows: @unchecked Sendable {
    let width: Int, height: Int, channels: Int
    let data: UnsafeMutablePointer<Float>

    init(_ width: Int, _ height: Int, channels: Int) {
        self.width = width; self.height = height; self.channels = channels
        data = .allocate(capacity: width * height * channels)
        data.initialize(repeating: 0, count: width * height * channels)
    }
    deinit { data.deallocate() }

    /// Calls `f` for every pixel, rows in parallel; `f` writes the pixel's channels.
    func fill(_ f: @Sendable (Int, Int, UnsafeMutablePointer<Float>) -> Void) {
        let w = width, c = channels, base = data
        nonisolated(unsafe) let pointer = base
        DispatchQueue.concurrentPerform(iterations: height) { y in
            for x in 0..<w { f(x, y, pointer + (y * w + x) * c) }
        }
    }

    subscript(x x: Int, y y: Int, channel channel: Int) -> Float {
        let xx = (x % width + width) % width, yy = (y % height + height) % height
        return data[(yy * width + xx) * channels + channel]
    }

    /// An 8-bit RGBA image; `srgb` for colours, linear for data (normals, roughness).
    func image(srgb: Bool) -> CGImage {
        let count = width * height
        var bytes = [UInt8](repeating: 255, count: count * 4)
        for i in 0..<count {
            for ch in 0..<min(channels, 4) {
                bytes[i * 4 + ch] = UInt8(max(0, min(255, data[i * channels + ch] * 255 + 0.5)))
            }
            if channels == 1 { bytes[i * 4 + 1] = bytes[i * 4]; bytes[i * 4 + 2] = bytes[i * 4] }
        }
        let alpha = channels == 4
        // Premultiply, as Core Graphics wants it.
        if alpha {
            for i in 0..<count {
                let a = Float(bytes[i * 4 + 3]) / 255
                for ch in 0..<3 { bytes[i * 4 + ch] = UInt8(Float(bytes[i * 4 + ch]) * a + 0.5) }
            }
        }
        let space = srgb ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpaceCreateDeviceRGB()
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let info = CGBitmapInfo(rawValue: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// A tangent-space normal map from channel `channel` as a height (tiling), `strength` = height units per pixel step.
    func normalMap(channel: Int = 0, strength: Float) -> CGImage {
        let out = PixelRows(width, height, channels: 3)
        let source = self
        out.fill { x, y, p in
            let dx = (source[x: x + 1, y: y, channel: channel] - source[x: x - 1, y: y, channel: channel]) * strength
            let dy = (source[x: x, y: y + 1, channel: channel] - source[x: x, y: y - 1, channel: channel]) * strength
            let n = simd_normalize(SIMD3<Float>(-dx, dy, 1))
            p[0] = n.x * 0.5 + 0.5; p[1] = n.y * 0.5 + 0.5; p[2] = n.z * 0.5 + 0.5
        }
        return out.image(srgb: false)
    }
}

@inline(__always) func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

@inline(__always) func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

/// Linear 0…1 colour from an sRGB hex value.
func linearRGB(_ hex: UInt32) -> SIMD3<Float> {
    func lin(_ c: UInt32) -> Float {
        let s = Float(c & 0xFF) / 255
        return s <= 0.04045 ? s / 12.92 : powf((s + 0.055) / 1.055, 2.4)
    }
    return SIMD3(lin(hex >> 16), lin(hex >> 8), lin(hex))
}

/// sRGB-encoded 0…1 from linear.
@inline(__always) func encodeSRGB(_ l: Float) -> Float {
    let c = max(0, min(1, l))
    return c <= 0.003_130_8 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
}

/// Every texture of the scene, generated once per process from noise (no image files). Sizes shrink with `-graphics low`.
@MainActor
final class SceneTextures {
    static var cache: [Bool: SceneTextures] = [:]
    static func shared(low: Bool) -> SceneTextures {
        if let t = cache[low] { return t }
        let t = SceneTextures(low: low)
        cache[low] = t
        return t
    }

    /// The regolith's fine detail, tiling every `detailPeriod` metres: normal map (micro relief and pebbles) and an albedo
    /// speckle to multiply with.
    let regolithNormal: CGImage, regolithSpeckle: CGImage, regolithRoughness: CGImage
    static let detailPeriod: Float = 4.0, speckleRepeat: Float = 2.9
    static let treadBands = 8
    /// Painted parts, with dust towards the bottom (v = 1) and worn edges.
    let amberPaint: CGImage, darkPaint: CGImage, ironPaint: CGImage, steelDust: CGImage, podPaint: CGImage
    /// Crinkled foil for the lander: normal and roughness.
    let foilNormal: CGImage, foilRoughness: CGImage
    let earth: CGImage
    /// A soft round sprite (white, alpha falloff), a glow, the drop reticle, the pad's markings, the tread print.
    let puff: CGImage, glow: CGImage, reticle: CGImage, padTop: CGImage, treadPrint: CGImage, treadNormal: CGImage
    /// A vertical gradient for the engine plume (bright at the nozzle).
    let plume: CGImage
    /// A ring of dust for the lift-off and the pod's halo.
    let dustRing: CGImage, halo: CGImage
    /// Soft dark blob for contact shadows.
    let blob: CGImage
    /// The rack's steel panels (a frame and stiffening ribs), and the slots' stencilled numbers.
    let rackPanel: CGImage, slotOne: CGImage, slotTwo: CGImage
    /// The lighting environment: black above the horizon, lit regolith below.
    let environment: CGImage
    /// Seconds it took.
    let seconds: Double

    private init(low: Bool) {
        let start = Date()
        let detail = low ? 512 : 1024
        // Regolith: a height of soft fBm dunes, fine grain and pebbles (cellular), tiling.
        let height = PixelRows(detail, detail, channels: 2)
        let cellsAcross: Float = 26                 // pebbles: about 15 cm cells over 4 m
        height.fill { x, y, p in
            let u = Float(x) / Float(detail), v = Float(y) / Float(detail)
            let soft = Noise.fbm(u * 8, v * 8, period: 8, octaves: 5, seed: 11)
            let grain = Noise.fbm(u * 64, v * 64, period: 64, octaves: 3, seed: 23)
            let c = Noise.cells(u * cellsAcross, v * cellsAcross, period: Int32(cellsAcross), seed: 5)
            // A pebble in some cells: a dome where the nearest point is close.
            // Pebbles are real meshes, scattered at random: here they would repeat every tile and read as a pattern.
            let pebble: Float = 0 * c.f1
            p[0] = soft * 0.55 + grain * 0.18 + pebble * 0.55
            p[1] = pebble
        }
        regolithNormal = height.normalMap(strength: Float(detail) / 160)
        let speckle = PixelRows(low ? 256 : 512, low ? 256 : 512, channels: 1)
        let sn = speckle.width
        speckle.fill { x, y, p in
            let u = Float(x) / Float(sn), v = Float(y) / Float(sn)
            let g = Noise.fbm(u * 96, v * 96, period: 96, octaves: 2, seed: 41)
            let m = Noise.fbm(u * 6, v * 6, period: 6, octaves: 3, seed: 43)
            let c = Noise.cells(u * 40, v * 40, period: 40, seed: 47)
            let dark: Float = 0
            let light = c.id < 0.04 ? smoothstep(0.22, 0.06, c.f1) * 0.12 : 0
            p[0] = encodeSRGB(0.78 + g * 0.22 + (m - 0.5) * 0.18 - dark + light) // around 0.9: a multiply that barely darkens
        }
        regolithSpeckle = speckle.image(srgb: true)
        let rough = PixelRows(256, 256, channels: 1)
        rough.fill { x, y, p in
            p[0] = 0.86 + 0.12 * Noise.fbm(Float(x) / 32, Float(y) / 32, period: 8, octaves: 3, seed: 61)
        }
        regolithRoughness = rough.image(srgb: false)

        amberPaint = Self.paint(base: 0xF2A93B, edgeWear: 0x7A6A55, dust: 0x8C8C88, size: 256, seed: 3)
        ironPaint = Self.paint(base: 0x3C3E43, edgeWear: 0x5A5D62, dust: 0x77787A, size: 256, seed: 14)
        darkPaint = Self.paint(base: 0x2B2D31, edgeWear: 0x4A4C50, dust: 0x6E6F70, size: 256, seed: 4)
        steelDust = Self.paint(base: 0x26272A, edgeWear: 0x3A3B3E, dust: 0x77777A, size: 256, seed: 6, dustAll: 0.35)
        podPaint = Self.paint(base: 0xC4C7CC, edgeWear: 0x8A8D92, dust: 0x9C9C99, size: 256, seed: 8)

        // Foil: crumpled facets (cellular) as normals; roughness varies per facet.
        let foil = PixelRows(512, 512, channels: 2)
        foil.fill { x, y, p in
            let u = Float(x) / 512, v = Float(y) / 512
            let a = Noise.cells(u * 6, v * 4, period: 6, seed: 71)
            let b = Noise.fbm(u * 10, v * 10, period: 10, octaves: 3, seed: 73)
            p[0] = smoothstep(0, 0.6, a.f2 - a.f1) * 0.6 + a.id * 0.15 + b * 0.25
            p[1] = 0.16 + a.id * 0.14
        }
        foilNormal = foil.normalMap(strength: 2.5)
        let foilR = PixelRows(512, 512, channels: 1)
        foilR.fill { x, y, p in p[0] = foil[x: x, y: y, channel: 1] }
        foilRoughness = foilR.image(srgb: false)

        earth = Self.earthImage(low ? 512 : 1024)

        func radial(_ size: Int, _ f: @escaping @Sendable (Float) -> SIMD4<Float>) -> CGImage {
            let img = PixelRows(size, size, channels: 4)
            img.fill { x, y, p in
                let dx = (Float(x) + 0.5) / Float(size) * 2 - 1, dy = (Float(y) + 0.5) / Float(size) * 2 - 1
                let c = f((dx * dx + dy * dy).squareRoot())
                p[0] = c.x; p[1] = c.y; p[2] = c.z; p[3] = c.w
            }
            return img.image(srgb: true)
        }
        puff = radial(64) { r in SIMD4(1, 1, 1, powf(max(0, 1 - r), 1.6)) }
        glow = radial(128) { r in
            let a = powf(max(0, 1 - r), 3) * 0.9 + smoothstep(0.18, 0.0, r) * 0.6
            return SIMD4(1, 1, 1, min(1, a))
        }
        blob = radial(128) { r in SIMD4(0, 0, 0, powf(smoothstep(1, 0.15, r), 1.3)) }
        halo = radial(256) { r in
            let ring = smoothstep(0.03, 0, abs(r - 0.82)) + smoothstep(0.3, 0, abs(r - 0.82)) * 0.25
            return SIMD4(1, 1, 1, min(1, ring) * smoothstep(1, 0.96, r))
        }
        dustRing = radial(256) { r in
            let band = smoothstep(0.35, 0.78, r) * smoothstep(1.0, 0.82, r)
            return SIMD4(1, 1, 1, band)
        }
        // The reticle: a thin circle, four ticks and a centre dot.
        let ret = PixelRows(256, 256, channels: 4)
        ret.fill { x, y, p in
            let dx = (Float(x) + 0.5) / 128 - 1, dy = (Float(y) + 0.5) / 128 - 1
            let r = (dx * dx + dy * dy).squareRoot()
            var a = smoothstep(0.035, 0.012, abs(r - 0.78))
            let tick = (abs(dx) < 0.025 || abs(dy) < 0.025) && r > 0.55 && r < 0.98
            if tick { a = max(a, 1) }
            a = max(a, smoothstep(0.09, 0.05, r))
            a = max(a, smoothstep(0.03, 0.0, abs(r - 0.78)) * 0.0 + smoothstep(0.5, 0.0, abs(r - 0.78)) * 0.12)
            p[0] = 1; p[1] = 1; p[2] = 1; p[3] = a * smoothstep(1.0, 0.97, r)
        }
        reticle = ret.image(srgb: true)
        padTop = Self.padImage(low ? 512 : 1024)
        // Tread print: one track's width across each of `treadBands` bands of u, grousers every 0.19 m along v (it repeats
        // per shoe pitch). Band k is the same print faded by k / bands: the oldest marks pick a fainter band, so the trail
        // fades without vertex colours.
        let bands = Self.treadBands
        let tread = PixelRows(64 * bands, 128, channels: 4)
        tread.fill { x, y, p in
            let band = x / 64
            let u = (Float(x % 64) + 0.5) / 64, v = (Float(y) + 0.5) / 128
            let edge = smoothstep(0.0, 0.1, u) * smoothstep(1.0, 0.9, u)
            let groove = smoothstep(0.1, 0.02, abs(v - 0.5)) * 0.35
            let n = Noise.fbm(u * 8, v * 8, period: 8, octaves: 3, seed: 91)
            p[0] = groove; p[1] = 0; p[2] = 0
            p[3] = edge * (0.85 + 0.15 * groove) * (0.85 + 0.3 * n) * (1 - Float(band) / Float(bands))
        }
        treadNormal = tread.normalMap(channel: 0, strength: 3)
        let treadColor = PixelRows(64 * bands, 128, channels: 4)
        treadColor.fill { x, y, p in
            let rim = smoothstep(0.25, 0.08, min(Float(x % 64) / 64, 1 - Float(x % 64) / 64))
            let g = 0.40 - tread[x: x, y: y, channel: 0] * 0.08 + rim * 0.06
            p[0] = g; p[1] = g; p[2] = g * 0.98; p[3] = tread[x: x, y: y, channel: 3]
        }
        treadPrint = treadColor.image(srgb: true)
        let pl = PixelRows(16, 128, channels: 4)
        pl.fill { _, y, p in
            let v = (Float(y) + 0.5) / 128                       // 0 at the nozzle
            let a = powf(max(0, 1 - v), 2.2)
            p[0] = 1; p[1] = 0.92 - v * 0.25; p[2] = 0.8 - v * 0.4; p[3] = a
        }
        plume = pl.image(srgb: true)
        // Environment (equirectangular): black sky; the ground below the horizon as lit regolith, darker straight down
        // (the machine's own shade is there).
        let env = PixelRows(256, 128, channels: 3)
        env.fill { _, y, p in
            let v = (Float(y) + 0.5) / 128                       // 0 top … 1 bottom
            let below = smoothstep(0.49, 0.53, v)
            let g = below * (0.55 - 0.2 * smoothstep(0.75, 1.0, v))
            p[0] = encodeSRGB(g * 0.30); p[1] = encodeSRGB(g * 0.30); p[2] = encodeSRGB(g * 0.31)
        }
        environment = env.image(srgb: true)
        rackPanel = Self.paint(base: 0x4A4E55, edgeWear: 0x6C7078, dust: 0x7C7D7F, size: 256, seed: 12, ribs: 4)
        slotOne = Self.numeral(1)
        slotTwo = Self.numeral(2)
        seconds = Date().timeIntervalSince(start)
        if let folder = ProcessInfo.processInfo.environment["EXCAVATOR_DUMP_TEXTURES"] {   // a developer look at the textures
            for (name, image) in [("earth", earth), ("regolithNormal", regolithNormal), ("speckle", regolithSpeckle), ("pad", padTop), ("foil", foilNormal), ("amber", amberPaint)] {
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
            }
        }
    }

    /// Paint over a box face (v = 1 at the bottom): the base colour, darker worn edges, and dust rising from the bottom.
    static func paint(base: UInt32, edgeWear: UInt32, dust: UInt32, size: Int, seed: UInt32, dustAll: Float = 0, ribs: Int = 0) -> CGImage {
        let b = linearRGB(base), e = linearRGB(edgeWear), d = linearRGB(dust)
        let img = PixelRows(size, size, channels: 3)
        img.fill { x, y, p in
            let u = (Float(x) + 0.5) / Float(size), v = (Float(y) + 0.5) / Float(size)
            let n = Noise.fbm(u * 6, v * 6, period: 6, octaves: 4, seed: seed)
            let fine = Noise.fbm(u * 40, v * 40, period: 40, octaves: 2, seed: seed &+ 9)
            let edge = min(min(u, 1 - u), min(v, 1 - v))
            let wear = smoothstep(0.05, 0.0, edge) * smoothstep(0.45, 0.7, n) * 0.8
            let dusty = max(dustAll, smoothstep(0.55, 1.0, v + (n - 0.5) * 0.35) * 0.75) * (0.75 + fine * 0.5)
            var c = b * (0.94 + 0.12 * fine)
            if ribs > 0 {
                // Stiffening ribs across the panel: a light top edge and a dark shadow under each.
                let f = fmodf(v * Float(ribs), 1)
                c = c * (1 + smoothstep(0.02, 0.0, abs(f - 0.06)) * 0.35 - smoothstep(0.05, 0.0, abs(f - 0.12)) * 0.35)
            }
            c = c + (e - c) * wear
            c = c + (d - c) * min(dusty, 1)
            p[0] = encodeSRGB(c.x); p[1] = encodeSRGB(c.y); p[2] = encodeSRGB(c.z)
        }
        return img.image(srgb: true)
    }

    /// A stencilled slot number, white on transparent, drawn from strokes (no font).
    static func numeral(_ n: Int) -> CGImage {
        let size = 128
        let img = PixelRows(size, size, channels: 4)
        // Strokes in a 0…1 box (y down).
        let strokes: [(SIMD2<Float>, SIMD2<Float>)] = n == 1
            ? [(SIMD2(0.38, 0.28), SIMD2(0.55, 0.15)), (SIMD2(0.55, 0.15), SIMD2(0.55, 0.85)), (SIMD2(0.38, 0.85), SIMD2(0.7, 0.85))]
            : [(SIMD2(0.3, 0.3), SIMD2(0.42, 0.17)), (SIMD2(0.42, 0.17), SIMD2(0.6, 0.17)), (SIMD2(0.6, 0.17), SIMD2(0.7, 0.3)),
               (SIMD2(0.7, 0.3), SIMD2(0.7, 0.42)), (SIMD2(0.7, 0.42), SIMD2(0.3, 0.85)), (SIMD2(0.3, 0.85), SIMD2(0.72, 0.85))]
        img.fill { x, y, p in
            let q = SIMD2((Float(x) + 0.5) / Float(size), (Float(y) + 0.5) / Float(size))
            var d: Float = 9
            for (a, b) in strokes {
                let ab = b - a, t = max(0, min(1, simd_dot(q - a, ab) / simd_dot(ab, ab)))
                d = min(d, simd_length(q - (a + ab * t)))
            }
            let border = abs(max(abs(q.x - 0.5), abs(q.y - 0.5)) - 0.46)
            let a = max(smoothstep(0.075, 0.06, d), smoothstep(0.025, 0.012, border))
            p[0] = 0.85; p[1] = 0.86; p[2] = 0.87; p[3] = a
        }
        return img.image(srgb: true)
    }

    /// The Earth, equirectangular: deep oceans, land in muted tans and greys, cloud bands and swirls, ice caps.
    static func earthImage(_ w: Int) -> CGImage {
        let h = w / 2
        let ocean = linearRGB(0x1D4F9C), deep = linearRGB(0x123A7A), land = linearRGB(0x8A7F66), green = linearRGB(0x5E6A4A)
        let img = PixelRows(w, h, channels: 3)
        img.fill { x, y, p in
            let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
            let lat = (0.5 - v) * Float.pi
            // Sample noise on the sphere (no seam): use 3D noise of the direction.
            let lon = u * 2 * Float.pi
            let dir = SIMD3<Float>(cosf(lat) * cosf(lon), sinf(lat), cosf(lat) * sinf(lon))
            func f3(_ s: Float, _ seed: UInt32, _ oct: Int) -> Float {
                var sum: Float = 0, amp: Float = 0.5, norm: Float = 0, k = s
                for o in 0..<oct { sum += amp * Noise.value3(dir * k + 10, seed: seed &+ UInt32(o)); norm += amp; amp *= 0.5; k *= 2 }
                return sum / norm
            }
            let continent = f3(1.6, 3, 5)
            let isLand = smoothstep(0.53, 0.56, continent)
            var c = deep + (ocean - deep) * smoothstep(0.35, 0.53, continent)
            let lc = land + (green - land) * smoothstep(0.45, 0.6, f3(4, 9, 3))
            c = c + (lc - c) * isLand
            let ice = smoothstep(0.9, 0.97, abs(sinf(lat)) + (f3(3, 13, 2) - 0.5) * 0.2)
            c = c + (SIMD3<Float>(repeating: 0.85) - c) * ice
            // Clouds: stretched along latitude bands, plus swirls.
            let band = 0.5 + 0.5 * sinf(lat * 7 + f3(2, 21, 3) * 6)
            let cloud = smoothstep(0.5, 0.72, f3(3.2, 31, 5) * 0.75 + band * 0.3)
            c = c + (SIMD3<Float>(repeating: 0.92) - c) * cloud * 0.9
            p[0] = encodeSRGB(c.x); p[1] = encodeSRGB(c.y); p[2] = encodeSRGB(c.z)
        }
        return img.image(srgb: true)
    }

    /// The pad's top, seen from above: sintered regolith, a segmented outer border, an inner ring and the cargo mark.
    static func padImage(_ size: Int) -> CGImage {
        let img = PixelRows(size, size, channels: 3)
        let base = linearRGB(0x6A6D72), mark = linearRGB(0xC9CBCF), seam = linearRGB(0x4E5156)
        img.fill { x, y, p in
            let dx = (Float(x) + 0.5) / Float(size) * 2 - 1, dz = (Float(y) + 0.5) / Float(size) * 2 - 1
            let r = (dx * dx + dz * dz).squareRoot()
            let a = atan2f(dz, dx)
            let n = Noise.fbm(dx * 6 + 3, dz * 6 + 3, period: 4096, octaves: 4, seed: 201)
            var c = base * (0.88 + 0.2 * n)
            // Sintered tiles: a faint grid of seams.
            let gx = abs(fmodf(dx * 5 + 100, 1) - 0.5), gz = abs(fmodf(dz * 5 + 100, 1) - 0.5)
            let seamLine = smoothstep(0.485, 0.5, max(gx, gz))
            c = c + (seam - c) * seamLine * 0.6
            // Outer border: dashes round the edge.
            let dash = fmodf(a / (2 * Float.pi) * 24 + 24, 1) < 0.55 ? Float(1) : 0
            let border = smoothstep(0.86, 0.87, r) * smoothstep(0.94, 0.93, r) * dash
            let inner = smoothstep(0.012, 0.0, abs(r - 0.62))
            // The cargo mark: four corner brackets.
            let half: Float = 0.25, arm: Float = 0.12, w: Float = 0.022
            let ax = abs(dx), az = abs(dz)
            let bracket = ((abs(ax - half) < w && az > half - arm && az < half + w) || (abs(az - half) < w && ax > half - arm && ax < half + w)) ? Float(1) : 0
            let m = max(border, inner, bracket) * (0.75 + 0.25 * n)
            c = c + (mark - c) * m * 0.85
            // Rim darkening at the very edge (the bevel).
            c = c * (1 - smoothstep(0.96, 1.0, r) * 0.4)
            p[0] = encodeSRGB(c.x); p[1] = encodeSRGB(c.y); p[2] = encodeSRGB(c.z)
        }
        return img.image(srgb: true)
    }
}
