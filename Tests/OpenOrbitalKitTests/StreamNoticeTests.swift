import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Version 2's notice of a refused line (docs/motion-stream.md, "When something does not arrive"): once per distinct
/// refusal, at most 16 a connection, only the client's own identifiers after their pattern check, nothing for version 1.
struct StreamNoticeTests {
    /// The robot arm's recipe: live block `robotarm.status`, contexts `teach` and `run`, commands.
    static func session(_ stream: Int = 2, blocks: Bool = true, app: AppRecipe? = nil) throws -> StreamSession {
        var session = StreamSession(recipe: try app ?? StreamSessionTests.app())
        let want = #"{"axes":["x"],"keys":true,"rate":30,"blocks":\#(blocks)}"#
        guard case .hello = session.receive(StreamSessionTests.hello(stream, want: want), now: 0) else { throw StreamRefusal(code: "no hello", field: nil) }
        return session
    }

    /// Sends a line; the outcome and the notices' lines.
    static func send(_ session: inout StreamSession, _ line: String, now: TimeInterval = 1) -> (StreamSession.Outcome, [String]) {
        let outcome = session.receive(Data(line.utf8), now: now)
        return (outcome, session.takeNotices().map(\.line))
    }

    @Test func eachRefusalSaysWhatAndWhy() throws {
        var s = try Self.session()
        #expect(Self.send(&s, #"{"t":"show","kind":"excavator.target"}"#).1 == [#"{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"excavator.target"}"#])
        #expect(Self.send(&s, #"{"t":"show","kind":"robotarm.status","tone":"pink"}"#).1 == [#"{"t":"refused","of":"show","code":"bad-value","field":"tone","kind":"robotarm.status"}"#])
        #expect(Self.send(&s, #"{"t":"show","kind":"robotarm.status","title":""}"#).1 == [#"{"t":"refused","of":"show","code":"text-length","field":"title","kind":"robotarm.status"}"#])
        #expect(Self.send(&s, #"{"t":"hello","stream":2,"name":"A","profile":"axes"}"#).1 == [#"{"t":"refused","of":"hello","code":"second-hello","field":"t"}"#])
        #expect(Self.send(&s, #"{"t":"unavailable","commands":["a b"]}"#).1 == [#"{"t":"refused","of":"unavailable","code":"bad-value","field":"commands"}"#])
        // A context with an id the recipe does not list: the known ids are used, the other is left out, as before; it is said.
        let (context, notices) = Self.send(&s, #"{"t":"context","ids":["teach","weld"]}"#)
        #expect(context == .context(["teach"]))
        #expect(notices == [#"{"t":"refused","of":"context","code":"unknown-context","field":"ids","id":"weld"}"#])
        // Blocks not granted.
        var closed = try Self.session(blocks: false)
        #expect(Self.send(&closed, #"{"t":"show","kind":"robotarm.status"}"#).1 == [#"{"t":"refused","of":"show","code":"not-granted","field":"t","kind":"robotarm.status"}"#])
        // A recipe without contexts and commands.
        var bare = try StreamSessionTests.app(); bare.contexts = []; bare.commands = []
        var none = try Self.session(app: bare)
        #expect(Self.send(&none, #"{"t":"context","ids":["teach"]}"#).1 == [#"{"t":"refused","of":"context","code":"no-contexts","field":"t"}"#])
        #expect(Self.send(&none, #"{"t":"unavailable","commands":["a"]}"#).1 == [#"{"t":"refused","of":"unavailable","code":"no-commands","field":"t"}"#])
        // A type this version does not know: not counted, as before, but said.
        let (unknown, said) = Self.send(&s, #"{"t":"pause"}"#)
        #expect(unknown == .ignored(nil) && said == [#"{"t":"refused","of":"pause","code":"unknown-type","field":"t"}"#])
        #expect(Self.send(&s, #"{"x":1}"#).1 == [#"{"t":"refused","code":"missing","field":"t"}"#])
    }

    @Test func aLineThatIsNoMessageClosesWithItsCodeAndNothingOfTheLine() throws {
        for (line, code) in [("{nope", "not-json"), ("[1]", "not-json"), (String(repeating: "a", count: 5000), "too-long"),
                             (#"{"a":{"b":{"c":{"d":{}}}}}"#, "too-deep")] {
            var s = try Self.session()
            #expect(s.receive(Data(line.utf8), now: 1) == .close(.refused(StreamNotice(of: nil, code: code))), "\(code)")
            var one = try Self.session(1)
            #expect(one.receive(Data(line.utf8), now: 1) == .close(nil), "version 1: \(code)")
        }
        #expect(StreamServerMessage.refused(StreamNotice(of: nil, code: "too-long")).line == #"{"t":"refused","code":"too-long"}"#)
    }

    @Test func onlyAnIdentifierThatPassesItsPatternIsRepeated() throws {
        var s = try Self.session()
        let lines = [#"{"t":"show","kind":"a\"b"}"#, #"{"t":"show","kind":"a\u0007b"}"#, #"{"t":"show","kind":"\#(String(repeating: "k", count: 200))"}"#,
                     #"{"t":"show","kind":{"x":"robotarm.status"}}"#, #"{"t":"show","kind":"robot arm"}"#]
        var all: [String] = []
        for line in lines { all += Self.send(&s, line).1 }
        // Each refused for its kind, said without it: the bad kind never comes back.
        #expect(all == [#"{"t":"refused","of":"show","code":"bad-value","field":"kind"}"#, #"{"t":"refused","of":"show","code":"wrong-type","field":"kind"}"#], "\(all)")
        // A context id that is not an id: the whole line is refused, and no id is said.
        #expect(Self.send(&s, #"{"t":"context","ids":["Weld\""]}"#).1 == [#"{"t":"refused","of":"context","code":"bad-value","field":"ids"}"#])
        // A type that is not a type's name is not repeated either.
        #expect(Self.send(&s, #"{"t":"Pause!"}"#).1 == [#"{"t":"refused","code":"unknown-type","field":"t"}"#])
    }

    @Test func oncePerDistinctRefusalAndSixteenInAll() throws {
        var s = try Self.session()
        var said: [String] = []
        for i in 0..<5 { said += Self.send(&s, #"{"t":"show","kind":"excavator.target"}"#, now: Double(i)).1 }
        #expect(said.count == 1)
        // Distinct kinds, slowly enough to stay under the limit: 16 notices, then silence; the lines are still refused.
        for i in 0..<30 {
            let (outcome, notices) = Self.send(&s, #"{"t":"show","kind":"x.k\#(i)"}"#, now: 10 + Double(i))
            said += notices
            #expect(outcome == .ignored(StreamRefusal(code: "not-a-live-block", field: "kind")))
        }
        #expect(said.count == StreamLimits.maxNotices && said.last == #"{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"x.k14"}"#)
        // A new recipe may hear a refusal again, within the same 16.
        _ = s.use(try StreamSessionTests.app())
        #expect(Self.send(&s, #"{"t":"show","kind":"excavator.target"}"#, now: 50).1.isEmpty)
    }

    @Test func theLimitStillClosesAndSaysTheLastCode() throws {
        var s = try Self.session()
        for _ in 0..<StreamLimits.maxRefusals { if case .close = s.receive(Data(#"{"t":"show","kind":"x.y"}"#.utf8), now: 1) { Issue.record("closed early") } }
        let last = s.receive(Data(#"{"t":"show","kind":"x.y"}"#.utf8), now: 1)
        #expect(last == .close(.byeRefused(code: "not-a-live-block")))
        #expect(StreamServerMessage.byeRefused(code: "not-a-live-block").line == #"{"t":"bye","why":"limit","refused":"not-a-live-block"}"#)
        var one = try Self.session(1)
        for _ in 0..<StreamLimits.maxRefusals { _ = one.receive(Data(#"{"t":"show","kind":"x.y"}"#.utf8), now: 1) }
        #expect(one.receive(Data(#"{"t":"show","kind":"x.y"}"#.utf8), now: 1) == .close(.bye(.limit)))
    }

    @Test func aVersion1ClientHearsNothingNew() throws {
        var one = try Self.session(1)
        let lines = [#"{"t":"show","kind":"excavator.target"}"#, #"{"t":"show","kind":"robotarm.status","tone":"pink"}"#, #"{"t":"pause"}"#,
                     #"{"t":"context","ids":["teach","weld"]}"#, #"{"t":"hello","stream":1,"name":"A","profile":"axes"}"#, #"{"x":1}"#]
        for line in lines { #expect(Self.send(&one, line).1.isEmpty, "\(line)") }
        // And a version 2 client whose lines are all fine sees no notice.
        var two = try Self.session()
        for line in [#"{"t":"show","kind":"robotarm.status","tone":"go"}"#, #"{"t":"context","ids":["teach"]}"#, #"{"t":"unavailable","commands":[]}"#] {
            #expect(Self.send(&two, line).1.isEmpty, "\(line)")
        }
    }

    /// Random bytes as lines: no crash, and every notice is well formed, with nothing but the allowed fields.
    @Test func randomLinesGiveOnlyWellFormedNotices() throws {
        var generator = SystemRandomNumberGenerator()
        let pieces = [#"{"t":"#, #""show""#, #""context""#, #","kind":"#, #""robotarm.status""#, #""a\"b""#, ",", "}", "{", "[", "]", #""ids":"#, "1", "null",
                      #""tone":"#, #""\u0000""#, "\u{202E}", "é", #""icon":"#, #""t""#, ":", " "]
        let allowed: Set<String> = ["t", "of", "code", "field", "kind", "id"]
        for round in 0..<3000 {
            var s = try Self.session()
            var line = ""
            if round % 2 == 0 {
                for _ in 0..<Int.random(in: 1...12, using: &generator) { line += pieces.randomElement(using: &generator)! }
            } else {
                line = String(decoding: (0..<Int.random(in: 0...40, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }, as: UTF8.self)
            }
            let outcome = s.receive(Data(line.utf8), now: 1)
            var notices = s.takeNotices()
            if case .close(let last?) = outcome { notices.append(last) }
            for notice in notices {
                let object = try #require(try JSONSerialization.jsonObject(with: Data(notice.line.utf8)) as? [String: Any], "\(notice.line)")
                #expect(Set(object.keys).isSubset(of: allowed) || notice.line.hasPrefix(#"{"t":"bye""#), "\(notice.line)")
                if let kind = object["kind"] as? String { #expect(RecipeValidator.matches(kind, RecipeValidator.commandPattern), "\(kind)") }
                if let id = object["id"] as? String { #expect(LayoutContext.isValid(id), "\(id)") }
                if let type = object["of"] as? String { #expect(RecipeValidator.matches(type, StreamDecoder.typePattern), "\(type)") }
                #expect(notice.line.utf8.count < 200)
            }
        }
    }
}

extension StreamNoticeTests {
    /// SolidCraft's `navigation` profile never hears a notice or the `bye`'s new field, whatever version it says.
    @Test func theNavigationProfileHearsNothingNew() throws {
        var s = StreamSession(recipe: try StreamSessionTests.app())
        guard case .hello = s.receive(Data(#"{"t":"hello","stream":2,"name":"SolidCraft","profile":"navigation"}"#.utf8), now: 0) else { Issue.record("no hello"); return }
        for line in [#"{"t":"show","kind":"excavator.target"}"#, #"{"t":"pause"}"#, #"{"t":"context","ids":["teach","weld"]}"#] {
            _ = s.receive(Data(line.utf8), now: 1)
            #expect(s.takeNotices().isEmpty, "\(line)")
        }
        var last: StreamSession.Outcome = .held
        for _ in 0...StreamLimits.maxRefusals { last = s.receive(Data(#"{"t":"show","kind":"x.y"}"#.utf8), now: 2) }
        #expect(last == .close(.bye(.limit)))
        var garbage = StreamSession(recipe: try StreamSessionTests.app())
        _ = garbage.receive(Data(#"{"t":"hello","stream":2,"name":"SolidCraft","profile":"navigation"}"#.utf8), now: 0)
        #expect(garbage.receive(Data("{nope".utf8), now: 1) == .close(nil))
    }

    /// A session the server has not let in yet (no recipe handed over) makes no notice and no closing notice.
    @Test func noNoticeBeforeTheServerLetsTheClientIn() {
        var s = StreamSession(recipe: nil)
        _ = s.receive(StreamSessionTests.hello(2), now: 0)
        _ = s.receive(Data(#"{"t":"show","kind":"a.b"}"#.utf8), now: 1)
        #expect(s.takeNotices().isEmpty)
        #expect(s.receive(Data("{nope".utf8), now: 1) == .close(nil))
    }
}

/// The notices go out through the hub as events: the same queue, the same back-pressure.
@MainActor
struct StreamNoticeHubTests {
    typealias S = StreamStage
    static func hello2() -> String { S.hello().replacingOccurrences(of: #""stream":1"#, with: #""stream":2"#) }

    @Test func aNoticeIsAnEventAndCountsAsOne() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello2())
        _ = robot.pipe.take()
        s.say(#"{"t":"show","kind":"excavator.target"}"#, robot.id)
        #expect(robot.pipe.take() == [#"{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"excavator.target"}"#])
        s.say(#"{"t":"show","kind":"excavator.target"}"#, robot.id)
        #expect(robot.pipe.take().isEmpty, "once")
        // A client that does not read: notices wait like any event, and the 32-waiting rule still closes it.
        robot.pipe.stall(5000)
        for i in 0..<15 { s.say(#"{"t":"show","kind":"x.k\#(i)"}"#, robot.id); s.time += 1 }
        #expect(!robot.pipe.isClosed && robot.pipe.take().isEmpty)
        for _ in 0..<17 { _ = s.hub.press("robotarm.grip", app: S.robot, holder: nil) }
        #expect(robot.pipe.isClosed && robot.pipe.take().last == #"{"t":"bye","why":"slow"}"#)
    }

    @Test func aVersion1ClientsPipeGetsNoNotice() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7))
        _ = robot.pipe.take()
        for line in [#"{"t":"show","kind":"excavator.target"}"#, #"{"t":"pause"}"#, #"{"t":"context","ids":["weld"]}"#] { s.say(line, robot.id) }
        #expect(robot.pipe.take().isEmpty)
    }

    /// A program the user has not approved hears nothing before the server's hello, and nothing if the user refuses it.
    @Test func aProgramNotLetInHearsNoNotice() {
        let s = S()
        let fake = S.program(S.robot, pid: 7, proven: false, hash: "f1")
        let waiting = s.connect(fake, hello: Self.hello2())
        #expect(s.asked == [fake])
        s.say(#"{"t":"show","kind":"a.b"}"#, waiting.id)
        s.say(#"{"t":"pause"}"#, waiting.id)
        #expect(waiting.pipe.take().isEmpty, "not even before the hello")
        s.hub.decide(fake, allow: false)
        #expect(waiting.pipe.take() == [#"{"t":"bye","why":"removed"}"#])
        // Allowed: the hello comes first, and only what is refused after it is told.
        let other = S.program(S.robot, pid: 8, proven: false, hash: "f2", path: "/tmp/other")
        let allowed = s.connect(other, hello: Self.hello2())
        s.say(#"{"t":"show","kind":"a.b"}"#, allowed.id)
        #expect(allowed.pipe.take().isEmpty)
        s.hub.decide(other, allow: true)
        #expect(allowed.pipe.take().first?.hasPrefix(#"{"t":"hello""#) == true)
        s.say(#"{"t":"show","kind":"a.b"}"#, allowed.id)
        #expect(allowed.pipe.take().contains(#"{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"a.b"}"#))
    }

    /// The last line before a close comes after every notice queued before it.
    @Test func aClosingLineNeverOvertakesANotice() {
        let s = S()
        s.front(S.robot, pid: 7)
        let robot = s.connect(S.program(S.robot, pid: 7), hello: Self.hello2())
        _ = robot.pipe.take()
        s.say(#"{"t":"show","kind":"x.y"}"#, robot.id)
        s.say("{nope", robot.id)
        #expect(robot.pipe.take() == [#"{"t":"refused","of":"show","code":"not-a-live-block","field":"kind","kind":"x.y"}"#, #"{"t":"refused","code":"not-json"}"#])
        #expect(robot.pipe.isClosed)
        // At the limit: the notices, then the bye with the last code; a stalled client gets them in that order when it reads.
        let t = S()
        t.front(S.robot, pid: 7)
        let arm = t.connect(S.program(S.robot, pid: 7), hello: Self.hello2())
        _ = arm.pipe.take()
        arm.pipe.stall(5000)
        for i in 0...StreamLimits.maxRefusals { t.say(#"{"t":"show","kind":"x.k\#(i)"}"#, arm.id) }
        let lines = arm.pipe.take()
        #expect(lines.count == StreamLimits.maxNotices + 1 && lines.last == #"{"t":"bye","why":"limit","refused":"not-a-live-block"}"#, "\(lines)")
        #expect(lines.dropLast().allSatisfy { $0.hasPrefix(#"{"t":"refused""#) })
    }
}

