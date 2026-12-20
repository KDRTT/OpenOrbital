import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Stage F, step F2: the motion stream's core. The axes: user's frame, deflection, the per-app table.
struct StreamAxesTests {
    @Test func theUsersFrameTurnsYZAndTheirTurnsRound() {
        // The device's frame: x right, y towards the user, z down; a right-handed turn about each.
        #expect(StreamFrame.user([1, 2, 3, 4, 5, 6]) == [1, -2, -3, 4, -5, -6])
        #expect(StreamFrame.user([7]) == [7, 0, 0, 0, 0, 0] && StreamFrame.user([]) == [0, 0, 0, 0, 0, 0])
        #expect(StreamFrame.user([1, 2, 3, 4, 5, 6, 99]).count == 6)
        // Pushing away, lifting: positive. Tilting back (positive pitch, `ScrollMapper`): the far edge rises, positive rx.
        let d = StreamAxes.defaults
        #expect(d.deflections(report: [0, -350, 0, 0, 0, 0]) == [0, 1, 0, 0, 0, 0])
        #expect(d.deflections(report: [0, 0, -350, 0, 0, 0]) == [0, 0, 1, 0, 0, 0])
        #expect(d.deflections(report: [0, 0, 0, 350, 0, 0]) == [0, 0, 0, 1, 0, 0])
        #expect(d.deflections(report: [0, 0, 0, 0, 0, 350]) == [0, 0, 0, 0, 0, -1])
    }

    @Test func aDeflectionIsWhatSolidCraftsBridgeUses() {
        let mapper = CapBridgeMapper()
        for raw in stride(from: -400, through: 400, by: 1) {
            #expect(CapDeflection.value(Double(raw)) == mapper.normalized(raw), "\(raw)")
        }
        #expect(CapDeflection.value(20) == 0 && CapDeflection.value(185) == 0.5 && CapDeflection.value(9999) == 1)
        #expect(CapDeflection.value(.nan) == 0 && CapDeflection.value(.infinity) == 0)
    }

    @Test func theTablePicksSourceDirectionAndSpeed() {
        var axes = StreamAxes.defaults
        axes.settings[.x] = StreamAxisSetting(source: .rz, invert: true, speed: 4)
        axes.settings[.ry] = StreamAxisSetting(source: .z, speed: 100)          // a stored value past the limit is cut to 4
        axes.settings[.rz] = StreamAxisSetting(source: .x, speed: .nan)
        axes.settings[.y] = nil                                                   // a missing axis drives itself
        let v = axes.deflections(report: [350, -350, -350, 0, 0, -350])
        #expect(v == [-4, 1, 1, 0, 4, 1])
        // The rotation lock: every turn the app receives is 0, whatever drives it; a slide driven by a turn stays.
        #expect(axes.deflections(report: [350, -350, -350, 0, 0, -350], rotationLocked: true) == [-4, 1, 1, 0, 0, 0])
        #expect(axes.deflections(report: [Int.min, Int.max, 0, 0, 0, 0]).allSatisfy { abs($0) <= 4 })
    }

    @Test func theTableIsStoredPerAppAndNeverMixedWithTheBridges() throws {
        let name = "test.stream.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let app = "com.example.robotarm"
        BridgeAxes.defaults.save(to: defaults, app: app)
        #expect(StreamAxes.load(from: defaults, kind: .spaceMouseEnterprise, app: app) == .defaults)
        var axes = StreamAxes.defaults
        axes.settings[.z] = StreamAxisSetting(source: .y, invert: true, speed: 0.5)
        axes.save(to: defaults, kind: .spaceMouseEnterprise, app: app)
        #expect(defaults.data(forKey: "device.spaceMouseEnterprise.app.com.example.robotarm.streamAxes") != nil)
        #expect(StreamAxes.load(from: defaults, kind: .spaceMouseEnterprise, app: app) == axes)
        #expect(StreamAxes.load(from: defaults, kind: .spaceMouseWireless, app: app) == .defaults)
        #expect(BridgeAxes.load(from: defaults, app: app) == .defaults)
        defaults.set(Data("{}".utf8), forKey: StreamAxes.key(.spaceMouseEnterprise, app: app))
        #expect(StreamAxes.load(from: defaults, kind: .spaceMouseEnterprise, app: app) == .defaults)
    }

    @Test func aBackupChecksAndKeepsTheTable() throws {
        let key = "device.spaceMouseEnterprise.app.com.example.robotarm.streamAxes"
        let entry = try #require(StoredKeys.setting(for: key))
        #expect(entry.pattern == "device.<device>.app.<bundle>.streamAxes")
        func check(_ json: Any) throws -> BackupSettingCheck.Normalized {
            try BackupSettingCheck.normalize(key: key, entry: entry, group: .device("spaceMouseEnterprise"), json: json)
        }
        let table = try JSONSerialization.jsonObject(with: JSONEncoder().encode(StreamAxes.defaults))
        guard case .json(let data) = try check(table).value else { Issue.record("not json"); return }
        #expect(try JSONDecoder().decode(StreamAxes.self, from: data) == .defaults)
        for bad: Any in [["settings": ["panX", ["source": "x", "invert": false, "speed": 1]]], ["settings": 1],
                         ["settings": ["x", ["source": "x", "invert": false, "speed": 9]]], ["settings": ["x", ["source": "yaw", "invert": false, "speed": 1]]],
                         ["settings": Array(repeating: ["x", ["source": "x", "invert": false, "speed": 1]] as [Any], count: 7).flatMap { $0 }]] {
            #expect(throws: BackupSettingCheck.Problem.self, "\(bad)") { try check(bad) }
        }
    }
}

/// The messages: every one has a fixture file in `Tests/Fixtures/stream/1/`, and a released file never changes.
struct StreamMessageTests {
    static let folder = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/stream/1")

    static func line(_ path: String) throws -> String {
        let text = try String(contentsOf: folder.appendingPathComponent(path + ".json"), encoding: .utf8)
        #expect(text.hasSuffix("\n") && text.filter { $0 == "\n" }.count == 1, "\(path)")
        return String(text.dropLast())
    }

    static func names(_ path: String) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(path).path).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }

    static let all = StreamServerMessage.Grant(axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true)

    static let server: [String: StreamServerMessage] = [
        "hello": .hello(app: "com.example.robotarm", device: "SpaceMouse Enterprise", granted: all),
        "motion": .motion(seq: 812, dt: 0.016, v: [0.5, -1, -0.00001, 10.0 / 330, -0.0, 4]),
        "motion-rest": .motion(seq: 813, dt: 0.016, v: [0, 0, 0, 0, 0, 0]),
        "key": .key(id: "robotarm.grip", down: true),
        "active-off": .active(on: false, why: .app), "active-on": .active(on: true, why: nil),
        "filter": .filter(rotation: false), "bye": .bye(.slow),
        "error-hello": .helloError(field: "want.rate"),
    ]
    /// Version 1's server said `max` 1 here; the file stays as released. Today's line is version 2's fixture.
    static let releasedVersionError = #"{"t":"error","code":"version","max":1}"#

    static let client: [String: StreamClientMessage] = [
        "hello": .hello(StreamHello(stream: 1, name: "Robot Arm", profile: .axes, axes: StreamAxis.allCases, keys: true, rate: 60, blocks: true)),
        "hello-navigation": .hello(StreamHello(stream: 1, name: "SolidCraft", profile: .navigation, axes: [], keys: false, rate: 60, blocks: false)),
        "show": .show(StreamShow(kind: "robotarm.status", title: "Gripper", line: "Holding", value: 0.82, unit: "kg", level: 0.4)),
        "context": .context(["teach"]),
        "unavailable": .unavailable(["sketch.line", "sketch.arc"], more: true),
        "unknown": .unknown,
    ]

    @Test func everyServerMessageIsItsFixture() throws {
        #expect(try Self.names("server") == Set(Self.server.keys).union(["error-version"]))
        for (name, message) in Self.server { #expect(try message.line == Self.line("server/" + name), "\(name)") }
        // The one message that names the server's highest version: the same line with today's number.
        #expect(try Self.line("server/error-version") == Self.releasedVersionError)
        #expect(StreamServerMessage.versionError.line == Self.releasedVersionError.replacingOccurrences(of: ":1}", with: ":\(StreamLimits.version)}"))
    }

    @Test func everyClientFixtureIsRead() throws {
        #expect(try Self.names("client") == Set(Self.client.keys))
        for (name, message) in Self.client { #expect(try StreamDecoder.read(Data(Self.line("client/" + name).utf8)) == message, "\(name)") }
    }

    @Test func everyRefusedFixtureIsRefusedForItsReason() throws {
        struct Refused: Decodable { var line: String; var code: String; var field: String? }
        let list = try JSONDecoder().decode([Refused].self, from: Data(contentsOf: Self.folder.appendingPathComponent("client-refused.json")))
        #expect(list.count >= 40)
        for item in list {
            do {
                let message = try StreamDecoder.read(Data(item.line.utf8))
                Issue.record("\(item.line) was read as \(message)")
            } catch {
                let refusal = try #require(error as? StreamRefusal)
                #expect(refusal.code == item.code && refusal.field == item.field, "\(item.line): \(refusal)")
                #expect(refusal.isNoMessage == ["not-json", "too-deep"].contains(item.code), "\(item.line)")
            }
        }
    }

    @Test func limitsOfALine() throws {
        let start = #"{"t":"later","x":""#, end = #""}"#
        let full = start + String(repeating: "x", count: StreamLimits.maxLine - start.utf8.count - end.utf8.count) + end
        #expect(full.utf8.count == 4096)
        #expect(try StreamDecoder.read(Data(full.utf8)) == .unknown)
        #expect(throws: StreamRefusal.noMessage(code: "too-long")) { try StreamDecoder.read(Data((full + " ").utf8)) }
        #expect(throws: StreamRefusal.noMessage(code: "not-utf8")) { try StreamDecoder.read(Data([0x7B, 0xFF, 0x7D])) }
        // UTF-16 and UTF-32 are valid UTF-8 full of NUL bytes, and the parser reads them: refused before the depth is counted.
        let deep = #"{"t":"later","∢":{"a":{"b":{"c":{"d":{"e":1}}}}}}"#
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian] {
            for text in [deep, #"{"t":"later"}"#] {
                #expect(throws: StreamRefusal.noMessage(code: "not-utf8")) { try StreamDecoder.read(text.data(using: encoding)!) }
            }
        }
        #expect(throws: StreamRefusal.noMessage(code: "not-json")) { try StreamDecoder.read(Data(#"{"t":"show","value":1e999}"#.utf8)) }
        #expect(try StreamDecoder.read(Data(#"{"t":"x","a":{"b":{"c":{}}}}"#.utf8)) == .unknown)     // 4 deep
        // At the limits, every field is taken; unknown fields are ignored.
        let t24 = String(repeating: "é", count: 24), t40 = String(repeating: "é", count: 40)
        let show = #"{"t":"show","kind":"a.b","title":"\#(t24)","line":"\#(t40)","unit":"123456","value":-1e9,"level":1,"colour":"red"}"#
        #expect(try StreamDecoder.read(Data(show.utf8)) == .show(StreamShow(kind: "a.b", title: t24, line: t40, value: -1e9, unit: "123456", level: 1)))
        for rate in [10, 120] {
            #expect(try StreamDecoder.read(Data(#"{"t":"hello","stream":1,"name":"A","profile":"axes","want":{"rate":\#(rate)}}"#.utf8))
                    == .hello(StreamHello(stream: 1, name: "A", profile: .axes, axes: [], keys: false, rate: rate, blocks: false)))
        }
    }

    /// An optional field that is null counts as left out; a required one that is null is missing.
    @Test func nullIsLeftOut() throws {
        func read(_ text: String) throws -> StreamClientMessage { try StreamDecoder.read(Data(text.utf8)) }
        let plain = StreamClientMessage.hello(StreamHello(stream: 1, name: "A", profile: .axes, axes: [], keys: false, rate: 60, blocks: false))
        let start = #"{"t":"hello","stream":1,"name":"A","profile":"axes""#
        for want in ["", #","want":null"#, #","want":{}"#, #","want":{"axes":null,"keys":null,"rate":null,"blocks":null}"#] {
            #expect(try read(start + want + "}") == plain, "\(want)")
        }
        #expect(try read(#"{"t":"show","kind":"a","title":null,"line":null,"value":null,"unit":null,"level":null}"#) == .show(StreamShow(kind: "a")))
        #expect(try read(#"{"t":"unavailable","commands":[],"more":null}"#) == .unavailable([], more: false))
        #expect(throws: StreamRefusal(code: "missing", field: "name")) { try read(#"{"t":"hello","stream":1,"name":null,"profile":"axes"}"#) }
        #expect(throws: StreamRefusal(code: "missing", field: "ids")) { try read(#"{"t":"context","ids":null}"#) }
    }

    @Test func textAndNumbersStayOneSafeLine() throws {
        let line = StreamServerMessage.hello(app: "a\"b\\c", device: "Space\n\u{2028}Mouse 😀", granted: Self.all).line
        #expect(!line.contains("\n") && !line.contains("\u{2028}"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["app"] as? String == "a\"b\\c" && (object["device"] as? [String: String])?["name"] == "Space\n\u{2028}Mouse 😀")
        #expect([0.1, -0.00004, 1, 100, 0.00005, .nan, .infinity, 1e12].map(StreamServerMessage.number) == ["0.1", "0", "1", "100", "0.0001", "0", "0", "0"])
    }

    @Test func theMotionWriterCountsTimesAndOrders() {
        var writer = StreamMotionWriter(axes: [.rz, .x])
        let push = [0.5, 1, 1, 1, 1, -0.25]
        #expect(writer.message(push, now: 100) == .motion(seq: 1, dt: 0, v: [-0.25, 0.5]))
        guard case .motion(2, let dt, _) = writer.message(push, now: 100.016) else { Issue.record("no motion"); return }
        #expect(abs(dt - 0.016) < 1e-9)
        #expect(writer.message(push, now: 200) == .motion(seq: 3, dt: 0.05, v: [-0.25, 0.5]))      // capped
        #expect(writer.rest(now: 199) == .motion(seq: 4, dt: 0, v: [0, 0]))                         // a clock never runs back
        // At rest for this client when its own axes are, whatever the others do.
        #expect(writer.isRest([0, 1, 1, 1, 1, 0]) && !writer.isRest(push) && StreamMotionWriter(axes: []).isRest(push))
    }
}

/// One client's conversation: hello first, its recipe decides, and the rate limits with a clock the test moves.
struct StreamSessionTests {
    static let recipe = RecipeGuidesTests.root.appendingPathComponent("Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe")
    static func app() throws -> AppRecipe { try #require(try RecipeValidator.read(Data(contentsOf: recipe), source: .user).app) }
    static func hello(_ stream: Int = 1, want: String = #"{"axes":["rz","x"],"keys":true,"rate":30,"blocks":true}"#) -> Data {
        Data(#"{"t":"hello","stream":\#(stream),"name":"Arm","profile":"axes","want":\#(want)}"#.utf8)
    }
    static let show = Data(#"{"t":"show","kind":"robotarm.status","line":"Holding"}"#.utf8)

    @Test func theGrantIsWhatWasAskedAndTheRecipeAllows() throws {
        var app = try Self.app()
        var session = StreamSession(recipe: app)
        guard case .hello(let hello, let granted) = session.receive(Self.hello(), now: 0) else { Issue.record("no hello"); return }
        #expect(hello.name == "Arm" && granted == .init(axes: [.rz, .x], keys: true, rate: 30, blocks: true))
        app.motion = .init(axes: [.x]); app.commands.removeAll { $0.run == .stream }; app.blocks.removeAll(where: \.live)
        #expect(session.use(app) == .init(axes: [.x], keys: false, rate: 30, blocks: false))
        #expect(session.receive(Self.show, now: 0) == .ignored(StreamRefusal(code: "not-granted", field: "t")))
        // No recipe names the app: connected, and given nothing.
        #expect(session.use(nil) == .init(axes: [], keys: false, rate: 30, blocks: false))
    }

    @Test func theHelloComesFirstAndOnce() throws {
        let app = try Self.app()
        func first(_ line: Data) -> StreamSession.Outcome { var session = StreamSession(recipe: app); return session.receive(line, now: 0) }
        #expect(first(Self.show) == .close(nil) && first(Data(#"{"t":"x"}"#.utf8)) == .close(nil) && first(Data("GET / HTTP/1.1".utf8)) == .close(nil))
        #expect(first(Self.hello(0)) == .close(.versionError))
        #expect(first(Self.hello(want: #"{"rate":1}"#)) == .close(.helloError(field: "want.rate")))
        guard case .hello = first(Self.hello(9)) else { Issue.record("a newer client is answered with version 1"); return }
        var session = StreamSession(recipe: app)
        _ = session.receive(Self.hello(), now: 0)
        #expect(session.receive(Self.hello(), now: 0) == .ignored(StreamRefusal(code: "second-hello", field: "t")))
        #expect(session.receive(Data("{nope".utf8), now: 0) == .close(nil))
    }

    @Test func onlyTheRecipesLiveBlocksAndContexts() throws {
        var session = StreamSession(recipe: try Self.app())
        _ = session.receive(Self.hello(), now: 0)
        func send(_ text: String) -> StreamSession.Outcome { session.receive(Data(text.utf8), now: 0) }
        #expect(send(#"{"t":"show","kind":"robotarm.keys"}"#) == .ignored(StreamRefusal(code: "not-a-live-block", field: "kind")))   // not live
        #expect(send(#"{"t":"show","kind":"claude.chats"}"#) == .ignored(StreamRefusal(code: "not-a-live-block", field: "kind")))   // another app's
        #expect(send(#"{"t":"context","ids":["sketch","run","teach","run"]}"#) == .context(["run", "teach"]))
        #expect(send(#"{"t":"context","ids":[]}"#) == .context([]))
        #expect(send(#"{"t":"unavailable","commands":["robotarm.grip"]}"#) == .unavailable(["robotarm.grip"], more: false))
        #expect(send(#"{"t":"run","id":"robotarm.grip"}"#) == .ignored(nil))
    }

    @Test func showsPastTenASecondAreHeldNotLost() throws {
        var app = try Self.app()
        app.blocks.append(.init(kind: "robotarm.speed", label: "Speed", symbol: "a", sizes: [1], keys: nil, live: true))
        var session = StreamSession(recipe: app)
        _ = session.receive(Self.hello(), now: 0)
        func send(_ kind: String, _ line: String, _ now: TimeInterval) -> StreamSession.Outcome {
            session.receive(Data(#"{"t":"show","kind":"\#(kind)","line":"\#(line)"}"#.utf8), now: now)
        }
        for n in 0..<10 { #expect(send("robotarm.status", "\(n)", 0) == .show(StreamShow(kind: "robotarm.status", line: "\(n)"))) }
        #expect(!session.hasHeld && session.due(now: 0).isEmpty)
        #expect(send("robotarm.status", "old", 0.1) == .held && send("robotarm.speed", "fast", 0.1) == .held && send("robotarm.status", "new", 0.2) == .held)
        #expect(session.hasHeld && session.due(now: 0.99).isEmpty)
        // A new one goes behind what waits, also when there is room again.
        #expect(send("robotarm.speed", "faster", 1) == .held)
        #expect(session.due(now: 1) == [.show(StreamShow(kind: "robotarm.status", line: "new")), .show(StreamShow(kind: "robotarm.speed", line: "faster"))])
        #expect(!session.hasHeld && send("robotarm.status", "x", 1) == .show(StreamShow(kind: "robotarm.status", line: "x")))
    }

    @Test func contextsPastFiveASecondAreHeldAndTheNewestArrives() throws {
        var session = StreamSession(recipe: try Self.app())
        _ = session.receive(Self.hello(), now: 0)
        func send(_ id: String, _ now: TimeInterval) -> StreamSession.Outcome { session.receive(Data(#"{"t":"context","ids":["\#(id)"]}"#.utf8), now: now) }
        for _ in 0..<5 { #expect(send("run", 0) == .context(["run"])) }
        #expect(send("run", 0.1) == .held && send("teach", 0.2) == .held && session.due(now: 0.9).isEmpty)
        #expect(session.due(now: 1) == [.context(["teach"])] && !session.hasHeld && session.due(now: 2).isEmpty)
        // A newer one that may go at once replaces the one that waits.
        for _ in 0..<5 { _ = send("run", 5) }
        #expect(send("run", 5) == .held && send("teach", 6) == .context(["teach"]) && session.due(now: 7).isEmpty)
    }

    @Test func withoutContextsInTheRecipeAMessageNeverClearsAMode() throws {
        let context = Data(#"{"t":"context","ids":["teach"]}"#.utf8), none = Data(#"{"t":"context","ids":[]}"#.utf8)
        let unavailable = Data(#"{"t":"unavailable","commands":["a"]}"#.utf8)
        var bare = try Self.app()
        bare.contexts = []
        for recipe in [nil, bare] {
            var session = StreamSession(recipe: recipe)
            _ = session.receive(Self.hello(), now: 0)
            for line in [context, none] { #expect(session.receive(line, now: 0) == .ignored(StreamRefusal(code: "no-contexts", field: "t"))) }
        }
        bare.commands = []
        for recipe in [nil, bare] {
            var session = StreamSession(recipe: recipe)
            _ = session.receive(Self.hello(), now: 0)
            #expect(session.receive(unavailable, now: 0) == .ignored(StreamRefusal(code: "no-commands", field: "t")))
        }
    }

    @Test func aChangedRecipeDecidesFromThenOn() throws {
        var app = try Self.app()
        var session = StreamSession(recipe: app)
        _ = session.receive(Self.hello(), now: 0)
        for _ in 0..<10 { _ = session.receive(Self.show, now: 0) }
        for _ in 0..<6 { _ = session.receive(Data(#"{"t":"context","ids":["teach"]}"#.utf8), now: 0) }
        #expect(session.receive(Self.show, now: 0) == .held && session.hasHeld)
        // The update renames the live block and the mode: the old ones are refused, the new ones taken, nothing old waits.
        app.blocks = [.init(kind: "robotarm.other", label: "Other", symbol: "a", sizes: [1], keys: nil, live: true)]
        app.contexts = [.init(id: "other", label: "Other")]
        #expect(session.use(app)?.blocks == true)
        #expect(session.due(now: 2) == [.context([])])
        #expect(session.receive(Self.show, now: 2) == .ignored(StreamRefusal(code: "not-a-live-block", field: "kind")))
        #expect(session.receive(Data(#"{"t":"show","kind":"robotarm.other"}"#.utf8), now: 2) == .show(StreamShow(kind: "robotarm.other")))
        #expect(session.receive(Data(#"{"t":"context","ids":["teach","other"]}"#.utf8), now: 2) == .context(["other"]))
        for _ in 0..<6 { _ = session.receive(Data(#"{"t":"context","ids":["other"]}"#.utf8), now: 3) }
        #expect(session.hasHeld)
        _ = session.use(nil)
        #expect(!session.hasHeld && session.due(now: 9).isEmpty)
    }

    @Test func aFloodIsClosedAndAnHonestClientIsNot() throws {
        let app = try Self.app(), line = Data(#"{"t":"later"}"#.utf8)
        func lines(_ times: [TimeInterval]) -> Int? {
            var session = StreamSession(recipe: app)
            _ = session.receive(Self.hello(), now: 0)
            return times.firstIndex { session.receive(line, now: $0) == .close(.bye(.limit)) }
        }
        // Times in 64ths of a second are exact. 100 lines in any 2 seconds, never one more.
        #expect(lines((0..<640).map { Double($0) * 3 / 128 }) == nil)                  // 43 a second for 15 seconds
        #expect(lines((0..<300).map { Double($0) / 64 }) == 100)                        // 64 a second
        #expect(lines(Array(repeating: 0.5, count: 101)) == 100)                        // a burst of 100 is fine
        #expect(lines(Array(repeating: 0.5, count: 100) + Array(repeating: 2.5, count: 100)) == nil)
        // 100 and 50 in turn (75 a second on average) is over the limit: the first line of the second second closes.
        #expect(lines((0..<4).flatMap { Array(repeating: Double($0), count: $0 % 2 == 0 ? 100 : 50) }) == 100)
        // Refused messages: the 21st within ten seconds closes.
        var session = StreamSession(recipe: app)
        _ = session.receive(Self.hello(), now: 0)
        let bad = Data(#"{"t":"show","kind":"x y"}"#.utf8)
        let outcomes = (1...21).map { session.receive(bad, now: Double($0) * 0.4) }
        #expect(outcomes.dropLast().allSatisfy { $0 == .ignored(StreamRefusal(code: "bad-value", field: "kind")) } && outcomes.last == .close(.bye(.limit)))
        // They are forgotten after ten seconds: one a second never closes.
        var slow = StreamSession(recipe: app)
        _ = slow.receive(Self.hello(), now: 0)
        #expect((1...100).allSatisfy { slow.receive(bad, now: Double($0)) == .ignored(StreamRefusal(code: "bad-value", field: "kind")) })
    }
}
