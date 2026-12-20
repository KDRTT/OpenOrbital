import AppKit
import ExcavatorCore
import Metal
import SceneKit

/// A developer check of the scene as the live window sees it: ONE scene kept alive over a whole playtest and fed every
/// frame (1/60 s), so track marks, dust and the other in-place buffers build up exactly as they do while someone drives.
/// (`-play` builds a fresh scene for each picture, which never shows what earlier moments left behind.)
///
/// `EXCAVATOR_LIVE_PLAY=<script.json>` and `EXCAVATOR_LIVE_OUT=<folder>` with any `-snapshot`: plays the script, writes each
/// snapshot as `<name>.png` (the 3D view only, 1180 × 720) and `<name>-next.png` (the next frame, same state), prints how
/// much the two differ, and quits.
@MainActor
enum LivePlay {
    static var running = false

    static func runIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard !running, let path = env["EXCAVATOR_LIVE_PLAY"] else { return }
        running = true
        let out = URL(fileURLWithPath: env["EXCAVATOR_LIVE_OUT"] ?? "live-out", isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let script = try? PlayScript.parse(data),
              let device = MTLCreateSystemDefaultDevice() else {
            FileHandle.standardError.write(Data("live play: cannot read \(path)\n".utf8))
            exit(1)
        }
        let moon = MoonScene(geometry: Site().machine.geometry)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = moon.scene
        renderer.pointOfView = moon.camera
        let size = CGSize(width: 1180, height: 720)
        func render(_ name: String) -> NSBitmapImageRep? {
            let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
            return rep
        }
        var playtest = Playtest(devices: script.devices)
        var frames = 0
        playtest.play(script, picture: { shot in
            moon.rig = shot.rig
            moon.update(shot.site, seconds: 1.0 / 60)
            let a = render(shot.name)
            moon.update(shot.site, seconds: 1.0 / 60)
            let b = render(shot.name + "-next")
            print("live play: \(shot.name) at \(String(format: "%.1f", shot.time)) s, \(frames) frames; next frame differs in "
                  + String(format: "%.2f %%", difference(a, b) * 100) + " of pixels by more than 24 levels")
        }, frame: { p in
            frames += 1
            moon.rig = p.rig
            moon.update(p.site, seconds: 1.0 / 60)
        })
        print(playtest.summary)
        exit(0)
    }

    /// The share of pixels whose brightness differs by more than 24 of 255.
    static func difference(_ a: NSBitmapImageRep?, _ b: NSBitmapImageRep?) -> Double {
        guard let a, let b, a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return 1 }
        var count = 0, total = 0
        for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: a.pixelsWide, by: 2) {
                guard let ca = a.colorAt(x: x, y: y), let cb = b.colorAt(x: x, y: y) else { continue }
                total += 1
                if abs(ca.brightnessComponent - cb.brightnessComponent) * 255 > 24 { count += 1 }
            }
        }
        return total > 0 ? Double(count) / Double(total) : 1
    }
}
