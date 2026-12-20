import AppKit
import SceneKit
import SwiftUI
import ExcavatorCore

/// Settings (user defaults; also from the command line: `Excavator -connect YES -socket /tmp/fake.sock`).
@MainActor
enum Settings {
    static let defaults = UserDefaults.standard
    /// Connects at the start. Off until the first Connect: nothing takes the devices' movement by accident.
    static var connects: Bool { defaults.bool(forKey: "connect") }
    /// Another socket than Open Orbital's own (a fake server).
    static var socket: String { defaults.string(forKey: "socket") ?? StreamInput.defaultPath }
    /// Which hand each device is, by the device's id (after "Swap devices"). Values of the first version (`right`, `left`)
    /// read as arm and drive; anything else is ignored.
    static var hands: HandAssignment {
        get { HandAssignment(storedValues: defaults.dictionary(forKey: "hands") as? [String: String] ?? [:]) }
        set { defaults.set(newValue.storedValues, forKey: "hands") }
    }
    /// The panels' labels hidden (T), remembered.
    static var labelsHidden: Bool {
        get { defaults.bool(forKey: "hideLabels") }
        set { defaults.set(newValue, forKey: "hideLabels") }
    }
    /// The best time of a finished run (seconds), kept between launches; nil before the first finish.
    static var best: Double? {
        get { defaults.object(forKey: "bestTime") as? Double }
        set { if let newValue { defaults.set(newValue, forKey: "bestTime") } else { defaults.removeObject(forKey: "bestTime") } }
    }
    /// The first version's ISO/SAE choice: no longer used, removed once.
    static func forgetOldSettings() { defaults.removeObject(forKey: "pattern") }
}

/// The 3D view; the HUD lies over it.
final class SceneView: SCNView {
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let view = SceneView()
    private var site = Site()
    /// The game around the task: the device screen's mode and blocks, the stars, the best time.
    private var game = ExcavatorGame()
    private lazy var moon = MoonScene(geometry: site.machine.geometry)
    private let model = HUDModel()
    private let stream = StreamInput()
    private var keyboard = KeyboardHands()
    private var hands = HandAssignment()
    private var lastFrame = ProcessInfo.processInfo.systemUptime
    private var frameTimer: Timer?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    /// A press began on the 3D view: its drag is the camera's.
    private var draggingCamera = false
    private var layoutObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let path = Settings.defaults.string(forKey: "play") {
            Snapshot.play(script: path, out: Settings.defaults.string(forKey: "out") ?? "playtest-out",
                          scale: Settings.defaults.string(forKey: "scale").flatMap(Double.init).map { CGFloat($0) } ?? 1)
        }
        if let path = Settings.defaults.string(forKey: "snapshot") {
            func number(_ key: String) -> Double? { Settings.defaults.string(forKey: key).flatMap(Double.init) }
            Snapshot.render(to: path, state: Settings.defaults.string(forKey: "state") ?? "two-devices", devices: Settings.defaults.string(forKey: "devices"),
                            view: Settings.defaults.string(forKey: "view") ?? "outside",
                            orbit: ["yaw", "pitch", "distance"].map { number("orbit-\($0)") }, look: [number("cab-yaw"), number("cab-pitch")],
                            size: CGSize(width: number("width") ?? Snapshot.size.width, height: number("height") ?? Snapshot.size.height),
                            labelsHidden: Settings.defaults.bool(forKey: "hide-labels"), limit: Settings.defaults.string(forKey: "limit"))
            exit(0)
        }

        Settings.forgetOldSettings()
        hands = Settings.hands
        game.best = Settings.best
        model.labelsHidden = Settings.labelsHidden
        model.keyLabels = KeyLabels.current()
        layoutObserver = KeyLabels.observe { [weak self] in self?.model.keyLabels = KeyLabels.current() }
        model.act = { [weak self] action in self?.act(action) }

        view.scene = moon.scene
        view.pointOfView = moon.camera
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false

        // Open Orbital sends the caps' movement while this app is in front (or as its switch "Also in the background" says).
        stream.onEvent = { [weak self] event in
            if case .key(let command, down: true) = event { self?.run(command) }
        }
        stream.onState = { [weak self] _ in self?.showConnection() }

        // The keys go to the machine wherever the focus is (the HUD's buttons never take it).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, event.window === self.window, !event.modifierFlags.contains(.command) else { return event }
            return self.key(event) ? nil : event
        }

        // The mouse on the 3D view (not on a HUD card): drag orbits (looks around in the cab), scroll and pinch zoom, a double
        // click brings the view back. A press that starts on a card goes to the card and never moves the camera.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel, .magnify]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.mouse(event) ? nil : event
        }

        let hud = NSHostingView(rootView: HUDView(model: model))
        let content = NSView()
        for sub in [view, hud] as [NSView] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(sub)
            NSLayoutConstraint.activate([sub.leadingAnchor.constraint(equalTo: content.leadingAnchor), sub.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                                         sub.topAnchor.constraint(equalTo: content.topAnchor), sub.bottomAnchor.constraint(equalTo: content.bottomAnchor)])
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Moon Excavator"
        window.contentView = content
        // The smallest size at which no card overlaps another and nothing is cut (checked with `-snapshot -width 1160
        // -height 700` in every state): the two panels and the command bar need 1160 points.
        window.contentMinSize = NSSize(width: 1160, height: 700)
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        showConnection()
        if Settings.connects { stream.connect(path: Settings.socket) }

        frameTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        RunLoop.main.add(frameTimer!, forMode: .common)
        frame()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidResignActive(_ notification: Notification) { keyboard.releaseAll() }

    /// One frame: read the hands, move the machine, draw, tell the device.
    private func frame() {
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = min(now - lastFrame, 0.1)
        lastFrame = now
        keyboard.tick(seconds: seconds)

        let assigned = hands.assign(stream.devices.map(\.id))
        let input = Controls.read(assigned: assigned, speed: { stream.speed(of: $0) }, keyboard: keyboard)
        site.step(arm: input.arm, drive: input.drive, seconds: seconds)
        game.update(site, seconds: seconds)
        if game.best != Settings.best { Settings.best = game.best }
        moon.update(site, seconds: seconds)
        Snapshot.show(model, site: site, game: game, rig: moon.rig, input: input, name: deviceName)
        showConnection()                                                   // the device list can change with a new answer

        // Sent only as far as Open Orbital granted them (`StreamGrants`), each block at most as often as SCREEN.md says
        // (`DeviceBlocks.every`); `tone` and `icon` only to a server that answered with version 2.
        stream.send("context", StreamLines.context(game.mode.contextIDs))
        stream.send("unavailable", StreamLines.unavailable(site.unavailable))
        for block in DeviceBlocks.all(site, game) {
            stream.send(block.kind, StreamLines.show(block.kind, block.show, version: stream.version), every: DeviceBlocks.every[block.kind] ?? Outbox.interval)
        }
        stream.flush()
    }

    private func deviceName(_ id: String?) -> String? {
        id.map { id in stream.devices.first { $0.id == id }?.name ?? "SpaceMouse" }.map { $0.isEmpty ? "SpaceMouse" : $0 }
    }

    private func showSite() {
        Snapshot.show(model, site: site, game: game, rig: moon.rig, input: nil, name: deviceName)
    }

    private func showConnection() {
        switch stream.state {
        case .off: model.update(\.connection, .off)
        case .connecting: model.update(\.connection, .connecting)
        case .waiting(let why): model.update(\.connection, .waiting(why == "own screen mode is not running" ? "" : why))
        case .connected: model.update(\.connection, .connected(devices: stream.devices.count, recipe: stream.grants.keys, outdated: stream.movementOnly))
        }
        model.update(\.deviceLine, Snapshot.deviceLine(hands.assign(stream.devices.map(\.id)), name: deviceName))
    }

    private func run(_ command: ExcavatorCommand) {
        if command == .stop { keyboard.releaseAll() }
        if command == .view { moon.rig.toggle() }
        site.run(command)
        showSite()
    }

    private func act(_ action: HUDAction) {
        switch action {
        case .connect:
            let on = stream.state == .off
            Settings.defaults.set(on, forKey: "connect")
            if on { stream.connect(path: Settings.socket) } else { stream.disconnect() }
        case .view(let mode): moon.rig.set(mode)
        case .command(let command): run(command)
        case .swapDevices:
            hands.swap(stream.devices.map(\.id))
            Settings.hands = hands
            showConnection()
        case .toggleLabels:
            model.labelsHidden.toggle()
            Settings.labelsHidden = model.labelsHidden
        }
        showSite()
        window.makeFirstResponder(view)
    }

    /// Whether a point of the window (AppKit's bottom-left origin) lies on a HUD card.
    private func onHUD(_ event: NSEvent) -> Bool {
        let p = window.contentView?.convert(event.locationInWindow, from: nil) ?? .zero
        let height = window.contentView?.bounds.height ?? 0
        return model.regions.contains { $0.contains(CGPoint(x: p.x, y: height - p.y)) }
    }

    /// The mouse on the window; true when the camera used the event.
    private func mouse(_ event: NSEvent) -> Bool {
        guard let content = window.contentView, content.bounds.contains(content.convert(event.locationInWindow, from: nil)) || draggingCamera else { return false }
        switch event.type {
        case .leftMouseDown:
            draggingCamera = !onHUD(event)
            guard draggingCamera else { return false }
            if event.clickCount == 2 { moon.rig.reset() }
            return true
        case .leftMouseDragged:
            guard draggingCamera else { return false }
            moon.rig.drag(dx: Double(event.deltaX), dy: Double(event.deltaY))
            return true
        case .leftMouseUp:
            defer { draggingCamera = false }
            return draggingCamera
        case .scrollWheel:
            // A trackpad's two-finger scroll reports points, a wheel reports lines: a notch counts as about 5 points.
            let amount = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 5)
            moon.rig.zoom(by: exp(-amount * 0.01))
            return true
        case .magnify:
            moon.rig.zoom(by: exp(-Double(event.magnification)))
            return true
        default: return false
        }
    }

    /// A key went down or up; true when the demo used it.
    private func key(_ event: NSEvent) -> Bool {
        let down = event.type == .keyDown
        if KeyboardHands.isHandKey(event.keyCode) {
            keyboard.key(event.keyCode, down: down)
            return true
        }
        let command: ExcavatorCommand?
        switch event.keyCode {
        case 49: command = event.modifierFlags.contains(.shift) ? .release : .grip    // space
        case KeyLabels.homeCode: command = .home                                       // the H key's place
        case 53: command = .stop                                                       // escape
        case KeyLabels.cabCode: command = .view                                        // the C key's place: outside / cab
        case KeyLabels.resetViewCode:                                                  // the R key's place: the default view
            if down, !event.isARepeat { moon.rig.reset() }
            return true
        case KeyLabels.labelsCode:                                                     // the T key's place: hide or show labels
            if down, !event.isARepeat { act(.toggleLabels) }
            return true
        default: return false
        }
        if down, !event.isARepeat, let command { run(command) }
        return true
    }
}

/// `-snapshot <file.png>`: builds the window in a state, renders it at 1180 × 720 points (2x; `-width`, `-height` for
/// another size, `-hide-labels YES`) to a PNG, and quits. For checking the window against the design without a person.
/// `-state two-devices|one-device|movement-only|stopped|loaded|disconnected`;
/// `-devices "id=Name,id=Name"` replaces the state's device list (the first is the arm); `-view outside|cab`; `-orbit-yaw`,
/// `-orbit-pitch`, `-orbit-distance` set the outside view; `-cab-yaw`, `-cab-pitch` look around in the cab (radians);
/// `-limit "Load against the machine"` puts limit words on both panels.
///
/// `-play <script.json> -out <folder> [-scale 2]`: a playtest (README.md, "Trying it without a person").
@MainActor
enum Snapshot {
    static let size = CGSize(width: 1180, height: 720)

    static func render(to path: String, state: String, devices list: String?, view: String, orbit: [Double?], look: [Double?],
                       size: CGSize, labelsHidden: Bool, limit: String? = nil) {
        let enterprise = Playtest.armDevice, wireless = Playtest.driveDevice
        var site = Site()
        var game = ExcavatorGame()
        var devices: [StreamDevice] = [enterprise, wireless]
        var connection = ConnectionDisplay.connected(devices: 2, recipe: true)
        // The hands as in the design's pictures (DESIGN.md, "In the pictures").
        var arm = ArmInput.zero, drive = DriveInput.zero
        site.replaceTask(.picture(loaded: 1))
        switch state {
        case "one-device":
            devices = [enterprise]
            arm = ArmInput(out: 0.6, up: 0.4)
            drive = DriveInput(drive: 1)                                    // W held
        case "disconnected":
            devices = []
            connection = .off
        case "movement-only":
            connection = .connected(devices: 2, recipe: false)
        case "outdated-recipe":
            connection = .connected(devices: 2, recipe: false, outdated: true)
        case "stopped":
            site.run(.stop)
        case "loaded":
            // A finish as the design shows it: 1:38, a new best (was 1:42), three stars, one perfect drop.
            site.replaceTask(.picture(loaded: 3, since: 4))
            game = .picture(time: 98, perfect: 1, best: 102)
        case "two-devices":
            arm = ArmInput(out: 0.6, up: -0.3, tilt: 0.5, rotate: 0.3)
            drive = DriveInput(drive: 0.5, steer: -0.3, turnCab: 0.4)
        default:
            fail("unknown state \(state) (two-devices, one-device, movement-only, outdated-recipe, stopped, loaded, disconnected)")
        }
        if let list {
            devices = list.split(separator: ",").map { item in
                let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
                return StreamDevice(id: parts[0], name: parts.count > 1 ? parts[1] : parts[0])
            }
        }
        if case .connected(_, let recipe, let outdated) = connection { connection = .connected(devices: devices.count, recipe: recipe, outdated: outdated) }
        let assigned = HandAssignment().assign(devices.map(\.id))
        let input = HandsInput(arm: arm, drive: drive, armDevice: assigned[.arm], driveDevice: assigned[.drive])
        var rig = CameraRig(mode: view == "cab" ? .cab : .outside)
        rig.place(yaw: orbit[0], pitch: orbit[1], distance: orbit[2])
        if view == "cab" {
            rig.drag(dx: (look[0] ?? 0) / OrbitCamera.radiansPerPoint, dy: -(look[1] ?? 0) / OrbitCamera.radiansPerPoint)
        }
        if state != "loaded" { game.update(site, seconds: 0) }
        guard let png = picture(site: site, game: game, rig: rig, input: input, devices: devices, connection: connection, scale: 2, size: size,
                                labelsHidden: labelsHidden, limit: limit) else { fail("no picture") }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { fail("cannot write \(path): \(error.localizedDescription)") }
        print("wrote \(path) (\(state))")
    }

    /// "Arm: SpaceMouse Enterprise · Drive: SpaceMouse Wireless" (the keyboard for a hand without a device); nil without a
    /// device.
    static func deviceLine(_ assigned: [Hand: String], name: (String?) -> String?) -> String? {
        guard !assigned.isEmpty else { return nil }
        return "Arm: " + (name(assigned[.arm]) ?? "keyboard") + " · Drive: " + (name(assigned[.drive]) ?? "keyboard")
    }

    /// Everything the HUD shows of the site and the camera; the hands too when `input` is given. The one path for the
    /// window and its pictures.
    static func show(_ model: HUDModel, site: Site, game: ExcavatorGame, rig: CameraRig, input: HandsInput?, name: (String?) -> String?) {
        let still = site.machine.state.stopped
        if let input {
            model.update(\.arm, HandDisplay.arm(still ? .zero : input.arm, device: name(input.armDevice)))
            model.update(\.drive, HandDisplay.drive(still ? .zero : input.drive, device: name(input.driveDevice)))
        }
        model.update(\.view, rig.mode)
        model.update(\.unavailable, site.unavailable)
        model.update(\.loaded, site.task.loaded)
        model.update(\.total, site.task.pods.count)
        model.update(\.holding, site.task.holding)
        model.update(\.stopped, still)
        model.update(\.finished, site.task.finished)
        model.update(\.finishTime, game.result.map { "\(site.task.pods.count) pods in " + Site.clockText($0.time) } ?? site.finishTime)
        model.update(\.stars, game.result?.stars ?? 0)
        model.update(\.newBest, game.result?.newBest ?? false)
        model.update(\.bestLine, game.result.map { $0.newBest ? "New best!" : "Best " + Site.clockText($0.previousBest ?? $0.time) })
        model.update(\.perfect, game.perfect)
        model.update(\.hint, site.hint(grip: HUDModel.gripKey, release: HUDModel.releaseKey))
        // A perfect drop says so in the window too: "Perfect drop · Loaded 2 / 3".
        let toast = site.toast?.text
        model.update(\.toast, game.message?.title == "Perfect drop" && toast?.hasPrefix("Loaded") == true ? "Perfect drop · " + toast! : toast)
        model.update(\.cameraHint, site.task.finished ? nil : rig.hint(reset: model.key(KeyLabels.resetViewCode)))
        model.update(\.armLimit, still ? nil : site.limitWord(.arm))
        model.update(\.driveLimit, still ? nil : site.limitWord(.drive))
    }

    /// The window (3D view and HUD) in a state, as PNG data.
    static func picture(site: Site, game: ExcavatorGame, rig: CameraRig, input: HandsInput, devices: [StreamDevice], connection: ConnectionDisplay,
                        scale: CGFloat, size: CGSize = Snapshot.size, labelsHidden: Bool = false, limit: String? = nil) -> Data? {
        let model = HUDModel()
        model.keyLabels = KeyLabels.current()
        func name(_ id: String?) -> String? { id.flatMap { id in devices.first { $0.id == id }?.name } }
        show(model, site: site, game: game, rig: rig, input: input, name: name)
        // `-limit "<words>"`: both panels show these limit words (to check the longest fit).
        if let limit { model.armLimit = limit; model.driveLimit = limit }
        model.connection = connection
        model.deviceLine = deviceLine(HandAssignment().assign(devices.map(\.id)), name: name)
        model.labelsHidden = labelsHidden

        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let moon = MoonScene(geometry: site.machine.geometry)
        moon.rig = rig
        moon.update(site, seconds: 0)
        if let device = MTLCreateSystemDefaultDevice() {
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = moon.scene
            renderer.pointOfView = moon.camera
            let image = renderer.snapshot(atTime: 0, with: pixels, antialiasingMode: .multisampling4X)
            if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                context.draw(cg, in: CGRect(origin: .zero, size: pixels))
            }
        } else {
            FileHandle.standardError.write(Data("no Metal device: the HUD alone, on black\n".utf8))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(origin: .zero, size: pixels))
        }
        let hud = ImageRenderer(content: HUDView(model: model).frame(width: size.width, height: size.height))
        hud.scale = scale
        guard let overlay = hud.cgImage else { return nil }
        context.draw(overlay, in: CGRect(origin: .zero, size: pixels))
        guard let result = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])
    }

    /// Plays a script, writes `log.json` and the pictures (1x) into `out`, prints the summary and quits.
    static func play(script path: String, out: String, scale: CGFloat) -> Never {
        let script: PlayScript
        do {
            script = try PlayScript.parse(try Data(contentsOf: URL(fileURLWithPath: path)))
        } catch let problem as PlayScript.Problem {
            fail("\(path): \(problem.description)")
        } catch {
            fail("cannot read \(path): \(error.localizedDescription)")
        }
        let folder = URL(fileURLWithPath: out, isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { fail("cannot make \(out)") }
        var playtest = Playtest(devices: script.devices)
        playtest.play(script) { shot in
            let connection = ConnectionDisplay.connected(devices: shot.devices.count, recipe: true)
            guard let png = picture(site: shot.site, game: shot.game, rig: shot.rig, input: shot.input, devices: shot.devices, connection: connection, scale: scale,
                                    labelsHidden: !shot.labels) else {
                fail("no picture for \(shot.name)")
            }
            do { try png.write(to: folder.appendingPathComponent(shot.name + ".png")) } catch { fail("cannot write \(shot.name).png") }
        }
        do { try playtest.logJSON.write(to: folder.appendingPathComponent("log.json")) } catch { fail("cannot write log.json") }
        print(playtest.summary)
        exit(0)
    }

    static func fail(_ why: String) -> Never {
        FileHandle.standardError.write(Data("excavator: \(why)\n".utf8))
        exit(1)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    AppIcon.launch(app)    // `-make-icon <folder>` writes AppIcon.iconset and quits; otherwise sets the Dock icon
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
