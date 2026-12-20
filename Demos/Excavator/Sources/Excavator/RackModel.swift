import AppKit
import ExcavatorCore
import SceneKit
import simd

/// The cargo rack, built from the boxes the core gives (`Rack.boxes`): every box the simulation treats as solid is drawn as
/// a solid part (side walls and back as framed steel panels, the roof, the base, the lower cradle and the shelf), and
/// nothing is drawn where the grapple may pass (the slots' mouths are open). Our own plain design: dark steel, a frame of
/// square posts at the front, a lamp over each slot, a stencilled number beside it, dust at its feet.
@MainActor
final class RackModel {
    let root = SCNNode()
    /// The lamps over the slots (lit always: the rack's front is often in shadow).
    private let lamp: SCNMaterial

    init(kit: Look.Kit, textures t: SceneTextures) {
        root.name = "rack"
        let panel = Look.pbr(t.rackPanel, roughness: 0.6, metalness: 0.5, name: "rack panel")
        let frame = Look.pbr(t.darkPaint, roughness: 0.55, metalness: 0.4, name: "rack frame")
        let cradle = Look.pbr(0x2E3034, roughness: 0.5, metalness: 0.6, name: "rack cradle")
        lamp = Look.emissive(0xFFF4E6, intensity: 2.5)

        func vec(_ p: Point3) -> SIMD3<Float> { SIMD3(Float(p.x), Float(p.y), Float(p.z)) }
        for box in Rack.boxes {
            let lo = vec(box.min), hi = vec(box.max), size = hi - lo, centre = (lo + hi) / 2
            let material: SCNMaterial
            switch box.name {
            case "lower cradle", "shelf": material = cradle
            case "left wall", "right wall", "back": material = panel
            default: material = frame
            }
            let geometry = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.012)
            let node = root.add(geometry, material, at: SCNVector3(centre))
            node.name = box.name
        }
        // The front frame: posts on the walls' front edges, inside the walls' own boxes.
        let front = Float(Rack.front.z)
        for box in Rack.boxes where box.name == "left wall" || box.name == "right wall" {
            let x = Float((box.min.x + box.max.x) / 2)
            root.add(SCNBox(width: CGFloat(box.max.x - box.min.x), height: CGFloat(Rack.height), length: 0.08, chamferRadius: 0.01), frame,
                     at: SCNVector3(CGFloat(x), CGFloat(Rack.height / 2), CGFloat(front - 0.04)))
        }
        // The slots: a lamp at the back of each slot over the pod (deeper than any tine reaches) and the slot's number.
        for (slot, height) in Rack.slotHeights.enumerated() {
            let y = CGFloat(height) + 0.42
            let housing = SCNBox(width: 0.32, height: 0.05, length: 0.08, chamferRadius: 0.01)
            root.add(housing, frame, at: SCNVector3(CGFloat(Rack.front.x), y, CGFloat(front - 0.5)), shadow: false)
            let lens = SCNPlane(width: 0.28, height: 0.06)
            root.add(lens, lamp, at: SCNVector3(CGFloat(Rack.front.x), y - 0.026, CGFloat(front - 0.5)), euler: SCNVector3(CGFloat.pi / 2, 0, 0), shadow: false)
            let mark = SCNPlane(width: 0.22, height: 0.22)
            let stencil = Look.pbr(slot == 0 ? t.slotOne : t.slotTwo, roughness: 0.7)
            stencil.transparent.contents = slot == 0 ? t.slotOne : t.slotTwo
            stencil.writesToDepthBuffer = false
            mark.firstMaterial = stencil
            let x = CGFloat(Rack.front.x) - CGFloat(Rack.width / 2) + 0.1
            root.add(mark, nil, at: SCNVector3(x, CGFloat(height), CGFloat(front) + 0.001), shadow: false)
        }
        // A floodlight above the front: the slots are readable in the long shadows.
        let light = SCNLight()
        light.type = .spot
        light.color = Look.color(0xFFEBD2)
        light.intensity = 30
        light.spotInnerAngle = 30
        light.spotOuterAngle = 80
        light.attenuationStartDistance = 1.5
        light.attenuationEndDistance = 7
        light.attenuationFalloffExponent = 2
        light.categoryBitMask = 1
        let flood = SCNNode()
        flood.light = light
        flood.position = SCNVector3(CGFloat(Rack.front.x), CGFloat(Rack.height) + 0.25, CGFloat(front) + 1.6)
        MoonScene.aim(flood, along: SIMD3(0, -0.8, -1))
        root.addChildNode(flood)
        // Dust banked against its feet.
        let blob = SCNPlane(width: CGFloat(Rack.width) + 0.9, height: CGFloat(Rack.depth) + 0.9)
        let dust = SCNMaterial()
        dust.lightingModel = .constant
        dust.diffuse.contents = NSColor.black
        dust.transparent.contents = t.blob
        dust.transparency = 0.55
        dust.writesToDepthBuffer = false
        blob.firstMaterial = dust
        let feet = root.add(blob, nil, at: SCNVector3(CGFloat(Rack.front.x), 0.012, CGFloat(front - Float(Rack.depth) / 2)),
                            euler: SCNVector3(-CGFloat.pi / 2, 0, 0), shadow: false)
        feet.renderingOrder = 2
    }
}
