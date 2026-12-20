import AppKit
import ExcavatorCore
import SceneKit
import simd

/// A hydraulic cylinder between two pins: the barrel turns about its base, the rod slides out to the other pin.
@MainActor
final class HydraulicRam {
    let barrel = SCNNode()
    private let rod = SCNNode(), eye = SCNNode()
    let barrelLength: Float

    init(parent: SCNNode, barrelLength: Float, radius: CGFloat, kit: Look.Kit) {
        self.barrelLength = barrelLength
        parent.addChildNode(barrel)
        let tube = SCNCylinder(radius: radius, height: CGFloat(barrelLength))
        tube.radialSegmentCount = 20
        barrel.add(tube, kit.dark, at: SCNVector3(0, CGFloat(barrelLength) / 2, 0))
        let gland = SCNCylinder(radius: radius * 1.12, height: 0.07)
        barrel.add(gland, kit.steel, at: SCNVector3(0, CGFloat(barrelLength) - 0.035, 0))
        let foot = SCNCylinder(radius: radius * 1.15, height: radius * 2.6)
        barrel.add(foot, kit.steel, euler: SCNVector3(0, 0, CGFloat.pi / 2))
        let shaft = SCNCylinder(radius: radius * 0.55, height: 1)
        shaft.radialSegmentCount = 16
        rod.geometry = shaft
        shaft.firstMaterial = kit.chrome
        rod.castsShadow = true
        barrel.addChildNode(rod)
        eye.geometry = SCNCylinder(radius: radius * 0.95, height: radius * 2.4)
        eye.geometry?.firstMaterial = kit.steel
        eye.eulerAngles.z = .pi / 2
        barrel.addChildNode(eye)
    }

    /// Both pins in the parent's frame.
    func place(from base: SIMD3<Float>, to end: SIMD3<Float>) {
        let d = end - base
        let length = simd_length(d)
        barrel.simdPosition = base
        barrel.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: d / max(length, 1e-4))
        let start = barrelLength - 0.12
        let visible = max(length - start, 0.02)
        rod.simdPosition = SIMD3(0, start + visible / 2, 0)
        rod.simdScale = SIMD3(1, visible, 1)
        eye.simdPosition = SIMD3(0, length, 0)
    }
}

/// The excavator, built from simple parts: an undercarriage with two tracks of moving shoes on sprockets, idlers and
/// rollers; a slewing ring; the house with an engine cover, a counterweight, railings and a glazed cab; a curved boom and an
/// arm with hydraulic cylinders; a grapple with a rotator and four curved tines; work lights and a beacon.
/// Every moving part follows the machine's state; the grapple's point is where the simulation has it.
@MainActor
final class ExcavatorModel {
    /// Placed at the tracks' centre on the ground, turned to the heading.
    let root = SCNNode()
    /// Under `root`: the chassis lean (pitch, roll) for the physics to come.
    let chassis = SCNNode()
    let house = SCNNode(), boom = SCNNode(), arm = SCNNode(), grapple = SCNNode(), sideTilt = SCNNode(), rotator = SCNNode()
    /// The cab's body, glass and interior.
    let cab = SCNNode()
    private var tines: [(tine: SCNNode, link: SCNNode)] = []
    private var boomRam: HydraulicRam!, armRam: HydraulicRam!
    private let g: MachineGeometry

    // Tracks: the loop, the shoes (one dynamic mesh per side), the wheels.
    static let wheelBase: Float = 1.45, loopRadius: Float = 0.30, wheelY: Float = 0.36
    static let shoeCount = 40
    static var loopLength: Float { 4 * wheelBase + 2 * .pi * loopRadius }
    private var shoeMeshes: [DynamicMesh] = []
    private var shoeTemplate = MeshBuilder()
    private var wheels: [[(node: SCNNode, radius: Float)]] = [[], []]
    /// How far each track has run (metres, forward positive): left, right.
    private(set) var travel: [Float] = [0, 0]
    private var drawnTravel: [Float] = [.nan, .nan]

    /// Pins of the cylinders (house frame for the boom's, boom frame for the arm's).
    static let boomRamBase = SIMD3<Float>(0, 0.35, -0.9), boomRamEnd = SIMD3<Float>(0, -0.35, -1.8)
    static let armRamBase = SIMD3<Float>(0, 0.58, -1.0), armRamEnd = SIMD3<Float>(0, 0.5, 0.4)

    let beaconMaterial: SCNMaterial
    /// The ground arrow ahead of the tracks (shown while they move) and its material.
    let forwardArrow = SCNNode()
    private let arrowMaterial = Look.emissive(0xF2A93B, intensity: 1.6)

    /// The forward arrow's strength, 0 hidden … 1.
    func showForward(_ strength: Double) {
        forwardArrow.isHidden = strength < 0.02
        arrowMaterial.transparency = CGFloat(min(max(strength, 0), 1) * 0.85)
    }
    private(set) var workLights: [SCNNode] = []

    init(geometry g: MachineGeometry, kit: Look.Kit, textures t: SceneTextures, quality: GraphicsQuality) {
        self.g = g
        beaconMaterial = Look.emissive(0xF2A93B, intensity: 2)
        root.name = "excavator"
        root.addChildNode(chassis)
        buildUndercarriage(kit)
        house.position = SCNVector3(0, 0.75, 0)
        chassis.addChildNode(house)
        buildHouse(kit)
        buildCab(kit, quality: quality)
        buildBoomAndArm(kit, quality: quality)
        buildGrapple(kit)
        setTravel(left: 0, right: 0)
    }

    // MARK: Undercarriage

    private func buildUndercarriage(_ kit: Look.Kit) {
        let gauge = Float(g.trackGauge)
        // One shoe: a plate and a grouser bar on its outer face (local −y), 0.46 m wide.
        shoeTemplate.box(center: SIMD3(0, 0, 0), size: SIMD3(0.46, 0.035, 0.175))
        shoeTemplate.box(center: SIMD3(0, -0.037, 0.03), size: SIMD3(0.46, 0.04, 0.035))
        shoeTemplate.box(center: SIMD3(0, 0.03, 0), size: SIMD3(0.07, 0.03, 0.15))           // the guide lug
        let perShoe = shoeTemplate.vertexCount
        let indices = (0..<Self.shoeCount).flatMap { k in shoeTemplate.indices.map { $0 + UInt32(k * perShoe) } }
        for side in [-1, 1] as [Float] {
            let x = side * gauge / 2
            if let mesh = DynamicMesh(vertexCapacity: perShoe * Self.shoeCount, indices: indices, material: kit.rubberSteel,
                                      bounds: (SCNVector3(-1.5, -0.1, -2.2), SCNVector3(1.5, 0.9, 2.2))) {
                shoeMeshes.append(mesh)
                let node = SCNNode(geometry: mesh.geometry)
                node.name = "track shoes"
                chassis.addChildNode(node)
            }
            // The side frame between the wheels.
            chassis.add(SCNBox(width: 0.24, height: 0.26, length: 2.5, chamferRadius: 0.04), kit.dark, at: SCNVector3(CGFloat(x), 0.36, 0))
            var list: [(SCNNode, Float)] = []
            func wheel(z: Float, y: Float, radius: Float, width: CGFloat, teeth: Int) {
                let spin = SCNNode()
                spin.position = SCNVector3(CGFloat(x), CGFloat(y), CGFloat(z))
                chassis.addChildNode(spin)
                let c = SCNCylinder(radius: CGFloat(radius), height: width)
                c.radialSegmentCount = 28
                spin.add(c, kit.steel, euler: SCNVector3(0, 0, CGFloat.pi / 2))
                let hub = SCNCylinder(radius: CGFloat(radius) * 0.45, height: width + 0.06)
                spin.add(hub, kit.dark, euler: SCNVector3(0, 0, CGFloat.pi / 2))
                for k in 0..<teeth {
                    let a = Float(k) / Float(teeth) * 2 * .pi
                    let tooth = SCNBox(width: width * 0.6, height: 0.07, length: 0.06, chamferRadius: 0.01)
                    let n = spin.add(tooth, kit.steel, at: SCNVector3(0, CGFloat(cosf(a) * radius), CGFloat(sinf(a) * radius)))
                    n.eulerAngles.x = CGFloat(-a)
                }
                list.append((spin, radius))
            }
            wheel(z: Self.wheelBase, y: Self.wheelY, radius: 0.25, width: 0.2, teeth: 11)       // sprocket, at the rear
            wheel(z: -Self.wheelBase, y: Self.wheelY, radius: 0.26, width: 0.2, teeth: 0)       // idler
            for z in [-0.85, -0.3, 0.3, 0.85] as [Float] { wheel(z: z, y: 0.17, radius: 0.09, width: 0.22, teeth: 0) }
            wheel(z: 0, y: 0.575, radius: 0.065, width: 0.18, teeth: 0)                         // carrier roller
            wheels[side < 0 ? 0 : 1] = list
            // The tracks' front, readable from any side: an amber chevron on the outer face of the frame, pointing forward
            // (the idlers are at the front, the toothed sprockets at the back).
            let outer = Float(x) + Float(side) * 0.125
            var chevron = MeshBuilder()
            for (a, b) in [(SIMD2<Float>(-0.62, 0.48), SIMD2<Float>(-0.92, 0.36)), (SIMD2<Float>(-0.92, 0.36), SIMD2<Float>(-0.62, 0.24))] {
                let mid = (a + b) / 2, d = b - a
                let m = simd_float4x4.translation(SIMD3(outer, mid.y, mid.x)) * simd_float4x4.rotation(atan2f(d.y, d.x), SIMD3(-1, 0, 0))
                chevron.box(center: .zero, size: SIMD3(0.01, 0.045, simd_length(d) + 0.04), transform: m)
            }
            let mark = SCNNode(geometry: chevron.geometry(materials: [kit.amber]))
            mark.castsShadow = false
            chassis.addChildNode(mark)
        }
        // While the tracks move: a flat amber chevron on the ground ahead of them, pointing the way they call "forward".
        var arrow = MeshBuilder()
        for (a, b) in [(SIMD2<Float>(-0.55, -2.25), SIMD2<Float>(0, -2.75)), (SIMD2<Float>(0, -2.75), SIMD2<Float>(0.55, -2.25))] {
            let mid = (a + b) / 2, d = b - a
            let m = simd_float4x4.translation(SIMD3(mid.x, 0.02, mid.y)) * simd_float4x4.rotation(atan2f(-d.y, d.x), SIMD3(0, 1, 0))
            arrow.box(center: .zero, size: SIMD3(simd_length(d) + 0.1, 0.004, 0.12), transform: m)
        }
        arrowMaterial.writesToDepthBuffer = false
        forwardArrow.geometry = arrow.geometry(materials: [arrowMaterial])
        forwardArrow.castsShadow = false
        forwardArrow.renderingOrder = 3
        forwardArrow.isHidden = true
        root.addChildNode(forwardArrow)
        // Car body and slewing ring.
        chassis.add(SCNBox(width: 1.7, height: 0.3, length: 1.5, chamferRadius: 0.08), kit.dark, at: SCNVector3(0, 0.45, 0))
        chassis.add(SCNBox(width: 2.0, height: 0.12, length: 0.5, chamferRadius: 0.03), kit.dark, at: SCNVector3(0, 0.42, 0))
        let ring = SCNCylinder(radius: 0.72, height: 0.15)
        ring.radialSegmentCount = 40
        chassis.add(ring, kit.steel, at: SCNVector3(0, 0.675, 0))
    }

    /// Where shoe `s` (metres along the loop) is: (y, z) and its turn about x.
    static func loopPoint(_ s: Float) -> (y: Float, z: Float, angle: Float) {
        let L = loopLength, b = wheelBase, r = loopRadius, run = 2 * b, arc = Float.pi * r
        var u = fmodf(s, L); if u < 0 { u += L }
        if u < run { return (wheelY - r, -b + u, 0) }
        u -= run
        if u < arc { let t = u / r; return (wheelY - r * cosf(t), b + r * sinf(t), -t) }
        u -= arc
        if u < run { return (wheelY + r, b - u, -.pi) }
        u -= run
        let t = Float.pi + u / r
        return (wheelY - r * cosf(t), -b + r * sinf(t), -t)
    }

    /// Each track's travel since the start (metres, forward positive, `MachineVisual.leftTravel`/`rightTravel`): redraws
    /// the shoes and the wheels where it changed.
    func setTravel(left: Float, right: Float) {
        travel[0] = left; travel[1] = right
        let gauge = Float(g.trackGauge)
        for side in 0..<min(2, shoeMeshes.count) where travel[side] != drawnTravel[side] {
            drawnTravel[side] = travel[side]
            let mesh = shoeMeshes[side]
            let x = (side == 0 ? -1 : 1) * gauge / 2
            let pitch = Self.loopLength / Float(Self.shoeCount)
            let per = shoeTemplate.vertexCount
            for k in 0..<Self.shoeCount {
                let p = Self.loopPoint(Float(k) * pitch + travel[side])
                let c = cosf(p.angle), s = sinf(p.angle)
                for v in 0..<per {
                    let q = shoeTemplate.positions[v], n = shoeTemplate.normals[v]
                    let pos = SIMD3(x + q.x, p.y + q.y * c - q.z * s, p.z + q.y * s + q.z * c)
                    let nor = SIMD3(n.x, n.y * c - n.z * s, n.y * s + n.z * c)
                    mesh.set(k * per + v, pos, nor, shoeTemplate.uvs[v], SIMD4(1, 1, 1, 1))
                }
            }
            for w in wheels[side] { w.node.eulerAngles.x = CGFloat(-travel[side] / w.radius) }
        }
    }

    // MARK: House

    private func buildHouse(_ kit: Look.Kit) {
        // Deck, engine cover, tank, counterweight.
        house.add(SCNBox(width: 2.3, height: 0.16, length: 2.5, chamferRadius: 0.03), kit.dark, at: SCNVector3(0, 0.12, 0.35))
        house.add(SCNBox(width: 1.5, height: 0.95, length: 1.35, chamferRadius: 0.08), kit.amber, at: SCNVector3(0.4, 0.675, 0.575))
        house.add(SCNBox(width: 0.8, height: 0.75, length: 0.75, chamferRadius: 0.06), kit.amber, at: SCNVector3(0.75, 0.575, -0.525))
        house.add(SCNBox(width: 0.5, height: 0.03, length: 0.5, chamferRadius: 0.01), kit.dark, at: SCNVector3(0.75, 0.96, -0.55))
        // The counterweight in cast dark grey, with an amber band along its top, a grille, two tail lamps and a hook.
        let iron = Look.pbr(kit.ironImage, roughness: 0.6, metalness: 0.3, name: "counterweight")
        let counter = house.add(SCNBox(width: 2.3, height: 0.9, length: 0.6, chamferRadius: 0.22), iron, at: SCNVector3(0, 0.65, 1.48))
        counter.name = "counterweight"
        house.add(SCNBox(width: 2.32, height: 0.18, length: 0.62, chamferRadius: 0.06), kit.dark, at: SCNVector3(0, 0.3, 1.48))
        house.add(SCNBox(width: 2.0, height: 0.08, length: 0.02, chamferRadius: 0.005), kit.amber, at: SCNVector3(0, 0.98, 1.785), shadow: false)
        for k in 0..<5 {
            house.add(SCNBox(width: 0.7, height: 0.025, length: 0.02, chamferRadius: 0), kit.interior,
                      at: SCNVector3(0, 0.56 + CGFloat(k) * 0.06, 1.785), shadow: false)
        }
        for x in [-0.95, 0.95] as [CGFloat] {
            house.add(SCNBox(width: 0.16, height: 0.07, length: 0.02, chamferRadius: 0.01), Look.emissive(0x9A3A22, intensity: 0.8),
                      at: SCNVector3(x, 0.82, 1.785), shadow: false)
        }
        house.add(SCNTorus(ringRadius: 0.06, pipeRadius: 0.018), kit.steel, at: SCNVector3(0, 0.4, 1.8), euler: SCNVector3(CGFloat.pi / 2, 0, 0))
        // Panel seams on the engine cover's sides and back, and the hood's hinge line.
        for z in [0.15, 0.95] as [CGFloat] {
            house.add(SCNBox(width: 1.52, height: 0.9, length: 0.012, chamferRadius: 0), kit.interior, at: SCNVector3(0.4, 0.675, z), shadow: false)
        }
        house.add(SCNBox(width: 1.4, height: 0.012, length: 1.37, chamferRadius: 0), kit.interior, at: SCNVector3(0.4, 0.95, 0.575), shadow: false)
        // The hood: a darker panel with the grille.
        house.add(SCNBox(width: 1.0, height: 0.02, length: 0.75, chamferRadius: 0.01), kit.dark, at: SCNVector3(0.45, 1.152, 0.575), shadow: false)
        for k in 0..<6 {
            house.add(SCNBox(width: 0.9, height: 0.02, length: 0.05, chamferRadius: 0), kit.dark,
                      at: SCNVector3(0.45, 1.166, 0.3 + CGFloat(k) * 0.11), shadow: false)
        }
        // Exhaust and the railings on the engine cover (they give the machine its scale).
        house.add(SCNCylinder(radius: 0.05, height: 0.35), kit.steel, at: SCNVector3(0.85, 1.3, 1.0))
        house.add(SCNCylinder(radius: 0.062, height: 0.05), kit.dark, at: SCNVector3(0.85, 1.47, 1.0))
        for z in [0.0, 0.6, 1.2] as [CGFloat] {
            house.add(SCNCylinder(radius: 0.022, height: 0.32), kit.dark, at: SCNVector3(1.08, 1.3, z))
        }
        house.add(SCNCylinder(radius: 0.022, height: 1.24), kit.dark, at: SCNVector3(1.08, 1.46, 0.6), euler: SCNVector3(CGFloat.pi / 2, 0, 0))
        // A handrail across the back of the engine cover.
        for x in [-0.3, 1.08] as [CGFloat] {
            house.add(SCNCylinder(radius: 0.02, height: 0.3), kit.dark, at: SCNVector3(x, 1.3, 1.2))
        }
        house.add(SCNCylinder(radius: 0.02, height: 1.38), kit.dark, at: SCNVector3(0.39, 1.45, 1.2), euler: SCNVector3(0, 0, CGFloat.pi / 2))
        // A step and a hand hold by the cab door.
        house.add(SCNBox(width: 0.3, height: 0.04, length: 0.4, chamferRadius: 0.01), kit.dark, at: SCNVector3(-1.3, 0.05, 0.05))
        // The boom's foot: two plates round its pin, and the boom cylinder's lug at the deck's front.
        for x in [-0.24, 0.24] as [CGFloat] {
            house.add(SCNBox(width: 0.07, height: 0.7, length: 0.55, chamferRadius: 0.02), kit.dark, at: SCNVector3(x, 0.52, -0.5))
        }
        house.add(SCNBox(width: 0.3, height: 0.25, length: 0.25, chamferRadius: 0.02), kit.dark, at: SCNVector3(0, 0.3, -0.88))
    }

    private func buildCab(_ kit: Look.Kit, quality: GraphicsQuality) {
        house.addChildNode(cab)
        cab.name = "cab"
        let x0: CGFloat = -1.45, x1: CGFloat = -0.4, z0: CGFloat = -0.8, z1: CGFloat = 0.5, floorY: CGFloat = 0.2, roofY: CGFloat = 2.7
        let cx = (x0 + x1) / 2, cz = (z0 + z1) / 2, w = x1 - x0, l = z1 - z0
        // Lower body, roof, rear wall.
        cab.add(SCNBox(width: w, height: 0.48, length: l, chamferRadius: 0.04), kit.amber, at: SCNVector3(cx, floorY + 0.24, cz))
        cab.add(SCNBox(width: w + 0.06, height: 0.1, length: l + 0.1, chamferRadius: 0.035), kit.amber, at: SCNVector3(cx, roofY + 0.05, cz - 0.02))
        cab.add(SCNBox(width: w, height: roofY - floorY - 0.48, length: 0.05, chamferRadius: 0.01), kit.amber,
                at: SCNVector3(cx, (floorY + 0.48 + roofY) / 2, z1 - 0.025))
        // Pillars (dark frames): they are what the operator sees of the cab.
        let pillarH = roofY - floorY - 0.46
        for (px, pz) in [(x0 + 0.03, z0 + 0.03), (x1 - 0.03, z0 + 0.03), (x0 + 0.035, z1 - 0.06), (x1 - 0.035, z1 - 0.06)] {
            cab.add(SCNBox(width: 0.04, height: pillarH, length: 0.04, chamferRadius: 0.008), kit.dark,
                    at: SCNVector3(px, floorY + 0.46 + pillarH / 2, pz))
        }
        // The window frames: a sill under the front glass and a bar across the side doors.
        cab.add(SCNBox(width: w, height: 0.06, length: 0.06, chamferRadius: 0.01), kit.dark, at: SCNVector3(cx, floorY + 0.5, z0 + 0.03))
        cab.add(SCNBox(width: w, height: 0.07, length: 0.07, chamferRadius: 0.01), kit.dark, at: SCNVector3(cx, roofY - 0.03, z0 + 0.03))
        for px in [x0 + 0.025, x1 - 0.025] {
            cab.add(SCNBox(width: 0.05, height: 0.05, length: l, chamferRadius: 0.01), kit.dark, at: SCNVector3(px, roofY - 0.03, cz))
            cab.add(SCNBox(width: 0.05, height: 0.05, length: l, chamferRadius: 0.01), kit.dark, at: SCNVector3(px, 1.35, cz))
        }
        // Glass: one-sided panes facing out, tinted, see-through a little; from inside they are not drawn.
        func pane(_ width: CGFloat, _ height: CGFloat, at p: SCNVector3, yaw: CGFloat) {
            let plane = SCNPlane(width: width, height: height)
            plane.firstMaterial = kit.glass
            let n = cab.add(plane, nil, at: p, euler: SCNVector3(0, yaw, 0), shadow: false)
            n.renderingOrder = 5
        }
        let glassH = roofY - floorY - 0.55, glassY = floorY + 0.5 + glassH / 2
        pane(w - 0.08, glassH, at: SCNVector3(cx, glassY, z0 - 0.002), yaw: .pi)
        pane(l - 0.1, glassH, at: SCNVector3(x0 - 0.002, glassY, cz), yaw: -.pi / 2)
        pane(l - 0.1, glassH, at: SCNVector3(x1 + 0.002, glassY, cz), yaw: .pi / 2)
        // Inside: the seat, two consoles with sticks, the dashboard's edge.
        cab.add(SCNBox(width: 0.5, height: 0.14, length: 0.5, chamferRadius: 0.05), kit.interior, at: SCNVector3(cx, 0.95, 0.1))
        cab.add(SCNBox(width: 0.5, height: 0.75, length: 0.12, chamferRadius: 0.05), kit.interior, at: SCNVector3(cx, 1.35, 0.36))
        for px in [cx - 0.36, cx + 0.36] {
            cab.add(SCNBox(width: 0.16, height: 0.3, length: 0.5, chamferRadius: 0.03), kit.interior, at: SCNVector3(px, 0.95, 0.0))
            cab.add(SCNCylinder(radius: 0.022, height: 0.2), kit.dark, at: SCNVector3(px, 1.2, -0.15))
        }
        // The dashboard's top edge, high enough to show at the bottom of the cab view, with a small lit display.
        cab.add(SCNBox(width: w - 0.1, height: 0.05, length: 0.1, chamferRadius: 0.02), kit.interior, at: SCNVector3(cx, 1.72, z0 + 0.08))
        cab.add(SCNBox(width: 0.05, height: 0.3, length: 0.05, chamferRadius: 0.01), kit.interior, at: SCNVector3(cx, 1.55, z0 + 0.08))
        let screen = cab.add(SCNBox(width: 0.12, height: 0.08, length: 0.012, chamferRadius: 0.006), Look.emissive(0x8FA6B8, intensity: 0.5),
                             at: SCNVector3(cx + 0.25, 1.78, z0 + 0.1), shadow: false)
        screen.eulerAngles.x = -0.5
        // Roof: work lights, the beacon, an antenna.
        for px in [x0 + 0.15, x1 - 0.15] {
            cab.add(SCNBox(width: 0.16, height: 0.1, length: 0.08, chamferRadius: 0.02), kit.dark, at: SCNVector3(px, roofY + 0.15, z0 + 0.04))
            cab.add(SCNPlane(width: 0.13, height: 0.07), kit.workLamp, at: SCNVector3(px, roofY + 0.15, z0 - 0.001), euler: SCNVector3(0, CGFloat.pi, 0), shadow: false)
            let spot = workLight(range: 26, intensity: 70, outer: 70)
            spot.position = SCNVector3(px, roofY + 0.15, z0)
            spot.eulerAngles = SCNVector3(-0.45, px < cx ? 0.12 : -0.12, 0)
            cab.addChildNode(spot)
        }
        cab.add(SCNCylinder(radius: 0.07, height: 0.05), kit.dark, at: SCNVector3(x0 + 0.2, roofY + 0.125, z1 - 0.2))
        let dome = SCNSphere(radius: 0.07)
        dome.segmentCount = 16
        cab.add(dome, beaconMaterial, at: SCNVector3(x0 + 0.2, roofY + 0.17, z1 - 0.2), shadow: false)
        cab.add(SCNCylinder(radius: 0.008, height: 0.5), kit.dark, at: SCNVector3(x1 - 0.1, roofY + 0.35, z1 - 0.1), shadow: false)
    }

    private func workLight(range: CGFloat, intensity: CGFloat, outer: CGFloat) -> SCNNode {
        let light = SCNLight()
        light.type = .spot
        light.color = Look.color(0xFFE9CC)
        light.intensity = intensity
        light.spotInnerAngle = outer * 0.35
        light.spotOuterAngle = outer
        light.attenuationStartDistance = 2.5          // no blinding hot spot on the machine right under the lamp
        light.attenuationEndDistance = range
        light.attenuationFalloffExponent = 2
        light.castsShadow = false
        light.categoryBitMask = 1
        let node = SCNNode()
        node.light = light
        workLights.append(node)
        return node
    }

    // MARK: Boom, arm, cylinders

    private func buildBoomAndArm(_ kit: Look.Kit, quality: GraphicsQuality) {
        boom.position = SCNVector3(0, CGFloat(g.boomPivotHeight) - 0.75, -CGFloat(g.boomPivotForward))
        house.addChildNode(boom)
        let L = Float(g.boom)
        // A curved box section, deeper in the middle, narrowing to the tip.
        var shape = MeshBuilder()
        shape.loft([(0.24, 0.0, 0.34, 0.30), (-0.25, 0.06, 0.46, 0.34), (-0.3 * L, 0.18, 0.5, 0.34), (-0.42 * L, 0.22, 0.5, 0.34),
                    (-0.66 * L, 0.18, 0.42, 0.32), (-0.9 * L, 0.05, 0.32, 0.3), (-L - 0.18, 0.0, 0.26, 0.28)])
        // Lugs for the cylinders, and two hoses along the top.
        shape.box(center: SIMD3(0, -0.2, -1.8), size: SIMD3(0.2, 0.3, 0.2))
        shape.box(center: SIMD3(0, 0.5, -1.0), size: SIMD3(0.2, 0.2, 0.22))
        boom.addChildNode(node(shape, kit.amber))
        var hoses = MeshBuilder()
        let pts: [SIMD2<Float>] = [SIMD2(-0.3, 0.31), SIMD2(-0.3 * L, 0.45), SIMD2(-0.42 * L, 0.49), SIMD2(-0.66 * L, 0.41), SIMD2(-0.92 * L, 0.23)]
        for x in [-0.1, 0.1] as [Float] {
            for k in 0..<(pts.count - 1) {
                let a = pts[k], b = pts[k + 1]
                let mid = (a + b) / 2, d = b - a
                let m = simd_float4x4.translation(SIMD3(x, mid.y, mid.x)) * simd_float4x4.rotation(atan2f(-d.y, d.x), SIMD3(1, 0, 0))
                hoses.box(center: .zero, size: SIMD3(0.035, 0.035, simd_length(d) + 0.03), transform: m)
            }
        }
        boom.addChildNode(node(hoses, kit.interior, shadow: false))
        boom.add(SCNCylinder(radius: 0.13, height: 0.56), kit.steel, euler: SCNVector3(0, 0, CGFloat.pi / 2))
        boom.add(SCNCylinder(radius: 0.11, height: 0.44), kit.steel, at: SCNVector3(0, 0, -CGFloat(L)), euler: SCNVector3(0, 0, CGFloat.pi / 2))
        // A work light on the boom, looking along it at the work.
        boom.add(SCNBox(width: 0.14, height: 0.09, length: 0.08, chamferRadius: 0.02), kit.dark, at: SCNVector3(0, 0.55, -0.62 * CGFloat(L)))
        boom.add(SCNPlane(width: 0.11, height: 0.06), kit.workLamp, at: SCNVector3(0, 0.55, -0.62 * CGFloat(L) - 0.041), euler: SCNVector3(0, CGFloat.pi, 0), shadow: false)
        let spot = workLight(range: 18, intensity: 50, outer: 60)
        spot.position = SCNVector3(0, 0.55, -0.62 * CGFloat(L) - 0.05)
        spot.eulerAngles.x = -0.75
        boom.addChildNode(spot)

        arm.position = SCNVector3(0, 0, -CGFloat(L))
        boom.addChildNode(arm)
        let A = Float(g.arm)
        var armShape = MeshBuilder()
        armShape.loft([(0.56, 0.44, 0.2, 0.24), (0.15, 0.25, 0.5, 0.26), (-0.5, 0.05, 0.4, 0.26), (-0.85 * A, 0.0, 0.26, 0.24), (-A - 0.12, 0.0, 0.2, 0.22)])
        arm.addChildNode(node(armShape, kit.dark))
        arm.add(SCNCylinder(radius: 0.1, height: 0.38), kit.steel, euler: SCNVector3(0, 0, CGFloat.pi / 2))
        arm.add(SCNCylinder(radius: 0.08, height: 0.36), kit.steel, at: SCNVector3(0, 0.5, 0.4), euler: SCNVector3(0, 0, CGFloat.pi / 2))

        boomRam = HydraulicRam(parent: house, barrelLength: 1.12, radius: 0.085, kit: kit)
        armRam = HydraulicRam(parent: boom, barrelLength: 1.7, radius: 0.075, kit: kit)
    }

    private func node(_ mesh: MeshBuilder, _ material: SCNMaterial, shadow: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: mesh.geometry(materials: [material]))
        n.castsShadow = shadow
        return n
    }

    // MARK: Grapple

    /// The grapple, drawn as the core's own shapes (`Grapple`): the head (a capsule r 0.15 round the wrist), three tines
    /// (capsules r 0.04, 0.75 m, parallel to the axis from the hinge plane 0.15 m below the wrist to the jaw plane) at
    /// `Grapple.tineOffset(opening)` from the axis, and their links in the hinge plane. Nothing drawn sticks out of those
    /// shapes, so nothing drawn can cut into a pod the simulation keeps out of them. Above the wrist, the tilt pin, the yoke
    /// and the side-tilt pin stay inside the head's capsule.
    private func buildGrapple(_ kit: Look.Kit) {
        grapple.position = SCNVector3(0, 0, -CGFloat(g.arm))
        arm.addChildNode(grapple)
        // The tilt pin (across, about x), inside the head's capsule.
        grapple.add(SCNCylinder(radius: 0.075, height: 0.28), kit.steel, euler: SCNVector3(0, 0, CGFloat.pi / 2))
        grapple.addChildNode(sideTilt)
        // The yoke between the two pins and the side-tilt pin (about the grapple's y).
        sideTilt.add(SCNBox(width: 0.2, height: 0.2, length: 0.12, chamferRadius: 0.03), kit.dark, at: SCNVector3(0, 0, -0.02))
        sideTilt.add(SCNCylinder(radius: 0.06, height: 0.27), kit.steel, at: SCNVector3(0, 0, -0.02))
        sideTilt.addChildNode(rotator)
        // The head: the capsule itself, amber, with a darker rotator ring round its waist.
        let head = SCNCapsule(capRadius: CGFloat(Grapple.headRadius), height: 2 * CGFloat(Grapple.headRadius) - CGFloat(Grapple.headTop))
        head.radialSegmentCount = 32
        let headNode = rotator.add(head, kit.amber, at: SCNVector3(0, 0, CGFloat(-Grapple.headTop / 2)), euler: SCNVector3(CGFloat.pi / 2, 0, 0))
        headNode.name = "head"
        let ring = SCNCylinder(radius: CGFloat(Grapple.headRadius) - 0.004, height: 0.05)
        ring.radialSegmentCount = 32
        rotator.add(ring, kit.steel, at: SCNVector3(0, 0, -0.07), euler: SCNVector3(CGFloat.pi / 2, 0, 0))
        // Three tines and their links; placed by `pose` at the opening's offset.
        let r = CGFloat(Grapple.tineRadius), length = CGFloat(Grapple.tineLength)
        let tineShape = SCNCapsule(capRadius: r, height: length + 2 * r)
        tineShape.radialSegmentCount = 16
        tineShape.firstMaterial = kit.steel
        let linkShape = SCNCylinder(radius: r, height: 1)
        linkShape.radialSegmentCount = 12
        linkShape.firstMaterial = kit.dark
        for k in 0..<Grapple.tines {
            let around = SCNNode()
            around.eulerAngles.z = CGFloat(Double(k) * 2 * Double.pi / Double(Grapple.tines))
            rotator.addChildNode(around)
            let tine = SCNNode(geometry: tineShape)
            tine.eulerAngles.x = .pi / 2
            around.addChildNode(tine)
            let link = SCNNode(geometry: linkShape)
            link.eulerAngles.z = .pi / 2
            around.addChildNode(link)
            tines.append((tine, link))
        }
        placeTines(opening: 1)
    }

    /// The tines at `Grapple.tineOffset(opening)` from the axis, from the hinge plane to the jaw plane; the links from
    /// `Grapple.linkFrom` out to them.
    private func placeTines(opening: Double) {
        let offset = CGFloat(Grapple.tineOffset(opening)), hinge = CGFloat(Grapple.hinge)
        let mid = -(hinge + CGFloat(g.grapple)) / 2
        let from = CGFloat(Grapple.linkFrom)
        for (tine, link) in tines {
            tine.position = SCNVector3(offset, 0, mid)
            link.position = SCNVector3((from + offset) / 2, 0, -hinge)
            link.scale = SCNVector3(1, max(offset - from, 0.001), 1)
        }
    }

    /// The drawn tines' centre-line ends in the world (for the developer check).
    func tineEnds() -> [(top: SIMD3<Float>, tip: SIMD3<Float>)] {
        tines.map { item in
            let half = Float(Grapple.tineLength) / 2
            let a = item.tine.simdConvertPosition(SIMD3(0, half, 0), to: nil), b = item.tine.simdConvertPosition(SIMD3(0, -half, 0), to: nil)
            return (a, b)
        }
    }

    // MARK: Pose

    /// Puts every part where the state has it, with the weight's visual offsets (`MachineVisual`): the chassis' pitch and
    /// roll and the boom's bounce. Each track's shoes and wheels at their own travel.
    func pose(_ s: MachineState, visual v: MachineVisual) {
        root.position = SCNVector3(CGFloat(s.x), 0, CGFloat(s.z))
        root.eulerAngles.y = CGFloat(s.heading)
        chassis.eulerAngles = SCNVector3(CGFloat(v.pitch), 0, CGFloat(v.roll))
        house.eulerAngles.y = CGFloat(s.swing)
        boom.eulerAngles.x = CGFloat(s.boom + v.boomBounce)
        arm.eulerAngles.x = CGFloat(-s.arm)
        grapple.eulerAngles.x = CGFloat(s.tilt)
        sideTilt.eulerAngles.y = CGFloat(-s.side)
        rotator.eulerAngles.z = CGFloat(-s.turn)
        placeTines(opening: s.opening)
        setTravel(left: Float(v.leftTravel), right: Float(v.rightTravel))

        // The cylinders: the boom's from the deck to under the boom, the arm's from the boom's top to the arm's heel.
        let boomT = boom.simdTransform, armT = arm.simdTransform
        let boomEnd = boomT * SIMD4(Self.boomRamEnd, 1)
        boomRam.place(from: Self.boomRamBase, to: SIMD3(boomEnd.x, boomEnd.y, boomEnd.z))
        let armEnd = armT * SIMD4(Self.armRamEnd, 1)
        armRam.place(from: Self.armRamBase, to: SIMD3(armEnd.x, armEnd.y, armEnd.z))
    }
}
