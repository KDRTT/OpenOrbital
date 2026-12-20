import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// A client's end of the stream's socket. `line` waits on a thread of its own, so the main thread stays free.
private final class StreamSocket: @unchecked Sendable {
    private let descriptor: Int32
    private var buffer = Data()
    init(_ place: SocketPlace) throws {
        descriptor = try place.connect()
        _ = fcntl(descriptor, F_SETFL, 0)
        var limit = timeval(tv_sec: 60, tv_usec: 0)                              // only a way out of a failing test
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
    deinit { close(descriptor) }
    func say(_ text: String) { _ = Data((text + "\n").utf8).withUnsafeBytes { write(descriptor, $0.baseAddress!, $0.count) } }
    /// The next line; nil once the other end closed.
    func line() async -> String? { await offThePool { self.next() } }
    private func next() -> String? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                buffer = Data(buffer[(end + 1)...])
                return line
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[..<count])
        }
    }
}

/// The motion stream over a real socket in a folder of the test's own (docs/DESIGN-motion-stream.md, "The server"). No
/// device, no window, and the program at the other end is the test's to name.
@MainActor
struct StreamServiceTests {
    typealias S = StreamStage
    static func place(_ folder: BridgeFolder) -> SocketPlace { SocketPlace(folder: folder.url, name: StreamService.socketName) }

    /// `box` hears of changes; waits for a condition by the hub's own callbacks, never by a clock.
    @MainActor private final class Waiter {
        var waiting: [(() -> Bool, CheckedContinuation<Void, Never>)] = []
        func until(_ condition: @escaping () -> Bool) async {
            if condition() { return }
            await withCheckedContinuation { waiting.append((condition, $0)) }
        }
        func check() { let now = waiting; waiting = []; for item in now { if item.0() { item.1.resume() } else { waiting.append(item) } } }
    }

    @Test func helloMotionValuesAndTheEnd() async throws {
        let folder = BridgeFolder(), place = Self.place(folder), s = S(), waiter = Waiter()
        s.hub.onLive = { s.live.append($0); waiter.check() }
        s.front(S.robot, pid: 7)
        let service = StreamService(hub: s.hub, place: place, read: { [program = S.program(S.robot, pid: 7)] _ in program })
        service.start()
        #expect(service.isServing)
        var info = stat()
        #expect(lstat(place.path, &info) == 0 && info.st_mode & 0o777 == 0o600 && lstat(folder.url.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
        let client = try StreamSocket(place)
        client.say(S.hello(axes: ["x", "ry"]))
        #expect(await client.line()?.contains(#""granted":{"axes":["x","ry"]"#) == true)
        #expect(await client.line() == StreamHubTests.active)
        s.cap([350, 0, 0, 0, -350, 0])                                            // pushed right, tilted right
        #expect(await client.line() == #"{"t":"motion","seq":1,"dt":0,"v":[1,1]}"#)
        client.say(#"{"t":"show","kind":"robotarm.status","line":"Holding"}"#)
        await waiter.until { s.live.last?["robotarm.status"]?.line == "Holding" }
        service.stop()
        var rest: [String] = []
        while let line = await client.line() { rest.append(line) }
        #expect(rest.suffix(3).map { $0 } == [#"{"t":"motion","seq":2,"dt":0,"v":[0,0]}"#, #"{"t":"active","on":false,"why":"mode"}"#, #"{"t":"bye","why":"quit"}"#])
        #expect(s.live.last == [:] && !service.isServing && lstat(place.path, &info) != 0)
        // It can serve again.
        service.start()
        #expect(service.isServing)
        service.stop()
    }

    @Test func whatIsNoHelloOrNoProgramIsClosed() async throws {
        let folder = BridgeFolder(), place = Self.place(folder), s = S(), known = Shared(true)
        let service = StreamService(hub: s.hub, place: place, read: { [program = S.program(S.robot, pid: 7)] _ in known.value ? program : nil })
        service.start()
        defer { service.stop() }
        for text in ["GET / HTTP/1.1", #"{"t":"context","ids":[]}"#, "[]"] {
            let client = try StreamSocket(place)
            client.say(text)
            #expect(await client.line() == nil, "\(text)")
        }
        let future = try StreamSocket(place)
        future.say(#"{"t":"hello","stream":0,"name":"x","profile":"axes"}"#)
        #expect(await future.line() == #"{"t":"error","code":"version","max":2}"#)   // the server's highest version
        known.value = false                                                      // code without a signature
        let unsigned = try StreamSocket(place)
        #expect(await unsigned.line() == #"{"t":"bye","why":"removed"}"#)
        #expect(await unsigned.line() == nil && s.hub.connectedApps.isEmpty)
    }

    /// Listener review L2: the program that was checked becomes another one. Its next line closes the connection, and what it
    /// had on the device goes with it.
    @Test func aClientThatBecomesAnotherProgramIsDropped() async throws {
        let folder = BridgeFolder(), place = Self.place(folder), s = S(), waiter = Waiter()
        s.hub.onLive = { s.live.append($0); waiter.check() }
        s.hub.onContext = { s.contexts.append($1 + ":" + $0.joined(separator: ",")); waiter.check() }
        s.hub.onChange = { waiter.check() }
        let service = StreamService(hub: s.hub, place: place, read: { [program = S.program(S.robot, pid: 7)] _ in program })
        service.start()
        defer { service.stop() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // Says hello, and after the answer shows something; waits for a key; then runs another program on the same socket.
        process.arguments = ["-MSocket", "-e", #"""
        $^F = 100; socket(S, PF_UNIX, SOCK_STREAM, 0); connect(S, sockaddr_un($ARGV[0])) or die;
        sub upto { my $seen = ""; while (index($seen, $_[0]) < 0) { sysread(S, $part, 4096) or die; $seen .= $part; } }
        syswrite(S, $ARGV[1] . "\n"); upto("\"active\"");
        syswrite(S, "{\"t\":\"show\",\"kind\":\"robotarm.status\",\"line\":\"mine\"}\n{\"t\":\"context\",\"ids\":[\"teach\"]}\n");
        upto("\"key\"");
        $n = fileno(S); exec("/bin/sh", "-c", "echo '{\"t\":\"show\",\"kind\":\"robotarm.status\",\"line\":\"other\"}' >&$n; read x <&$n");
        """#, place.path, S.hello()]
        try process.run()
        await waiter.until { s.contexts.last == S.robot + ":teach" }
        #expect(s.live.last?["robotarm.status"]?.line == "mine" && s.hub.connectedApps == [S.robot])
        #expect(s.hub.press("robotarm.grip", app: S.robot, holder: nil))
        await waiter.until { s.hub.connectedApps.isEmpty }
        #expect(s.live.last == [:] && s.contexts.last == S.robot + ":" && !s.live.contains { $0["robotarm.status"]?.line == "other" })
        await offThePool { process.waitUntilExit() }
    }

    /// The other end here is the test process itself: macOS says which code it is, and nothing about it is proven by Apple's
    /// certificate for an app of somebody else.
    @Test func aRealPeerIsRecognisedByItsCode() throws {
        var pair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { pair.forEach { close($0) } }
        let peer = try #require(PeerCredentials(socket: pair[0]))
        let program = try #require(StreamProgram.read(peer)), identity = try #require(PeerCheck.identity(of: peer))
        #expect(program.pid == getpid() && program.path == identity.executable && program.identifier == identity.identifier)
        #expect(program.codeHash.count >= 40 && program.codeHash.allSatisfy(\.isHexDigit))
        #expect(StreamProgram.read(peer) == program && (identity.teamID != nil || !program.isProven))
        #expect(StreamApproval.name(ofPath: "/Applications/Robot Arm.app/Contents/MacOS/RobotArm") == "Robot Arm")
        #expect(StreamApproval.name(ofPath: "/usr/local/bin/python3.13") == "python3.13")
    }

    /// A client that stops reading finds little old motion in the kernel when it reads again; other sockets keep macOS's size.
    @Test func theStreamsSocketHasASmallSendBuffer() {
        func sendBuffer(_ limit: Int?) -> Int32 {
            var pair: [Int32] = [0, 0]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return -1 }
            defer { close(pair[1]) }
            let connection = LocalSocketConnection(descriptor: pair[0], credentials: PeerCredentials(uid: getuid(), pid: getpid(), auditToken: Data()),
                                                   limits: .init(maxLine: 16, maxUnsent: 64, sendBuffer: limit))
            var size: Int32 = 0, length = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(pair[0], SOL_SOCKET, SO_SNDBUF, &size, &length)
            withExtendedLifetime(connection) {}
            return size
        }
        #expect(sendBuffer(StreamLimits.sendBuffer) <= Int32(2 * StreamLimits.sendBuffer))
        #expect(sendBuffer(nil) >= 8192)
    }

    @Test func theSocketsPathIsTheOneInTheGuide() {
        #expect(StreamService.userPlace(home: "/Users/me")?.path == "/Users/me/Library/Application Support/OpenOrbital/motion.sock")
        #expect(StreamService.userPlace(home: "/Users/" + String(repeating: "m", count: 90)) == nil)
        #expect(StreamService.userPlace(home: nil) == nil)
    }

    /// The guide's messages are the ones the code reads and writes.
    @Test func everyMessageInTheGuideIsOne() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let guide = try String(contentsOf: root.appendingPathComponent("docs/motion-stream.md"), encoding: .utf8)
        let blocks = guide.split(separator: "\n").filter { $0.hasPrefix(#"{"t":"#) }.map(String.init)
        #expect(blocks.count == 7)          // 2026-12-20: the show of version 2, with a tone and an icon; the refused notice
        for line in blocks where !line.contains(#""server""#) && !line.hasPrefix(#"{"t":"refused""#) {
            let message = try StreamDecoder.read(Data(line.utf8))
            #expect(message != .unknown, "\(line)")
        }
        let grant = StreamServerMessage.Grant(axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true)
        let sent: [StreamServerMessage] = [
            .hello(app: "com.example.robotarm", device: "SpaceMouse Enterprise", granted: grant), .motion(seq: 812, dt: 0.016, v: [0.5, 0, 0, 0, 0, 0]),
            .active(on: true, why: nil), .active(on: false, why: .app), .key(id: "robotarm.grip", down: true), .filter(rotation: false), .bye(.removed),
            .helloError(field: "want.rate"), .versionError,
            .refused(StreamNotice(of: "show", code: "not-a-live-block", field: "kind", kind: "excavator.target")),
            .refused(StreamNotice(of: nil, code: "not-json")), .byeRefused(code: "not-a-live-block")]
        for message in sent { #expect(guide.contains(message.line), "\(message.line)") }
        for why in StreamServerMessage.Inactive.allCases.map(\.rawValue) + StreamServerMessage.Bye.allCases.map(\.rawValue) { #expect(guide.contains("`\(why)`")) }
        #expect(guide.contains("OpenOrbital/" + StreamService.socketName))
    }

    /// The tilt of the cap, from the hand to the wire: tilted right is a negative roll in the Enterprise's reports, as measured on
    /// 2026-10-16 (`docs/enterprise-motion.json`), and a positive `ry`. Each other direction the same way.
    @Test func theMeasuredDirectionsHaveTheGuidesSigns() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let measured = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("docs/enterprise-motion.json"))) as? [String: Any])
        let raw = try #require(measured["raw"] as? [[String: Any]])
        let positive: [String: StreamAxis] = ["SLIDE RIGHT": .x, "LIFT UP": .z, "TILT BACK": .rx, "TILT RIGHT": .ry, "TWIST COUNTER-CLOCKWISE": .rz]
        for (move, axis) in positive {
            let found = try #require(raw.first { $0["move"] as? String == move })
            var report = [0, 0, 0, 0, 0, 0]
            report[try #require(found["axis"] as? Int)] = try #require(found["peak"] as? Int)
            let values = StreamAxes.defaults.deflections(report: report)
            #expect(values[axis.index] > 0 && values.filter { $0 != 0 }.count == 1, "\(move)")
        }
    }

    /// Opening the socket touches no device: nothing of the stream's code can.
    @Test func theStreamsCodeKnowsNoDevice() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenOrbitalKit/Stream")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.count >= 4)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["IOKit", "IOHID", "TDxDirect", "TDxNavlib", "AppKit"] { #expect(!text.contains(word), "\(file.lastPathComponent): \(word)") }
        }
    }
}

/// The controller's side: who has the cap, the keys, the modes and the live blocks, for any device.
@MainActor
struct StreamControllerTests {
    typealias S = StreamStage
    typealias Spy = StandaloneControllerTests.Spy

    /// A controller on the stage's recipes (and SolidCraft's) with the stage's hub as its stream.
    func make(_ s: S) -> StandaloneController {
        let c = StandaloneController(device: FakeDevice(), hooks: .init(
            send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { s.time }, pid: { _ in nil }, media: { _ in true }),
            settings: Recipes.defaults(), registry: s.registry)
        c.start()
        c.stream = s.hub
        return c
    }

    static func stage() -> S { S([S.recipe(S.robot, module: "robotarm")] + Recipes.builtIn.filter { $0.app?.provider == "solidcraft" }) }

    @Test func theCapGoesToTheClientInFrontAndToSolidCraftsBridgeInItsTurn() {
        let s = Self.stage(), c = make(s), bridge = FakeBridge()
        c.setBridge(bridge)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        #expect(robot.take().last == StreamHubTests.inactive)
        c.frontmostChanged(bundleID: S.robot, pid: 7)
        #expect(robot.take() == [StreamHubTests.active])
        c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        #expect(robot.take() == [#"{"t":"motion","seq":1,"dt":0,"v":[1]}"#] && bridge.lines.isEmpty)
        // Locked into the robot: another app in front changes nothing.
        #expect(c.toggleLock())
        c.frontmostChanged(bundleID: S.solid, pid: 9)
        #expect(robot.take().isEmpty)
        c.toggleLock()
        #expect(robot.take().last == StreamHubTests.inactive)
        s.time += 0.016; c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        s.time += 0.016; c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        #expect(robot.take().isEmpty && !bridge.lines.isEmpty)
        // The Mac locks: nothing, and it hears why.
        c.frontmostChanged(bundleID: S.robot, pid: 7); _ = robot.take()
        c.macLocked = true
        #expect(robot.take().last == #"{"t":"active","on":false,"why":"mac"}"#)
        c.stop()
    }

    /// Found with the hardware: a client heard `active:on` while SolidCraft's bridge held the cap, then got no motion, because
    /// the stream was told who has the cap only when the app or lock changed, not when the bridge got its client.
    @Test func aClientHearsOffWhileSolidCraftsBridgeHoldsTheCapAndOnAgainWhenItLeaves() {
        let s = S([S.recipe(S.robot, module: "robotarm", background: true)] + Recipes.builtIn.filter { $0.app?.provider == "solidcraft" })
        let c = make(s), bridge = FakeBridge()
        bridge.hasClient = false
        c.setBridge(bridge)
        c.focusSettings = FocusSettings(parts: [.cap: .app(ModuleCatalog.solidCraftApp)])
        c.frontmostChanged(bundleID: "com.apple.finder", pid: 3)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        #expect(robot.take().last == StreamHubTests.active)               // SolidCraft has the cap, but no bridge client yet
        bridge.hasClient = true; c.bridgeClientChanged()
        #expect(robot.take().last == StreamHubTests.inactive)             // why: app
        s.time += 0.016; c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        s.time += 0.016; c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        #expect(robot.take().isEmpty && !bridge.lines.isEmpty)
        // The cap leaves SolidCraft (the Finder keeps it): the client receives again.
        c.focusSettings = FocusSettings()
        c.applyFocus()
        #expect(robot.take().last == StreamHubTests.active)
        s.time += 0.016
        c.handle(.motion(x: 350, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0))
        #expect(robot.take().contains { $0.contains(#""t":"motion""#) })
        c.stop()
    }

    @Test func aStreamKeyGoesDownAndUpWithTheDevicesKey() {
        let s = Self.stage(), c = make(s)
        c.layouts = [RecipeModuleTests.any([.action(.command("robotarm.grip"), key: 4)])]
        c.frontmostChanged(bundleID: "com.example.other", pid: 3)
        c.followApps()
        let code = RecipeModuleTests.code(4)
        c.handle(.key(code: code, down: true)); c.handle(.key(code: 0, down: false))
        #expect(c.state.note == "Robotarm is not connected")
        let robot = s.connect(S.program(S.robot, pid: 7)).pipe
        _ = robot.take()
        c.handle(.key(code: code, down: true))
        #expect(robot.take() == [#"{"t":"key","id":"robotarm.grip","down":true}"#])
        c.handle(.key(code: 0, down: false))
        #expect(robot.take() == [#"{"t":"key","id":"robotarm.grip","down":false}"#])
        // Held while the Mac locks: it comes up.
        c.handle(.key(code: code, down: true)); _ = robot.take()
        c.macLocked = true
        #expect(robot.take().contains(#"{"t":"key","id":"robotarm.grip","down":false}"#))
        c.stop()
    }

    @Test func theAppsModeChoosesItsScreenUntilItLeaves() throws {
        let s = Self.stage(), c = make(s)
        let teach = Layout(id: S.robot + "@teach", name: "Teach", device: "spaceMouseEnterprise", app: S.robot, context: "teach",
                           blocks: [Block(kind: "robotarm.status", keys: [1, 2])])
        let own = Layout(id: S.robot, name: "Robot", device: "spaceMouseEnterprise", app: S.robot, blocks: [.action(.command("robotarm.grip"), key: 1)])
        c.layouts = [own]; c.contextLayouts = [teach]
        c.frontmostChanged(bundleID: S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7))
        s.say(#"{"t":"context","ids":["teach"]}"#, robot.id)
        #expect(c.state.layout == teach && c.context(ofApp: S.robot) == ["teach"])
        s.say(#"{"t":"show","kind":"robotarm.status","line":"Holding"}"#, robot.id)
        #expect(c.state.liveValues["robotarm.status"]?.line == "Holding" && c.state.liveBlocks == ["robotarm.status": "Status"])
        s.hub.gone(robot.id)
        #expect(c.state.layout == own && c.state.liveValues.isEmpty && c.context(ofApp: S.robot).isEmpty)
        c.stop()
    }

    /// The stream takes the cap and the keys of a device that only a recipe describes.
    @Test func anAddedDevicesCapAndKeysReachTheClient() throws {
        let six = try RecipeValidator.read(Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/device-1-sixkeys.openorbital-recipe")), source: .user)
        let recipe = try #require(six.device), s = Self.stage(), c = make(s)
        c.frontmostChanged(bundleID: S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x", "y"])).pipe
        _ = robot.take()
        var cap = CapMotion()
        cap.x = 350; cap.y = -350
        c.capMoved(cap, from: DeviceKind(settingsKey: recipe.settingsKey))
        #expect(robot.take() == [#"{"t":"motion","seq":1,"dt":0,"v":[1,1]}"#])
        c.pressing("sixkeys a") { c.perform(.command("robotarm.grip")) }
        #expect(robot.take() == [#"{"t":"key","id":"robotarm.grip","down":true}"#])
        s.hub.release("sixkeys a")
        #expect(robot.take() == [#"{"t":"key","id":"robotarm.grip","down":false}"#])
        c.stop()
    }

    @Test func aLiveBlockDrawsItsTextsAndFallsBackToItsLabel() {
        let us = Locale(identifier: "en_US")
        #expect(LiveBlockText(label: "Status", show: nil) == LiveBlockText(label: "Status", show: nil, locale: us))
        let none = LiveBlockText(label: "Status", show: nil, locale: us)
        #expect(none.title == "Status" && none.main == "–" && none.line == nil)
        let full = LiveBlockText(label: "Status", show: StreamShow(kind: "a.b", title: "Gripper", line: "Holding", value: 0.82, unit: "kg", level: 0.4), locale: us)
        #expect(full.title == "Gripper" && full.main == "0.82 kg" && full.line == "Holding")
        let line = LiveBlockText(label: "Status", show: StreamShow(kind: "a.b", line: "Holding"), locale: us)
        #expect(line.title == "Status" && line.main == "Holding" && line.line == nil)
        for (value, text) in [(123456789.0, "123,457,000"), (1e9, "1,000,000,000"), (-0.0, "0"), (0.1234567, "0.123457"), (1e-30, "0")] {
            let shown = LiveBlockText.number(value, locale: us)
            #expect(!shown.lowercased().contains("e"), "\(shown)")
            if abs(value) >= 1e-9 || value == 0 { #expect(shown == text) }
        }
        #expect(LiveBlockText.number(0.82, locale: Locale(identifier: "nl_BE")) == "0,82")
        // It is drawn, and differs with its content; the level is a bar.
        var state = ScreenState()
        state.layout = RecipeModuleTests.any([Block(kind: "robotarm.status", keys: [1, 2])])
        let empty = ScreenRenderer.render(state)
        state.liveBlocks = ["robotarm.status": "Status"]
        let label = ScreenRenderer.render(state)
        state.liveValues = ["robotarm.status": StreamShow(kind: "robotarm.status", value: 5)]
        let value = ScreenRenderer.render(state)
        state.liveValues["robotarm.status"]?.level = 0.5
        #expect(empty != label && label != value && value != ScreenRenderer.render(state))
    }
}
