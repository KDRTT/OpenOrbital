import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// A client's end without a socket: what it was sent, and how much it has not read.
final class FakePipe: StreamPipe, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [String] = []
    private var waiting = 0
    private var finished = false
    var unsentBytes: Int { lock.withLock { waiting } }
    func send(_ line: Data) -> Bool { lock.withLock { if !finished { sent.append(String(decoding: line, as: UTF8.self)) }; return !finished } }
    func finish(_ last: Data?) { if let last { _ = send(last) }; lock.withLock { finished = true } }
    var isClosed: Bool { lock.withLock { finished } }
    /// The client reads nothing: so many bytes wait for it.
    func stall(_ bytes: Int) { lock.withLock { waiting = bytes } }
    /// The lines since the last call.
    func take() -> [String] { lock.withLock { defer { sent = [] }; return sent } }
}

/// The hub with a clock by hand, its own settings and a registry of made recipes (docs/DESIGN-motion-stream.md, "The server").
@MainActor
final class StreamStage {
    static let robot = "com.example.robotarm", other = "com.example.plotter", solid = ModuleCatalog.solidCraftApp
    /// The team of the test recipes; SolidCraft's built-in recipe names its own.
    static let team = "ABCDE12345", solidTeam = "G5QA5U5X2S"
    let defaults = UserDefaults(suiteName: "oo-stream-\(UUID().uuidString)")!
    let registry: RecipeRegistry
    let hub: StreamHub
    var time: TimeInterval = 100
    var asked: [StreamProgram] = [], offers: [StreamOffer] = [], withdrawn: [StreamProgram] = [], contexts: [String] = [], live: [[String: StreamShow]] = []
    var ticking = false
    private var ids: UInt64 = 0
    private var clients: [UInt64: StreamClient] = [:]

    static func recipe(_ app: String, module: String, axes: [String] = ["x", "y", "z", "rx", "ry", "rz"], background: Bool = false,
                       version: Int = 2, team: String? = StreamStage.team) -> ValidatedRecipe {
        var json: [String: Any] = ["format": "openorbital.recipe", "kind": "app", "formatVersion": version, "id": "test.\(module)", "name": module.capitalized,
                                   "app": app, "module": module]
        if version == 2 {
            json["motion"] = ["axes": axes, "background": background] as [String: Any]
            json["contexts"] = [["id": "teach", "label": "Teach"], ["id": "run", "label": "Run"]]
            json["commands"] = [["id": "\(module).grip", "label": "Grip", "symbol": "a", "run": "stream"]]
            json["blocks"] = [["kind": "\(module).status", "label": "Status", "symbol": "a", "sizes": [1, 2], "live": true] as [String: Any]]
            if let team { json["team"] = team }
        }
        return try! RecipeValidator.read(JSONSerialization.data(withJSONObject: json), source: .builtIn)
    }

    private final class Box { weak var stage: StreamStage? }

    init(_ recipes: [ValidatedRecipe] = [StreamStage.recipe(StreamStage.robot, module: "robotarm"), StreamStage.recipe(StreamStage.other, module: "plotter")]) {
        registry = try! RecipeRegistry(recipes)
        let box = Box()
        hub = StreamHub(settings: AppSettings(defaults: defaults), registry: registry, now: { MainActor.assumeIsolated { box.stage?.time ?? 0 } })
        box.stage = self
        hub.ask = { [unowned self] in asked.append($0.program); offers.append($0) }
        hub.withdrawQuestion = { [unowned self] in withdrawn.append($0) }
        hub.onContext = { [unowned self] in contexts.append($1 + ":" + $0.joined(separator: ",")) }
        hub.onLive = { [unowned self] in live.append($0) }
        hub.onTicking = { [unowned self] in ticking = $0 }
    }

    /// `proven`: signed with an Apple-issued certificate of `team` (the test recipes' team, or SolidCraft's for SolidCraft).
    static func program(_ app: String, pid: pid_t, proven: Bool = true, team: String? = nil, hash: String = "aa", path: String? = nil) -> StreamProgram {
        StreamProgram(pid: pid, identifier: app, path: path ?? "/Applications/\(app).app/Contents/MacOS/x", codeHash: hash,
                      team: proven ? team ?? (app == solid ? solidTeam : StreamStage.team) : nil)
    }

    static func hello(axes: [String] = ["x", "y", "z", "rx", "ry", "rz"], rate: Int = 60, profile: String = "axes") -> String {
        let list = axes.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"t":"hello","stream":1,"name":"Test","profile":"\#(profile)","want":{"axes":[\#(list)],"keys":true,"rate":\#(rate),"blocks":true}}"#
    }

    @discardableResult
    func connect(_ program: StreamProgram, hello: String? = StreamStage.hello()) -> (id: UInt64, pipe: FakePipe) {
        ids += 1
        let pipe = FakePipe()
        clients[ids] = StreamClient(id: ids, program: program, pipe: pipe)
        hub.add(clients[ids]!)
        if let hello { say(hello, ids) }
        return (ids, pipe)
    }

    func say(_ line: String, _ id: UInt64) {
        for outcome in clients[id]!.receive(Data(line.utf8), now: time) {
            hub.received(outcome, from: id)
            if case .close(let last) = outcome { clients[id]!.close(last) }     // as `StreamService` does
        }
    }
    func front(_ app: String?, pid: pid_t?, locked: Bool = false, macLocked: Bool = false, taken: Bool = false) {
        hub.update(StreamSituation(app: app, pid: pid, locked: locked, macLocked: macLocked, taken: taken))
    }
    func cap(_ report: [Int], _ kind: DeviceKind = .spaceMouseEnterprise) { hub.motion(report, from: kind) }
    /// Time passes in steps of 10 ms, with the hub's tick as the timer gives it.
    func wait(_ seconds: TimeInterval) { for _ in 0..<Int((seconds * 100).rounded()) { time += 0.01; if ticking { hub.tick() } } }
}

@MainActor
struct StreamHubTests {
    typealias S = StreamStage
    static let right = [350, 0, 0, 0, 0, 0], rest = [0, 0, 0, 0, 0, 0]
    static let active = #"{"t":"active","on":true}"#, inactive = #"{"t":"active","on":false,"why":"app"}"#
    static func bye(_ why: String) -> String { #"{"t":"bye","why":"\#(why)"}"# }

    @Test func theAppInFrontReceivesAndTheOthersHearWhy() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7)), other = s.connect(S.program(S.other, pid: 8))
        #expect(robot.pipe.take() == [#"{"t":"hello","stream":1,"server":"Open Orbital","app":"com.example.robotarm","device":{"name":"SpaceMouse Enterprise"},"granted":{"axes":["x","y","z","rx","ry","rz"],"keys":true,"rate":60,"blocks":true}}"#,
                                      Self.active])
        #expect(other.pipe.take().last == Self.inactive)
        s.cap(Self.right)
        #expect(robot.pipe.take() == [#"{"t":"motion","seq":1,"dt":0,"v":[1,0,0,0,0,0]}"#] && other.pipe.take().isEmpty)
        // Another client comes to the front: the first one gets a rest before it hears that it is out.
        s.front(S.other, pid: 8)
        let out = robot.pipe.take()
        #expect(out.count == 2 && out[0].contains(#""v":[0,0,0,0,0,0]"#) && out[1] == Self.inactive)
        #expect(other.pipe.take().first == Self.active)
        // The same app in another process is not the one in front.
        s.front(S.robot, pid: 99)
        #expect(robot.pipe.take().isEmpty)
    }

    @Test func theLockTheMacAndABuiltInPartKeepTheCap() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7)).pipe
        for (why, change) in [("lock", { s.front("com.x", pid: 9, locked: true) }), ("mac", { s.front(S.robot, pid: 7, macLocked: true) }),
                              ("app", { s.front(S.robot, pid: 7, taken: true) })] as [(String, () -> Void)] {
            s.front(S.robot, pid: 7)
            _ = robot.take()
            change()
            #expect(robot.take() == [#"{"t":"active","on":false,"why":"\#(why)"}"#])
            s.time += 0.016; s.cap(Self.right)
            #expect(robot.take().isEmpty, "\(why)")
            s.cap(Self.rest)
        }
        // The cap kept on an app that is behind: known by its signature.
        s.front(S.robot, pid: nil)
        #expect(robot.take() == [Self.active])
    }

    @Test func inTheBackgroundOnlyWhenSwitchedOnAndNoClientIsInFront() {
        let s = S()
        s.front("com.apple.Safari", pid: 3)
        let robot = s.connect(S.program(S.robot, pid: 7)).pipe
        #expect(robot.take().last == Self.inactive)
        AppSettings(defaults: s.defaults).setStreamBackground(true, app: S.robot)
        s.hub.refresh()
        #expect(robot.take() == [Self.active])
        let other = s.connect(S.program(S.other, pid: 8))
        s.front(S.other, pid: 8)
        #expect(robot.take() == [Self.inactive] && other.pipe.take().last == Self.active)
        s.hub.gone(other.id)                                                      // the one in front leaves
        #expect(robot.take() == [Self.active])
        // The recipe's default holds until the user decides.
        let t = S([S.recipe(S.robot, module: "robotarm", background: true)])
        t.front("com.apple.Safari", pid: 3)
        let behind = t.connect(S.program(S.robot, pid: 7)).pipe
        #expect(behind.take().last == Self.active)
        AppSettings(defaults: t.defaults).setStreamBackground(false, app: S.robot)
        t.hub.refresh()
        #expect(behind.take() == [Self.inactive])
    }

    @Test func motionKeepsTheRateComesAtLeastEvery50msAndRestsOnce() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"], rate: 30)).pipe
        _ = robot.take()
        for _ in 0..<100 { s.cap(Self.right); s.time += 0.01; if s.ticking { s.hub.tick() } }   // a second of reports every 10 ms
        let count = robot.take().count
        #expect((28...31).contains(count), "\(count)")
        // Rest: one message, then nothing, and no tick is wanted any more.
        s.cap(Self.rest); s.wait(0.2)
        #expect(robot.take().filter { $0.contains(#""v":[0]"#) }.count == 1 && !s.ticking)
        s.cap(Self.rest); s.wait(0.2)
        #expect(robot.take().isEmpty)
        // A rate below 20 gives way to the keep-alive, and silence of the device is a rest.
        let slow = S()
        slow.front(S.robot, pid: 7)
        let pipe = slow.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"], rate: 10)).pipe
        _ = pipe.take()
        slow.cap(Self.right); slow.wait(0.2)
        #expect(pipe.take().count >= 4)
        slow.wait(0.2)
        #expect(pipe.take().last?.contains(#""v":[0]"#) == true)
        slow.wait(1)
        #expect(pipe.take().isEmpty && !slow.ticking)
    }

    @Test func aSlowClientGetsTheNewestAndATooSlowOneIsClosed() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        _ = robot.take()
        robot.stall(5000)
        for x in stride(from: 100, through: 350, by: 50) { s.cap([x, 0, 0, 0, 0, 0]); s.wait(0.02) }
        #expect(robot.take().isEmpty)
        robot.stall(0); s.hub.tick()
        let newest = robot.take()
        #expect(newest.count == 1 && newest[0].contains(#""v":[1]"#))
        robot.stall(5000)
        for _ in 0..<16 { _ = s.hub.press("robotarm.grip", app: S.robot, holder: nil) }
        #expect(!robot.isClosed && robot.take().isEmpty)                         // 32 wait
        _ = s.hub.press("robotarm.grip", app: S.robot, holder: nil)
        #expect(robot.isClosed && robot.take().last == Self.bye("slow"))
        #expect(s.hub.connectedApps.isEmpty)
    }

    @Test func keysGoDownAndUpToTheirOwnApp() {
        let s = S()
        let robot = s.connect(S.program(S.robot, pid: 7)).pipe, other = s.connect(S.program(S.other, pid: 8)).pipe
        _ = robot.take(); _ = other.take()
        let down = #"{"t":"key","id":"robotarm.grip","down":true}"#, up = #"{"t":"key","id":"robotarm.grip","down":false}"#
        #expect(s.hub.press("robotarm.grip", app: S.robot, holder: "display4"))
        #expect(robot.take() == [down] && other.take().isEmpty)
        s.hub.release("display5"); #expect(robot.take().isEmpty)
        s.hub.release("display4"); #expect(robot.take() == [up])
        s.hub.release("display4"); #expect(robot.take().isEmpty)
        #expect(s.hub.press("robotarm.grip", app: S.robot, holder: nil) && robot.take() == [down, up])
        _ = s.hub.press("robotarm.grip", app: S.robot, holder: "a"); _ = robot.take()
        s.hub.releaseAllKeys(); #expect(robot.take() == [up])                    // the Mac locked
        #expect(!s.hub.press("x.y", app: "com.example.none", holder: "a"))
        // The app goes away with a key held: nothing is left of it.
        _ = s.hub.press("robotarm.grip", app: S.robot, holder: "b")
        s.hub.gone(1); s.hub.release("b")
        #expect(!s.hub.press("robotarm.grip", app: S.robot, holder: "b"))
    }

    @Test func aProgramWithoutAProvenRecipeAsksOnceAndIsKnownByItsCode() {
        let s = S()
        // Signed ad hoc with the robot's bundle id: that proves nothing.
        let fake = S.program(S.robot, pid: 7, proven: false, hash: "f1")
        let first = s.connect(fake)
        s.connect(fake)
        #expect(s.asked == [fake] && first.pipe.take().isEmpty)
        s.hub.decide(fake, allow: false)
        #expect(first.pipe.isClosed && first.pipe.take() == [Self.bye("removed")])
        let again = s.connect(fake)
        #expect(again.pipe.isClosed && s.asked.count == 1)                       // refused until the app quits
        // Another program, allowed: it gets the cap, also from behind, and nothing else.
        let python = S.program("com.example.python3", pid: 9, proven: false, hash: "b2", path: "/usr/local/bin/python3")
        let script = s.connect(python)
        s.front("com.apple.Terminal", pid: 4)
        s.hub.decide(python, allow: true)
        let lines = script.pipe.take()
        #expect(lines.first?.contains(#""app":"com.example.python3""#) == true && lines.first?.contains(#""keys":false"#) == true
                && lines.first?.contains(#""blocks":false"#) == true && lines.last == Self.active)
        #expect(AppSettings(defaults: s.defaults).streamApproved.map(\.path) == ["/usr/local/bin/python3"])
        // It connects again without a question; the same path with other code asks, and so does the same code elsewhere.
        s.hub.gone(script.id)
        s.connect(python); #expect(s.asked.count == 2)
        s.connect(S.program("com.example.python3", pid: 10, proven: false, hash: "b3", path: python.path)); #expect(s.asked.count == 3)
        s.connect(S.program("com.example.python3", pid: 11, proven: false, hash: "b2", path: "/tmp/python3")); #expect(s.asked.count == 4)
        // Withdrawn: closed at once.
        let last = s.connect(python)
        AppSettings(defaults: s.defaults).withdrawStream(StreamApproval(codeHash: "b2", path: python.path, date: Date()))
        s.hub.refresh()
        #expect(last.pipe.isClosed && last.pipe.take().last == Self.bye("removed"))
    }

    @Test func questionsAreFewAndGoWithTheirProgram() {
        let s = S()
        let programs = (0..<5).map { S.program("p\($0)", pid: pid_t(20 + $0), proven: false, hash: "h\($0)") }
        let connected = programs.map { s.connect($0) }
        #expect(s.asked.count == StreamHub.maxQuestions && connected[4].pipe.take() == [Self.bye("limit")])
        s.hub.gone(connected[0].id)
        #expect(s.withdrawn == [programs[0]])
        s.hub.decide(programs[0], allow: true)                                   // an answer that comes too late
        #expect(AppSettings(defaults: s.defaults).streamApproved.isEmpty)
        s.hub.stop()
        #expect(s.withdrawn.count == 4 && connected[1].pipe.isClosed)
    }

    @Test func aSignedAppWhoseRecipeHasNoStreamGetsNothing() {
        let s = S([S.recipe(S.robot, module: "robotarm", version: 1)])
        let pipe = s.connect(S.program(S.robot, pid: 7)).pipe
        #expect(pipe.isClosed && pipe.take() == [Self.bye("removed")] && s.asked.isEmpty)
    }

    @Test func oneConnectionForEachAppAndNoLineAfterTheClose() {
        let s = S()
        let first = s.connect(S.program(S.robot, pid: 7)), second = s.connect(S.program(S.robot, pid: 7))
        #expect(first.pipe.isClosed && !second.pipe.isClosed && s.hub.connectedApps == [S.robot])
        s.say(#"{"t":"show","kind":"robotarm.status","line":"late"}"#, first.id)
        #expect(s.live.isEmpty)
    }

    @Test func valuesAndModesLastAsLongAsTheConnection() {
        let s = S()
        let robot = s.connect(S.program(S.robot, pid: 7))
        s.say(#"{"t":"show","kind":"robotarm.status","title":"Gripper","value":0.82,"unit":"kg","level":0.4}"#, robot.id)
        s.say(#"{"t":"show","kind":"plotter.status","line":"not mine"}"#, robot.id)
        #expect(s.live.count == 1 && s.live[0]["robotarm.status"]?.value == 0.82)
        s.say(#"{"t":"context","ids":["teach","unknown"]}"#, robot.id)
        #expect(s.contexts == ["com.example.robotarm:teach"])
        // Past ten a second the newest waits and comes later.
        for value in 1...15 { s.say(#"{"t":"show","kind":"robotarm.status","value":\#(value)}"#, robot.id) }
        #expect(s.live.last?["robotarm.status"]?.value == 9 && s.ticking)
        s.wait(1.1)
        #expect(s.live.last?["robotarm.status"]?.value == 15 && !s.ticking)
        s.hub.gone(robot.id)
        #expect(s.live.last == [:] && s.contexts.last == "com.example.robotarm:")
    }

    @Test func aRecipeSwitchedOffClosesItsApp() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7))
        s.say(#"{"t":"show","kind":"robotarm.status","line":"on"}"#, robot.id)
        s.cap(Self.right); s.hub.refresh()
        #expect(!robot.pipe.isClosed)
        s.registry.setSwitchedOff(["test.robotarm"])
        s.hub.refresh()
        #expect(robot.pipe.isClosed && robot.pipe.take().last == Self.bye("removed") && s.live.last == [:])
    }

    @Test func ownModeStopsAndEverybodyHearsIt() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        _ = s.hub.press("robotarm.grip", app: S.robot, holder: "a"); s.cap(Self.right); _ = robot.take()
        s.hub.stop()
        let lines = robot.take()
        #expect(lines.count == 4 && lines[0].contains(#""down":false"#) && lines[1].contains(#""v":[0]"#)
                && lines[2] == #"{"t":"active","on":false,"why":"mode"}"# && lines[3] == Self.bye("quit"), "\(lines)")
        #expect(robot.isClosed && !s.ticking)
    }

    @Test func twoDevicesTheOneThatIsPushedHasTheStream() {
        let s = S(), sixKeys = DeviceKind(settingsKey: "sixkeys")
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: S.hello(axes: ["x"])).pipe
        _ = robot.take()
        s.cap(Self.right)
        s.time += 0.02; s.cap(Self.rest, sixKeys); s.cap([-350, 0, 0, 0, 0, 0], sixKeys)
        #expect(robot.take().allSatisfy { $0.contains(#""v":[1]"#) })
        s.cap(Self.rest); s.time += 0.02; s.cap([-350, 0, 0, 0, 0, 0], sixKeys)
        #expect(robot.take().last?.contains(#""v":[-1]"#) == true)
        // Each device has its own axis table for the app.
        var table = StreamAxes.defaults
        table.settings[.x] = StreamAxisSetting(source: .x, invert: true, speed: 2)
        table.save(to: s.defaults, kind: sixKeys, app: S.robot)
        s.hub.refresh(); s.time += 0.02; s.cap([-350, 0, 0, 0, 0, 0], sixKeys)
        #expect(robot.take().last?.contains(#""v":[2]"#) == true)
    }

    // MARK: The navigation profile (F4)

    @Test func solidCraftOnTheSocketReadsTodaysLines() throws {
        let s = S(Recipes.builtIn.filter { $0.app?.provider == "solidcraft" } + [S.recipe(S.robot, module: "robotarm")])
        let hello = #"{"t":"hello","stream":1,"name":"SolidCraft","profile":"navigation"}"#
        // The profile is SolidCraft's alone.
        let wrong = s.connect(S.program(S.robot, pid: 7), hello: hello).pipe
        #expect(wrong.take() == [#"{"t":"error","code":"hello","field":"profile"}"#] && wrong.isClosed && !s.hub.hasClient)
        let client = s.connect(S.program(S.solid, pid: 8), hello: hello), solid = client.pipe
        let line = try #require(solid.take().first)
        // Today's hello, field by field, and what is new.
        let today = try #require(JSONSerialization.jsonObject(with: Data(NavBridgeServer.hello.utf8)) as? [String: String])
        let now = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(today.allSatisfy { now[$0.key] as? String == $0.value } && now["state"] as? Int == 1 && now["stream"] as? Int == 1 && now.count == 5)
        #expect(s.hub.hasClient)
        let lines = [#"{"t":"mode","mode":"pan","on":true}"#, #"{"t":"axis","x":1.000,"y":0.000}"#, #"{"t":"mode","mode":"pan","on":false}"#]
        s.hub.send(lines); #expect(solid.take() == lines)
        // A client that does not read misses movement, whole reports at a time, but no view key.
        solid.stall(5000)
        s.hub.send(lines); s.hub.send([CapBridgeMapper.viewLine("top")]); #expect(solid.take().isEmpty)
        solid.stall(0); s.hub.tick(); #expect(solid.take() == [CapBridgeMapper.viewLine("top")])
        // It gets no `active` and no `motion`.
        s.front(S.solid, pid: 8); s.cap(Self.right); #expect(solid.take().isEmpty)
        s.say(#"{"t":"context","ids":["sketch","sheetmetal","design"]}"#, client.id)
        #expect(s.contexts == [S.solid + ":sketch,sheetmetal"])
    }

    @Test func theSocketsSolidCraftGetsTheLinesAlone() {
        let links = NavBridgeLinks(), port = FakeBridge(), socket = FakeBridge()
        links.port = port; links.socket = socket
        socket.hasClient = false; port.hasClient = true
        links.send(["a"]); #expect(port.lines == ["a"] && socket.lines.isEmpty && links.hasClient)
        socket.hasClient = true
        links.send(["b"]); #expect(port.lines == ["a"] && socket.lines == ["b"])
        links.port = nil; socket.hasClient = false
        #expect(!links.hasClient)
    }

    // MARK: The security review's findings (2026-12-16)

    @Test func onlyTheRecipesTeamProvesItsAppAndANewcomerNeverTakesItsPlace() {
        let s = S()
        s.front(S.robot, pid: 7)
        let real = s.connect(S.program(S.robot, pid: 7))
        #expect(s.hub.connectedApps == [S.robot] && s.asked.isEmpty)
        // Signed with Apple's certificate, by another team, with the robot's bundle id: asked about, like any program.
        let stranger = S.program(S.robot, pid: 8, team: "ZZZZZ99999", hash: "cc", path: "/tmp/RobotArm")
        let other = s.connect(stranger)
        #expect(s.asked == [stranger] && !real.pipe.isClosed)
        // Allowed, it still does not push the robot that is in out of its place; nor does a program signed ad hoc.
        s.hub.decide(stranger, allow: true)
        #expect(other.pipe.isClosed && other.pipe.take().last == Self.bye("limit") && !real.pipe.isClosed)
        let adHoc = S.program(S.robot, pid: 9, proven: false, hash: "dd", path: "/tmp/fake")
        let fake = s.connect(adHoc)
        s.hub.decide(adHoc, allow: true)
        #expect(fake.pipe.isClosed && !real.pipe.isClosed && s.hub.connectedApps == [S.robot])
        // The robot itself connecting again, updated (other code, same team), takes its own place.
        let again = s.connect(S.program(S.robot, pid: 10, hash: "a2"))
        #expect(real.pipe.isClosed && !again.pipe.isClosed && s.hub.connectedApps == [S.robot])
    }

    @Test func withoutATeamASignedAppIsAskedOnceAndKnownByItsTeamAfterwards() {
        let s = S([S.recipe(S.robot, module: "robotarm", team: nil)])
        let v1 = S.program(S.robot, pid: 7, hash: "a1")
        let first = s.connect(v1)
        #expect(s.asked == [v1] && s.hub.connectedApps.isEmpty)
        // The question says what it would get: everything the robot's recipe gives.
        let offer = s.offers[0]
        #expect(offer.claimedApp == S.robot && offer.recipeName == "Robotarm" && offer.movement && !offer.background
                && offer.keys == 1 && offer.blocks == 1 && offer.modes == 2)
        s.hub.decide(v1, allow: true)
        #expect(s.hub.connectedApps == [S.robot] && !first.pipe.isClosed)
        let approvals = AppSettings(defaults: s.defaults).streamApproved
        #expect(approvals.count == 1 && approvals[0].team == S.team && approvals[0].identifier == S.robot)
        // An update, at another path: no question.
        s.hub.gone(first.id)
        s.connect(S.program(S.robot, pid: 9, hash: "a2", path: "/Applications/Robot Arm 2.app/Contents/MacOS/x"))
        #expect(s.asked.count == 1 && s.hub.connectedApps == [S.robot])
        // Another team with the same identifier is asked about.
        s.connect(S.program(S.robot, pid: 10, team: "ZZZZZ99999", hash: "a3"))
        #expect(s.asked.count == 2)
    }

    /// A program the user allowed by mistake can't keep the real app out, and can't come back while the app is there.
    @Test func theRealAppTakesItsPlaceBackFromAnAllowedImpostor() {
        let s = S()
        let impostor = S.program(S.robot, pid: 8, team: "ZZZZZ99999", hash: "cc", path: "/tmp/RobotArm")
        let first = s.connect(impostor)
        s.hub.decide(impostor, allow: true)
        #expect(s.hub.connectedApps == [S.robot] && !first.pipe.isClosed)
        let real = s.connect(S.program(S.robot, pid: 7))
        #expect(first.pipe.isClosed && first.pipe.take().last == Self.bye("removed"))
        #expect(!real.pipe.isClosed && s.hub.connectedApps == [S.robot])
        let again = s.connect(impostor)
        #expect(again.pipe.isClosed && again.pipe.take() == [Self.bye("limit")] && !real.pipe.isClosed)
    }

    @Test func anUnknownProgramWaitsWithOneConnectionAndKnownAppsKeepRoom() {
        let s = S()
        let script = S.program("com.example.script", pid: 30, proven: false, hash: "s1", path: "/tmp/script")
        let first = s.connect(script)
        let more = (0..<7).map { _ in s.connect(script) }
        #expect(s.asked == [script] && !first.pipe.isClosed && more.allSatisfy { $0.pipe.isClosed && $0.pipe.take() == [Self.bye("limit")] })
        // Other unknown programs: four wait at most, counted already before their hello.
        let others = (1...4).map { s.connect(S.program("p\($0)", pid: pid_t(40 + $0), proven: false, hash: "o\($0)"), hello: nil) }
        #expect(others.filter(\.pipe.isClosed).count == 1 && StreamHub.maxUnknown < StreamService.maxConnections)
        // A known app still gets in, and so does an allowed program.
        s.connect(S.program(S.robot, pid: 7))
        s.hub.decide(script, allow: true)
        #expect(s.hub.connectedApps == ["com.example.script", S.robot])
    }

    @Test func aLockedDeviceGivesTheCapToItsAppAlone() {
        let s = S([S.recipe(S.robot, module: "robotarm", background: true)])
        s.front("com.apple.Safari", pid: 3)
        let robot = s.connect(S.program(S.robot, pid: 7)).pipe
        #expect(robot.take().last == Self.active)                                 // in the background
        s.front("com.apple.Safari", pid: 3, locked: true)                         // locked into Safari
        #expect(robot.take() == [#"{"t":"active","on":false,"why":"lock"}"#])
        s.time += 0.02; s.cap(Self.right)
        #expect(robot.take().isEmpty)
        s.front(S.robot, pid: 7, locked: true)                                    // locked into the robot: it moves
        #expect(robot.take() == [Self.active, #"{"t":"motion","seq":1,"dt":0,"v":[1,0,0,0,0,0]}"#])
    }

    @Test func theSameCodeAllowedAtTwoPathsIsKeptTwice() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "oo-approvals-\(UUID().uuidString)")!)
        // An entry of the older form, keyed by its hash alone, still counts.
        settings.defaults.set(["c3": ["path": "/old/tool", "date": Date(timeIntervalSince1970: 0)] as [String: Any]], forKey: AppSettings.streamApprovedKey)
        settings.approveStream(.init(codeHash: "b2", path: "/a/python3", date: Date(timeIntervalSince1970: 1)))
        settings.approveStream(.init(codeHash: "b2", path: "/b/python3", date: Date(timeIntervalSince1970: 2)))
        #expect(settings.streamApproved.map(\.path) == ["/old/tool", "/a/python3", "/b/python3"] && settings.streamApproved[0].codeHash == "c3")
        settings.withdrawStream(settings.streamApproved[1])
        settings.withdrawStream(settings.streamApproved[0])
        #expect(settings.streamApproved.map(\.path) == ["/b/python3"])
    }

    @Test func theQuestionSaysWhatItGetsAndAllowWaits() {
        let s = S()
        // Signed ad hoc with the robot's bundle id: it claims the robot, and would get the robot's recipe.
        let fake = S.program(S.robot, pid: 7, proven: false, hash: "f1", path: "/tmp/fake")
        s.connect(fake)
        let question = StreamQuestion(s.offers[0], shownAt: 10)
        #expect(question.claim?.contains("Robotarm") == true && question.claim?.contains(S.robot) == true)
        #expect(question.path == "/tmp/fake" && question.team == nil)
        #expect(question.gets.count == 6 && question.gets.last == tr("menu.stream.nothingElse", "It can do nothing else."))
        // A program that claims no app with a recipe: the movement alone, in one sentence.
        let script = S.program("com.example.script", pid: 8, proven: false, hash: "s1", path: "/tmp/script")
        s.connect(script)
        let plain = StreamQuestion(s.offers[1], shownAt: 10)
        #expect(plain.claim == nil && plain.gets.count == 1)
        // Allow works only after a moment; Don't Allow at once.
        #expect(question.answer(allow: true, at: 11) == nil && question.answer(allow: false, at: 10) == false
                && question.answer(allow: true, at: 10 + StreamQuestion.allowDelay) == true)
    }
}
