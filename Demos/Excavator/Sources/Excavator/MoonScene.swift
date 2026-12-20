import AppKit
import ExcavatorCore
import SceneKit
import simd

/// The 3D scene: the Moon as photographs show it, with a small machine on it. One hard, low sun with long, nearly black
/// shadows; a faint cool earthshine; no atmosphere. Regolith with procedural relief, craters, rocks, low hills; a black sky
/// with stars, the Earth and the sun. The excavator, three pods, the pad and a lander, and a few cheap effects. Everything is
/// built in code at start-up (no model or image files). SceneKit's frame is the machine's (x right, y up, the machine
/// starts facing −z), so its state maps one to one.
///
/// The parts live in their own files: `SceneTextures` (noise and every texture), `SceneMaterials` (materials and mesh
/// building), `SceneTerrain` (ground, craters, rocks, hills, sky), `ExcavatorModel`, `LanderModel` (lander, pad, pods, the
/// drop marker), `RackModel` and `SceneEffects` (dust, track marks, lift-off).
@MainActor
final class MoonScene {
    let scene = SCNScene()
    let camera = SCNNode()
    /// Both cameras; the window feeds it the mouse (drag, scroll, pinch, double click) and the keys.
    var rig = CameraRig()
    let quality: GraphicsQuality

    private let textures: SceneTextures
    private let kit: Look.Kit
    private let machine: ExcavatorModel
    private let lander: LanderModel
    private let pad: PadModel
    private let rack: RackModel
    private var pods: [PodModel] = []
    private let drop: DropMarker
    private let effects: SceneEffects
    private let sky: SCNNode
    private let geometry: MachineGeometry
    /// Seconds of scene time (drives the beacon, the pad's pulse, the plume's flicker); 0 in pictures.
    private var clock = 0.0
    private var settled = false
    /// The camera's shake after a hard stop (m, damped) and the ignition's flash (1 → 0 in 0.4 s).
    private var shake = 0.0, shakeTime = 0.0, ignitionFlash = 0.0
    /// The tracks' forward arrow, 0 … 1.
    private var forwardStrength = 0.0

    /// Seconds spent building the scene, and the textures' share (printed with `EXCAVATOR_TIMING=1`).
    static var buildSeconds = 0.0
    /// The machine's own light category: lights that may reach it include this bit.
    static let machineCategory = 4

    init(geometry g: MachineGeometry) {
        let start = Date()
        geometry = g
        quality = GraphicsQuality.current
        textures = SceneTextures.shared(low: quality.low)
        kit = Look.kit(textures)
        machine = ExcavatorModel(geometry: g, kit: kit, textures: textures, quality: quality)
        lander = LanderModel(kit: kit, textures: textures)
        pad = PadModel(kit: kit, textures: textures)
        rack = RackModel(kit: kit, textures: textures)
        drop = DropMarker(textures: textures)
        effects = SceneEffects(textures: textures, quality: quality)
        sky = Terrain.sky(textures: textures)

        let root = scene.rootNode
        scene.background.contents = NSColor.black
        scene.lightingEnvironment.contents = textures.environment
        scene.lightingEnvironment.intensity = 0.5
        buildLights(root)
        Terrain.build(root, textures: textures, kit: kit, quality: quality)
        root.addChildNode(sky)
        root.addChildNode(pad.root)
        root.addChildNode(rack.root)
        root.addChildNode(lander.root)
        root.addChildNode(machine.root)
        // The machine is lit by the sun, the earthshine and the sky, never by its own work lights (they sit right on it).
        machine.root.enumerateHierarchy { node, _ in node.categoryBitMask = Self.machineCategory }
        let parts = PodModel.PodParts(kit: kit, textures: textures)
        for _ in CargoTask.starts {
            let pod = PodModel(kit: kit, parts: parts)
            root.addChildNode(pod.root)
            root.addChildNode(pod.halo)
            pods.append(pod)
        }
        for n in drop.nodes { root.addChildNode(n) }
        root.addChildNode(effects.markNode)
        root.addChildNode(effects.particleNode)
        root.addChildNode(effects.sheet)
        contactShadows(root)
        seedTrail()

        let cam = SCNCamera()
        cam.fieldOfView = 50
        cam.zNear = 0.05
        cam.zFar = 4000
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = -0.85
        cam.averageGray = 0.18
        cam.whitePoint = 3.0
        cam.minimumExposure = -15
        cam.maximumExposure = 15
        cam.contrast = 0.08
        cam.saturation = 1.0
        cam.vignettingIntensity = 0.35
        cam.vignettingPower = 1.0
        if !quality.low {
            cam.bloomIntensity = 0.8
            cam.bloomThreshold = 2.2
            cam.bloomBlurRadius = 10
            cam.screenSpaceAmbientOcclusionIntensity = 1.1
            cam.screenSpaceAmbientOcclusionRadius = 0.6
            cam.screenSpaceAmbientOcclusionNormalThreshold = 0.3
            cam.screenSpaceAmbientOcclusionDepthThreshold = 0.25
            cam.screenSpaceAmbientOcclusionBias = 0.03
        }
        camera.camera = cam
        root.addChildNode(camera)
        Self.buildSeconds = Date().timeIntervalSince(start)
        if ProcessInfo.processInfo.environment["EXCAVATOR_TIMING"] != nil {
            print(String(format: "scene: built in %.3f s (textures %.3f s, generated once per process)", Self.buildSeconds, textures.seconds))
        }
    }

    private func buildLights(_ root: SCNNode) {
        // The sun: hard and low. Cascaded shadow maps cover the whole site without shimmering much as the camera moves.
        let sun = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.color = Look.color(0xFFF6EC)
        light.intensity = 2600
        light.castsShadow = true
        light.shadowColor = NSColor.black
        light.shadowMode = .forward
        light.shadowMapSize = quality.low ? CGSize(width: 1024, height: 1024) : CGSize(width: 2048, height: 2048)
        light.shadowCascadeCount = quality.low ? 2 : 4
        light.maximumShadowDistance = quality.low ? 45 : 80
        light.shadowCascadeSplittingFactor = 0.55
        light.shadowSampleCount = quality.low ? 1 : 6
        light.shadowRadius = 1.2
        light.shadowBias = 0.6
        light.automaticallyAdjustsShadowProjection = true
        light.categoryBitMask = 1 | Self.machineCategory
        sun.light = light
        Self.aim(sun, along: -Terrain.sun)
        root.addChildNode(sun)
        // Earthshine: a faint, cool fill from the Earth's side, so faces in shadow keep a little form.
        let shine = SCNNode()
        let fill = SCNLight()
        fill.type = .directional
        fill.color = Look.color(0xC9D3E6)
        fill.intensity = 80
        fill.categoryBitMask = 1 | Self.machineCategory
        shine.light = fill
        Self.aim(shine, along: -simd_normalize(Terrain.earth + SIMD3(0, 0.3, 0)))
        root.addChildNode(shine)
    }

    /// Turns a light's node so it shines along `d` (a light shines along its node's −z).
    static func aim(_ node: SCNNode, along d: SIMD3<Float>) {
        let n = simd_normalize(d)
        node.eulerAngles = SCNVector3(CGFloat(asin(n.y)), CGFloat(atan2(-n.x, -n.z)), 0)
    }

    /// Soft dark patches where things meet the ground: under the machine (it moves with it) and the lander's feet.
    private func contactShadows(_ root: SCNNode) {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.black
        m.transparent.contents = textures.blob
        m.writesToDepthBuffer = false
        m.transparency = 0.75
        let under = SCNPlane(width: 3.0, height: 4.3)
        under.firstMaterial = m
        let n = SCNNode(geometry: under)
        n.eulerAngles.x = -.pi / 2
        n.position = SCNVector3(0, 0.012, 0)
        n.castsShadow = false
        n.renderingOrder = 2
        machine.root.addChildNode(n)
    }

    /// The trail the machine came in on, before the start: track marks from behind it.
    private func seedTrail() {
        var points: [(x: Double, z: Double)] = []
        for k in 0...90 {
            let t = Double(k) / 90
            points.append((x: -2.2 * sin(t * .pi) * (1 - t) - 3 * (1 - t) * (1 - t), z: 18 * (1 - t)))
        }
        for k in 0..<points.count {
            let a = points[max(k - 1, 0)], b = points[min(k + 1, points.count - 1)]
            let heading = atan2(-(b.x - a.x), -(b.z - a.z))
            effects.trackMarks(x: points[k].x, z: points[k].z, heading: heading, gauge: geometry.trackGauge)
        }
    }

    // MARK: Events → effects

    /// One event of the simulation's last step (`site.events`) turned into an effect.
    private func handle(_ event: SiteEvent, site: Site) {
        func v(_ p: Point3) -> SIMD3<Float> { SIMD3(Float(p.x), Float(p.y), Float(p.z)) }
        switch event {
        case .podLanded(_, let at, let speed, let on):
            // Regolith flies; off a pod, the lander or the machine only a little dust shaken loose.
            let dusty = on == .ground || on == .pad
            effects.impact(at: v(at), speed: Float(speed) * (dusty ? 1 : 0.35))
        case .podBounced(_, let at, let speed):
            effects.impact(at: v(at), speed: Float(speed) * 0.5)
        case .podHitByTracks(_, let at, let speed):
            effects.scrape(at: v(at), speed: Float(max(speed, 0.5)))
        case .podHitByGrapple(_, let at, let speed), .podsCollided(_, _, let at, let speed):
            effects.knock(at: v(at), speed: Float(speed))
        case .podLeftRack(let pod):
            // A little dust trickles from the slot's mouth.
            let slot = Rack.slotHeights.indices.min { abs(Rack.slotHeights[$0] - site.task.pods[pod].position.y) < abs(Rack.slotHeights[$1] - site.task.pods[pod].position.y) } ?? 0
            effects.trickle(at: SIMD3(Float(Rack.front.x), Float(Rack.slotHeights[slot]) - 0.33, Float(Rack.front.z) - 0.05))
        case .liftOff(.ignition):
            ignitionFlash = 1
        case .stoppedHard(let speed):
            shake = min(0.04, 0.02 * speed)
        case .podAtRest, .jawsClosed, .podReleased, .tracks, .liftOff, .limitHit:
            break                                                   // sounds, when the demo has them; the boom's kick is in `visual`
        }
    }

    // MARK: Update

    /// Shows the site. `seconds` is the frame's time: it smooths the camera and runs the effects; 0 (a picture) puts the
    /// camera in place at once and plays the effects that belong to the moment (dust behind moving tracks, a landing that
    /// just happened) from a fixed seed, so pictures are repeatable. Everything is drawn where the simulation has it:
    /// the machine's joints and weight (`site.visual`), the pods as bodies, the lift-off's thrust; the effects come from
    /// `site.events` (the last step's).
    func update(_ site: Site, seconds: Double) {
        let s = site.machine.state
        let picture = seconds == 0
        let dt = max(0, min(seconds, 0.1))
        clock += dt
        let visual = site.visual
        // The machine is posed twice: as the simulation has it (to measure the true grapple frame and check the drawn
        // tines), then with the weight's visual offsets. A held pod follows the difference, so it stays exactly in the
        // drawn jaws, tilted with them (`jawOffset` alone would leave it off by the lean's turn).
        machine.pose(s, visual: MachineVisual())
        let trueFrame = machine.rotator.simdWorldTransform
        tineError = ProcessInfo.processInfo.environment["EXCAVATOR_CHECK_GRAPPLE"] != nil ? drawnTineError(site) : 0
        machine.pose(s, visual: visual)
        let drawnShift = machine.rotator.simdWorldTransform * trueFrame.inverse

        let speeds = (left: visual.leftTrack, right: visual.rightTrack)
        if picture {
            settle(site, speeds: speeds)
        } else {
            effects.trackMarks(x: s.x, z: s.z, heading: s.heading, gauge: geometry.trackGauge)
            effects.trackDust(left: speeds.left, right: speeds.right, x: s.x, z: s.z, heading: s.heading, gauge: geometry.trackGauge, dt: dt)
            for event in site.events { handle(event, site: site) }
            effects.step(dt)
        }

        // Pods: as bodies, where the state puts them. A held pod also takes the drawn jaws' offset (the boom's bounce and
        // the chassis' lean move the drawn grapple, not the true one).
        let inReach = site.podInReach
        let pulse = 0.5 + 0.5 * sin(clock * 5)
        for (index, (model, pod)) in zip(pods, site.task.pods).enumerated() {
            let p = pod.drawPosition
            model.root.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z))
            model.root.simdOrientation = Self.orientation(pod.axis)
            if pod.state == .held { model.root.simdTransform = drawnShift * model.root.simdTransform }
            model.spinNode.eulerAngles.y = CGFloat(pod.spin)
            let glowing = inReach == index
            model.showReach(glowing, racked: pod.state == .racked)
            if glowing, pod.state != .racked {
                model.halo.position = SCNVector3(CGFloat(pod.position.x), CGFloat(site.task.groundHeight(under: pod.position, except: index)) + 0.015,
                                                 CGFloat(pod.position.z))
                model.halo.scale = SCNVector3(1 + 0.06 * pulse, 1 + 0.06 * pulse, 1)
            }
        }

        // Lander, plume (its size and light follow the thrust) and the lift-off's dust from ignition on.
        let landerHeight = site.task.landerHeight
        lander.root.position.y = CGFloat(landerHeight)
        let thrust = site.task.thrust
        let burn = site.task.sinceFinish.map { $0 - CargoTask.loadingEnd }
        if picture { ignitionFlash = burn.map { max(0, 1 - $0 / 0.4) } ?? 0 } else { ignitionFlash = max(0, ignitionFlash - dt / 0.4) }
        lander.plume(level: thrust, flash: ignitionFlash, flicker: picture ? 0.5 : 0.5 + 0.5 * sin(clock * 37) * sin(clock * 23))
        pad.lit(site.overPad, pulse: pulse)

        // The drop line, while the task runs.
        let line = site.dropLine
        let showLine = !site.task.finished && line.top.y - line.bottom > 0.05
        drop.show(showLine)
        if showLine {
            drop.place(top: SIMD3(Float(line.top.x), Float(line.top.y), Float(line.top.z)), bottom: Float(line.bottom), amber: line.amber, spin: clock * 0.6)
        }

        // The tracks' forward arrow: in while they move, out over half a second after they stop (at once in pictures).
        let moving = abs(visual.leftTrack) + abs(visual.rightTrack) > 0.05
        forwardStrength = picture ? (moving ? 1 : 0) : max(0, min(1, forwardStrength + (moving ? dt / 0.2 : -dt / 0.5)))
        machine.showForward(forwardStrength)

        // Beacon: a slow amber flash.
        let flash = picture ? 1.0 : max(0, sin(clock * 4.2))
        machine.beaconMaterial.emission.intensity = CGFloat(0.4 + 3.2 * pow(flash, 3))

        // The camera: outside it orbits the machine and follows it; in the cab it sits at the operator's eye, and the cab's
        // pillars, roof edge and dashboard frame the picture (its glass is one-sided, so it is not drawn from inside).
        rig.update(site, seconds: seconds)
        let pose = rig.pose(s)
        camera.camera?.fieldOfView = CGFloat(pose.fieldOfView)
        // The orientation is built from the eye and the target with the world's up, never from the node's own up: a
        // `look(at:)` takes the node's current up as its "up" (`worldUp`), so a roll, once in, was carried from frame to frame.
        let a = pose.axes
        var eye = SIMD3(Float(pose.position.x), Float(pose.position.y), Float(pose.position.z))
        // A hard stop shakes the view a few centimetres, damped in 0.3 s (never in pictures).
        if !picture, shake > 0.0005 {
            shakeTime += dt
            let k = Float(shake) * Float(sin(shakeTime * 70))
            eye += SIMD3(Float(a.up.x), Float(a.up.y), Float(a.up.z)) * k + SIMD3(Float(a.right.x), Float(a.right.y), Float(a.right.z)) * (k * 0.5)
            shake *= exp(-dt / 0.1)
        } else { shake = 0; shakeTime = 0 }
        let transform = simd_float4x4(columns: (
            SIMD4(Float(a.right.x), Float(a.right.y), Float(a.right.z), 0),
            SIMD4(Float(a.up.x), Float(a.up.y), Float(a.up.z), 0),
            SIMD4(Float(a.back.x), Float(a.back.y), Float(a.back.z), 0),
            SIMD4(eye, 1)))
        camera.simdTransform = transform
        sky.simdPosition = eye
        DevCheck.run(self, site: site)
        effects.draw(camera: transform, liftOff: burn.map { thrust > 0 ? $0 : 0 }, thrust: thrust, landerHeight: landerHeight)
        Bench.runIfAsked(self)
    }

    /// The largest distance between a drawn tine's end (posed without the visual offsets) and the core's.
    var tineError = 0.0
    func drawnTineError(_ site: Site) -> Double {
        machine.tineEnds().enumerated().reduce(0.0) { worst, item in
            let core = site.machine.pose.tine(item.offset)
            func d(_ a: SIMD3<Float>, _ b: Point3) -> Double { (Point3(Double(a.x), Double(a.y), Double(a.z)) - b).length }
            return max(worst, d(item.element.top, core.top), d(item.element.tip, core.tip))
        }
    }

    /// The orientation that turns a pod's up (0, 1, 0) to its axis; for an axis nearly upside down, by a half turn about x
    /// first so the rotation is well defined.
    static func orientation(_ axis: Point3) -> simd_quatf {
        let to = simd_normalize(SIMD3(Float(axis.x), Float(axis.y), Float(axis.z)))
        if to.y < -0.999 { return simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)) }
        return simd_quatf(from: SIMD3(0, 1, 0), to: to)
    }

    /// A picture: lay the marks and dust that belong to this moment, as if the machine had been moving like this (fixed seed).
    private func settle(_ site: Site, speeds: (left: Double, right: Double)) {
        let s = site.machine.state
        effects.clearParticles()
        effects.breakMarks()
        let forward = (speeds.left + speeds.right) / 2, yaw = (speeds.right - speeds.left) / geometry.trackGauge
        if abs(speeds.left) + abs(speeds.right) > 0.1 {
            // Back along the path at today's speeds for 4 s, then forward again laying marks and dust.
            var path: [MachineState] = []
            var p = s
            let step = 1.0 / 60
            for _ in 0..<240 {
                path.append(p)
                p.x += sin(p.heading) * forward * step
                p.z += cos(p.heading) * forward * step
                p.heading -= yaw * step
            }
            for (k, q) in path.reversed().enumerated() {
                effects.trackMarks(x: q.x, z: q.z, heading: q.heading, gauge: geometry.trackGauge)
                if k >= 240 - 75 {
                    effects.trackDust(left: speeds.left, right: speeds.right, x: q.x, z: q.z, heading: q.heading, gauge: geometry.trackGauge, dt: step)
                    effects.step(step)
                }
            }
        } else {
            effects.trackMarks(x: s.x, z: s.z, heading: s.heading, gauge: geometry.trackGauge)
        }
        // The last step's events (a landing caught by the picture), then a landing whose message is still young: the puff,
        // played on for the message's age.
        for event in site.events { handle(event, site: site) }
        // A pod that is hopping or sliding along the ground: the dust of its last touch, a moment on.
        for pod in site.task.pods where pod.state == .moving && pod.position.y < Pod.height / 2 + 0.25 && pod.velocity.length > 0.3 {
            effects.impact(at: SIMD3(Float(pod.position.x), 0, Float(pod.position.z)), speed: Float(min(pod.velocity.length, 3)))
            for _ in 0..<12 { effects.step(1.0 / 60) }
        }
        if let toast = site.toast, toast.text.hasPrefix("Loaded") || toast.text.hasPrefix("Dropped"), toast.age < 1.2 {
            let g = site.machine.grapplePoint
            if let pod = site.task.pods.filter({ $0.atRest }).min(by: { $0.position.flatDistance(to: g) < $1.position.flatDistance(to: g) }) {
                effects.impact(at: SIMD3(Float(pod.position.x), 0, Float(pod.position.z)), speed: 1.4)
                var t = 0.0
                while t < toast.age { effects.step(1.0 / 60); t += 1.0 / 60 }
            }
        }
        shake = 0
    }
}

/// Developer checks (environment variables, never set otherwise): `EXCAVATOR_LOOK="distance,yaw,pitch"` puts the camera that
/// far from the jaw point (or `EXCAVATOR_LOOK_AT="x,y,z"`), for close-ups the orbit's 7 m minimum does not allow;
/// `EXCAVATOR_CHECK_GRAPPLE=1` prints how far the drawn tines' ends are from the core's `pose.tine(k)`.
@MainActor
enum DevCheck {
    static func run(_ moon: MoonScene, site: Site) {
        LivePlay.runIfAsked()
        let env = ProcessInfo.processInfo.environment
        if let look = env["EXCAVATOR_LOOK"]?.split(separator: ",").compactMap({ Float($0) }), look.count == 3 {
            var target = SIMD3(Float(site.machine.pose.jaw.x), Float(site.machine.pose.jaw.y), Float(site.machine.pose.jaw.z))
            if let at = env["EXCAVATOR_LOOK_AT"]?.split(separator: ",").compactMap({ Float($0) }), at.count == 3 { target = SIMD3(at[0], at[1], at[2]) }
            let eye = target + SIMD3(sinf(look[1]) * cosf(look[2]), sinf(look[2]), cosf(look[1]) * cosf(look[2])) * look[0]
            let back = simd_normalize(eye - target), right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back)), up = simd_cross(back, right)
            moon.camera.simdTransform = simd_float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(eye, 1)))
            moon.camera.camera?.fieldOfView = 40
            moon.camera.camera?.zNear = 0.02
        }
        if env["EXCAVATOR_CHECK_GRAPPLE"] != nil {
            let worst = moon.tineError
            print(String(format: "grapple check: drawn tines within %.2f mm of the core's (opening %.3f, side %.3f, turn %.3f)",
                         worst * 1000, site.machine.state.opening, site.machine.state.side, site.machine.state.turn))
        }
    }
}

/// `EXCAVATOR_BENCH=1` with `-snapshot`: renders the scene offscreen a number of times after the picture's update and prints
/// the time per frame (a developer measurement; it never runs otherwise).
@MainActor
enum Bench {
    static var done = false
    static func runIfAsked(_ moon: MoonScene) {
        guard !done, let value = ProcessInfo.processInfo.environment["EXCAVATOR_BENCH"], let device = MTLCreateSystemDefaultDevice() else { return }
        done = true
        let parts = value.split(separator: "x").compactMap { Double($0) }
        let size = parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : CGSize(width: 2360, height: 1440)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = moon.scene
        renderer.pointOfView = moon.camera
        _ = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        let frames = 30
        let start = Date()
        for i in 0..<frames { _ = renderer.snapshot(atTime: Double(i) / 60, with: size, antialiasingMode: .multisampling4X) }
        let ms = Date().timeIntervalSince(start) / Double(frames) * 1000
        print(String(format: "bench: %.0f × %.0f px, MSAA 4x, %@ graphics: %.1f ms per frame (offscreen snapshot, includes read-back)",
                     size.width, size.height, moon.quality.low ? "low" : "high", ms))
    }
}
