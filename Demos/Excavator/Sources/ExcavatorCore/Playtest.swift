import Foundation

/// A playtest script (`Excavator -play <script.json>`): what a player holds and presses, step by step. README.md,
/// "Trying it without a person", documents the format.
public struct PlayScript: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var seconds: Double
        /// The raw cap of the device that is the arm, and of the one that is the drive (the stream's frame, −1…1).
        public var arm: StreamAxes?
        public var drive: StreamAxes?
        /// Keyboard keys held during the step, by key code.
        public var keys: [UInt16] = []
        /// Fired at the step's start, in this order.
        public var commands: [ExcavatorCommand] = []
        /// A picture taken at the step's end.
        public var snapshot: String?
        public var view: ViewMode?
        public var yaw: Double?, pitch: Double?, distance: Double?
        /// Hides (false) or shows (true) the panels' labels from this step on.
        public var labels: Bool?
    }

    /// How many devices are connected: 2 (arm and drive), 1 (the arm; the keyboard drives) or 0 (keyboard only).
    public var devices = 2
    public var steps: [Step] = []

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    static let stepFields: Set<String> = ["for", "arm", "drive", "keys", "commands", "snapshot", "view", "yaw", "pitch", "distance", "labels", "note"]
    static let axisNames = ["x", "y", "z", "rx", "ry", "rz"]

    /// Reads a script: a list of steps, or `{"devices": n, "steps": [...]}`. Anything unknown or out of range is refused,
    /// naming the step.
    public static func parse(_ data: Data) throws -> PlayScript {
        func fail(_ text: String) -> Problem { Problem(description: text) }
        guard let root = try? JSONSerialization.jsonObject(with: data) else { throw fail("the script is not JSON") }
        var script = PlayScript()
        let list: [Any]
        if let array = root as? [Any] {
            list = array
        } else if let object = root as? [String: Any], let array = object["steps"] as? [Any] {
            list = array
            for key in object.keys where !["devices", "steps", "note"].contains(key) { throw fail("unknown field \"\(key)\" at the top") }
            if let devices = object["devices"] {
                guard let n = number(devices), [0.0, 1, 2].contains(n) else { throw fail("\"devices\" must be 0, 1 or 2") }
                script.devices = Int(n)
            }
        } else {
            throw fail("the script must be a list of steps, or an object with \"steps\"")
        }
        guard !list.isEmpty else { throw fail("the script has no steps") }
        for (index, item) in list.enumerated() {
            let name = "step \(index + 1)"
            guard let object = item as? [String: Any] else { throw fail("\(name) is not an object") }
            for key in object.keys where !stepFields.contains(key) { throw fail("\(name): unknown field \"\(key)\"") }
            guard let seconds = object["for"].flatMap(number), seconds >= 0, seconds <= 600 else {
                throw fail("\(name): \"for\" must be a number of seconds from 0 to 600")
            }
            var step = Step(seconds: seconds)
            for hand in ["arm", "drive"] {
                guard let raw = object[hand] else { continue }
                guard let axes = raw as? [String: Any] else { throw fail("\(name): \"\(hand)\" must be an object of axes") }
                var value = StreamAxes()
                for (axis, v) in axes {
                    guard axisNames.contains(axis) else { throw fail("\(name): \"\(hand)\" has an unknown axis \"\(axis)\" (x, y, z, rx, ry, rz)") }
                    guard let n = number(v), (-1...1).contains(n) else { throw fail("\(name): \(hand).\(axis) must be a number from -1 to 1") }
                    switch axis {
                    case "x": value.x = n
                    case "y": value.y = n
                    case "z": value.z = n
                    case "rx": value.rx = n
                    case "ry": value.ry = n
                    default: value.rz = n
                    }
                }
                let needed = hand == "arm" ? 1 : 2
                if script.devices < needed { throw fail("\(name): \"\(hand)\" needs a device for that hand, and the script has \(script.devices)") }
                if hand == "arm" { step.arm = value } else { step.drive = value }
            }
            if let raw = object["keys"] {
                guard let keys = raw as? [String] else { throw fail("\(name): \"keys\" must be a list of key names") }
                for key in keys {
                    guard let code = KeyboardHands.code(role: key) else {
                        throw fail("\(name): unknown key \"\(key)\" (\(KeyboardHands.bindings.map(\.role).joined(separator: ", ")))")
                    }
                    step.keys.append(code)
                }
            }
            if let raw = object["commands"] {
                guard let commands = raw as? [String] else { throw fail("\(name): \"commands\" must be a list") }
                for command in commands {
                    guard let c = ExcavatorCommand(rawValue: command) else {
                        throw fail("\(name): unknown command \"\(command)\" (grip, release, view, home, stop)")
                    }
                    step.commands.append(c)
                }
            }
            if let raw = object["snapshot"] {
                guard let text = raw as? String, text.range(of: "^[A-Za-z0-9_-]{1,40}$", options: .regularExpression) != nil else {
                    throw fail("\(name): \"snapshot\" must be a name of letters, digits, - and _ (at most 40)")
                }
                step.snapshot = text
            }
            if let raw = object["view"] {
                guard let text = raw as? String, let view = ViewMode(rawValue: text) else { throw fail("\(name): \"view\" must be \"outside\" or \"cab\"") }
                step.view = view
            }
            if let raw = object["labels"] {
                guard let text = raw as? String, ["shown", "hidden"].contains(text) else { throw fail("\(name): \"labels\" must be \"shown\" or \"hidden\"") }
                step.labels = text == "shown"
            }
            for field in ["yaw", "pitch", "distance"] {
                guard let raw = object[field] else { continue }
                guard let n = number(raw), abs(n) <= 100 else { throw fail("\(name): \"\(field)\" must be a number") }
                switch field {
                case "yaw": step.yaw = n
                case "pitch": step.pitch = n
                default: step.distance = n
                }
            }
            script.steps.append(step)
        }
        return script
    }

    private static func number(_ value: Any) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
}

/// Runs a script on the real simulation: fixed 60 Hz steps, no clock, no window. The caps go through `DeviceSpeeds` as a
/// device's motion messages do (one each frame, so the 250 ms rule never fires while the script holds a value), then
/// through `Controls.read`, the window's own path; keyboard keys through `KeyboardHands` and its ramp.
public struct Playtest {
    public static let rate = 60.0
    public static let logInterval = 0.1
    public static let armDevice = StreamDevice(id: "spaceMouseEnterprise", name: "SpaceMouse Enterprise")
    public static let driveDevice = StreamDevice(id: "spaceMouseWireless", name: "SpaceMouse Wireless")

    /// A moment the caller renders.
    public struct Picture {
        public var name: String
        public var time: Double
        public var site: Site
        /// The game around the task at that moment (the screen's mode, the stars).
        public var game: ExcavatorGame
        public var rig: CameraRig
        public var input: HandsInput
        public var devices: [StreamDevice]
        public var labels: Bool
    }

    public private(set) var site = Site()
    /// The game around the task: the device screen's mode and blocks, drops, perfect drops, stars. No best time before.
    public private(set) var game = ExcavatorGame()
    /// Every screen mode the play went through, in order, each once per stay.
    public private(set) var modes: [ScreenMode] = [.empty]
    public private(set) var rig = CameraRig()
    public private(set) var time = 0.0
    public private(set) var log: [[String: Any]] = []
    /// Frames each limit was active.
    public private(set) var limitFrames: [String: Int] = [:]
    private var keyboard = KeyboardHands()
    private var speeds = DeviceSpeeds()
    private let devices: [StreamDevice]
    private let assigned: [Hand: String]
    private var frame = 0
    private var limitsSinceLog: [String] = []
    private var eventsSinceLog: [SiteEvent] = []
    /// Every event of the play, in order (for tests).
    public private(set) var events: [SiteEvent] = []
    private var input = HandsInput()
    private var labels = true
    /// The toasts shown during the play, in order.
    public private(set) var toasts: [String] = []

    public init(devices count: Int) {
        devices = Array([Self.armDevice, Self.driveDevice].prefix(max(0, min(count, 2))))
        speeds.apply(.hello(version: 2, devices: devices, perDevice: true), now: 0)
        assigned = HandAssignment().assign(devices.map(\.id))
        rig.update(site, seconds: 0)
        record()
    }

    /// Plays the whole script; `picture` is called at the end of each step that asks for a snapshot, `frame` after every
    /// frame (for tests that watch the play).
    public mutating func play(_ script: PlayScript, picture: (Picture) -> Void = { _ in }, frame: (Playtest) -> Void = { _ in }) {
        var held: Set<UInt16> = []
        for step in script.steps {
            let keys = Set(step.keys)
            for code in held.subtracting(keys) { keyboard.key(code, down: false) }
            for code in keys.subtracting(held) { keyboard.key(code, down: true) }
            held = keys
            for command in step.commands {
                switch command {
                case .view: rig.toggle()
                case .stop: keyboard.releaseAll(); held = []; site.run(.stop)
                default: site.run(command)
                }
            }
            if let view = step.view { rig.set(view) }
            if let shown = step.labels { labels = shown }
            if step.yaw != nil || step.pitch != nil || step.distance != nil { rig.place(yaw: step.yaw, pitch: step.pitch, distance: step.distance) }
            let frames = Int((step.seconds * Self.rate).rounded())
            for _ in 0..<frames { tick(arm: step.arm ?? .zero, drive: step.drive ?? .zero); frame(self) }
            if let name = step.snapshot {
                picture(Picture(name: name, time: time, site: site, game: game, rig: rig, input: input, devices: devices, labels: labels))
            }
        }
    }

    /// One frame of 1/60 s.
    public mutating func tick(arm: StreamAxes, drive: StreamAxes) {
        let dt = 1 / Self.rate
        frame += 1
        time = Double(frame) / Self.rate
        if let id = assigned[.arm] { speeds.apply(.motion(device: id, arm), now: time) }
        if let id = assigned[.drive] { speeds.apply(.motion(device: id, drive), now: time) }
        keyboard.tick(seconds: dt)
        input = Controls.read(assigned: assigned, speed: { speeds.speed(of: $0, now: time) }, keyboard: keyboard)
        site.step(arm: input.arm, drive: input.drive, seconds: dt)
        game.update(site, seconds: dt)
        if game.mode != modes.last { modes.append(game.mode) }
        rig.update(site, seconds: dt)
        if let t = site.toast, t.age == 0 { toasts.append(t.text) }
        eventsSinceLog += site.events
        events += site.events
        for limit in site.machine.state.limits {
            limitFrames[limit, default: 0] += 1
            if !limitsSinceLog.contains(limit) { limitsSinceLog.append(limit) }
        }
        if frame % Int(Self.rate * Self.logInterval) == 0 { record() }
    }

    private mutating func record() {
        let s = site.machine.state, g = site.machine.geometry
        let jaw = Machine.jaw(s, g), point = site.machine.grapplePoint, axis = site.machine.pose.axis
        func r(_ v: Double, _ places: Double = 1000) -> Double { (v * places).rounded() / places }
        let pods: [[String: Any]] = site.task.pods.map { pod in
            let state: String
            switch pod.state {
            case .ground: state = "ground"
            case .held: state = "held"
            case .loaded: state = "pad"
            case .moving: state = pod.support == nil ? "falling" : "sliding"
            case .racked: state = "rack"
            }
            let axis = pod.axis
            return ["x": r(pod.position.x), "y": r(pod.position.y), "z": r(pod.position.z), "state": state,
                    "distance": r(pod.position.distance(to: point)), "atRest": pod.atRest,
                    "vx": r(pod.velocity.x), "vy": r(pod.velocity.y), "vz": r(pod.velocity.z),
                    "lean": r(pod.tilt), "axis": ["x": r(axis.x), "y": r(axis.y), "z": r(axis.z)],
                    "slot": pod.slot.map { $0 + 1 } ?? 0]
        }
        log.append([
            "time": r(time, 100),
            "tracks": ["x": r(s.x), "z": r(s.z), "heading": r(s.heading)],
            "cab": r(s.swing), "boom": r(s.boom), "arm": r(s.arm),
            "grapple": ["x": r(point.x), "y": r(point.y), "z": r(point.z), "out": r(jaw.r), "angle": r(jaw.phi),
                        "tilt": r(s.tilt), "rotation": r(s.turn), "opening": r(s.opening), "side": r(s.side),
                        "axis": ["x": r(axis.x), "y": r(axis.y), "z": r(axis.z)]],
            "limits": limitsSinceLog,
            "limitWords": ["arm": site.limitWord(.arm) ?? "", "drive": site.limitWord(.drive) ?? ""],
            "hint": site.hint(grip: "space", release: "⇧ space") ?? "",
            "toast": site.toast?.text ?? "",
            "inReach": site.podInReach.map { $0 + 1 } ?? 0,
            "clock": r(site.clock, 10),
            "pods": pods,
            "cargo": site.task.loaded,
            "landerHeight": r(site.task.landerHeight),
            "stopped": s.stopped,
            "mode": site.context,
            "screen": game.mode.rawValue,
            "contexts": game.mode.contextIDs,
            "unavailable": site.unavailable,
            "view": rig.mode.rawValue,
            "blocks": Dictionary(uniqueKeysWithValues: DeviceBlocks.all(site, game).map { ($0.kind, StreamLines.show($0.kind, $0.show, version: 2)) }),
            "drops": game.drops, "perfect": game.perfect,
            "events": eventsSinceLog.map(Self.entry),
            "visual": ["pitch": r(site.visual.pitch, 10000), "roll": r(site.visual.roll, 10000), "boomBounce": r(site.visual.boomBounce, 10000),
                       "leftTrack": r(site.visual.leftTrack), "rightTrack": r(site.visual.rightTrack)],
            "thrust": r(site.task.thrust),
        ])
        limitsSinceLog = []
        eventsSinceLog = []
    }

    /// An event as a log entry: `type` and its fields (positions as `x`, `y`, `z`; pods numbered from 1).
    static func entry(_ event: SiteEvent) -> [String: Any] {
        func r(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        func at(_ p: Point3) -> [String: Any] { ["x": r(p.x), "y": r(p.y), "z": r(p.z)] }
        switch event {
        case let .podLanded(pod, p, speed, on): return ["type": "podLanded", "pod": pod + 1, "at": at(p), "speed": r(speed), "on": on.rawValue]
        case let .podBounced(pod, p, speed): return ["type": "podBounced", "pod": pod + 1, "at": at(p), "speed": r(speed)]
        case let .podHitByTracks(pod, p, speed): return ["type": "podHitByTracks", "pod": pod + 1, "at": at(p), "speed": r(speed)]
        case let .podHitByGrapple(pod, p, speed): return ["type": "podHitByGrapple", "pod": pod + 1, "at": at(p), "speed": r(speed)]
        case let .podsCollided(pod, other, p, speed): return ["type": "podsCollided", "pod": pod + 1, "other": other + 1, "at": at(p), "speed": r(speed)]
        case let .podAtRest(pod, p, onPad): return ["type": "podAtRest", "pod": pod + 1, "at": at(p), "onPad": onPad]
        case let .jawsClosed(pod): return ["type": "jawsClosed", "pod": pod.map { $0 + 1 } ?? 0]
        case let .podReleased(pod, v): return ["type": "podReleased", "pod": pod + 1, "velocity": at(v)]
        case let .podLeftRack(pod): return ["type": "podLeftRack", "pod": pod + 1]
        case let .tracks(left, right): return ["type": "tracks", "left": r(left), "right": r(right)]
        case let .liftOff(stage): return ["type": "liftOff", "stage": stage.rawValue]
        case let .stoppedHard(speed): return ["type": "stoppedHard", "speed": r(speed)]
        case let .limitHit(name): return ["type": "limitHit", "limit": name]
        }
    }

    /// One line: simulated seconds, pods loaded, limits hit.
    public var summary: String {
        let limits = limitFrames.sorted { $0.key < $1.key }.map { "\($0.key) " + String(format: "%.1f", Double($0.value) / Self.rate) + " s" }
        return "played " + String(format: "%.1f", time) + " s · pods loaded \(site.task.loaded) / \(site.task.pods.count)"
            + (site.task.finished ? " (lift-off; " + site.finishTime + (game.result.map { "; " + GameRules.starText($0.stars) } ?? "") + ")" : "") + " · limits hit: " + (limits.isEmpty ? "none" : limits.joined(separator: ", "))
    }

    /// The log as JSON text.
    public var logJSON: Data {
        (try? JSONSerialization.data(withJSONObject: log, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("[]".utf8)
    }
}
