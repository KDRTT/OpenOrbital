import AppKit
import ExcavatorCore
import SceneKit
import simd

extension SCNNode {
    /// A round bar between two points (in this node's frame).
    @discardableResult
    func strut(from a: SIMD3<Float>, to b: SIMD3<Float>, radius: CGFloat, _ material: SCNMaterial, shadow: Bool = true) -> SCNNode {
        let d = b - a, length = simd_length(d)
        let c = SCNCylinder(radius: radius, height: CGFloat(length))
        c.radialSegmentCount = 12
        c.firstMaterial = material
        let n = SCNNode(geometry: c)
        n.simdPosition = (a + b) / 2
        n.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: d / length)
        n.castsShadow = shadow
        addChildNode(n)
        return n
    }
}

/// A prism with `sides` flat faces (u across each face, v down its height), for the lander's body.
func prism(sides: Int, radius: Float, bottom: Float, top: Float, start: Float, uRepeat: Float = 1) -> MeshBuilder {
    var m = MeshBuilder()
    for k in 0..<sides {
        let a0 = start + Float(k) / Float(sides) * 2 * .pi, a1 = start + Float(k + 1) / Float(sides) * 2 * .pi
        let p0 = SIMD3(cosf(a0) * radius, 0, sinf(a0) * radius), p1 = SIMD3(cosf(a1) * radius, 0, sinf(a1) * radius)
        let v = (top - bottom) / (2 * .pi * radius / Float(sides)) * uRepeat
        m.quad(p1 + SIMD3(0, bottom, 0), p0 + SIMD3(0, bottom, 0), p0 + SIMD3(0, top, 0), p1 + SIMD3(0, top, 0),
               uv: (SIMD2(0, v), SIMD2(uRepeat, v), SIMD2(uRepeat, 0), SIMD2(0, 0)))
    }
    return m
}

/// The lander beside the pad: our own plain design. An octagonal body in crinkled foil on four legs with footpads, a white
/// upper module with a small dish, an engine bell, a hatch and a cargo rack on the side towards the pad, a few lamps, and
/// the engine's plume at lift-off.
@MainActor
final class LanderModel {
    let root = SCNNode()
    private let plumeNode = SCNNode(), plumeCore = SCNNode(), nozzleGlow = SCNNode()
    private let plumeMaterial: SCNMaterial, coreMaterial: SCNMaterial, nozzleMaterial: SCNMaterial
    let floodlight = SCNNode()
    private let plumeLight = SCNNode()

    init(kit: Look.Kit, textures t: SceneTextures) {
        root.name = "lander"
        root.position = SCNVector3(CGFloat(CargoTask.lander.x), 0, CGFloat(CargoTask.lander.z))
        let toward = Float(atan2(CargoTask.pad.z - CargoTask.lander.z, CargoTask.pad.x - CargoTask.lander.x))
        func dir(_ a: Float) -> SIMD3<Float> { SIMD3(cosf(a), 0, sinf(a)) }

        // Body: an octagon with a face towards the pad.
        let body = prism(sides: 8, radius: 1.0, bottom: 1.15, top: 2.35, start: toward + .pi / 8, uRepeat: 1)
        root.addChildNode(SCNNode(geometry: body.geometry(materials: [kit.foil])))
        for y in [1.15, 2.35] as [CGFloat] {
            let deck = SCNCylinder(radius: 1.02, height: 0.06)
            deck.radialSegmentCount = 8
            let n = root.add(deck, kit.whitePaint, at: SCNVector3(0, y, 0))
            n.eulerAngles.y = CGFloat(-(toward + .pi / 8)) + .pi / 2
        }
        // Upper module, its radiator bands, a low dome and the dish.
        let upper = SCNCylinder(radius: 0.72, height: 0.85)
        upper.radialSegmentCount = 32
        root.add(upper, kit.whitePaint, at: SCNVector3(0, 2.8, 0))
        let band = SCNCylinder(radius: 0.726, height: 0.02)
        band.radialSegmentCount = 32
        root.add(band, kit.burnt, at: SCNVector3(0, 2.9, 0), shadow: false)
        root.add(SCNCone(topRadius: 0.32, bottomRadius: 0.72, height: 0.28), kit.whitePaint, at: SCNVector3(0, 3.36, 0))
        root.strut(from: SIMD3(0, 3.5, 0), to: SIMD3(0, 3.85, 0), radius: 0.025, kit.burnt)
        let dish = root.add(SCNCone(topRadius: 0.24, bottomRadius: 0.03, height: 0.1), kit.whitePaint, at: SCNVector3(0, 3.92, 0))
        dish.eulerAngles = SCNVector3(0.5, 0, 0.3)
        // Engine: throat and bell.
        root.add(SCNCylinder(radius: 0.22, height: 0.18), kit.burnt, at: SCNVector3(0, 1.08, 0))
        let bell = SCNCone(topRadius: 0.17, bottomRadius: 0.44, height: 0.55)
        bell.radialSegmentCount = 32
        root.add(bell, kit.burnt, at: SCNVector3(0, 0.72, 0))
        // Tanks under the body, between the legs.
        for k in 0..<4 {
            let p = dir(toward + .pi / 4 + Float(k) * .pi / 2) * 0.55
            let tank = SCNSphere(radius: 0.3)
            tank.segmentCount = 24
            root.add(tank, kit.foil, at: SCNVector3(CGFloat(p.x), 0.95, CGFloat(p.z)))
        }
        // Legs: a main strut to a footpad, two side struts to its knee.
        for k in 0..<4 {
            let a = toward + Float(k) * .pi / 2
            let out = dir(a), side = SIMD3(-out.z, 0, out.x)
            let top = out * 0.95 + SIMD3(0, 1.5, 0), foot = out * 1.85 + SIMD3(0, 0.14, 0)
            root.strut(from: top, to: foot, radius: 0.055, kit.burnt)
            let knee = top + (foot - top) * 0.5
            for s in [-1, 1] as [Float] { root.strut(from: out * 0.78 + side * (0.32 * s) + SIMD3(0, 1.15, 0), to: knee, radius: 0.03, kit.burnt) }
            root.add(SCNCylinder(radius: 0.25, height: 0.05), kit.burnt, at: SCNVector3(CGFloat(foot.x), 0.025, CGFloat(foot.z)))
            root.add(SCNCone(topRadius: 0.07, bottomRadius: 0.2, height: 0.1), kit.burnt, at: SCNVector3(CGFloat(foot.x), 0.1, CGFloat(foot.z)))
        }
        // The hatch on the face towards the pad, its lamps, and the cargo rack below it.
        let face = dir(toward) * 0.93
        let hatch = root.add(SCNBox(width: 0.62, height: 0.72, length: 0.03, chamferRadius: 0.02), kit.whitePaint,
                             at: SCNVector3(CGFloat(face.x), 1.72, CGFloat(face.z)))
        hatch.simdOrientation = simd_quatf(angle: .pi / 2 - toward, axis: SIMD3(0, 1, 0))
        let handle = root.add(SCNBox(width: 0.2, height: 0.04, length: 0.03, chamferRadius: 0.01), kit.burnt,
                              at: SCNVector3(CGFloat(face.x * 1.025), 1.6, CGFloat(face.z * 1.025)))
        handle.simdOrientation = hatch.simdOrientation
        let side = SIMD3(-sinf(toward), 0, cosf(toward))
        for s in [-1, 1] as [Float] {
            let p = face * 1.02 + side * (0.42 * s)
            let lamp = SCNSphere(radius: 0.035)
            root.add(lamp, Look.emissive(0xFFF4E6, intensity: 4), at: SCNVector3(CGFloat(p.x), 2.2, CGFloat(p.z)), shadow: false)
        }
        for i in 0..<3 {
            let a = toward + Float(i - 1) * 0.75
            let out = dir(a), tangent = SIMD3(-out.z, 0, out.x)
            let posts = [out * 0.98 + tangent * 0.22, out * 0.98 - tangent * 0.22]
            for p in posts { root.strut(from: p + SIMD3(0, 0.06, 0), to: p + SIMD3(0, 1.15, 0), radius: 0.025, kit.burnt) }
            for y in [0.22, 0.62] as [Float] {
                root.strut(from: posts[0] + SIMD3(0, y, 0), to: posts[1] + SIMD3(0, y, 0), radius: 0.02, kit.burnt)
            }
        }
        // A floodlight over the hatch lights the pad.
        let light = SCNLight()
        light.type = .spot
        light.color = Look.color(0xFFEBD2)
        light.intensity = 40
        light.spotInnerAngle = 25
        light.spotOuterAngle = 75
        light.attenuationEndDistance = 14
        light.attenuationFalloffExponent = 2
        light.categoryBitMask = 1
        floodlight.light = light
        floodlight.simdPosition = face * 1.05 + SIMD3(0, 2.45, 0)
        MoonScene.aim(floodlight, along: SIMD3(cosf(toward) * 4.6, -2.4, sinf(toward) * 4.6))
        root.addChildNode(floodlight)

        // The plume (hidden until the engine burns): a soft cone and a hotter core under the bell, and a glow at its mouth.
        plumeMaterial = Look.emissive(0xFFE2B8, intensity: 1.4, image: t.plume, additive: true)
        coreMaterial = Look.emissive(0xFFF6EA, intensity: 3, image: t.plume, additive: true)
        nozzleMaterial = Look.emissive(0xFFE6C4, intensity: 3, image: t.glow, additive: true)
        for (node, top, bottom, material) in [(plumeNode, 0.42, 1.5, plumeMaterial), (plumeCore, 0.3, 0.45, coreMaterial)] as [(SCNNode, CGFloat, CGFloat, SCNMaterial)] {
            let cone = SCNCone(topRadius: top, bottomRadius: bottom, height: 1)
            cone.radialSegmentCount = 32
            material.isDoubleSided = true
            cone.materials = [material, material, material]
            let inner = SCNNode(geometry: cone)
            inner.position = SCNVector3(0, -0.5, 0)
            inner.castsShadow = false
            node.addChildNode(inner)
            node.position = SCNVector3(0, 0.45, 0)
            node.isHidden = true
            node.castsShadow = false
            root.addChildNode(node)
        }
        let pl = SCNLight()
        pl.type = .omni
        pl.color = Look.color(0xFFD9A8)
        pl.intensity = 0
        pl.attenuationStartDistance = 1
        pl.attenuationEndDistance = 12
        pl.attenuationFalloffExponent = 2
        pl.categoryBitMask = 1 | MoonScene.machineCategory
        plumeLight.light = pl
        plumeLight.position = SCNVector3(0, 0.1, 0)
        root.addChildNode(plumeLight)
        let glowPlane = SCNPlane(width: 1.6, height: 1.6)
        glowPlane.firstMaterial = nozzleMaterial
        nozzleGlow.geometry = glowPlane
        nozzleGlow.constraints = [SCNBillboardConstraint()]
        nozzleGlow.position = SCNVector3(0, 0.4, 0)
        nozzleGlow.isHidden = true
        nozzleGlow.castsShadow = false
        root.addChildNode(nozzleGlow)
    }

    /// The engine: 0 off … 1 full; `flicker` 0…1 varies it a little from frame to frame.
    /// The engine: `level` is the thrust (0 off … 1 full), `flash` the ignition's flash (1 → 0), `flicker` 0…1 varies it
    /// a little from frame to frame. The plume lights the ground under the lander.
    func plume(level: Double, flash: Double, flicker: Double) {
        let on = level > 0.01 || flash > 0.01
        plumeNode.isHidden = !on; plumeCore.isHidden = !on; nozzleGlow.isHidden = !on
        plumeLight.light?.intensity = on ? CGFloat(120 * level + 400 * flash) : 0
        guard on else { return }
        let l = CGFloat(min(max(level, 0), 1)), f = CGFloat(flicker) + CGFloat(flash) * 2
        plumeNode.scale = SCNVector3(1, 1.2 + 2.6 * l + 0.2 * f, 1)
        plumeCore.scale = SCNVector3(1, 0.6 + 1.0 * l + 0.1 * f, 1)
        plumeMaterial.emission.intensity = 1.2 * l * (0.9 + 0.2 * f)
        coreMaterial.emission.intensity = 3 * l
        nozzleMaterial.emission.intensity = 2.5 * l * (0.85 + 0.3 * f)
    }
}

/// The cargo pad: a sintered disc with its markings and a ring of lamps that light up while a held pod is above it.
@MainActor
final class PadModel {
    let root = SCNNode()
    private let lens: SCNMaterial
    private let light = SCNNode()

    init(kit: Look.Kit, textures t: SceneTextures) {
        let pad = CargoTask.pad, r = Float(CargoTask.padRadius), h = Float(CargoTask.padHeight)
        root.name = "pad"
        root.position = SCNVector3(CGFloat(pad.x), 0, CGFloat(pad.z))
        let side = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
        side.radialSegmentCount = 72
        let sideMaterial = Look.pbr(0x55585D, roughness: 0.85)
        side.materials = [sideMaterial, sideMaterial, sideMaterial]
        root.add(side, nil, at: SCNVector3(0, CGFloat(h / 2), 0))
        // The top: a disc mesh with the markings image.
        var top = MeshBuilder()
        let n = 72
        let centre = top.vertex(SIMD3(0, h + 0.001, 0), SIMD3(0, 1, 0), SIMD2(0.5, 0.5))
        for k in 0...n {
            let a = Float(k) / Float(n) * 2 * .pi
            _ = top.vertex(SIMD3(cosf(a) * r, h + 0.001, sinf(a) * r), SIMD3(0, 1, 0), SIMD2(0.5 + cosf(a) * 0.5, 0.5 + sinf(a) * 0.5))
        }
        for k in 0..<n { top.triangle(centre, UInt32(k + 2), UInt32(k + 1)) }
        let topMaterial = Look.pbr(t.padTop, roughness: 0.8)
        root.addChildNode(SCNNode(geometry: top.geometry(materials: [topMaterial])))
        // Sixteen lamps round the edge.
        lens = Look.emissive(0xF2A93B, intensity: 0.15)
        let housing = SCNCylinder(radius: 0.07, height: 0.05)
        housing.firstMaterial = kit.dark
        let dome = SCNSphere(radius: 0.045)
        dome.segmentCount = 12
        dome.firstMaterial = lens
        for k in 0..<16 {
            let a = CGFloat(k) / 16 * 2 * .pi
            let p = SCNVector3(cos(a) * CGFloat(r - 0.14), CGFloat(h) + 0.025, sin(a) * CGFloat(r - 0.14))
            let house = SCNNode(geometry: housing)
            house.position = p
            root.addChildNode(house)
            let bulb = SCNNode(geometry: dome)
            bulb.position = SCNVector3(p.x, p.y + 0.02, p.z)
            bulb.castsShadow = false
            root.addChildNode(bulb)
        }
        let l = SCNLight()
        l.type = .omni
        l.color = Look.color(0xF2A93B)
        l.intensity = 0
        l.attenuationEndDistance = 4.5
        l.attenuationFalloffExponent = 2
        l.categoryBitMask = 1
        light.light = l
        light.position = SCNVector3(0, 0.6, 0)
        root.addChildNode(light)
    }

    /// Lit while a held pod is over the pad; `pulse` 0…1 breathes the lamps a little.
    func lit(_ on: Bool, pulse: Double) {
        lens.emission.intensity = on ? CGFloat(4 + 2 * pulse) : 0.12
        light.light?.intensity = on ? 20 : 0
    }
}

/// A cargo pod: a light canister with a dark frame, ribs, a band and a lifting eye; an amber rim and a halo on the ground
/// while Grip would hold it.
@MainActor
final class PodModel {
    let root = SCNNode()
    let glow = SCNNode(), halo = SCNNode()
    /// The yaw it was last held at (pods have no orientation in the simulation yet).
    var yaw: Double = 0

    /// Inside `root` (placed at the pod's centre, turned to its axis): the turn about its own axis.
    let spinNode = SCNNode()
    /// The rims round its top and its foot (a racked pod shows only the one round the end that sticks out).
    private var rims: [SCNNode] = []

    init(kit: Look.Kit, parts: PodParts) {
        root.name = "pod"
        root.addChildNode(spinNode)
        spinNode.addChildNode(SCNNode(geometry: parts.body))
        for y in [-0.325, 0.325] as [CGFloat] { spinNode.add(parts.rim, nil, at: SCNVector3(0, y, 0)) }
        spinNode.addChildNode(SCNNode(geometry: parts.frame))
        spinNode.add(parts.band, nil, at: SCNVector3(0, 0.14, 0))
        spinNode.add(parts.lug, nil, at: SCNVector3(0, 0.334, 0))         // flat on the lid: nothing above the pod's shape
        for y in [0.33, -0.33] as [CGFloat] {
            let n = SCNNode(geometry: parts.glowRing)
            n.position = SCNVector3(0, y, 0)
            n.castsShadow = false
            glow.addChildNode(n)
            rims.append(n)
        }
        glow.isHidden = true
        root.addChildNode(glow)
        halo.geometry = parts.halo
        halo.eulerAngles.x = -.pi / 2
        halo.castsShadow = false
        halo.isHidden = true
        halo.renderingOrder = 2
    }

    /// In reach: the rims (only the outer end's for a racked pod) and, on the ground, the halo.
    func showReach(_ on: Bool, racked: Bool) {
        glow.isHidden = !on
        rims[1].isHidden = racked
        halo.isHidden = !on || racked
    }

    /// The shared geometry of all pods.
    struct PodParts {
        let body, rim, frame, band, lug, glowRing, halo: SCNGeometry
        let glowMaterial: SCNMaterial, haloMaterial: SCNMaterial

        @MainActor init(kit: Look.Kit, textures t: SceneTextures) {
            let r = Float(Pod.radius)
            let b = SCNCylinder(radius: CGFloat(r) - 0.035, height: CGFloat(Pod.height) - 0.1)
            b.radialSegmentCount = 36
            b.materials = [kit.pod, kit.pod, kit.pod]
            body = b
            let rim = SCNCylinder(radius: CGFloat(r), height: 0.05)
            rim.radialSegmentCount = 36
            rim.firstMaterial = kit.podDark
            self.rim = rim
            var f = MeshBuilder()
            for k in 0..<8 {
                let a = Float(k) / 8 * 2 * .pi
                let m = simd_float4x4.translation(SIMD3(cosf(a) * (r - 0.02), 0, sinf(a) * (r - 0.02))) * simd_float4x4.rotation(-a, SIMD3(0, 1, 0))
                f.box(center: .zero, size: SIMD3(0.035, 0.62, 0.05), transform: m)
            }
            frame = f.geometry(materials: [kit.podDark])
            let band = SCNCylinder(radius: CGFloat(r) - 0.03, height: 0.08)
            band.radialSegmentCount = 36
            band.firstMaterial = Look.pbr(0x2A2C30, roughness: 0.5)
            self.band = band
            let lug = SCNTorus(ringRadius: 0.1, pipeRadius: 0.016)
            lug.firstMaterial = kit.podDark
            self.lug = lug
            glowMaterial = Look.emissive(0xF2A93B, intensity: 6)
            let ring = SCNTorus(ringRadius: CGFloat(r) + 0.04, pipeRadius: 0.022)
            ring.ringSegmentCount = 48
            ring.firstMaterial = glowMaterial
            glowRing = ring
            haloMaterial = Look.emissive(0xF2A93B, intensity: 3, image: t.halo, additive: true)
            let plane = SCNPlane(width: CGFloat(r) * 4, height: CGFloat(r) * 4)
            plane.firstMaterial = haloMaterial
            halo = plane
        }
    }
}

/// The drop line (a thin beam from the jaws or the held pod straight down) and the reticle where it meets the ground: white
/// while it points at nothing in particular, amber at a pod (empty) or at the pad (holding).
@MainActor
final class DropMarker {
    let beam = SCNNode(), beamGlow = SCNNode(), reticle = SCNNode()
    private let whiteBeam = Look.emissive(0xFFFFFF, intensity: 1.2), amberBeam = Look.emissive(0xF2A93B, intensity: 3)
    private let whiteGlow: SCNMaterial, amberGlow: SCNMaterial, whiteReticle: SCNMaterial, amberReticle: SCNMaterial

    init(textures t: SceneTextures) {
        whiteGlow = Look.emissive(0xFFFFFF, intensity: 0.12, additive: true)
        amberGlow = Look.emissive(0xF2A93B, intensity: 0.35, additive: true)
        whiteReticle = Look.emissive(0xFFFFFF, intensity: 1.0, image: t.reticle, additive: true)
        amberReticle = Look.emissive(0xF2A93B, intensity: 2.6, image: t.reticle, additive: true)
        let rod = SCNCylinder(radius: 0.009, height: 1)
        rod.radialSegmentCount = 8
        beam.geometry = rod
        let soft = SCNCylinder(radius: 0.035, height: 1)
        soft.radialSegmentCount = 12
        beamGlow.geometry = soft
        let plane = SCNPlane(width: 0.9, height: 0.9)
        reticle.geometry = plane
        reticle.eulerAngles.x = -.pi / 2
        for n in [beam, beamGlow, reticle] { n.castsShadow = false; n.renderingOrder = 3 }
    }

    var nodes: [SCNNode] { [beam, beamGlow, reticle] }

    func show(_ visible: Bool) { for n in nodes { n.isHidden = !visible } }

    func place(top: SIMD3<Float>, bottom: Float, amber: Bool, spin: Double) {
        beam.geometry?.firstMaterial = amber ? amberBeam : whiteBeam
        beamGlow.geometry?.firstMaterial = amber ? amberGlow : whiteGlow
        reticle.geometry?.firstMaterial = amber ? amberReticle : whiteReticle
        let length = max(top.y - bottom, 0.01)
        for n in [beam, beamGlow] {
            n.simdScale = SIMD3(1, length, 1)
            n.simdPosition = SIMD3(top.x, bottom + length / 2, top.z)
        }
        reticle.simdPosition = SIMD3(top.x, bottom + 0.012, top.z)
        reticle.simdOrientation = simd_quatf(angle: Float(spin), axis: SIMD3(0, 1, 0)) * simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0))
        reticle.scale = amber ? SCNVector3(1.15, 1.15, 1.15) : SCNVector3(1, 1, 1)
    }
}
