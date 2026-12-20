import AppKit
import ExcavatorCore
import SceneKit
import simd

/// The ground, its craters and rocks, the hills on the horizon and the sky (stars, the Earth, the sun). Everything is made
/// from seeded noise at start-up. The simulation's ground is flat: inside the site the craters are only a few centimetres
/// deep as geometry; their depth is in the normals and in the shadows baked into the ground's colour (the sun never moves).
enum Terrain {
    struct Crater { var x, z, r: Float; var fresh: Float }

    /// Half the size of the detailed ground (metres); beyond it a flat skirt, then the hills.
    static let extent: Float = 96
    static let grid: Float = 0.6
    /// Visual depth inside the site: the bowls and rims stay within a few centimetres of the simulation's flat ground.
    static let siteDepth: Float = 0.05

    /// The direction towards the sun: low (14° up), from behind the default camera's left.
    static let sun = simd_normalize(SIMD3<Float>(-0.44, 0.25, 0.86))
    /// Towards the Earth: ahead and a little right of the start, 9° above the horizon.
    static let earth = simd_normalize(SIMD3<Float>(0.38, 0.16, -0.92))

    /// Places kept clear of craters and rocks: the start, the pods' starts, the pad, the lander and the paths between.
    static func clear(_ x: Float, _ z: Float, margin: Float) -> Bool {
        if x > -7 - margin, x < 17 + margin, z > -20 - margin, z < 5 + margin { return false }
        return true
    }

    static let craters: [Crater] = {
        var rng = SeededRandom(seed: 0xC2A7_E125)
        var list: [Crater] = [
            Crater(x: -13, z: -4, r: 3.4, fresh: 0.3), Crater(x: 24, z: 6, r: 2.6, fresh: 0.6), Crater(x: -5, z: -30, r: 5.0, fresh: 0.2),
            Crater(x: 24, z: -27, r: 3.2, fresh: 0.5), Crater(x: -22, z: -17, r: 2.4, fresh: 0.7), Crater(x: 6, z: 14, r: 2.2, fresh: 0.4),
            Crater(x: -18, z: 12, r: 6.5, fresh: 0.1), Crater(x: 34, z: -8, r: 4.2, fresh: 0.3), Crater(x: 2, z: -48, r: 9.0, fresh: 0.15),
            Crater(x: -40, z: -30, r: 12, fresh: 0.1), Crater(x: 52, z: 26, r: 10, fresh: 0.2), Crater(x: -55, z: 30, r: 7, fresh: 0.3),
        ]
        // Small ones scattered, outside the work area.
        var tries = 0
        while list.count < 70 && tries < 4000 {
            tries += 1
            let x = rng.range(-88, 88), z = rng.range(-88, 88)
            let far = (x * x + z * z).squareRoot() > 50
            let r = far ? rng.range(1.0, 6) : rng.range(0.7, 2.2)
            guard clear(x, z, margin: r + 1.5), abs(x) + r < 88, abs(z) + r < 88 else { continue }
            if list.contains(where: { ($0.x - x) * ($0.x - x) + ($0.z - z) * ($0.z - z) < ($0.r + r) * ($0.r + r) * 0.6 }) { continue }
            list.append(Crater(x: x, z: z, r: r, fresh: rng.unit()))
        }
        return list
    }()

    /// A crater's profile at distance `d` (in radii): −1 at the centre, a raised rim at 1, fading outside.
    @inline(__always) static func profile(_ d: Float) -> Float {
        let bowl: Float = d < 1 ? (d * d - 1) * 0.85 : 0
        let t = (d - 1) / 0.32
        return bowl + 0.22 * expf(-t * t)
    }

    /// The height the shading sees (real crater depth, about a fifth of the radius) and the height of the geometry.
    static func heights(_ x: Float, _ z: Float) -> (shade: Float, geometry: Float) {
        var shade: Float = 0, geometry: Float = 0
        for c in craters {
            let dx = x - c.x, dz = z - c.z
            let d2 = dx * dx + dz * dz
            guard d2 < c.r * c.r * 4 else { continue }
            let h = profile(d2.squareRoot() / c.r) * c.r * 0.2
            shade += h
            let distance = (c.x * c.x + c.z * c.z).squareRoot()
            let k = mixf(siteDepth / (c.r * 0.2), 0.6, smoothstep(50, 62, distance))
            geometry += h * min(k, 0.6)
        }
        // Gentle swells beyond the site.
        let r = (x * x + z * z).squareRoot()
        let swell = (Noise.fbm(x / 40 + 50, z / 40 + 50, period: 4096, octaves: 3, seed: 5) - 0.5) * 2.4
        let fade = smoothstep(52, 66, r) * smoothstep(extent - 2, extent - 12, max(abs(x), abs(z)))
        shade += swell * fade; geometry += swell * fade
        return (shade, geometry)
    }

    /// The visible ground's height (for track marks and dust): within the site only a few centimetres.
    static func groundHeight(_ x: Double, _ z: Double) -> Float { heights(Float(x), Float(z)).geometry }

    // MARK: Building

    @MainActor
    static func build(_ root: SCNNode, textures t: SceneTextures, kit: Look.Kit, quality: GraphicsQuality) {
        let n = Int(2 * extent / grid) + 1
        // Heights on the grid, rows in parallel.
        let field = PixelRows(n, n, channels: 2)
        let e = extent, g = grid
        field.fill { i, j, p in
            let h = Terrain.heights(-e + Float(i) * g, -e + Float(j) * g)
            p[0] = h.shade; p[1] = h.geometry
        }

        let ground = groundMaterial(t, quality: quality, field: field, n: n)
        var mesh = MeshBuilder()
        mesh.positions.reserveCapacity(n * n)
        for j in 0..<n {
            for i in 0..<n {
                let x = -extent + Float(i) * grid, z = -extent + Float(j) * grid
                let l = field[x: max(i - 1, 0), y: j, channel: 0], r = field[x: min(i + 1, n - 1), y: j, channel: 0]
                let d = field[x: i, y: max(j - 1, 0), channel: 0], u = field[x: i, y: min(j + 1, n - 1), channel: 0]
                let normal = simd_normalize(SIMD3<Float>(l - r, 2 * grid, d - u))
                _ = mesh.vertex(SIMD3(x, field[x: i, y: j, channel: 1], z), normal, SIMD2(x, z))
            }
        }
        mesh.indices.reserveCapacity((n - 1) * (n - 1) * 6)
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let a = UInt32(j * n + i), b = a + 1, c = a + UInt32(n), d = c + 1
                mesh.triangle(a, c, b); mesh.triangle(b, c, d)
            }
        }
        let groundNode = SCNNode(geometry: mesh.geometry(materials: [ground]))
        groundNode.castsShadow = false
        groundNode.name = "ground"
        root.addChildNode(groundNode)

        // The flat skirt round the detailed ground, out to the hills.
        var skirt = MeshBuilder()
        let a = extent, b: Float = 240
        let up = SIMD3<Float>(0, 1, 0)
        func v(_ x: Float, _ z: Float) -> UInt32 { skirt.vertex(SIMD3(x, 0, z), up, SIMD2(x, z)) }
        let inner = [v(-a, -a), v(a, -a), v(a, a), v(-a, a)], outer = [v(-b, -b), v(b, -b), v(b, b), v(-b, b)]
        for k in 0..<4 {
            let k1 = (k + 1) % 4
            skirt.triangle(outer[k], inner[k], outer[k1]); skirt.triangle(outer[k1], inner[k], inner[k1])
        }
        let skirtNode = SCNNode(geometry: skirt.geometry(materials: [ground]))
        skirtNode.castsShadow = false
        root.addChildNode(skirtNode)

        root.addChildNode(hills(ground))
        rocks(root, kit: kit, textures: t)
    }

    @MainActor
    private static func groundMaterial(_ t: SceneTextures, quality: GraphicsQuality, field: PixelRows, n: Int) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = "regolith"
        m.lightingModel = .physicallyBased
        // Texture coordinates are metres; each slot scales them to its own period.
        Look.setup(m.diffuse, macroAlbedo(field: field, n: n, size: quality.low ? 512 : 1024))
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        // Regolith scatters light back towards the sun and hardly darkens at grazing light (the Moon has no limb
        // darkening); a Lambert surface under a 14° sun would look far too dark beside lit vertical faces. The albedo is
        // raised to make up for it.
        m.diffuse.intensity = 4.0
        m.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeTranslation(CGFloat(extent), CGFloat(extent), 0),
                                                     SCNMatrix4MakeScale(CGFloat(1 / (2 * extent)), CGFloat(1 / (2 * extent)), 1))
        Look.setup(m.normal, t.regolithNormal, repeat: CGFloat(1 / SceneTextures.detailPeriod))
        m.normal.intensity = 1.0
        Look.setup(m.multiply, t.regolithSpeckle, repeat: CGFloat(1 / SceneTextures.speckleRepeat))
        Look.setup(m.roughness, t.regolithRoughness, repeat: CGFloat(1 / 3.3))
        m.metalness.contents = 0.0
        return m
    }

    /// The ground's colour over the detailed area: broad tonal swathes, darker crater floors, brighter fresh rims and their
    /// ejecta, and the shadows the low sun casts inside the craters (baked: the sun never moves).
    private static func macroAlbedo(field: PixelRows, n: Int, size: Int) -> CGImage {
        let base = linearRGB(0x5E6166), dark = linearRGB(0x4C4F54), light = linearRGB(0x777A7F)
        let craters = Self.craters
        let e = extent, g = grid, sun = Self.sun
        let img = PixelRows(size, size, channels: 3)
        img.fill { px, py, p in
            let x = -e + (Float(px) + 0.5) / Float(size) * 2 * e, z = -e + (Float(py) + 0.5) / Float(size) * 2 * e
            let broad = Noise.fbm(x / 30 + 7, z / 30 + 7, period: 4096, octaves: 4, seed: 77)
            let streak = Noise.fbm(x / 9 + 3, z / 70 + 3, period: 4096, octaves: 2, seed: 79)
            var c = dark + (light - dark) * smoothstep(0.3, 0.72, broad * 0.8 + streak * 0.25)
            c = (c + base) * 0.5
            // Craters: darker floors, fresh rims brighter with a ray of ejecta.
            var near = false
            for k in craters {
                let dx = x - k.x, dz = z - k.z
                let d2 = dx * dx + dz * dz
                guard d2 < k.r * k.r * 9 else { continue }
                near = true
                let d = d2.squareRoot() / k.r
                c = c * (1 - smoothstep(0.85, 0.3, d) * 0.22)
                let ejecta = smoothstep(2.8, 1.0, d) * smoothstep(0.85, 1.05, d) * k.fresh
                let rays = 0.6 + 0.4 * Noise.value(atan2f(dz, dx) * 5 + 40, d * 0.5, period: 4096, seed: 81)
                c = c + (light * 1.2 - c) * ejecta * rays * 0.55
            }
            // Shadow: march towards the sun through the shading heights.
            if near {
                func h(_ x: Float, _ z: Float) -> Float {
                    let fx = (x + e) / g, fz = (z + e) / g
                    let i = Int(fx), j = Int(fz)
                    guard i >= 0, j >= 0, i < n - 1, j < n - 1 else { return 0 }
                    let tx = fx - Float(i), tz = fz - Float(j)
                    let a = field[x: i, y: j, channel: 0], b = field[x: i + 1, y: j, channel: 0]
                    let c = field[x: i, y: j + 1, channel: 0], d = field[x: i + 1, y: j + 1, channel: 0]
                    return mixf(mixf(a, b, tx), mixf(c, d, tx), tz)
                }
                let h0 = h(x, z)
                var lit: Float = 1
                var s: Float = 0.15
                while s < 14 {
                    let rise = h(x + sun.x * s, z + sun.z * s) - (h0 + sun.y / (sun.x * sun.x + sun.z * sun.z).squareRoot() * s)
                    if rise > 0 { lit = min(lit, 1 - smoothstep(0, 0.06, rise)) }
                    if lit <= 0 { break }
                    s += 0.15 + s * 0.08
                }
                c = c * (0.16 + 0.84 * lit)
            }
            p[0] = encodeSRGB(c.x); p[1] = encodeSRGB(c.y); p[2] = encodeSRGB(c.z)
        }
        return img.image(srgb: true)
    }

    /// Low hills all round the horizon, rising from below the skirt.
    @MainActor
    private static func hills(_ material: SCNMaterial) -> SCNNode {
        let around = 220, out = 26
        let r0: Float = 200, r1: Float = 1100
        var heights = [Float](repeating: 0, count: (around + 1) * (out + 1))
        func radius(_ k: Int) -> Float { r0 + (r1 - r0) * powf(Float(k) / Float(out), 1.6) }
        for k in 0...out {
            for a in 0...around {
                let angle = Float(a % around) / Float(around) * 2 * .pi
                let r = radius(k)
                let ux = cosf(angle) * 3, uz = sinf(angle) * 3
                let ridge = Noise.fbm(ux + r / 260, uz + r / 260, period: 4096, octaves: 5, seed: 303)
                let peak = smoothstep(0.45, 0.8, Noise.fbm(ux * 0.7 + 9, uz * 0.7 + 9, period: 4096, octaves: 3, seed: 307))
                let rise = smoothstep(r0, r0 + 140, r)
                heights[k * (around + 1) + a] = -1.5 + rise * (3 + ridge * 16 + peak * 20) * (0.6 + 0.4 * smoothstep(r0, r1, r)) * (k == out ? 0.6 : 1)
            }
        }
        var mesh = MeshBuilder()
        for k in 0...out {
            for a in 0...around {
                let angle = Float(a) / Float(around) * 2 * .pi
                let r = radius(k)
                let p = SIMD3(cosf(angle) * r, heights[k * (around + 1) + a], sinf(angle) * r)
                func hAt(_ kk: Int, _ aa: Int) -> SIMD3<Float> {
                    let k2 = min(max(kk, 0), out), a2 = (aa + around) % around
                    let ang = Float(a2) / Float(around) * 2 * .pi, rr = radius(k2)
                    return SIMD3(cosf(ang) * rr, heights[k2 * (around + 1) + a2], sinf(ang) * rr)
                }
                let tangent = hAt(k, a + 1) - hAt(k, a - 1), radial = hAt(k + 1, a) - hAt(k - 1, a)
                var normal = simd_normalize(simd_cross(tangent, radial))
                if normal.y < 0 { normal = -normal }
                _ = mesh.vertex(p, normal, SIMD2(p.x, p.z))
            }
        }
        let row = UInt32(around + 1)
        for k in 0..<out {
            for a in 0..<around {
                let i = UInt32(k) * row + UInt32(a)
                mesh.triangle(i, i + 1, i + row); mesh.triangle(i + 1, i + row + 1, i + row)
            }
        }
        let node = SCNNode(geometry: mesh.geometry(materials: [material]))
        node.castsShadow = false
        node.name = "hills"
        return node
    }

    // MARK: Rocks

    /// A rock: a subdivided icosahedron pushed about by 3D noise, flat-bottomed, faceted; dust settles on its top.
    static func rockShape(seed: UInt32, detail: Int, sharp: Float = 1) -> MeshBuilder {
        var (verts, faces) = icosphere(detail)
        let squash = 0.55 + Float(seed % 5) * 0.08
        for i in verts.indices {
            let v = verts[i]
            let n1 = Noise.value3(v * 1.6 + Float(seed % 97), seed: seed), n2 = Noise.value3(v * 4 + 13, seed: seed &+ 7)
            var p = v * (0.78 + 0.42 * n1 * sharp + 0.1 * n2)
            p.y *= squash
            if p.y < -0.15 { p.y = -0.15 - (p.y + 0.15) * 0.15 }
            verts[i] = p
        }
        var mesh = MeshBuilder()
        mesh.usesColors = true
        let rock = linearRGB(0x45484D), dust = linearRGB(0x6C6F73)
        for f in faces {
            let a = verts[f.0], b = verts[f.1], c = verts[f.2]
            let n = safeNormal(simd_cross(b - a, c - a))
            let dusty = smoothstep(0.45, 0.85, n.y)
            let tint = Noise.hash(Int32(f.0), Int32(f.1), seed) * 0.12
            let col = (rock + (dust - rock) * dusty) * (0.94 + tint)
            let color = SIMD4(col.x, col.y, col.z, 1)
            func uv(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2(p.x + p.y * 0.5, p.z - p.y * 0.5) * 1.5 }
            let i0 = mesh.vertex(a, n, uv(a), color), i1 = mesh.vertex(b, n, uv(b), color), i2 = mesh.vertex(c, n, uv(c), color)
            mesh.triangle(i0, i1, i2)
        }
        return mesh
    }

    static func icosphere(_ level: Int) -> ([SIMD3<Float>], [(Int, Int, Int)]) {
        let t: Float = (1 + Float(5).squareRoot()) / 2
        var v: [SIMD3<Float>] = [SIMD3(-1, t, 0), SIMD3(1, t, 0), SIMD3(-1, -t, 0), SIMD3(1, -t, 0), SIMD3(0, -1, t), SIMD3(0, 1, t),
                                 SIMD3(0, -1, -t), SIMD3(0, 1, -t), SIMD3(t, 0, -1), SIMD3(t, 0, 1), SIMD3(-t, 0, -1), SIMD3(-t, 0, 1)].map { simd_normalize($0) }
        var f: [(Int, Int, Int)] = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
                                    (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
        for _ in 0..<level {
            var cache: [Int: Int] = [:]
            func mid(_ a: Int, _ b: Int) -> Int {
                let key = min(a, b) * 100_000 + max(a, b)
                if let i = cache[key] { return i }
                v.append(simd_normalize((v[a] + v[b]) / 2))
                cache[key] = v.count - 1
                return v.count - 1
            }
            var next: [(Int, Int, Int)] = []
            for (a, b, c) in f {
                let ab = mid(a, b), bc = mid(b, c), ca = mid(c, a)
                next += [(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)]
            }
            f = next
        }
        return (v, f)
    }

    @MainActor
    private static func rocks(_ root: SCNNode, kit: Look.Kit, textures t: SceneTextures) {
        let shapes = (0..<8).map { rockShape(seed: UInt32(900 + $0 * 13), detail: 1) }
        let pebbleShapes = (0..<4).map { rockShape(seed: UInt32(700 + $0 * 7), detail: 0, sharp: 1.3) }
        var rng = SeededRandom(seed: 0x5EED_0F_5)
        var near = MeshBuilder(), far = MeshBuilder(), pebbles = MeshBuilder()
        near.usesColors = true; far.usesColors = true; pebbles.usesColors = true
        func place(_ into: inout MeshBuilder, _ shape: MeshBuilder, x: Float, z: Float, size: Float) {
            let y = heights(x, z).geometry - size * 0.12
            let m = simd_float4x4.translation(SIMD3(x, y, z)) * simd_float4x4.rotation(rng.range(0, 6.28), SIMD3(0, 1, 0))
                * simd_float4x4.rotation(rng.range(-0.25, 0.25), SIMD3(1, 0, 0.3)) * simd_float4x4.scale(SIMD3(size * rng.range(0.8, 1.3), size, size * rng.range(0.8, 1.2)))
            into.append(shape, transform: m)
        }
        var count = 0, tries = 0
        while count < 90 && tries < 5000 {
            tries += 1
            let x = rng.range(-46, 46), z = rng.range(-46, 46)
            guard clear(x, z, margin: 1.5), x * x + z * z > 25 else { continue }
            let size = 0.1 + powf(rng.unit(), 2.5) * 0.45
            place(&near, shapes[Int(rng.next() % 8)], x: x, z: z, size: size)
            count += 1
        }
        count = 0; tries = 0
        while count < 120 && tries < 5000 {
            tries += 1
            let x = rng.range(-95, 95), z = rng.range(-95, 95)
            let r = (x * x + z * z).squareRoot()
            guard r > 50 else { continue }
            let size = 0.4 + powf(rng.unit(), 3) * 2.6
            place(&far, shapes[Int(rng.next() % 8)], x: x, z: z, size: size)
            count += 1
        }
        count = 0; tries = 0
        while count < 1500 && tries < 30000 {
            tries += 1
            let x = rng.range(-40, 40), z = rng.range(-40, 40)
            let pad = CargoTask.pad, lander = CargoTask.lander
            if (x - Float(pad.x)) * (x - Float(pad.x)) + (z - Float(pad.z)) * (z - Float(pad.z)) < 9 { continue }
            if (x - Float(lander.x)) * (x - Float(lander.x)) + (z - Float(lander.z)) * (z - Float(lander.z)) < 4 { continue }
            let size = 0.025 + powf(rng.unit(), 3) * 0.09
            place(&pebbles, pebbleShapes[Int(rng.next() % 4)], x: x, z: z, size: size)
            count += 1
        }
        for (mesh, shadow) in [(near, true), (far, true), (pebbles, false)] {
            var mesh = mesh
            mesh.usesColors = false           // the dust on their tops comes from the material's shader
            let node = SCNNode(geometry: mesh.geometry(materials: [kit.regolithRock]))
            node.castsShadow = shadow
            root.addChildNode(node)
        }

        // The big rock in front of the third pod (`CargoTask.rock`): the simulation treats it as solid, 1.3 m high.
        var boulder = MeshBuilder()
        boulder.usesColors = true
        let shape = rockShape(seed: 4242, detail: 2, sharp: 0.7)
        let r = Float(CargoTask.rockRadius), h = Float(CargoTask.rockHeight)
        // The unit shape spans about −0.15…0.65 in y after squashing: scale so its top is at the obstacle's height.
        let m = simd_float4x4.translation(SIMD3(Float(CargoTask.rock.x), -0.12, Float(CargoTask.rock.z))) * simd_float4x4.rotation(0.6, SIMD3(0, 1, 0))
            * simd_float4x4.scale(SIMD3(r * 1.15, h * 1.45, r * 1.05)) * simd_float4x4.translation(SIMD3(0, 0.15, 0))
        boulder.append(shape, transform: m)
        let node = SCNNode(geometry: boulder.geometry(materials: [kit.regolithRock]))
        node.name = "boulder"
        root.addChildNode(node)
    }

    // MARK: Sky

    /// Stars, the Earth and the sun on a node that follows the camera (they are infinitely far).
    @MainActor
    static func sky(textures t: SceneTextures) -> SCNNode {
        let sky = SCNNode()
        sky.name = "sky"
        // Stars: points of one to two pixels, brightness from a power law, white to warm. Only above the horizon.
        var rng = SeededRandom(seed: 0x57A2)
        var positions: [Float] = [], colors: [Float] = []
        var count = 0
        while count < 2600 {
            let u = rng.range(-1, 1), a = rng.range(0, 2 * .pi)
            let s = (1 - u * u).squareRoot()
            let d = SIMD3(s * cosf(a), u, s * sinf(a))
            guard d.y > 0.04 else { continue }
            let b = 0.15 + powf(rng.unit(), 6) * 2.2
            let warm = rng.unit()
            positions += [d.x * 1500, d.y * 1500, d.z * 1500]
            colors += [b, b * (0.93 + warm * 0.05), b * (0.84 + warm * 0.1), 1]
            count += 1
        }
        let sources = [
            SCNGeometrySource(data: Data(bytes: positions, count: positions.count * 4), semantic: .vertex, vectorCount: count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: Data(bytes: colors, count: colors.count * 4), semantic: .color, vectorCount: count,
                              usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16),
        ]
        let indices = (0..<UInt32(count)).map { $0 }
        let element = SCNGeometryElement(data: Data(bytes: indices, count: indices.count * 4), primitiveType: .point, primitiveCount: count, bytesPerIndex: 4)
        element.pointSize = 1.6
        element.minimumPointScreenSpaceRadius = 0.7
        element.maximumPointScreenSpaceRadius = 1.4
        let stars = SCNGeometry(sources: sources, elements: [element])
        let starMaterial = SCNMaterial()
        starMaterial.lightingModel = .constant
        starMaterial.diffuse.contents = NSColor.white
        starMaterial.writesToDepthBuffer = false
        stars.materials = [starMaterial]
        let starNode = SCNNode(geometry: stars)
        starNode.castsShadow = false
        starNode.renderingOrder = -10
        sky.addChildNode(starNode)

        // The Earth: 2.6° across, with its own day and night computed in its shader (no scene light reaches it, and the
        // screen-space ambient occlusion, which speckles anything lit this far away, has nothing to darken). The light
        // comes from the sun's side, turned so both halves read from the site.
        let sphere = SCNSphere(radius: 40)
        sphere.segmentCount = 72
        let m = SCNMaterial()
        m.lightingModel = .constant
        Look.setup(m.diffuse, t.earth)
        let l = earthSunward
        m.shaderModifiers = [.fragment: String(format: """
        float3 n = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float day = smoothstep(-0.06, 0.35, dot(n, float3(%f, %f, %f)));
        _output.color.rgb = _output.color.rgb * (0.006 + 1.05 * day);
        """, l.x, l.y, l.z)]
        // Drawn first and kept out of the depth buffer, like the stars and the sun; the ground and hills draw over it.
        m.writesToDepthBuffer = false
        sphere.materials = [m]
        let earth = SCNNode(geometry: sphere)
        earth.position = SCNVector3(earthDirection * 900)
        earth.categoryBitMask = 2
        earth.renderingOrder = -9
        earth.castsShadow = false
        earth.eulerAngles = SCNVector3(0.35, 2.2, 0.2)
        sky.addChildNode(earth)

        // The sun: a small white-hot disc and a restrained glare (bloom adds the rest).
        let sunNode = SCNNode()
        sunNode.position = SCNVector3(Terrain.sun * 1400)
        sunNode.constraints = [SCNBillboardConstraint()]
        sunNode.renderingOrder = -8
        let disc = SCNPlane(width: 13, height: 13)
        disc.firstMaterial = Look.emissive(0xFFFBF2, intensity: 12, image: t.glow, additive: true)
        sunNode.addChildNode(SCNNode(geometry: disc))
        let glare = SCNPlane(width: 110, height: 110)
        glare.firstMaterial = Look.emissive(0xFFF4E0, intensity: 0.5, image: t.glow, additive: true)
        sunNode.addChildNode(SCNNode(geometry: glare))
        sky.addChildNode(sunNode)
        // Nothing in the sky casts a shadow (the sun's own disc would shade the whole site).
        sky.enumerateHierarchy { node, _ in node.castsShadow = false }
        return sky
    }

    static var earthDirection: SIMD3<Float> { earth }
    /// Towards the light that falls on the Earth (from the sun's side, turned so its terminator shows).
    static var earthSunward: SIMD3<Float> {
        let side = simd_normalize(simd_cross(earth, SIMD3(0, 1, 0)))
        return -simd_normalize(side * 1.0 + earth * 0.45 - SIMD3(0, 0.25, 0))
    }
}
