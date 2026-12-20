import AppKit
import Metal
import SceneKit
import simd

/// How much the scene may cost. `-graphics low` (a launch argument, read as a user default) turns off ambient occlusion,
/// bloom and the dust particles, and uses smaller shadow maps and textures, for older Macs.
enum GraphicsQuality {
    case high, low
    static var current: GraphicsQuality { UserDefaults.standard.string(forKey: "graphics")?.lowercased() == "low" ? .low : .high }
    var low: Bool { self == .low }
}

/// Colours and physically based materials. Values are sRGB hex, as in DESIGN.md ("Scene").
@MainActor
enum Look {
    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    static func setup(_ property: SCNMaterialProperty, _ contents: Any?, repeat scale: CGFloat? = nil) {
        property.contents = contents
        property.mipFilter = .linear
        property.minificationFilter = .linear
        property.magnificationFilter = .linear
        property.maxAnisotropy = 8
        if let scale {
            property.wrapS = .repeat; property.wrapT = .repeat
            property.contentsTransform = SCNMatrix4MakeScale(scale, scale, 1)
        }
    }

    /// A physically based material. `diffuse` is a colour (hex) or an image.
    static func pbr(_ diffuse: Any, roughness: CGFloat = 0.6, roughnessMap: CGImage? = nil, metalness: CGFloat = 0, normal: CGImage? = nil,
                    normalScale: CGFloat? = nil, name: String? = nil) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = name
        m.lightingModel = .physicallyBased
        // A hex colour arrives as an integer literal (Int) through `Any`: never hand a number to `contents`.
        if let hex = diffuse as? UInt32 { m.diffuse.contents = color(hex) }
        else if let hex = diffuse as? Int { m.diffuse.contents = color(UInt32(hex)) }
        else { setup(m.diffuse, diffuse) }
        if let roughnessMap { setup(m.roughness, roughnessMap) } else { m.roughness.contents = roughness }
        m.metalness.contents = metalness
        if let normal { setup(m.normal, normal, repeat: normalScale) }
        return m
    }

    /// Unlit and glowing (bloom catches it): for lamps, the drop line, the reticle.
    static func emissive(_ rgb: UInt32, intensity: CGFloat = 1, alpha: CGFloat = 1, image: CGImage? = nil, additive: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.black
        if let image { setup(m.diffuse, image); m.diffuse.intensity = 0; setup(m.emission, image); m.transparent.contents = image }
        m.emission.contents = image ?? color(rgb)
        m.emission.intensity = intensity
        if image != nil { m.multiply.contents = color(rgb) }
        if additive {
            m.blendMode = .add
            m.writesToDepthBuffer = false
        }
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false }
        return m
    }

    /// Materials shared by several parts.
    struct Kit {
        let amber, dark, steel, rubberSteel, chrome, glass, interior, lampOff, workLamp: SCNMaterial
        let pod, podDark, foil, whitePaint, burnt, regolithRock: SCNMaterial
        let ironImage: CGImage
    }

    static func kit(_ t: SceneTextures) -> Kit {
        let amber = pbr(t.amberPaint, roughness: 0.55, name: "amber paint")
        let dark = pbr(t.darkPaint, roughness: 0.7, name: "dark paint")
        let steel = pbr(t.steelDust, roughness: 0.48, metalness: 0.6, name: "steel")
        let tracks = pbr(t.steelDust, roughness: 0.7, metalness: 0.35, name: "track steel")
        let chrome = pbr(0xB4B7BC, roughness: 0.35, metalness: 1.0, name: "rod chrome")
        // Glass: tinted, a little see-through, a soft sheen (no mirror: the low sun would turn a whole pane white).
        let glass = SCNMaterial()
        glass.name = "cab glass"
        glass.lightingModel = .blinn
        glass.diffuse.contents = color(0x101216)
        glass.specular.contents = color(0x3A3D42)
        glass.shininess = 40
        glass.transparency = 0.7
        glass.writesToDepthBuffer = false
        let interior = pbr(0x1C1D20, roughness: 0.8, name: "interior")
        let lampOff = pbr(0x3A3A36, roughness: 0.2, name: "lamp")
        let workLamp = emissive(0xFFF1DC, intensity: 1.6)
        let pod = pbr(t.podPaint, roughness: 0.5, name: "pod")
        let podDark = pbr(0x34363B, roughness: 0.45, metalness: 0.3, name: "pod frame")
        let foil = pbr(0xD1B987, roughnessMap: t.foilRoughness, metalness: 1.0, normal: t.foilNormal, name: "foil")
        setup(foil.normal, t.foilNormal, repeat: 1)
        foil.normal.intensity = 0.6
        setup(foil.roughness, t.foilRoughness, repeat: 2)
        let white = pbr(0xD2D3D5, roughness: 0.38, name: "lander paint")
        let burnt = pbr(0x3B3631, roughness: 0.4, metalness: 0.8, name: "engine")
        let rock = pbr(0x5A5D62, roughness: 0.92, normal: t.regolithNormal, normalScale: 1, name: "rock")
        // Dust settles on the tops of rocks: lighter where the surface faces up.
        rock.shaderModifiers = [.surface: """
        float3 wn = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float dusty = smoothstep(0.45, 0.9, wn.y);
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(0.17, 0.172, 0.175), dusty);
        """]
        rock.normal.intensity = 0.8
        return Kit(amber: amber, dark: dark, steel: steel, rubberSteel: tracks, chrome: chrome, glass: glass, interior: interior,
                   lampOff: lampOff, workLamp: workLamp, pod: pod, podDark: podDark, foil: foil, whitePaint: white, burnt: burnt,
                   regolithRock: rock, ironImage: t.ironPaint)
    }
}

/// Builds triangle meshes in code (boxes, lofts, merged copies) and turns them into one SceneKit geometry: one draw call
/// for many small parts.
struct MeshBuilder {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var colors: [SIMD4<Float>] = []
    var indices: [UInt32] = []
    var usesColors = false

    var vertexCount: Int { positions.count }

    mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>, _ c: SIMD4<Float> = SIMD4(1, 1, 1, 1)) -> UInt32 {
        positions.append(p); normals.append(n); uvs.append(uv); colors.append(c)
        return UInt32(positions.count - 1)
    }

    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) { indices += [a, b, c] }

    /// A quad from four corners, counter-clockwise seen from the front; flat normal.
    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                       uv: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>) = (SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)),
                       color: SIMD4<Float> = SIMD4(1, 1, 1, 1)) {
        let n = safeNormal(simd_cross(b - a, c - a))
        let i0 = vertex(a, n, uv.0, color), i1 = vertex(b, n, uv.1, color), i2 = vertex(c, n, uv.2, color), i3 = vertex(d, n, uv.3, color)
        triangle(i0, i1, i2); triangle(i0, i2, i3)
    }

    /// An axis-aligned box (each face's v runs top 0 → bottom 1, as SceneKit's boxes), transformed by `m`.
    mutating func box(center c: SIMD3<Float>, size s: SIMD3<Float>, transform m: simd_float4x4 = matrix_identity_float4x4,
                      color: SIMD4<Float> = SIMD4(1, 1, 1, 1)) {
        let h = s / 2
        func p(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
            let v = m * SIMD4(c.x + x * h.x, c.y + y * h.y, c.z + z * h.z, 1)
            return SIMD3(v.x, v.y, v.z)
        }
        quad(p(-1, -1, 1), p(1, -1, 1), p(1, 1, 1), p(-1, 1, 1), color: color)        // front +z
        quad(p(1, -1, -1), p(-1, -1, -1), p(-1, 1, -1), p(1, 1, -1), color: color)    // back
        quad(p(1, -1, 1), p(1, -1, -1), p(1, 1, -1), p(1, 1, 1), color: color)        // right
        quad(p(-1, -1, -1), p(-1, -1, 1), p(-1, 1, 1), p(-1, 1, -1), color: color)    // left
        quad(p(-1, 1, 1), p(1, 1, 1), p(1, 1, -1), p(-1, 1, -1), color: color)        // top
        quad(p(-1, -1, -1), p(1, -1, -1), p(1, -1, 1), p(-1, -1, 1), color: color)    // bottom
    }

    /// A loft along z through rectangular sections (z, centre y, height, width); flat sides, closed ends. v runs along.
    mutating func loft(_ sections: [(z: Float, y: Float, height: Float, width: Float)], transform m: simd_float4x4 = matrix_identity_float4x4) {
        func t(_ p: SIMD3<Float>) -> SIMD3<Float> { let v = m * SIMD4(p, 1); return SIMD3(v.x, v.y, v.z) }
        func corners(_ s: (z: Float, y: Float, height: Float, width: Float)) -> [SIMD3<Float>] {
            [t(SIMD3(-s.width / 2, s.y - s.height / 2, s.z)), t(SIMD3(s.width / 2, s.y - s.height / 2, s.z)),
             t(SIMD3(s.width / 2, s.y + s.height / 2, s.z)), t(SIMD3(-s.width / 2, s.y + s.height / 2, s.z))]
        }
        let total = abs(sections.last!.z - sections.first!.z)
        for i in 0..<(sections.count - 1) {
            let a = corners(sections[i]), b = corners(sections[i + 1])
            let va = abs(sections[i].z - sections[0].z) / total, vb = abs(sections[i + 1].z - sections[0].z) / total
            for k in 0..<4 {
                let k1 = (k + 1) % 4
                // Faces outward: order depends on the loft's direction along z.
                if sections[i + 1].z > sections[i].z {
                    quad(a[k], a[k1], b[k1], b[k], uv: (SIMD2(0, va), SIMD2(1, va), SIMD2(1, vb), SIMD2(0, vb)))
                } else {
                    quad(a[k1], a[k], b[k], b[k1], uv: (SIMD2(0, va), SIMD2(1, va), SIMD2(1, vb), SIMD2(0, vb)))
                }
            }
        }
        let first = corners(sections[0]), last = corners(sections[sections.count - 1])
        let forward = sections[sections.count - 1].z < sections[0].z
        if forward { quad(first[0], first[1], first[2], first[3]); quad(last[1], last[0], last[3], last[2]) }
        else { quad(first[1], first[0], first[3], first[2]); quad(last[0], last[1], last[2], last[3]) }
    }

    /// Adds another mesh transformed by `m`.
    mutating func append(_ other: MeshBuilder, transform m: simd_float4x4, color: SIMD4<Float>? = nil) {
        let base = UInt32(positions.count)
        let nm = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z), SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                               SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)).inverse.transpose
        for i in 0..<other.positions.count {
            let p = m * SIMD4(other.positions[i], 1)
            positions.append(SIMD3(p.x, p.y, p.z))
            normals.append(safeNormal(nm * other.normals[i]))
            uvs.append(other.uvs[i])
            colors.append(color ?? other.colors[i])
        }
        indices += other.indices.map { $0 + base }
    }

    func geometry(materials: [SCNMaterial] = []) -> SCNGeometry {
        var sources = [
            SCNGeometrySource(data: Data(bytes: positions.flatMap { [$0.x, $0.y, $0.z] }, count: positions.count * 12), semantic: .vertex,
                              vectorCount: positions.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: Data(bytes: normals.flatMap { [$0.x, $0.y, $0.z] }, count: normals.count * 12), semantic: .normal,
                              vectorCount: normals.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: Data(bytes: uvs.flatMap { [$0.x, $0.y] }, count: uvs.count * 8), semantic: .texcoord,
                              vectorCount: uvs.count, usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: 8),
        ]
        if usesColors {
            sources.append(SCNGeometrySource(data: Data(bytes: colors.flatMap { [$0.x, $0.y, $0.z, $0.w] }, count: colors.count * 16),
                                             semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 4,
                                             bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
        }
        let element = SCNGeometryElement(data: Data(bytes: indices, count: indices.count * 4), primitiveType: .triangles,
                                         primitiveCount: indices.count / 3, bytesPerIndex: 4)
        let g = SCNGeometry(sources: sources, elements: [element])
        g.materials = materials
        return g
    }
}

/// A mesh whose vertices are rewritten in place (a Metal buffer shared with the GPU): particles, track marks and track
/// shoes move without allocating geometry each frame. Each vertex: position, normal, uv, colour, tangent (16 floats).
///
/// The tangent is our own: without it SceneKit derives tangents for normal mapping once, from the buffer as it is when
/// the geometry is first drawn, so every vertex written later had a zero tangent and a normal-mapped material rendered it
/// pitch black (the track marks laid while driving were black bands; those laid before the first frame looked right).
@MainActor
final class DynamicMesh {
    static let floats = 16
    let vertexCapacity: Int
    let geometry: SCNGeometry
    private let buffer: MTLBuffer
    let pointer: UnsafeMutablePointer<Float>

    /// `indices` are fixed; `vertexCapacity` vertices start collapsed at the origin (nothing drawn).
    init?(vertexCapacity: Int, indices: [UInt32], material: SCNMaterial, bounds: (min: SCNVector3, max: SCNVector3)) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let buffer = device.makeBuffer(length: vertexCapacity * Self.floats * 4, options: .storageModeShared) else { return nil }
        self.vertexCapacity = vertexCapacity
        self.buffer = buffer
        pointer = buffer.contents().bindMemory(to: Float.self, capacity: vertexCapacity * Self.floats)
        pointer.initialize(repeating: 0, count: vertexCapacity * Self.floats)
        let stride = Self.floats * 4
        let sources = [
            SCNGeometrySource(buffer: buffer, vertexFormat: .float3, semantic: .vertex, vertexCount: vertexCapacity, dataOffset: 0, dataStride: stride),
            SCNGeometrySource(buffer: buffer, vertexFormat: .float3, semantic: .normal, vertexCount: vertexCapacity, dataOffset: 12, dataStride: stride),
            SCNGeometrySource(buffer: buffer, vertexFormat: .float2, semantic: .texcoord, vertexCount: vertexCapacity, dataOffset: 24, dataStride: stride),
            SCNGeometrySource(buffer: buffer, vertexFormat: .float4, semantic: .color, vertexCount: vertexCapacity, dataOffset: 32, dataStride: stride),
            SCNGeometrySource(buffer: buffer, vertexFormat: .float4, semantic: .tangent, vertexCount: vertexCapacity, dataOffset: 48, dataStride: stride),
        ]
        let element = SCNGeometryElement(data: Data(bytes: indices, count: indices.count * 4), primitiveType: .triangles,
                                         primitiveCount: indices.count / 3, bytesPerIndex: 4)
        geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.materials = [material]
        geometry.boundingBox = bounds
    }

    @inline(__always) func set(_ i: Int, _ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>, _ c: SIMD4<Float>,
                               tangent t: SIMD3<Float> = SIMD3(1, 0, 0)) {
        let q = pointer + i * Self.floats
        q[0] = p.x; q[1] = p.y; q[2] = p.z; q[3] = n.x; q[4] = n.y; q[5] = n.z
        q[6] = uv.x; q[7] = uv.y; q[8] = c.x; q[9] = c.y; q[10] = c.z; q[11] = c.w
        q[12] = t.x; q[13] = t.y; q[14] = t.z; q[15] = 1
    }

    /// Hides vertices from `from` on (collapsed to one point).
    func collapse(from: Int, to: Int) {
        for i in from..<min(to, vertexCapacity) { set(i, .zero, SIMD3(0, 1, 0), .zero, .zero) }
    }

    /// Quad indices for `count` quads of 4 vertices each.
    static func quadIndices(_ count: Int) -> [UInt32] {
        (0..<count).flatMap { q -> [UInt32] in let b = UInt32(q * 4); return [b, b + 1, b + 2, b, b + 2, b + 3] }
    }
}

/// A unit normal, or straight up for a degenerate one (a NaN normal turns a pixel into a bloom-filled white blot).
@inline(__always) func safeNormal(_ v: SIMD3<Float>) -> SIMD3<Float> {
    let l = simd_length(v)
    return l > 1e-12 && l.isFinite ? v / l : SIMD3(0, 1, 0)
}

extension simd_float4x4 {
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }
    static func rotation(_ angle: Float, _ axis: SIMD3<Float>) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis))) }
    static func scale(_ s: SIMD3<Float>) -> simd_float4x4 { simd_float4x4(diagonal: SIMD4(s, 1)) }
}

extension SCNNode {
    /// A child node with a geometry and a material, placed.
    @discardableResult
    func add(_ geometry: SCNGeometry, _ material: SCNMaterial?, at p: SCNVector3 = SCNVector3Zero, euler: SCNVector3? = nil,
             shadow: Bool = true) -> SCNNode {
        if let material { geometry.firstMaterial = material }
        let n = SCNNode(geometry: geometry)
        n.position = p
        if let euler { n.eulerAngles = euler }
        n.castsShadow = shadow
        addChildNode(n)
        return n
    }
}
