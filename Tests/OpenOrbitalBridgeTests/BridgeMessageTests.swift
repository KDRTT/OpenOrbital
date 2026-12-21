import Foundation
import Testing
@testable import OpenOrbitalBridge

/// The private wire format between helper and app (docs/history/DESIGN-mcp.md 1.3).
@Suite struct BridgeMessageTests {
    private let build = BridgeBuild(version: "0.6.0", build: "57")

    @Test func bridgeOpsNeverGrowSilently() {
        #expect(BridgeOp.allCases.map(\.rawValue) == [
            "status", "devices.list", "devices.describe", "apps.list", "apps.menus", "layout.get", "recipe.check", "preview.render",
            "watch.poll", "watch.stop", "propose.recipe", "propose.layout", "proposal.status", "diagnostics",
        ], "a new operation is a reviewed change: docs/history/DESIGN-mcp.md 1.3 and 2.1 first")
        #expect(BridgeOp.allCases.allSatisfy { $0.isBuilt })
        #expect(Set(BridgeOp.allCases.map(\.tool)).count == BridgeOp.allCases.count)
    }

    @Test func theDesignsLinesAreReadAndWritten() throws {
        let hello = #"{"type":"hello","bridge":[1],"helper":{"version":"0.6.0","build":"57"},"client":{"name":"claude-code","version":"2.4.1"}}"#
        let message = HelperMessage.hello(versions: [1], helper: build, client: .init(name: "claude-code", version: "2.4.1"))
        #expect(HelperMessage(line: Data(hello.utf8)) == message && String(decoding: message.line, as: UTF8.self) == hello)
        #expect(HelperMessage(line: Data(#"{"id":12,"op":"devices.list","args":{}}"#.utf8)) == .request(id: 12, op: "devices.list", args: [:], waitMs: 0))
        for message in [HelperMessage.request(id: 3, op: "proposal.status", args: ["proposalId": "p"], waitMs: 25_000), .request(id: 1, op: "status", args: [:], waitMs: 0)] {
            #expect(HelperMessage(line: message.line) == message)
        }
        let answers: [AppMessage] = [.welcome(version: 1, app: build), .refused(.busy, app: nil), .refused(.bridgeVersion, app: build),
                                     .answer(id: 12, .success(["a": [1, .number("2.5"), nil]])), .answer(id: 13, .failure(BridgeError("noScreen", ["n": 3])))]
        for message in answers { #expect(AppMessage(line: message.line) == message) }
        #expect((answers.map(\.line) + [message.line]).allSatisfy { !$0.contains(0x0A) })
    }

    @Test func anythingElseIsNoMessage() {
        for text in ["", "x", "[]", "{}", #"{"type":"hello"}"#, #"{"type":"hello","bridge":[],"helper":{"version":"1","build":"1"}}"#,
                     #"{"type":"hello","bridge":["1"],"helper":{"version":"1","build":"1"}}"#, #"{"type":"other","id":1,"op":"status","args":{}}"#,
                     #"{"id":0,"op":"status","args":{}}"#, #"{"id":"1","op":"status","args":{}}"#, #"{"id":1,"op":"status"}"#,
                     #"{"id":1,"op":"status","args":[]}"#, #"{"id":1,"op":"status","args":{},"waitMs":25001}"#, #"{"id":1,"op":"status","args":{},"waitMs":-1}"#,
                     #"{"id":1,"id":2,"op":"status","args":{}}"#, "{\"id\":1,\"op\":\"" + String(repeating: "a", count: 65) + "\",\"args\":{}}",
                     "{\"id\":1,\"op\":\"status\",\"args\":" + String(repeating: "{\"a\":", count: 40) + "1" + String(repeating: "}", count: 40) + "}"] {
            #expect(HelperMessage(line: Data(text.utf8)) == nil, "\(text.prefix(80))")
        }
        for text in ["{}", #"{"type":"refused","reason":"whatever"}"#, #"{"type":"welcome"}"#, #"{"id":1,"ok":true}"#, #"{"id":1,"ok":false,"error":{}}"#] {
            #expect(AppMessage(line: Data(text.utf8)) == nil, "\(text)")
        }
    }

    @Test func theClientsNameIsCleanedAndCutOnBothSides() {
        let info = BridgeClientInfo(name: "Apple\u{202E} Support\n" + String(repeating: "x", count: 100), version: "1\u{200B}")
        #expect(info.name.unicodeScalars.count == 64 && info.name.hasPrefix("Apple Supportx") && info.version == "1")
        let raw = #"{"type":"hello","bridge":[1],"helper":{"version":"1","build":"1"},"client":{"name":"a‮b\u0000"}}"#
        #expect(HelperMessage(line: Data(raw.utf8)) == .hello(versions: [1], helper: .init(version: "1", build: "1"), client: .init(name: "ab", version: "")))
    }

    @Test func thePlacesAreInTheUsersFoldersAndFit() throws {
        let both = MCPPaths.socketCandidates(home: "/Users/someone", temporary: "/var/folders/xx/yy/T/")
        #expect(both.map(\.path) == ["/Users/someone/Library/Application Support/OpenOrbital/MCP/app.sock", "/var/folders/xx/yy/T/OpenOrbital-MCP/app.sock"])
        let long = MCPPaths.socketCandidates(home: "/Users/" + String(repeating: "n", count: 60), temporary: "/var/folders/xx/yy/T/")
        #expect(long.map(\.path) == ["/var/folders/xx/yy/T/OpenOrbital-MCP/app.sock"], "a long user name: the temporary folder")
        // The home folder comes from the user database, not from HOME.
        #expect(MCPPaths.homeFolder() == String(cString: getpwuid(getuid()).pointee.pw_dir))
        #expect(MCPPaths.temporaryFolder()?.hasPrefix("/") == true)
    }

    @Test func limitsCountAllCallsAndEachName() {
        var limiter = RateLimiter(every: [.init(seconds: 60, calls: 4)], each: ["a": [.init(seconds: 1, calls: 1), .init(seconds: 100, calls: 2)]])
        #expect(limiter.admit("a", now: 0) == nil)
        #expect(limiter.admit("a", now: 0.5) == 1)
        #expect(limiter.admit("b", now: 0.5) == nil)
        #expect(limiter.admit("a", now: 2) == nil)
        #expect(limiter.admit("a", now: 4) == 96, "the longer window")
        #expect(limiter.admit("b", now: 4) == nil)
        #expect(limiter.admit("b", now: 5) == 55, "all together")
        #expect(limiter.admit("a", now: 100) == nil)
    }
}

/// The helper's side against a small stand-in for the app.
@Suite struct BridgeClientTests {
    private static let info = BridgeClientInfo(name: "test", version: "1")
    private static let build = BridgeBuild(version: "1.0", build: "1")

    private func app(_ place: SocketPlace, accept: Bool = true, onMessage: @escaping @Sendable (LocalSocketConnection, HelperMessage?) -> Void) -> LocalSocketListener {
        LocalSocketListener(place: place, configuration: .init(limits: .init(maxLine: BridgeLimits.maxLine, maxUnsent: BridgeLimits.maxUnsent), maxConnections: 2,
                                                               busyLine: AppMessage.refused(.busy, app: nil).line),
                            check: { _ in accept ? .accept : .refuse(line: AppMessage.refused(.notTrusted, app: nil).line) },
                            accepted: { connection in connection.start(onLine: { onMessage(connection, HelperMessage(line: $0)) }) })
    }

    private func client(_ places: [SocketPlace], stale: Bool = false, allows: Bool = true, patience: TimeInterval = 10) -> BridgeClient {
        BridgeClient(places: places, helper: Self.build, patience: patience, isStale: { stale }, allows: { _ in allows })
    }

    @Test func answersAreMatchedByNumberWhateverTheirOrder() throws {
        let folder = try SocketFolder(), place = folder.place()
        let held = Inbox<Int>()
        let server = app(place) { connection, message in
            switch message {
            case .hello: connection.send(AppMessage.welcome(version: 1, app: Self.build).line)
            case .request(let id, "status", _, _): held.put(id)                                 // answered after the next one
            case .request(let id, _, let args, let wait):
                connection.send(AppMessage.answer(id: 999, .success("nobody asked")).line)
                connection.send(AppMessage.answer(id: id, .success(["args": .object(args), "wait": .int(wait)])).line)
                if let first = held.next() { connection.send(AppMessage.answer(id: first, .failure(BridgeError("no"))).line) }
            case nil: Issue.record("unreadable")
            }
        }
        try server.start()
        defer { server.stop() }
        let client = client([folder.place("absent"), place])
        let first = Inbox<Result<JSONValue, BridgeClient.Failure>>()
        Thread.detachNewThread { first.put(client.request(.status, client: Self.info)) }
        while held.count == 0 { usleep(1000) }
        #expect(client.request(.layoutGet, ["app": "any"], waitMs: 99_000, client: Self.info) == .success(["args": ["app": "any"], "wait": 25_000]))
        #expect(first.next() == .failure(.refused(BridgeError("no"))))
        #expect(client.app == Self.build)
    }

    @Test func everyWayToFailIsItsOwnReason() throws {
        let folder = try SocketFolder()
        #expect(client([folder.place("absent")]).request(.status, client: Self.info) == .failure(.unreachable))
        #expect(client([]).request(.status, client: Self.info) == .failure(.unreachable))

        let refusing = folder.place("a")
        let first = app(refusing, accept: false) { _, _ in Issue.record("nothing of a refused helper is read") }
        try first.start()
        defer { first.stop() }
        #expect(client([refusing]).request(.status, client: Self.info) == .failure(.notTrusted))
        #expect(client([refusing], stale: true).request(.status, client: Self.info) == .failure(.restartClient))

        let version = folder.place("b")
        let second = app(version) { connection, _ in connection.finish(AppMessage.refused(.bridgeVersion, app: Self.build).line) }
        try second.start()
        defer { second.stop() }
        #expect(client([version]).request(.status, client: Self.info) == .failure(.restartClient))

        // The process that holds the socket is not the app: it gets no byte.
        let squatted = folder.place("c"), got = Inbox<Int>()
        let third = app(squatted) { _, _ in got.put(1) }
        try third.start()
        defer { third.stop() }
        #expect(client([squatted], allows: false).request(.status, client: Self.info) == .failure(.notTrusted))
        #expect(got.count == 0)

        // Nonsense instead of a welcome.
        let nonsense = folder.place("d")
        let fourth = app(nonsense) { connection, _ in connection.send(Data("what?".utf8)) }
        try fourth.start()
        defer { fourth.stop() }
        #expect(client([nonsense]).request(.status, client: Self.info) == .failure(.unreachable))
    }

    @Test func aLostConnectionFailsWhatWaitsAndTheNextCallConnectsAgain() throws {
        let folder = try SocketFolder(), place = folder.place(), calls = Inbox<Int>()
        let server = app(place) { connection, message in
            switch message {
            case .hello: connection.send(AppMessage.welcome(version: 1, app: Self.build).line)
            case .request(let id, _, _, _):
                calls.put(id)
                if calls.count == 1 { connection.close() } else { connection.send(AppMessage.answer(id: id, .success(true)).line) }
            case nil: break
            }
        }
        try server.start()
        let client = client([place])
        #expect(client.request(.status, client: Self.info) == .failure(.unreachable))
        #expect(client.request(.status, client: Self.info) == .success(true))
        server.stop()
        while client.request(.status, client: Self.info) != .failure(.unreachable) {}
        try server.start()
        #expect(client.request(.status, client: Self.info) == .success(true))
        server.stop()
    }

    /// The app says it leaves: the request was not run, and is asked over a new connection. One that may have run is not.
    @Test func onlyARequestTheAppDidNotRunIsAskedAgain() throws {
        let folder = try SocketFolder(), place = folder.place(), calls = Inbox<Int>()
        let server = app(place) { connection, message in
            switch message {
            case .hello: connection.send(AppMessage.welcome(version: 1, app: Self.build).line)
            case .request(let id, _, _, _):
                calls.put(id)
                switch calls.count {
                case 2: connection.finish(AppMessage.leaving.line)
                case 4: connection.close()
                default: connection.send(AppMessage.answer(id: id, .success(.int(calls.count))).line)
                }
            case nil: break
            }
        }
        try server.start()
        defer { server.stop() }
        let client = client([place])
        #expect(client.request(.status, client: Self.info) == .success(1))
        #expect(client.request(.status, client: Self.info) == .success(3), "asked again")
        #expect(client.request(.status, client: Self.info) == .failure(.unreachable), "it may have run")
        #expect(calls.count == 4)
        #expect(AppMessage(line: AppMessage.leaving.line) == .leaving)
    }

    @Test func aRequestOverTheLineLimitIsNotSent() throws {
        let folder = try SocketFolder(), place = folder.place()
        let server = app(place) { connection, message in
            if case .hello = message { connection.send(AppMessage.welcome(version: 1, app: Self.build).line) } else { Issue.record("sent") }
        }
        try server.start()
        defer { server.stop() }
        let big = JSONValue.string(String(repeating: "x", count: BridgeLimits.maxLine))
        #expect(client([place]).request(.recipeCheck, ["recipe": big], client: Self.info) == .failure(.refused(BridgeError("tooBig"))))
    }
}
