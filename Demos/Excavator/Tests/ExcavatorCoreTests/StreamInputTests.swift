import Foundation
import Network
import Testing
@testable import ExcavatorCore

/// The repository's stream fixtures (`Tests/Fixtures/stream/`), found from this file's place in the checkout.
private func fixture(_ path: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()      // Tests/ExcavatorCoreTests
        .deletingLastPathComponent().deletingLastPathComponent()                // Demos/Excavator
        .deletingLastPathComponent().deletingLastPathComponent()                // the repository
    let text = try String(contentsOf: root.appendingPathComponent("Tests/Fixtures/stream/" + path), encoding: .utf8)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func feed(_ lines: [String], into parser: inout StreamParser) -> [StreamEvent] {
    parser.feed(Data(lines.map { $0 + "\n" }.joined().utf8))
}

private let enterprise = StreamDevice(id: "spaceMouseEnterprise", name: "SpaceMouse Enterprise")
private let wireless = StreamDevice(id: "spaceMouseWireless", name: "SpaceMouse Wireless")

@Suite struct StreamParserTests {
    /// Every line a version 1 server sends.
    @Test func versionOneFixtures() throws {
        var parser = StreamParser()
        let hello = try fixture("1/server/hello.json")
        #expect(feed([hello], into: &parser) == [.hello(version: 1, devices: [StreamDevice(id: "", name: "SpaceMouse Enterprise")], perDevice: false)])
        #expect(feed([try fixture("1/server/motion.json")], into: &parser) == [.motion(device: "", StreamAxes(x: 0.5, y: -1, z: 0, rx: 0.0303, ry: 0, rz: 4))])
        #expect(feed([try fixture("1/server/motion-rest.json")], into: &parser) == [.motion(device: "", .zero)])
        #expect(feed([try fixture("1/server/active-off.json")], into: &parser) == [.active(false)])
        #expect(feed([try fixture("1/server/active-on.json")], into: &parser) == [.active(true)])
        #expect(feed([try fixture("1/server/filter.json")], into: &parser).isEmpty)
        #expect(feed([try fixture("1/server/key.json")], into: &parser).isEmpty)                // robotarm.grip: not ours
        #expect(feed([try fixture("1/server/bye.json")], into: &parser) == [.goodbye("slow")])
        #expect(feed([try fixture("1/server/error-hello.json")], into: &parser) == [.goodbye("hello")])
        #expect(feed([try fixture("1/server/error-version.json")], into: &parser) == [.goodbye("version")])
    }

    /// Every line a version 2 server sends.
    @Test func versionTwoFixtures() throws {
        var parser = StreamParser()
        #expect(feed([try fixture("2/server/hello.json")], into: &parser) == [.hello(version: 2, devices: [enterprise, wireless], perDevice: true)])
        #expect(feed([try fixture("2/server/motion.json")], into: &parser)
                == [.motion(device: "spaceMouseWireless", StreamAxes(x: 0.5, y: -1, z: 0, rx: 0.0303, ry: 0, rz: 4))])
        #expect(feed([try fixture("2/server/motion-rest.json")], into: &parser) == [.motion(device: "spaceMouseWireless", .zero)])
        #expect(feed([try fixture("2/server/error-hello.json")], into: &parser) == [.goodbye("hello")])
        #expect(feed([try fixture("2/server/error-version.json")], into: &parser) == [.goodbye("version")])

        // A version 2 answer without `devices`: one unnamed device, as in version 1, and `d` is not looked at.
        var plain = StreamParser()
        #expect(feed([try fixture("2/server/hello-plain.json")], into: &plain) == [.hello(version: 2, devices: [StreamDevice(id: "", name: "SpaceMouse Enterprise")], perDevice: false)])
        #expect(feed([try fixture("2/server/motion.json")], into: &plain).first == .motion(device: "", StreamAxes(x: 0.5, y: -1, rx: 0.0303, rz: 4)))
    }

    /// The hello this app sends is the specification's own example of a version 2 hello.
    @Test func theHelloIsTheFixture() throws {
        let sent = try #require(JSONSerialization.jsonObject(with: Data(StreamLines.hello.utf8)) as? NSDictionary)
        let spec = try #require(JSONSerialization.jsonObject(with: Data(try fixture("2/client/hello.json").utf8)) as? NSDictionary)
        #expect(sent == spec)
        #expect(StreamLines.hello.utf8.count < StreamParser.maxSentLine)
    }

    @Test func twoDevicesInterleavedKeepTheirNewest() throws {
        var parser = StreamParser()
        let out = feed([try fixture("2/server/hello.json"),
                        #"{"t":"motion","d":"spaceMouseEnterprise","seq":1,"dt":0,"v":[0,0,0,0.1,0,0]}"#,
                        #"{"t":"motion","d":"spaceMouseWireless","seq":1,"dt":0,"v":[0,0,0,0,0.2,0]}"#,
                        #"{"t":"motion","d":"spaceMouseEnterprise","seq":2,"dt":0.016,"v":[0,0,0,0.3,0,0]}"#,
                        #"{"t":"key","id":"excavator.grip","down":true}"#], into: &parser)
        #expect(out == [.hello(version: 2, devices: [enterprise, wireless], perDevice: true),
                        .motion(device: "spaceMouseWireless", StreamAxes(ry: 0.2)),
                        .motion(device: "spaceMouseEnterprise", StreamAxes(rx: 0.3)),
                        .key(.grip, down: true)])
    }

    @Test func keysForTheFiveCommands() {
        var parser = StreamParser()
        let lines = ExcavatorCommand.allCases.flatMap { [#"{"t":"key","id":"excavator.\#($0.rawValue)","down":true}"#,
                                                         #"{"t":"key","id":"excavator.\#($0.rawValue)","down":false}"#] }
            + [#"{"t":"key","id":"excavator.fly","down":true}"#, #"{"t":"key","id":"grip","down":true}"#, #"{"t":"key","id":"excavator.grip"}"#]
        let expected = ExcavatorCommand.allCases.flatMap { [StreamEvent.key($0, down: true), .key($0, down: false)] }
        #expect(feed(lines, into: &parser) == expected)
    }

    @Test func badLinesAndOtherMessagesAreIgnored() throws {
        var parser = StreamParser()
        #expect(feed([#"{"t":"motion","seq":1,"dt":0.01,"v":[1,0,0,0,0,0]}"#], into: &parser).isEmpty)   // no answer yet
        _ = feed([try fixture("2/server/hello.json")], into: &parser)
        let out = feed(["not json", "[1,2]", #"{"t":"motion","d":"a","seq":1,"dt":0.01,"v":[1,2]}"#,
                        #"{"t":"motion","d":"a","seq":1,"v":[1,0,0,0,0,0]}"#,
                        #"{"t":"motion","d":"a","seq":1,"dt":0.01,"v":["1",0,0,0,0,0]}"#,
                        #"{"t":"motion","d":"a","seq":1,"dt":0.01,"v":[true,0,0,0,0,0]}"#,
                        #"{"t":"motion","d":"a","seq":1,"dt":0.01,"v":[1e999,0,0,0,0,0]}"#,
                        #"{"t":"active"}"#, #"{"t":"later","x":1}"#, #"{"x":1}"#, ""], into: &parser)
        #expect(out.isEmpty)
    }

    @Test func aValueIsCappedAtTheHighestSpeed() throws {
        var parser = StreamParser()
        _ = feed([try fixture("2/server/hello.json")], into: &parser)
        #expect(feed([#"{"t":"motion","d":"x","seq":1,"dt":0.01,"v":[100,-100,0,0,0,0]}"#], into: &parser)
                == [.motion(device: "x", StreamAxes(x: 4, y: -4))])
    }

    @Test func linesSplitAcrossReadsAreJoinedAndAnOverLongOneIsDropped() {
        var parser = StreamParser()
        #expect(parser.feed(Data(#"{"t":"key","id":"exca"#.utf8)).isEmpty)
        #expect(parser.feed(Data((#"vator.home","down":true}"# + "\n").utf8)) == [.key(.home, down: true)])
        #expect(parser.feed(Data(repeating: 0x41, count: StreamParser.maxLine + 10)).isEmpty)
        #expect(parser.feed(Data(("AAAA\n" + #"{"t":"key","id":"excavator.home","down":true}"# + "\n").utf8)) == [.key(.home, down: true)])
    }

    /// The answer can be longer than 4,096 bytes when it lists many devices: it is read whole.
    @Test func aLongAnswerIsReadWhole() {
        var parser = StreamParser()
        let many = (0..<80).map { #"{"id":"device\#($0)","name":"\#(String(repeating: "n", count: 60))"}"# }.joined(separator: ",")
        let hello = #"{"t":"hello","stream":2,"granted":{"axes":["rx"],"devices":true},"devices":["# + many + "]}"
        #expect(hello.utf8.count > 4096)
        guard case .hello(_, let devices, _)? = feed([hello], into: &parser).first else { Issue.record("no answer"); return }
        #expect(devices.count == 80)
    }

    @Test func fewerAxesAreReadByTheirNames() {
        var parser = StreamParser()
        let hello = #"{"t":"hello","stream":2,"granted":{"axes":["rz","rx"],"devices":true},"devices":[{"id":"a","name":"A"}]}"#
        #expect(feed([hello, #"{"t":"motion","d":"a","seq":1,"dt":0.01,"v":[1,0.5]}"#], into: &parser).last
                == .motion(device: "a", StreamAxes(rx: 0.5, rz: 1)))
    }
}

@Suite struct DeviceSpeedsTests {
    private func hello(_ devices: [StreamDevice]) -> StreamEvent { .hello(version: 2, devices: devices, perDevice: true) }

    @Test func eachDeviceHoldsItsOwnSpeed() {
        var speeds = DeviceSpeeds()
        speeds.apply(hello([enterprise, wireless]), now: 0)
        speeds.apply(.motion(device: enterprise.id, StreamAxes(rx: 0.5)), now: 1)
        speeds.apply(.motion(device: wireless.id, StreamAxes(ry: -0.5)), now: 1.01)
        #expect(speeds.speed(of: enterprise.id, now: 1.1) == StreamAxes(rx: 0.5))
        #expect(speeds.speed(of: wireless.id, now: 1.1) == StreamAxes(ry: -0.5))
        speeds.apply(.motion(device: wireless.id, .zero), now: 1.2)                 // the rest message
        #expect(speeds.speed(of: wireless.id, now: 1.2) == .zero)
        #expect(speeds.speed(of: enterprise.id, now: 1.2) == StreamAxes(rx: 0.5))
    }

    /// The stream's rule for machines: 250 ms without a message after one that was not zero is rest.
    @Test func silenceForAQuarterSecondIsRest() {
        var speeds = DeviceSpeeds()
        speeds.apply(hello([enterprise, wireless]), now: 0)
        speeds.apply(.motion(device: enterprise.id, StreamAxes(rx: 1)), now: 10)
        speeds.apply(.motion(device: wireless.id, StreamAxes(rx: 1)), now: 10.2)
        #expect(speeds.speed(of: enterprise.id, now: 10.25) == StreamAxes(rx: 1))
        #expect(speeds.speed(of: enterprise.id, now: 10.26) == .zero)
        #expect(speeds.speed(of: wireless.id, now: 10.26) == StreamAxes(rx: 1))   // each device by itself
        #expect(speeds.speed(of: enterprise.id, now: 10.1) == .zero)              // and it stays at rest
        speeds.apply(.motion(device: enterprise.id, StreamAxes(rx: 0.2)), now: 11)  // until the next message
        #expect(speeds.speed(of: enterprise.id, now: 11.1) == StreamAxes(rx: 0.2))
    }

    @Test func aDeviceThatLeavesIsAtRest() {
        var speeds = DeviceSpeeds()
        speeds.apply(hello([enterprise, wireless]), now: 0)
        speeds.apply(.motion(device: wireless.id, StreamAxes(ry: 1)), now: 1)
        speeds.apply(.motion(device: enterprise.id, StreamAxes(ry: 1)), now: 1)
        speeds.apply(hello([enterprise]), now: 1.05)
        #expect(speeds.devices == [enterprise])
        #expect(speeds.speed(of: wireless.id, now: 1.1) == .zero)
        #expect(speeds.speed(of: enterprise.id, now: 1.1) == StreamAxes(ry: 1))
    }

    @Test func activeOffAndGoodbyeStopEverything() {
        var speeds = DeviceSpeeds()
        speeds.apply(hello([enterprise]), now: 0)
        speeds.apply(.motion(device: enterprise.id, StreamAxes(rz: 1)), now: 1)
        speeds.apply(.active(false), now: 1.01)
        #expect(speeds.speed(of: enterprise.id, now: 1.02) == .zero)
        speeds.apply(.motion(device: enterprise.id, StreamAxes(rz: 1)), now: 2)
        speeds.apply(.goodbye("quit"), now: 2.01)
        #expect(speeds.speed(of: enterprise.id, now: 2.02) == .zero && speeds.devices.isEmpty)
    }

    @Test func anUnlistedDeviceIsOneMore() {
        var speeds = DeviceSpeeds()
        speeds.apply(hello([enterprise]), now: 0)
        speeds.apply(.motion(device: "cadMouse", StreamAxes(x: 1)), now: 1)
        #expect(speeds.devices.map(\.id) == [enterprise.id, "cadMouse"])
    }

    @Test func versionOneHasOneUnnamedDevice() throws {
        var parser = StreamParser()
        var speeds = DeviceSpeeds()
        for event in feed([try fixture("1/server/hello.json"), try fixture("1/server/motion.json")], into: &parser) { speeds.apply(event, now: 5) }
        #expect(speeds.devices == [StreamDevice(id: StreamDevice.single, name: "SpaceMouse Enterprise")])
        #expect(speeds.speed(of: StreamDevice.single, now: 5.1).rz == 4)
    }
}

@Suite struct OutboxTests {
    @Test func onlyChangesAndAtMostFiveASecond() {
        var box = Outbox()
        box.set("context", StreamLines.context(["empty"]))
        box.set("cargo", StreamLines.cargo(loaded: 0, of: 3))
        #expect(box.due(now: 0).count == 2)
        #expect(box.due(now: 1).isEmpty)                                       // nothing changed
        box.set("context", StreamLines.context(["carrying"]))
        #expect(box.due(now: 1) == [StreamLines.context(["carrying"])])
        box.set("context", StreamLines.context(["empty"]))
        #expect(box.due(now: 1.1).isEmpty)                                     // too soon: it waits
        #expect(box.due(now: 1.2) == [StreamLines.context(["empty"])])
        box.resendAll()                                                        // a new answer
        #expect(box.due(now: 1.3).count == 2)
    }

    @Test func theLinesAreWithinTheStreamsRules() throws {
        let lines = [StreamLines.cargo(loaded: 1, of: 3), StreamLines.cargo(loaded: 9, of: 3), StreamLines.machine(title: "Out 4.1 m · up 0.7 m", stopped: true),
                     StreamLines.machine(title: String(repeating: "x", count: 60), stopped: false), StreamLines.context(["empty"]),
                     StreamLines.unavailable(["grip", "release"]), StreamLines.unavailable([])]
        for line in lines {
            let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            #expect(line.utf8.count < StreamParser.maxSentLine && !line.contains("\n"))
            if let title = object["title"] as? String { #expect((1...24).contains(title.count)) }
            if let text = object["line"] as? String { #expect(text.count <= 40) }
            if let level = object["level"] as? Double { #expect((0...1).contains(level)) }
        }
        let cargo = try #require(JSONSerialization.jsonObject(with: Data(StreamLines.cargo(loaded: 1, of: 3).utf8)) as? [String: Any])
        #expect(cargo["kind"] as? String == "excavator.cargo" && cargo["title"] as? String == "Cargo 1 / 3")
        // The shape of the specification's own messages.
        let context = try #require(JSONSerialization.jsonObject(with: Data(try fixture("1/client/context.json").utf8)) as? [String: Any])
        let ours = try #require(JSONSerialization.jsonObject(with: Data(StreamLines.context(["empty"]).utf8)) as? [String: Any])
        #expect(Set(context.keys) == Set(ours.keys))
        let unavailable = try #require(JSONSerialization.jsonObject(with: Data(StreamLines.unavailable(["grip"]).utf8)) as? [String: Any])
        #expect(unavailable["t"] as? String == "unavailable" && unavailable["commands"] as? [String] == ["grip"])
    }
}

/// The client end to end against a fake server on a Unix socket in a temporary folder (never Open Orbital's own).
@MainActor
@Suite struct StreamInputTests {
    private final class Server: @unchecked Sendable {
        var received = ""
        var connection: NWConnection?
    }

    @Test func saysHelloReceivesTwoDevicesAndSendsItsBlocks() async throws {
        let folder = URL(fileURLWithPath: "/private/tmp/ex-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("s.sock").path
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: path)
        let listener = try NWListener(using: parameters)
        let server = Server()
        let answer = try fixture("2/server/hello.json")
        let ready = AsyncStream<Void>.makeStream(), arrived = AsyncStream<Void>.makeStream(), sent = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { ready.continuation.yield() } }
        listener.newConnectionHandler = { connection in
            server.connection = connection
            connection.start(queue: .main)
            @Sendable func read() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, complete, _ in
                    let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    let first = server.received.isEmpty
                    server.received += text
                    if first {
                        let lines = [answer, #"{"t":"motion","d":"spaceMouseEnterprise","seq":1,"dt":0,"v":[0,0,0,-0.5,0,0]}"#,
                                     #"{"t":"motion","d":"spaceMouseWireless","seq":1,"dt":0,"v":[0,0,0,0,0.25,0]}"#,
                                     #"{"t":"key","id":"excavator.view","down":true}"#]
                        connection.send(content: Data(lines.map { $0 + "\n" }.joined().utf8), completion: .contentProcessed { _ in })
                    } else if server.received.components(separatedBy: "\n").count >= 5 {
                        sent.continuation.yield()
                    }
                    if !complete { read() }
                }
            }
            read()
        }
        listener.start(queue: .main)
        defer { listener.cancel() }
        for await _ in ready.stream { break }

        let input = StreamInput()
        var now = 100.0
        input.clock = { now }
        var events: [StreamEvent] = []
        input.onEvent = { events.append($0); if events.count == 4 { arrived.continuation.yield() } }
        input.connect(path: path)
        for await _ in arrived.stream { break }

        #expect(server.received == StreamLines.hello + "\n")
        #expect(input.state == .connected)
        #expect(input.devices == [enterprise, wireless])
        #expect(input.speed(of: enterprise.id) == StreamAxes(rx: -0.5))
        #expect(input.speed(of: wireless.id) == StreamAxes(ry: 0.25))
        #expect(events.last == .key(.view, down: true))
        now += 0.3                                                             // no message for 300 ms: at rest
        #expect(input.speed(of: enterprise.id) == .zero)

        input.send("context", StreamLines.context(["carrying"]))
        input.send("unavailable", StreamLines.unavailable(["grip", "release"]))
        input.send("excavator.cargo", StreamLines.cargo(loaded: 0, of: 3))
        for _ in 0..<3 { input.flush(); now += 1 }                              // the warm-up: a line a second, cargo first, then the mode
        for await _ in sent.stream { break }
        #expect(server.received == StreamLines.hello + "\n" + StreamLines.cargo(loaded: 0, of: 3) + "\n" + StreamLines.context(["carrying"]) + "\n"
                + StreamLines.unavailable(["grip", "release"]) + "\n")
        input.disconnect()
        #expect(input.state == .off && input.devices.isEmpty)
    }
}

// MARK: - The warm-up and the movement-only mode (an outdated recipe in Open Orbital)

/// What the demo sends over time: the cargo block, the mode, the grey commands and three more blocks, all changing.
private func state(_ step: Int, into box: inout Outbox) {
    box.set("excavator.cargo", StreamLines.cargo(loaded: step % 4, of: 3))
    box.set("context", StreamLines.context(step % 2 == 0 ? ["empty"] : ["carrying"]))
    box.set("unavailable", StreamLines.unavailable(step % 3 == 0 ? ["grip"] : []))
    for kind in ["excavator.machine", "excavator.target", "excavator.clock"] {
        box.set(kind, StreamLines.show(kind, BlockShow(title: "\(kind) \(step)"), version: 2))
    }
}

@Suite struct OutboxWarmUpTests {
    /// The server closes the connection at the 21st refused line in 10 seconds (`StreamLimits.maxRefusals` = 20 in
    /// `refusalWindow` = 10). Even if every line sent in the warm-up were refused, the demo stays under it.
    @Test func theWarmUpStaysUnderTheServersRefusalLimitEvenIfEveryLineIsRefused() {
        var box = Outbox()
        var times: [TimeInterval] = []
        box.resendAll(now: 0)
        var step = 0, now = 0.0
        while now < Outbox.warmUp - 0.001 {                         // 60 frames a second, the state changing every frame
            state(step, into: &box); step += 1
            for _ in box.due(now: now) { times.append(now) }
            now += 1.0 / 60
        }
        #expect(times.count <= Int(Outbox.warmUp / Outbox.warmGap))                       // 12 lines in 12 s
        #expect(times.count <= Outbox.serverRefusalLimit)
        for start in times {                                                              // any window of 10 s
            let inWindow = times.filter { $0 >= start && $0 - start < Outbox.serverRefusalWindow }.count
            #expect(inWindow <= 10 && inWindow <= Outbox.serverRefusalLimit)
        }
        for pair in zip(times, times.dropFirst()) { #expect(pair.1 - pair.0 >= Outbox.warmGap - 1e-6) }
        #expect(times.first == 0)                                                         // the first line goes at once
    }

    @Test func theCargoBlockGoesFirstThenTheModeThenTheOthersInTurn() throws {
        var box = Outbox()
        box.resendAll(now: 0)
        state(0, into: &box)
        var lines: [String] = []
        for second in 0..<6 { lines += box.due(now: Double(second)) }
        func kind(_ line: String) throws -> String {
            let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            return (object["kind"] as? String) ?? (object["t"] as? String) ?? ""
        }
        let order = try lines.map(kind)
        #expect(Array(order.prefix(2)) == ["excavator.cargo", "context"])
        #expect(Set(order) == ["excavator.cargo", "context", "unavailable", "excavator.machine", "excavator.target", "excavator.clock"])
    }

    /// With a normal server nothing changes after the warm-up: the normal rates, every changed key at most every 0.2 s.
    @Test func afterTheWarmUpTheNormalRatesApply() {
        var box = Outbox()
        box.resendAll(now: 0)
        state(0, into: &box)
        for second in 0..<12 { _ = box.due(now: Double(second)) }                         // everything went out
        state(1, into: &box)
        #expect(box.due(now: Outbox.warmUp).count >= 5)                                   // the changed keys, all at once
        state(2, into: &box)
        #expect(box.due(now: Outbox.warmUp + 0.1).isEmpty)
        #expect(box.due(now: Outbox.warmUp + 0.2).count >= 5)
    }

    @Test func aLineThatIsNotGrantedDoesNotUseTheWarmUp() {
        var box = Outbox()
        box.resendAll(now: 0)
        state(0, into: &box)
        #expect(box.due(now: 0, grants: StreamGrants()).isEmpty)
        #expect(box.due(now: 0.1).count == 1)                                             // nothing was spent by the refusal to send
    }
}

/// A fake Open Orbital: a Unix socket in a temporary folder that keeps every connection and what each received.
@MainActor
private final class FakeServer {
    final class Peer: @unchecked Sendable {
        var received = ""
        let connection: NWConnection
        init(_ connection: NWConnection) { self.connection = connection }
        func send(_ lines: String...) {
            connection.send(content: Data(lines.map { $0 + "\n" }.joined().utf8), completion: .contentProcessed { _ in })
        }
        var lines: [String] { received.split(separator: "\n").map(String.init) }
    }
    final class Box: @unchecked Sendable { var peers: [Peer] = [] }

    let folder: URL
    let path: String
    private let listener: NWListener
    private let box = Box()
    var peers: [Peer] { box.peers }

    init() async throws {
        folder = URL(fileURLWithPath: "/private/tmp/ex-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        path = folder.appendingPathComponent("s.sock").path
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: path)
        listener = try NWListener(using: parameters)
        let box = self.box
        let ready = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { ready.continuation.yield() } }
        listener.newConnectionHandler = { connection in
            let peer = Peer(connection)
            box.peers.append(peer)
            connection.start(queue: .main)
            @Sendable func read() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, complete, _ in
                    if let data { peer.received += String(decoding: data, as: UTF8.self) }
                    if !complete { read() }
                }
            }
            read()
        }
        listener.start(queue: .main)
        for await _ in ready.stream { break }
    }

    func stop() { listener.cancel(); try? FileManager.default.removeItem(at: folder) }
}

/// Waits (on the main actor, so the sockets and timers run) until the condition holds; false after `seconds`.
@MainActor
private func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

@MainActor
@Suite struct MovementOnlyAfterLimitTests {
    private func answer() throws -> String { try fixture("2/server/hello.json") }

    private final class Time { var now = 100.0, step = 0 }

    /// Runs the demo's frames for `seconds` of simulated time, the state changing every frame, flushing as it goes.
    private func run(_ input: StreamInput, seconds: Double, _ time: Time) {
        let end = time.now + seconds
        while time.now < end {
            time.now += 1.0 / 30
            time.step += 1
            let step = time.step
            input.send("context", StreamLines.context(step % 2 == 0 ? ["empty"] : ["carrying"]))
            input.send("excavator.cargo", StreamLines.cargo(loaded: step % 4, of: 3))
            input.send("excavator.machine", StreamLines.show("excavator.machine", BlockShow(title: "Out \(step) m"), version: 2))
            input.flush()
        }
    }

    @Test func afterByeLimitOnlyTheHelloIsSentUntilALaterAnswerDisconnectOrANewLimit() async throws {
        let server = try await FakeServer()
        defer { server.stop() }
        let input = StreamInput()
        let time = Time()
        input.clock = { time.now }
        input.limitDelay = 0.05
        defer { input.disconnect() }
        input.connect(path: server.path)
        #expect(await eventually { server.peers.first?.lines == [StreamLines.hello] })
        let first = try #require(server.peers.first)
        first.send(try answer())
        #expect(await eventually { input.state == .connected })
        #expect(!input.movementOnly && input.grants == .all)

        // Open Orbital refuses too many lines and closes the connection.
        first.send(#"{"t":"bye","why":"limit"}"#)
        #expect(await eventually { server.peers.count == 2 })                       // it reconnected, after the wait
        let second = server.peers[1]
        #expect(await eventually { second.lines == [StreamLines.hello] })
        #expect(input.movementOnly)
        second.send(try answer(), #"{"t":"motion","d":"spaceMouseEnterprise","seq":1,"dt":0,"v":[0,0,0,-0.5,0,0]}"#)
        #expect(await eventually { input.state == .connected && input.speed(of: "spaceMouseEnterprise").rx == -0.5 })
        #expect(input.movementOnly && input.grants == StreamGrants())              // the answer says yes; the demo sends nothing

        // A long run with a changing state: still only the hello (well beyond the warm-up and many rate periods).
        run(input, seconds: 120, time)
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(second.lines == [StreamLines.hello])
        #expect(input.state == .connected)

        // (a) A later answer on the same connection: the recipe was added; the state goes out again, gently, from the first line.
        second.send(try answer())
        #expect(await eventually { !input.movementOnly })
        #expect(input.grants == .all)
        run(input, seconds: Outbox.warmUp - 0.1, time)
        try await Task.sleep(nanoseconds: 150_000_000)
        let sent = second.lines.dropFirst()
        #expect(sent.count >= 3 && sent.count <= 12)                               // the warm-up: at most 12 lines in 12 s
        #expect(sent.contains { $0.contains("excavator.cargo") } && sent.contains { $0.contains(#""t":"context""#) }
                && sent.contains { $0.contains("excavator.machine") })

        // A limit after leaving the mode puts the demo back into it.
        second.send(#"{"t":"bye","why":"limit"}"#)
        #expect(await eventually { server.peers.count == 3 })
        let third = server.peers[2]
        #expect(await eventually { third.lines == [StreamLines.hello] })
        #expect(input.movementOnly)
        third.send(try answer())
        #expect(await eventually { input.state == .connected })
        run(input, seconds: 30, time)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(third.lines == [StreamLines.hello])

        // (b) Disconnect and Connect leave the mode.
        input.disconnect()
        #expect(!input.movementOnly)
        input.connect(path: server.path)
        #expect(await eventually { server.peers.count == 4 })
        let fourth = server.peers[3]
        #expect(await eventually { fourth.lines == [StreamLines.hello] })
        #expect(!input.movementOnly)
        fourth.send(try answer())
        #expect(await eventually { input.state == .connected })
        run(input, seconds: 14, time)
        #expect(await eventually { fourth.lines.count >= 4 })
    }
}
