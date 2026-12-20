import AppKit
import ExcavatorCore
import SceneKit
import simd

/// The cheap effects: dust thrown by the tracks and by a landing pod (ballistic, in vacuum: flat arcs that fall straight
/// back, gone when they land), track marks left in the regolith (a bounded trail), and the lift-off's dust sheet and radial
/// streaks. Particles and marks are two dynamic meshes (one draw call each), sized once; nothing is allocated per frame.
@MainActor
final class SceneEffects {
    struct Particle {
        var p = SIMD3<Float>.zero, v = SIMD3<Float>.zero
        var age: Float = 0, life: Float = 0, size: Float = 0, shade: Float = 1
        var alive = false
    }

    static let gravity: Float = 1.62
    let particleCapacity: Int
    static let streakCount = 72
    private var particles: [Particle]
    private var next = 0
    private var rng = SeededRandom(seed: 0xD057)
    private let particleMesh: DynamicMesh?
    let particleNode = SCNNode()

    // Track marks: a ring of segments per track.
    static let markSegments = 260
    private let markMesh: DynamicMesh?
    let markNode = SCNNode()
    private var markHead = [0, 0], markCount = [0, 0]
    private var lastMark: [SIMD3<Float>?] = [nil, nil]
    private var lastEdge: [(SIMD3<Float>, SIMD3<Float>)?] = [nil, nil]
    private var markRun: [Float] = [0, 0]
    private var markAge: [[Int]] = [Array(repeating: -1, count: SceneEffects.markSegments), Array(repeating: -1, count: SceneEffects.markSegments)]
    private var markSerial = 0

    /// The lift-off's dust sheet.
    let sheet = SCNNode()
    private let sheetMaterial: SCNMaterial
    let enabled: Bool

    init(textures t: SceneTextures, quality: GraphicsQuality) {
        enabled = !quality.low
        particleCapacity = quality.low ? 0 : 700
        particles = Array(repeating: Particle(), count: particleCapacity)
        let quads = particleCapacity + Self.streakCount
        let dust = SCNMaterial()
        dust.lightingModel = .constant
        Look.setup(dust.diffuse, t.puff)
        dust.transparent.contents = t.puff
        dust.writesToDepthBuffer = false
        dust.blendMode = .alpha
        dust.isDoubleSided = true
        dust.multiply.contents = Look.color(0xCDCFD2)
        particleMesh = quads > 0 ? DynamicMesh(vertexCapacity: quads * 4, indices: DynamicMesh.quadIndices(quads), material: dust,
                                               bounds: (SCNVector3(-300, -5, -300), SCNVector3(300, 100, 300))) : nil
        if let particleMesh {
            particleNode.geometry = particleMesh.geometry
        }
        particleNode.castsShadow = false
        particleNode.renderingOrder = 20
        particleNode.name = "dust"

        let mark = Look.pbr(t.treadPrint, roughness: 0.95, normal: t.treadNormal)
        mark.transparent.contents = t.treadPrint
        mark.writesToDepthBuffer = false
        mark.normal.wrapT = .repeat; mark.diffuse.wrapT = .repeat; mark.transparent.wrapT = .repeat
        mark.normal.intensity = 0.8
        let segments = Self.markSegments * 2
        markMesh = DynamicMesh(vertexCapacity: segments * 4, indices: DynamicMesh.quadIndices(segments), material: mark,
                               bounds: (SCNVector3(-100, -1, -100), SCNVector3(100, 2, 100)))
        if let markMesh { markNode.geometry = markMesh.geometry }
        markNode.castsShadow = false
        markNode.renderingOrder = 1
        markNode.name = "track marks"

        sheetMaterial = Look.emissive(0xC8CACD, intensity: 1, image: t.dustRing)
        sheetMaterial.blendMode = .alpha
        let plane = SCNPlane(width: 2, height: 2)
        plane.firstMaterial = sheetMaterial
        sheet.geometry = plane
        sheet.eulerAngles.x = -.pi / 2
        sheet.position = SCNVector3(CGFloat(CargoTask.lander.x), 0.05, CGFloat(CargoTask.lander.z))
        sheet.isHidden = true
        sheet.castsShadow = false
        sheet.renderingOrder = 15
    }

    var hasLiveParticles: Bool { particles.contains { $0.alive } }

    // MARK: Emitting

    private func spawn(_ p: SIMD3<Float>, _ v: SIMD3<Float>, size: Float, life: Float, shade: Float) {
        guard particleCapacity > 0 else { return }
        particles[next] = Particle(p: p, v: v, age: 0, life: life, size: size, shade: shade, alive: true)
        next = (next + 1) % particleCapacity
    }

    private var carry: [Float] = [0, 0]

    /// Dust from both tracks for `dt` seconds: `left`, `right` their speeds (m/s, forward positive); `machine` the tracks'
    /// place and heading. Thrown up and back where the shoes leave the ground.
    func trackDust(left: Double, right: Double, x: Double, z: Double, heading: Double, gauge: Double, dt: Double) {
        guard enabled, dt > 0 else { return }
        let h = Float(heading)
        let forward = SIMD3<Float>(-sinf(h), 0, -cosf(h)), right3 = SIMD3<Float>(cosf(h), 0, -sinf(h))
        for (k, speed) in [Float(left), Float(right)].enumerated() {
            let a = abs(speed)
            guard a > 0.05 else { continue }
            carry[k] += a * 70 * Float(dt)
            let side: Float = k == 0 ? -1 : 1
            let end: Float = speed > 0 ? 1.62 : -1.62                    // the rear when going forward
            let base = SIMD3(Float(x), 0, Float(z)) + right3 * (side * Float(gauge) / 2) - forward * end
            while carry[k] >= 1 {
                carry[k] -= 1
                let back = -forward * (speed > 0 ? 1 : -1)
                let out = back * (a * rng.range(0.15, 0.55)) + right3 * rng.range(-0.25, 0.25) + SIMD3(0, rng.range(0.25, 0.9) * min(1, a), 0)
                let p = base + right3 * rng.range(-0.22, 0.22) + SIMD3(0, rng.range(0.02, 0.12), 0)
                spawn(p, out, size: rng.range(0.1, 0.26), life: 2.5, shade: rng.range(0.75, 1.0))
            }
        }
    }

    /// A pod landed at `p` (its centre's ground point) at `speed` m/s: a low ring of dust thrown outward.
    func impact(at p: SIMD3<Float>, speed: Float) {
        guard enabled else { return }
        let strength = min(max(speed / 2, 0.3), 1.6)
        let n = Int(26 * strength) + 8
        for _ in 0..<n {
            let a = rng.range(0, 2 * .pi)
            let dir = SIMD3(cosf(a), 0, sinf(a))
            let v = dir * rng.range(0.5, 1.6) * strength + SIMD3(0, rng.range(0.15, 0.7) * strength, 0)
            spawn(SIMD3(p.x, 0.02, p.z) + dir * Float(Pod.radius) * rng.range(0.9, 1.05), v, size: rng.range(0.07, 0.16), life: 2.5,
                  shade: rng.range(0.7, 1))
        }
    }

    /// The tracks or the house started to scrape a pod: a spray of grit from the contact, low and outward.
    func scrape(at p: SIMD3<Float>, speed: Float) {
        guard enabled else { return }
        for _ in 0..<Int(10 + 10 * min(speed, 2)) {
            let a = rng.range(0, 2 * .pi)
            let v = SIMD3(cosf(a), 0, sinf(a)) * rng.range(0.3, 1.0) * speed + SIMD3(0, rng.range(0.2, 0.8), 0)
            spawn(SIMD3(p.x, max(p.y, 0.05), p.z), v, size: rng.range(0.05, 0.12), life: 2, shade: rng.range(0.7, 1))
        }
    }

    /// Steel met a pod (the grapple, or two pods): a few grains of dust shaken off.
    func knock(at p: SIMD3<Float>, speed: Float) {
        guard enabled, speed > 0.2 else { return }
        for _ in 0..<Int(4 + 6 * min(speed, 2)) {
            let a = rng.range(0, 2 * .pi)
            let v = SIMD3(cosf(a), 0, sinf(a)) * rng.range(0.1, 0.4) + SIMD3(0, rng.range(-0.1, 0.3), 0)
            spawn(p, v, size: rng.range(0.03, 0.07), life: 2, shade: rng.range(0.8, 1))
        }
    }

    /// Dust trickling from a rack slot's mouth as a pod leaves it.
    func trickle(at p: SIMD3<Float>) {
        guard enabled else { return }
        for _ in 0..<26 {
            let v = SIMD3(rng.range(-0.08, 0.08), rng.range(-0.3, 0.05), rng.range(0.0, 0.25))
            spawn(p + SIMD3(rng.range(-0.3, 0.3), 0, rng.range(-0.05, 0.05)), v, size: rng.range(0.03, 0.08), life: 2.5, shade: rng.range(0.8, 1))
        }
    }

    /// Moves the particles on for `dt`; those that land are gone.
    func step(_ dt: Double) {
        guard particleCapacity > 0, dt > 0 else { return }
        let d = Float(dt)
        for i in particles.indices where particles[i].alive {
            particles[i].v.y -= Self.gravity * d
            particles[i].p += particles[i].v * d
            particles[i].age += d
            if particles[i].p.y < 0 || particles[i].age > particles[i].life { particles[i].alive = false }
        }
    }

    func clearParticles() { for i in particles.indices { particles[i].alive = false } }

    /// Writes the particles and the lift-off's streaks to the mesh, facing the camera.
    func draw(camera: simd_float4x4, liftOff: Double?, thrust: Double, landerHeight: Double) {
        guard let mesh = particleMesh else { return }
        let right = SIMD3(camera.columns.0.x, camera.columns.0.y, camera.columns.0.z)
        let up = SIMD3(camera.columns.1.x, camera.columns.1.y, camera.columns.1.z)
        let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let n = SIMD3<Float>(0, 1, 0)
        var q = 0
        for particle in particles {
            if particle.alive {
                let fade = min(1, (particle.life - particle.age) * 2) * min(1, particle.age * 12 + 0.3)
                let c = SIMD4<Float>(1, 1, 1, 1)
                let s = particle.size * fade * particle.shade
                mesh.set(q * 4, particle.p - right * s - up * s, n, SIMD2(0, 1), c)
                mesh.set(q * 4 + 1, particle.p + right * s - up * s, n, SIMD2(1, 1), c)
                mesh.set(q * 4 + 2, particle.p + right * s + up * s, n, SIMD2(1, 0), c)
                mesh.set(q * 4 + 3, particle.p - right * s + up * s, n, SIMD2(0, 0), c)
            } else {
                for k in 0..<4 { mesh.set(q * 4 + k, .zero, n, .zero, .zero) }
            }
            q += 1
        }
        // Lift-off streaks: a function of the time since ignition, so pictures and play agree.
        var srng = SeededRandom(seed: 0x57EA)
        let lander = SIMD3(Float(CargoTask.lander.x), 0, Float(CargoTask.lander.z))
        let ground = Float(max(0, 1 - landerHeight / 12)) * Float(min(1, thrust / 0.35))
        for _ in 0..<Self.streakCount {
            let angle = srng.range(0, 2 * .pi), speed = srng.range(7, 16), rise = srng.range(0.04, 0.14)
            let period = srng.range(0.35, 0.8), phase = srng.range(0, 1) * period, size = srng.range(0.04, 0.09)
            defer { q += 1 }
            guard let t = liftOff.map(Float.init), t > 0, ground > 0 else {
                for k in 0..<4 { mesh.set(q * 4 + k, .zero, n, .zero, .zero) }
                continue
            }
            let age = fmodf(t - phase + period * 10, period)
            let dir = SIMD3(cosf(angle), 0, sinf(angle))
            let vy = speed * rise
            let y = vy * age - 0.5 * Self.gravity * age * age
            let p = lander + dir * (1.4 + speed * age) + SIMD3(0, max(y, 0) + 0.03, 0)
            let vel = simd_normalize(dir * speed + SIMD3(0, vy - Self.gravity * age, 0))
            let toEye = simd_normalize(eye - p)
            let sideBase = simd_normalize(simd_cross(vel, toEye)) * size
            let length = vel * min(1.2, 0.25 + speed * 0.06)
            let alpha = ground * (1 - age / period) * min(1, t * 2)
            let c = SIMD4<Float>(1, 1, 1, 1)
            let side = sideBase * alpha
            mesh.set(q * 4, p - length - side, n, SIMD2(0, 1), c)
            mesh.set(q * 4 + 1, p + length * 0.2 - side, n, SIMD2(1, 1), c)
            mesh.set(q * 4 + 2, p + length * 0.2 + side, n, SIMD2(1, 0), c)
            mesh.set(q * 4 + 3, p - length + side, n, SIMD2(0, 0), c)
        }
        // The dust sheet: spreads fast, thins as the lander climbs.
        if let t = liftOff, t > 0, ground > 0 {
            sheet.isHidden = false
            let r = CGFloat(2 + 9 * (1 - exp(-t / 0.9)))
            sheet.scale = SCNVector3(r, r, 1)
            sheetMaterial.transparency = CGFloat(0.8 * Double(ground) * min(1, t * 3))
        } else {
            sheet.isHidden = true
        }
    }

    // MARK: Track marks

    /// Lays the marks of both tracks up to the machine's pose (tracks' centre and heading).
    func trackMarks(x: Double, z: Double, heading: Double, gauge: Double) {
        guard let mesh = markMesh else { return }
        let h = Float(heading)
        let right = SIMD3<Float>(cosf(h), 0, -sinf(h))
        var changed = false
        for k in 0..<2 {
            let side: Float = k == 0 ? -1 : 1
            let centre = SIMD3(Float(x), 0, Float(z)) + right * (side * Float(gauge) / 2)
            guard let last = lastMark[k] else { lastMark[k] = centre; lastEdge[k] = edges(centre, right); continue }
            let step = simd_length(centre - last)
            guard step >= 0.22 else { continue }
            let from = lastEdge[k] ?? edges(last, right), to = edges(centre, right)
            let v0 = markRun[k] / 0.192, v1 = (markRun[k] + step) / 0.192
            markRun[k] += step
            if step < 3 {
                let slot = k * Self.markSegments + markHead[k]
                let y0 = Terrain.groundHeight(Double(last.x), Double(last.z)) + 0.006
                let y1 = Terrain.groundHeight(Double(centre.x), Double(centre.z)) + 0.006
                let up = SIMD3<Float>(0, 1, 0)
                let bands = Float(SceneTextures.treadBands)
                let across = safeNormal(from.1 - from.0)             // the tangent: the direction u grows in
                mesh.set(slot * 4, from.0 + SIMD3(0, y0, 0), up, SIMD2(0.03 / bands, v0), .one, tangent: across)
                mesh.set(slot * 4 + 1, from.1 + SIMD3(0, y0, 0), up, SIMD2(0.97 / bands, v0), .one, tangent: across)
                mesh.set(slot * 4 + 2, to.1 + SIMD3(0, y1, 0), up, SIMD2(0.97 / bands, v1), .one, tangent: across)
                mesh.set(slot * 4 + 3, to.0 + SIMD3(0, y1, 0), up, SIMD2(0.03 / bands, v1), .one, tangent: across)
                markSerial += 1
                markAge[k][markHead[k]] = markSerial
                markHead[k] = (markHead[k] + 1) % Self.markSegments
                markCount[k] = min(markCount[k] + 1, Self.markSegments)
                changed = true
            }
            lastMark[k] = centre
            lastEdge[k] = to
        }
        if changed { fadeMarks(mesh) }
    }

    /// Forgets where the tracks were (after a jump: a new task, a picture of another moment).
    func breakMarks() { lastMark = [nil, nil]; lastEdge = [nil, nil] }

    private func edges(_ c: SIMD3<Float>, _ right: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) { (c - right * 0.25, c + right * 0.25) }

    /// The oldest marks fade out (the trail is bounded).
    private func fadeMarks(_ mesh: DynamicMesh) {
        for k in 0..<2 {
            for i in 0..<Self.markSegments where markAge[k][i] >= 0 {
                let ageRank = Float(markSerial - markAge[k][i]) / Float(Self.markSegments * 2)
                let bands = SceneTextures.treadBands
                let band = Float(min(bands - 1, Int(smoothstep(0.5, 1.0, ageRank) * Float(bands))))
                let slot = k * Self.markSegments + i
                for v in 0..<4 {
                    let p = mesh.pointer + (slot * 4 + v) * DynamicMesh.floats
                    p[6] = (band + (v == 0 || v == 3 ? 0.03 : 0.97)) / Float(bands)
                }
            }
        }
    }
}
