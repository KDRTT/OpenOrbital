import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// The motion stream, version 2 (docs/history/PLAN-excavator-demo.md, "The stream, version 2"): each device's cap as a stream of its
/// own, for a client that asks. Every new or changed message has a fixture in `Tests/Fixtures/stream/2/`.
struct StreamVersion2MessageTests {
    static let folder = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/stream/2")

    static func line(_ path: String) throws -> String {
        let text = try String(contentsOf: folder.appendingPathComponent(path + ".json"), encoding: .utf8)
        #expect(text.hasSuffix("\n") && text.filter { $0 == "\n" }.count == 1, "\(path)")
        return String(text.dropLast())
    }

    static func names(_ path: String) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(path).path).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }

    static let all = StreamServerMessage.Grant(axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true)
    static let two: [StreamServerMessage.Device] = [.init(id: "spaceMouseEnterprise", name: "SpaceMouse Enterprise"),
                                                    .init(id: "spaceMouseWireless", name: "SpaceMouse Wireless")]

    static let server: [String: StreamServerMessage] = [
        "hello": .hello2(app: "com.example.excavator", device: "SpaceMouse Enterprise",
                         granted: .init(axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true, devices: true), devices: two),
        "hello-plain": .hello2(app: "com.example.robotarm", device: "SpaceMouse Enterprise", granted: all, devices: nil),
        "motion": .deviceMotion(device: "spaceMouseWireless", seq: 3, dt: 0.016, v: [0.5, -1, -0.00001, 10.0 / 330, -0.0, 4]),
        "motion-rest": .deviceMotion(device: "spaceMouseWireless", seq: 4, dt: 0.016, v: [0, 0, 0, 0, 0, 0]),
        "error-version": .versionError,
        "error-hello": .helloError(field: "want.devices"),
        "refused-show": .refused(StreamNotice(of: "show", code: "not-a-live-block", field: "kind", kind: "excavator.target")),
        "refused-context": .refused(StreamNotice(of: "context", code: "unknown-context", field: "ids", id: "weld")),
        "refused-line": .refused(StreamNotice(of: nil, code: "not-json")),
        "bye-refused": .byeRefused(code: "not-a-live-block"),
    ]

    static let client: [String: StreamClientMessage] = [
        "hello": .hello(StreamHello(stream: 2, name: "Moon Excavator", profile: .axes, axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true, devices: true)),
        "hello-plain": .hello(StreamHello(stream: 2, name: "Robot Arm", profile: .axes, axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true)),
        "show": .show(StreamShow(kind: "robotarm.status", title: "Gripper", line: "Holding", value: 0.82, unit: "kg", level: 0.4, tone: .warn, icon: "hand")),
    ]

    @Test func everyNewServerMessageIsItsFixture() throws {
        #expect(StreamLimits.version == 2)
        #expect(try Self.names("server") == Set(Self.server.keys))
        for (name, message) in Self.server { #expect(try message.line == Self.line("server/" + name), "\(name)") }
    }

    @Test func everyNewClientFixtureIsRead() throws {
        #expect(try Self.names("client") == Set(Self.client.keys))
        // Read as both sides speaking version 2 (a hello carries its own version).
        for (name, message) in Self.client { #expect(try StreamDecoder.read(Data(Self.line("client/" + name).utf8), version: 2) == message, "\(name)") }
    }

    @Test func aBadDevicesFieldIsRefusedFromVersion2On() throws {
        struct Refused: Decodable { var line: String; var code: String; var field: String? }
        let list = try JSONDecoder().decode([Refused].self, from: Data(contentsOf: Self.folder.appendingPathComponent("client-refused.json")))
        #expect(list.count >= 5)
        for item in list {
            #expect(throws: StreamRefusal(code: item.code, field: item.field), "\(item.line)") { try StreamDecoder.read(Data(item.line.utf8)) }
            // A version 1 client's field of that name is unknown to it: ignored, as before version 2.
            let one = item.line.replacingOccurrences(of: #""stream":2"#, with: #""stream":1"#).replacingOccurrences(of: #""stream":3"#, with: #""stream":1"#)
            guard case .hello(let hello) = try StreamDecoder.read(Data(one.utf8)) else { Issue.record("not a hello: \(one)"); continue }
            #expect(!hello.devices)
        }
        // Null is left out; false is false.
        for want in [#"{"devices":null}"#, #"{"devices":false}"#] {
            guard case .hello(let hello) = try StreamDecoder.read(Data(#"{"t":"hello","stream":2,"name":"A","profile":"axes","want":\#(want)}"#.utf8)) else { Issue.record("\(want)"); continue }
            #expect(!hello.devices)
        }
    }

    @Test func bothSidesUseTheLowerVersion() {
        #expect(StreamLimits.negotiated(1) == 1 && StreamLimits.negotiated(2) == 2 && StreamLimits.negotiated(9) == 2)
        // Devices only with version 2 on both sides and some axis granted.
        let recipe = try? StreamSessionTests.app()
        func grant(_ stream: Int, devices: Bool, axes: [StreamAxis] = [.x]) -> Bool {
            StreamHello(stream: stream, name: "A", profile: .axes, axes: axes, keys: false, rate: 60, blocks: false, devices: devices).grant(by: recipe).devices
        }
        #expect(grant(2, devices: true) && grant(5, devices: true))
        #expect(!grant(1, devices: true) && !grant(2, devices: false) && !grant(2, devices: true, axes: []))
        #expect(StreamHello(stream: 2, name: "A", profile: .axes, axes: [.x], keys: false, rate: 60, blocks: false, devices: true).grant(by: nil).devices == false)
    }

    @Test func aDeviceWriterCountsForItself() {
        var a = StreamMotionWriter(axes: [.x], device: "a"), b = StreamMotionWriter(axes: [.x], device: "b")
        #expect(a.message([1], now: 1) == .deviceMotion(device: "a", seq: 1, dt: 0, v: [1]))
        #expect(a.message([1], now: 1.02).line == #"{"t":"motion","d":"a","seq":2,"dt":0.02,"v":[1]}"#)
        #expect(b.message([0.5], now: 1.03) == .deviceMotion(device: "b", seq: 1, dt: 0, v: [0.5]))
        #expect(a.rest(now: 1.04).line == #"{"t":"motion","d":"a","seq":3,"dt":0.02,"v":[0]}"#)
        // A device id is text like any other: one safe line.
        let line = StreamServerMessage.deviceMotion(device: "x\"\n", seq: 1, dt: 0, v: [0]).line
        #expect(!line.contains("\n") && line.contains(#""d":"x\"\u000a""#))
    }
}

/// The server with version 2 clients next to version 1 clients.
@MainActor
struct StreamVersion2HubTests {
    typealias S = StreamStage
    static let right = [350, 0, 0, 0, 0, 0], left = [-350, 0, 0, 0, 0, 0], rest = [0, 0, 0, 0, 0, 0]
    static let wireless = DeviceKind.spaceMouseWireless, enterprise = DeviceKind.spaceMouseEnterprise

    static func hello(stream: Int = 2, devices: Bool? = true, axes: [String] = ["x"], rate: Int = 60) -> String {
        let list = axes.map { "\"\($0)\"" }.joined(separator: ",")
        let field = devices.map { #","devices":\#($0)"# } ?? ""
        return #"{"t":"hello","stream":\#(stream),"name":"Test","profile":"axes","want":{"axes":[\#(list)],"keys":true,"rate":\#(rate),"blocks":true\#(field)}}"#
    }

    /// A stage whose registry has the built-in device recipes too, so the devices have their names.
    static func stage() -> StreamStage {
        let s = S([S.recipe(S.robot, module: "robotarm"), S.recipe(S.other, module: "plotter")] + Recipes.builtIn.filter { $0.device != nil })
        s.front(S.robot, pid: 7)
        return s
    }

    static func object(_ line: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]) ?? [:] }
    static func motion(_ lines: [String], _ device: String) -> [[String: Any]] {
        lines.map(object).filter { $0["t"] as? String == "motion" && $0["d"] as? String == device }
    }

    @Test func theHelloSaysVersion2AndTheDevicesOnlyWhenAsked() throws {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        let first = robot.take()
        #expect(first == [#"{"t":"hello","stream":2,"server":"Open Orbital","app":"com.example.robotarm","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x"],"keys":true,"rate":60,"blocks":true,"devices":true},"devices":[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"},{"id":"spaceMouseWireless","name":"SpaceMouse Wireless"}]}"#,
                          #"{"t":"active","on":true}"#])
        // Version 2 without `devices`: a version 2 hello, nothing else new.
        let plain = s.connect(S.program(S.other, pid: 8), hello: Self.hello(devices: nil)).pipe
        #expect(plain.take().first == #"{"t":"hello","stream":2,"server":"Open Orbital","app":"com.example.plotter","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x"],"keys":true,"rate":60,"blocks":true}}"#)
        // A newer client than this server gets version 2; a version 1 client today's line, byte for byte.
        let t = Self.stage()
        let newer = t.connect(S.program(S.robot, pid: 7), hello: Self.hello(stream: 7)).pipe
        #expect(Self.object(try #require(newer.take().first))["stream"] as? Int == 2)
        let old = t.connect(S.program(S.other, pid: 8), hello: Self.hello(stream: 1, devices: true)).pipe
        #expect(old.take().first == #"{"t":"hello","stream":1,"server":"Open Orbital","app":"com.example.plotter","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x"],"keys":true,"rate":60,"blocks":true}}"#)
        // A bad `devices` field closes with a hello error.
        let bad = t.connect(S.program(S.robot, pid: 9), hello: #"{"t":"hello","stream":2,"name":"A","profile":"axes","want":{"devices":"yes"}}"#).pipe
        #expect(bad.take() == [#"{"t":"error","code":"hello","field":"want.devices"}"#] && bad.isClosed)
    }

    @Test func withoutMovementThereAreNoDevices() throws {
        // Asked for no axis, or only for axes the recipe does not give: no movement, so no devices.
        let s = S([S.recipe(S.robot, module: "robotarm", axes: ["rz"])])
        for axes in [[], ["x"]] {
            let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello(axes: axes)).pipe
            let hello = Self.object(try #require(robot.take().first))
            #expect(hello["stream"] as? Int == 2 && hello["devices"] == nil && (hello["granted"] as? [String: Any])?["devices"] == nil, "\(axes)")
        }
    }

    @Test func twoCapsPushedAtOnceGiveTwoStreamsEachWithItsOwnCountAndRest() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        // Both caps pushed for 0.2 s, reports every 10 ms, the Wireless the other way.
        for _ in 0..<20 { s.cap(Self.right, Self.enterprise); s.cap(Self.left, Self.wireless); s.time += 0.01; if s.ticking { s.hub.tick() } }
        let lines = robot.take()
        let a = Self.motion(lines, "spaceMouseEnterprise"), b = Self.motion(lines, "spaceMouseWireless")
        #expect(lines.count == a.count + b.count && a.count >= 10 && b.count >= 10, "\(lines)")
        #expect(a.map { $0["seq"] as? Int } == (1...a.count).map { $0 } && b.map { $0["seq"] as? Int } == (1...b.count).map { $0 })
        #expect(a.allSatisfy { $0["v"] as? [Double] == [1] } && b.allSatisfy { $0["v"] as? [Double] == [-1] })
        #expect(a.first?["dt"] as? Double == 0 && b.first?["dt"] as? Double == 0)
        #expect(a.dropFirst().allSatisfy { ($0["dt"] as? Double ?? 0) > 0 } && b.dropFirst().allSatisfy { ($0["dt"] as? Double ?? 0) > 0 })
        // The Wireless rests: its own rest, once; the Enterprise goes on.
        s.cap(Self.rest, Self.wireless)
        for _ in 0..<10 { s.cap(Self.right, Self.enterprise); s.time += 0.01; if s.ticking { s.hub.tick() } }
        let after = robot.take()
        let rests = Self.motion(after, "spaceMouseWireless")
        #expect(rests.count == 1 && rests[0]["v"] as? [Double] == [0] && rests[0]["seq"] as? Int == b.count + 1)
        #expect(Self.motion(after, "spaceMouseEnterprise").count >= 5)
        s.cap(Self.rest, Self.enterprise); s.wait(0.2)
        let end = robot.take()
        #expect(Self.motion(end, "spaceMouseEnterprise").map { $0["v"] as? [Double] } == [[0]] && Self.motion(end, "spaceMouseWireless").isEmpty && !s.ticking)
    }

    @Test func aVersion1ClientNextToAVersion2ClientKeepsTodaysBehaviour() {
        let s = Self.stage()
        // Both in the background, so both receive.
        AppSettings(defaults: s.defaults).setStreamBackground(true, app: S.other)
        AppSettings(defaults: s.defaults).setStreamBackground(true, app: S.robot)
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let old = s.connect(S.program(S.other, pid: 8), hello: S.hello(axes: ["x"])).pipe        // version 1, in the background
        s.front("com.apple.Safari", pid: 3)
        let new = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        s.hub.refresh()
        _ = old.take(); _ = new.take()
        // The Enterprise is pushed; the Wireless too: version 1 keeps the one that was pushed first, version 2 gets both.
        s.cap(Self.right, Self.enterprise)
        s.time += 0.02; s.cap(Self.left, Self.wireless)
        let oldLines = old.take(), newLines = new.take()
        #expect(oldLines == [#"{"t":"motion","seq":1,"dt":0,"v":[1]}"#], "\(oldLines)")
        #expect(newLines == [#"{"t":"motion","d":"spaceMouseEnterprise","seq":1,"dt":0,"v":[1]}"#,
                             #"{"t":"motion","d":"spaceMouseWireless","seq":1,"dt":0,"v":[-1]}"#], "\(newLines)")
        // No line of the version 1 client names a device.
        s.wait(0.3)
        #expect(old.take().allSatisfy { !$0.contains(#""d":"#) })
    }

    @Test func rateAndKeepAliveCountForEachDevice() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello(rate: 30)).pipe
        _ = robot.take()
        // A second of reports every 10 ms from both: about 30 messages each, not 30 together.
        for _ in 0..<100 { s.cap(Self.right, Self.enterprise); s.cap(Self.right, Self.wireless); s.time += 0.01; if s.ticking { s.hub.tick() } }
        let lines = robot.take()
        let a = Self.motion(lines, "spaceMouseEnterprise").count, b = Self.motion(lines, "spaceMouseWireless").count
        #expect((28...31).contains(a) && (28...31).contains(b), "\(a) \(b)")
        // A rate of 10 gives way to the keep-alive for each device: one cap held still, the other at rest and quiet.
        let t = Self.stage()
        t.hub.ownDevices = [Self.enterprise, Self.wireless]
        let slow = t.connect(S.program(S.robot, pid: 7), hello: Self.hello(rate: 10)).pipe
        _ = slow.take()
        t.cap(Self.right, Self.wireless)
        for _ in 0..<20 { t.cap(Self.right, Self.enterprise); t.time += 0.01; if t.ticking { t.hub.tick() } }
        let held = slow.take()
        #expect(Self.motion(held, "spaceMouseEnterprise").count >= 4, "\(held)")
        // The Wireless sent one report 0.2 s ago: its keep-alive goes on until 250 ms of silence, then it rests.
        let wireless = Self.motion(held, "spaceMouseWireless")
        #expect(wireless.count >= 3 && wireless.allSatisfy { $0["v"] as? [Double] == [1] })
        for _ in 0..<10 { t.cap(Self.right, Self.enterprise); t.time += 0.01; if t.ticking { t.hub.tick() } }
        #expect(Self.motion(slow.take(), "spaceMouseWireless").last?["v"] as? [Double] == [0])
    }

    @Test func aDeviceThatGoesQuietRestsAlone() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.left, Self.wireless)                                   // pushed, then nothing more from it
        for _ in 0..<40 { s.cap(Self.right, Self.enterprise); s.time += 0.01; if s.ticking { s.hub.tick() } }
        let lines = robot.take()
        let wireless = Self.motion(lines, "spaceMouseWireless")
        #expect(wireless.last?["v"] as? [Double] == [0] && wireless.filter { $0["v"] as? [Double] == [0] }.count == 1)
        #expect(Self.motion(lines, "spaceMouseEnterprise").allSatisfy { $0["v"] as? [Double] == [1] })
    }

    @Test func aDeviceThatComesOrGoesGivesANewHelloAndItsRest() throws {
        let s = Self.stage()
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        let plain = s.connect(S.program(S.other, pid: 8), hello: Self.hello(devices: nil)).pipe
        let first = Self.object(try #require(robot.take().first))
        #expect((first["devices"] as? [[String: String]])?.map { $0["id"] } == ["spaceMouseEnterprise"])
        _ = plain.take()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let again = robot.take()
        #expect(again.count == 1 && (Self.object(again[0])["devices"] as? [[String: String]])?.map { $0["id"] } == ["spaceMouseEnterprise", "spaceMouseWireless"])
        #expect(plain.take().isEmpty)                                     // did not ask for devices
        s.hub.ownDevices = [Self.enterprise, Self.wireless]               // the same list: nothing
        #expect(robot.take().isEmpty)
        // An added device with a cap, listed after the Enterprise and the Wireless.
        s.hub.addedDevices = [DeviceKind(settingsKey: "exampleSixKeys")]
        let three = (Self.object(try #require(robot.take().first))["devices"] as? [[String: String]])?.map { $0["id"] }
        #expect(three == ["spaceMouseEnterprise", "spaceMouseWireless", "exampleSixKeys"])
        s.hub.addedDevices = []; _ = robot.take()
        // The Wireless is pushed and goes away: its rest first, then the hello without it.
        s.cap(Self.left, Self.wireless)
        #expect(Self.motion(robot.take(), "spaceMouseWireless").count == 1)
        s.hub.ownDevices = [Self.enterprise]
        let gone = robot.take()
        #expect(gone.count == 2 && gone[0] == #"{"t":"motion","d":"spaceMouseWireless","seq":2,"dt":0,"v":[0]}"#
                && (Self.object(gone[1])["devices"] as? [[String: String]])?.map { $0["id"] } == ["spaceMouseEnterprise"], "\(gone)")
        s.wait(0.5)
        #expect(robot.take().isEmpty && !s.ticking)
    }

    @Test func aClientThatStopsReceivingGetsARestForEachDeviceThatMoved() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.right, Self.enterprise); s.cap(Self.left, Self.wireless)
        _ = robot.take()
        s.front("com.apple.Safari", pid: 3)
        let out = robot.take()
        #expect(out.count == 3 && out[2] == #"{"t":"active","on":false,"why":"app"}"#, "\(out)")
        #expect(Set(out.prefix(2)) == [#"{"t":"motion","d":"spaceMouseEnterprise","seq":2,"dt":0,"v":[0]}"#,
                                       #"{"t":"motion","d":"spaceMouseWireless","seq":2,"dt":0,"v":[0]}"#])
        // Back in front with both caps still pushed: both streams again.
        s.time += 0.02
        s.front(S.robot, pid: 7)
        let back = robot.take()
        #expect(back.first == #"{"t":"active","on":true}"# && Self.motion(back, "spaceMouseEnterprise").count == 1 && Self.motion(back, "spaceMouseWireless").count == 1, "\(back)")
        // Own mode stops: a rest for each, then why.
        s.hub.stop()
        let last = robot.take()
        #expect(Self.motion(last, "spaceMouseEnterprise").last?["v"] as? [Double] == [0] && Self.motion(last, "spaceMouseWireless").last?["v"] as? [Double] == [0]
                && last.suffix(2) == [#"{"t":"active","on":false,"why":"mode"}"#, #"{"t":"bye","why":"quit"}"#], "\(last)")
    }

    @Test func eachDeviceUsesItsOwnAxisTable() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .x, invert: true, speed: 2)
        table.save(to: s.defaults, kind: Self.wireless, app: S.robot)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.right, Self.enterprise); s.cap(Self.right, Self.wireless)
        let lines = robot.take()
        #expect(Self.motion(lines, "spaceMouseEnterprise").first?["v"] as? [Double] == [1] && Self.motion(lines, "spaceMouseWireless").first?["v"] as? [Double] == [-2])
    }

    @Test func aBuiltInPartThatHasTheCapLeavesNothingForAnyDevice() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.front(S.robot, pid: 7, taken: true)
        _ = robot.take()
        s.cap(Self.right, Self.enterprise); s.cap(Self.right, Self.wireless); s.wait(0.1)
        #expect(robot.take().isEmpty)
    }

    @Test func aClientThatDoesNotReadGetsAtMostOneLinePerDeviceAndIsClosedAsBefore() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        robot.stall(5000)
        for _ in 0..<30 { s.cap(Self.right, Self.enterprise); s.cap(Self.left, Self.wireless); s.wait(0.01) }
        #expect(robot.take().isEmpty)
        robot.stall(0); s.hub.tick()
        let newest = robot.take()
        #expect(newest.count == 2 && Self.motion(newest, "spaceMouseEnterprise").count == 1 && Self.motion(newest, "spaceMouseWireless").count == 1, "\(newest)")
        // Events still count as before: 32 wait, the 33rd closes.
        robot.stall(5000)
        for _ in 0..<16 { _ = s.hub.press("robotarm.grip", app: S.robot, holder: nil) }
        #expect(!robot.isClosed)
        _ = s.hub.press("robotarm.grip", app: S.robot, holder: nil)
        #expect(robot.isClosed && robot.take().last == #"{"t":"bye","why":"slow"}"#)
    }

    @Test func aDeviceNameIsShownAsWhereTheUserApprovesAndKeptOneLine() throws {
        let s = S([S.recipe(S.robot, module: "robotarm"), try DeviceFixture.read(DeviceFixture.base)])
        s.hub.ownDevices = [Self.enterprise]
        s.hub.addedDevices = [DeviceKind(settingsKey: "exampleSixKeys")]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        let devices = Self.object(try #require(robot.take().first))["devices"] as? [[String: String]]
        #expect(devices?.last == ["id": "exampleSixKeys", "name": "Six Keys"])
    }

    // MARK: Review follow-ups (2026-12-20)

    static let helloStart = #"{"t":"hello","stream":2,"server":"Open Orbital","app":"com.example.robotarm","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x"],"keys":true,"rate":60,"blocks":true,"devices":true},"devices":"#

    @Test func aDeviceRecipeThatChangesItsNameGivesANewHelloOnRefreshAndNoOtherwise() throws {
        let s = S([S.recipe(S.robot, module: "robotarm"), S.recipe(S.other, module: "plotter"), try DeviceFixture.read(DeviceFixture.base)])
        s.front(S.robot, pid: 7)
        s.hub.addedDevices = [DeviceKind(settingsKey: "exampleSixKeys")]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        let plain = s.connect(S.program(S.other, pid: 8), hello: Self.hello(devices: nil)).pipe
        _ = robot.take(); _ = plain.take()
        // Nothing changed: no hello.
        s.hub.refresh()
        #expect(robot.take().isEmpty && plain.take().isEmpty)
        // The recipe is updated with a new name while the device stays listening.
        var renamed = DeviceFixture.base
        renamed["name"] = "Six Keys Mk II"
        #expect(s.registry.remove(id: "com.example.sixkeys"))
        try s.registry.add(DeviceFixture.read(renamed))
        s.hub.refresh()
        #expect(robot.take() == [Self.helloStart + #"[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"},{"id":"exampleSixKeys","name":"Six Keys Mk II"}]}"#])
        #expect(plain.take().isEmpty)
        s.hub.refresh()
        #expect(robot.take().isEmpty)
    }

    /// The six-key fixture, changed after it was read: what the validator would not let through.
    static func sixKeys(_ change: (inout DeviceRecipe) -> Void) throws -> ValidatedRecipe {
        var recipe = try DeviceFixture.read(DeviceFixture.base)
        var device = try #require(recipe.device)
        change(&device)
        recipe.recipe = .device(device)
        return recipe
    }

    @Test func onlyListeningAddedDevicesWithACapReachTheStream() throws {
        let noCap = try Self.sixKeys {
            $0.header.id = "com.example.nocap"; $0.settingsKey = "exampleNoCap"; $0.match.productID = 2; $0.has.cap = nil
        }
        let registry = try RecipeRegistry([DeviceFixture.read(DeviceFixture.base), noCap])
        let states: [String: AddedDeviceState] = ["exampleSixKeys": .listening, "exampleNoCap": .listening, "unknownDevice": .listening]
        #expect(StreamHub.addedDevicesWithCap(states, registry: registry) == [DeviceKind(settingsKey: "exampleSixKeys")])
        #expect(StreamHub.addedDevicesWithCap(["exampleSixKeys": .cannotOpen], registry: registry).isEmpty)
        #expect(StreamHub.addedDevicesWithCap(["exampleSixKeys": .notConnected], registry: registry).isEmpty)
        // Its recipe loses the cap: the device leaves the list.
        #expect(registry.remove(id: "com.example.sixkeys"))
        try registry.add(Self.sixKeys { $0.has.cap = nil })
        #expect(StreamHub.addedDevicesWithCap(states, registry: registry).isEmpty)
    }

    @Test func aHostileDeviceNameArrivesCleanedCutAndEscapedOnOneLine() throws {
        // The validator refuses such a name in a recipe file; the hub cleans whatever it is given all the same.
        let name = "A\u{07}\"B\\C\u{2028}D\u{202E}E" + String(repeating: "x", count: 70)
        var file = DeviceFixture.base
        file["name"] = name
        #expect(throws: (any Error).self) { try DeviceFixture.read(file) }
        let s = S([S.recipe(S.robot, module: "robotarm"), try Self.sixKeys { $0.header.name = name }])
        s.front(S.robot, pid: 7)
        s.hub.addedDevices = [DeviceKind(settingsKey: "exampleSixKeys")]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        let lines = robot.take()
        // The bell and the bidi override are gone, the name cut to 64 characters; the quote, the backslash and U+2028 escaped.
        let shown = #"A\"B\\C\u2028DE"# + String(repeating: "x", count: 56)
        #expect(lines.first == Self.helloStart + #"[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"},{"id":"exampleSixKeys","name":"\#(shown)"}]}"#, "\(lines)")
        let first = try #require(lines.first)
        #expect(!first.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x2028 || $0.value == 0x202E })
        let devices = Self.object(first)["devices"] as? [[String: String]]
        #expect(devices?.last?["name"]?.unicodeScalars.count == 64)
    }

    @Test func aReportFromADeviceTheHelloDidNotListIsSentWithItsName() {
        let s = Self.stage()                                              // ownDevices: the Enterprise alone
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.left, Self.wireless)
        #expect(robot.take() == [#"{"t":"motion","d":"spaceMouseWireless","seq":1,"dt":0,"v":[-1]}"#])
        s.wait(0.4)
        let after = robot.take()
        #expect(after.allSatisfy { Self.object($0)["d"] as? String == "spaceMouseWireless" } && after.last == #"{"t":"motion","d":"spaceMouseWireless","seq":\#(after.count + 1),"dt":0.05,"v":[0]}"#, "\(after)")
    }

    @Test func aDeviceThatLeavesWhileTheClientDoesNotReadGetsItsRestThenTheHello() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.left, Self.wireless)
        #expect(robot.take() == [#"{"t":"motion","d":"spaceMouseWireless","seq":1,"dt":0,"v":[-1]}"#])
        robot.stall(5000)
        s.cap(Self.right, Self.enterprise)                                 // waits: the client reads nothing
        s.hub.ownDevices = [Self.enterprise]
        // The rest of the device that went does not wait; the hello does.
        #expect(robot.take() == [#"{"t":"motion","d":"spaceMouseWireless","seq":2,"dt":0,"v":[0]}"#])
        robot.stall(0); s.hub.tick()
        #expect(robot.take() == [Self.helloStart + #"[{"id":"spaceMouseEnterprise","name":"SpaceMouse Enterprise"}]}"#,
                                 #"{"t":"motion","d":"spaceMouseEnterprise","seq":1,"dt":0,"v":[1]}"#])
    }

    @Test func theMacLockedWhileTwoDevicesMoveGivesARestForEachThenWhyAndNothingAfter() {
        let s = Self.stage()
        s.hub.ownDevices = [Self.enterprise, Self.wireless]
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello()).pipe
        _ = robot.take()
        s.cap(Self.right, Self.enterprise); s.cap(Self.left, Self.wireless)
        _ = robot.take()
        s.front(S.robot, pid: 7, macLocked: true)
        #expect(robot.take() == [#"{"t":"motion","d":"spaceMouseEnterprise","seq":2,"dt":0,"v":[0]}"#,
                                 #"{"t":"motion","d":"spaceMouseWireless","seq":2,"dt":0,"v":[0]}"#,
                                 #"{"t":"active","on":false,"why":"mac"}"#])
        for _ in 0..<30 { s.cap(Self.right, Self.enterprise); s.cap(Self.left, Self.wireless); s.wait(0.01) }
        s.wait(0.3)
        #expect(robot.take().isEmpty && !s.ticking)
    }
}
