import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalKit

/// A short folder for a socket, removed at the end (a Unix socket's path has at most 103 bytes).
final class BridgeFolder {
    let url = URL(fileURLWithPath: "/private/tmp/ok-\(UUID().uuidString.prefix(8))", isDirectory: true)
    var place: SocketPlace { SocketPlace(folder: url, name: "app.sock") }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// The app's answers, as a test sets them.
struct FakeServices: MCPHostServices {
    var reply: @Sendable (MCPCall) async -> Result<JSONValue, BridgeError> = { .success(["op": .string($0.op.rawValue)]) }
    func answer(_ call: MCPCall) async -> Result<JSONValue, BridgeError> { await reply(call) }
}

/// A lock around a value tests change from other threads.
final class Shared<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
    func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}

/// Runs a blocking wait on a thread of its own. The app's answers run as Swift tasks, so a test that blocked one of the few
/// threads those share would wait for something it keeps from running (seen under load).
func offThePool<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { done in Thread.detachNewThread { done.resume(returning: body()) } }
}

/// A helper's end of the socket, raw: lines as a test writes them. Used by one test, one call at a time.
final class RawHelper: @unchecked Sendable {
    private let descriptor: Int32
    private var buffer = Data()
    init(_ place: SocketPlace) throws {
        descriptor = try place.connect()
        _ = fcntl(descriptor, F_SETFL, 0)
        var limit = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
    deinit { close(descriptor) }
    func send(_ text: String) { _ = Data((text + "\n").utf8).withUnsafeBytes { write(descriptor, $0.baseAddress!, $0.count) } }
    func send(_ message: HelperMessage) { send(String(decoding: message.line, as: UTF8.self)) }
    func receive() async -> AppMessage? { await offThePool { self.next() } }
    private func next() -> AppMessage? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[(end + 1)...])
                return AppMessage(line: line)
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[..<count])
        }
    }
    func hello(_ versions: [Int] = [1], name: String = "claude-code") {
        send(.hello(versions: versions, helper: .init(version: "1", build: "1"), client: .init(name: name, version: "2")))
    }
    /// The error's code; nil for a good answer, "nothing" when none came.
    func error() async -> String? {
        switch await receive() {
        case .answer(_, .failure(let error)): error.code
        case .answer: nil
        default: "nothing"
        }
    }
}

/// The app's side of the bridge over a real socket (docs/history/DESIGN-mcp.md 1.2 and 1.3), with fake services.
@Suite struct BridgeServerTests {
    static let build = BridgeBuild(version: "0.7.0", build: "60")

    static func server(_ folder: BridgeFolder, _ services: FakeServices = FakeServices(), clock: Shared<Double> = Shared(0), allows: Bool = true,
                       called: Shared<[String]> = Shared([])) -> BridgeServer {
        BridgeServer(place: folder.place, build: build, services: services, clock: { clock.value },
                     called: { op, client in called.change { $0.append(op.tool + " " + client.name) } }, allows: { _ in allows })
    }

    @Test func aHelperSaysHelloAndEveryBuiltOperationIsAnswered() async throws {
        let folder = BridgeFolder(), called = Shared<[String]>([])
        let server = Self.server(folder, called: called)
        try server.start()
        defer { server.stop() }
        let helper = try RawHelper(folder.place)
        helper.hello()
        #expect(await helper.receive() == .welcome(version: 1, app: Self.build))
        for (index, op) in BridgeOp.allCases.enumerated() {
            helper.send(.request(id: index + 1, op: op.rawValue, args: [:], waitMs: 0))
            #expect(await helper.receive() == .answer(id: index + 1, op.isBuilt ? .success(["op": .string(op.rawValue)]) : .failure(BridgeError("notYetAvailable"))))
        }
        helper.send(.request(id: 99, op: "install", args: [:], waitMs: 0))
        #expect(await helper.receive() == .answer(id: 99, .failure(BridgeError("unknownOperation"))))
        #expect(called.value == BridgeOp.allCases.map { $0.tool + " claude-code" }, "each known call once, with the name the client gives itself")
    }

    @Test func anUntrustedPeerIsToldSoAndNothingItSendsIsAnswered() async throws {
        let folder = BridgeFolder(), called = Shared<[String]>([])
        let server = Self.server(folder, allows: false, called: called)
        try server.start()
        defer { server.stop() }
        let helper = try RawHelper(folder.place)
        helper.hello()
        helper.send(.request(id: 1, op: "status", args: [:], waitMs: 0))
        #expect(await helper.receive() == .refused(.notTrusted, app: Self.build))
        #expect(await helper.receive() == nil)
        #expect(called.value.isEmpty)
    }

    @Test func wrongTurnsCloseTheConnection() async throws {
        let folder = BridgeFolder()
        let server = Self.server(folder)
        try server.start()
        defer { server.stop() }
        let early = try RawHelper(folder.place)
        early.send(.request(id: 1, op: "status", args: [:], waitMs: 0))
        #expect(await early.receive() == nil, "a request before the hello")
        let twice = try RawHelper(folder.place)
        twice.hello(); twice.hello()
        _ = await twice.receive()
        #expect(await twice.receive() == nil)
        let mcp = try RawHelper(folder.place)
        mcp.send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        #expect(await mcp.receive() == nil, "the app never speaks MCP")
        let newer = try RawHelper(folder.place)
        newer.hello([7, 8])
        #expect(await newer.receive() == .refused(.bridgeVersion, app: Self.build))
        #expect(await newer.receive() == nil)
        let both = try RawHelper(folder.place)
        both.hello([1, 2])
        #expect(await both.receive() == .welcome(version: 1, app: Self.build))
    }

    @Test func eachOperationHasItsLimitPerConnection() async throws {
        let folder = BridgeFolder(), clock = Shared(0.0)
        let server = Self.server(folder, clock: clock)
        try server.start()
        defer { server.stop() }
        let helper = try RawHelper(folder.place)
        helper.hello(); _ = await helper.receive()
        var id = 0
        func ask(_ op: BridgeOp) async -> String? { id += 1; helper.send(.request(id: id, op: op.rawValue, args: [:], waitMs: 0)); return await helper.error() }
        #expect(await ask(.devicesList) == nil)
        #expect(await ask(.devicesList) == nil)
        #expect(await ask(.devicesList) == "rateLimited")
        #expect(await ask(.previewRender) == nil)
        #expect(await ask(.previewRender) == "rateLimited")
        for second in 1...59 { clock.value = Double(second); #expect(await ask(.previewRender) == nil) }
        clock.value = 60
        #expect(await ask(.previewRender) == "rateLimited", "60 pictures in ten minutes")
        clock.value = 600.5
        #expect(await ask(.previewRender) == nil)
    }

    /// Answers held back: at most eight, and none survives the connection.
    @Test func atMostEightRequestsWaitAndTheyEndWithTheConnection() async throws {
        let folder = BridgeFolder(), clock = Shared(0.0), cancelled = Shared(0), started = Shared(0)
        let services = FakeServices { call in
            guard call.op == .proposalStatus else { return .success(true) }
            started.change { $0 += 1 }
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { cancelled.change { $0 += 1 } }
            return .success(call.op == .proposalStatus ? ["wait": .int(call.waitMs)] : true)
        }
        let server = Self.server(folder, services, clock: clock)
        try server.start()
        var helper: RawHelper? = try RawHelper(folder.place)
        helper!.hello(); _ = await helper!.receive()
        for id in 1...9 { helper!.send(.request(id: id, op: "proposal.status", args: [:], waitMs: 25_000)) }
        #expect(await helper!.receive() == .answer(id: 9, .failure(BridgeError("tooManyRequests"))))
        while started.value < 8 { try await Task.sleep(nanoseconds: 2_000_000) }
        helper = nil
        while cancelled.value < 8 { try await Task.sleep(nanoseconds: 2_000_000) }
        server.stop()
    }

    /// Review L6: helpers that are open but idle do not keep a fifth one out; one that waits for an answer stays.
    @Test func anIdleHelperIsLetGoAndABusyOneIsNot() async throws {
        let folder = BridgeFolder(), timers = Shared<[(Double, @Sendable () -> Void)]>([]), release = Shared(false), started = Shared(false)
        let server = BridgeServer(place: folder.place, build: Self.build, services: FakeServices { call in
            guard call.op == .proposalStatus else { return .success(true) }
            started.value = true
            while !release.value { try? await Task.sleep(nanoseconds: 2_000_000) }
            return .success(true)
        }, clock: { 0 }, delay: { seconds, queue, body in timers.change { $0.append((seconds, { queue.async(execute: body) })) } }, allows: { _ in true })
        try server.start()
        defer { server.stop() }
        func passIdleTime() { let all = timers.value; timers.value = []; for (seconds, body) in all where seconds == BridgeServer.idle { body() } }
        var idle: [RawHelper] = []
        for _ in 0..<3 { let helper = try RawHelper(folder.place); helper.hello(); #expect(await helper.receive() != nil); idle.append(helper) }
        let busy = try RawHelper(folder.place)
        busy.hello(); _ = await busy.receive()
        busy.send(.request(id: 1, op: "proposal.status", args: [:], waitMs: 25_000))
        while !started.value { try await Task.sleep(nanoseconds: 2_000_000) }
        let fifth = try RawHelper(folder.place)
        #expect(await fifth.receive() == .refused(.busy, app: Self.build))
        passIdleTime()
        for helper in idle {
            #expect(await helper.receive() == .leaving, "let go, and told so")
            #expect(await helper.receive() == nil)
        }
        let again = try RawHelper(folder.place)
        again.hello()
        #expect(await again.receive() == .welcome(version: 1, app: Self.build))
        release.value = true
        #expect(await busy.receive() == .answer(id: 1, .success(true)), "the busy one was kept")
    }

    /// Review N5: requests that cross with the idle close, which here comes all the time. However they meet: none runs twice,
    /// and what ran is answered (an idle time that always ends at once may use up the tries: then nothing ran).
    @Test func aRequestThatMeetsTheIdleCloseNeverRunsTwice() async throws {
        let folder = BridgeFolder(), timers = Shared<[@Sendable () -> Void]>([]), runs = Shared<[Int: Int]>([:]), done = Shared(false)
        let server = BridgeServer(place: folder.place, build: Self.build, services: FakeServices { call in
            let number = call.args["n"]?.intValue ?? -1
            runs.change { $0[number, default: 0] += 1 }
            return .success(.int(number))
        }, clock: { .random(in: 0...1e9) }, delay: { seconds, queue, body in
            if seconds == BridgeServer.idle { timers.change { $0.append({ queue.async(execute: body) }) } }
        }, allows: { _ in true })
        try server.start()
        defer { server.stop() }
        let client = BridgeClient(places: [folder.place], helper: Self.build, patience: 60, allows: { _ in true })
        // Idle times end all the while, on a thread of their own.
        Thread.detachNewThread { while !done.value { let all = timers.value; timers.value = []; all.forEach { $0() } } }
        let answers = await offThePool { (0..<600).map { client.request(.status, ["n": .int($0)], client: .init(name: "t", version: "1")) } }
        done.value = true
        for (number, answer) in answers.enumerated() {
            if answer == .success(.int(number)) { #expect(runs.value[number] == 1, "\(number)") }
            else { #expect(answer == .failure(.unreachable) && runs.value[number] == nil, "\(number): \(answer), run \(runs.value[number] ?? 0) times") }
        }
        #expect(answers.contains { (try? $0.get()) != nil })
    }

    /// The moment between the two: the app has decided to leave and has not said so yet. A request that comes then is not run.
    @Test func nothingIsRunOnceTheAppDecidedToLeave() async throws {
        let folder = BridgeFolder(), timers = Shared<[@Sendable () -> Void]>([]), runs = Shared(0), decided = Shared(false)
        let go = DispatchSemaphore(value: 0)
        let server = BridgeServer(place: folder.place, build: Self.build, services: FakeServices { _ in runs.change { $0 += 1 }; return .success(true) },
                                  delay: { seconds, queue, body in if seconds == BridgeServer.idle { timers.change { $0.append({ queue.async(execute: body) }) } } },
                                  log: { if $0.contains("idle") { decided.value = true; go.wait() } }, allows: { _ in true })
        try server.start()
        defer { server.stop() }
        let helper = try RawHelper(folder.place)
        helper.hello()
        #expect(await helper.receive() != nil)
        while timers.value.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        timers.value.forEach { $0() }
        while !decided.value { try await Task.sleep(nanoseconds: 1_000_000) }
        helper.send(.request(id: 1, op: "status", args: [:], waitMs: 0))
        helper.send(.request(id: 2, op: "no such thing", args: [:], waitMs: 0))     // answered at once: the first was read before it
        #expect(await helper.receive() == .answer(id: 2, .failure(BridgeError("unknownOperation"))))
        go.signal()
        #expect(await helper.receive() == .leaving)
        #expect(await helper.receive() == nil)
        #expect(runs.value == 0)
    }

    /// Review N4: a request knows when the server was stopped under it.
    @Test func aRequestOfAStoppedServerIsNotServedAnyMore() async throws {
        let folder = BridgeFolder(), calls = Shared<[MCPCall]>([])
        let server = Self.server(folder, FakeServices { call in calls.change { $0.append(call) }; return .success(true) })
        for _ in 0..<2 {
            try server.start()
            let helper = try RawHelper(folder.place)
            helper.hello(); _ = await helper.receive()
            helper.send(.request(id: 1, op: "status", args: [:], waitMs: 0))
            _ = await helper.receive()
            #expect(calls.value.last?.isServed() == true)
            server.stop()
            #expect(calls.value.last?.isServed() == false)
        }
        try server.start()
        #expect(calls.value.allSatisfy { !$0.isServed() }, "also when it runs again")
        server.stop()
    }

    @Test func aSecondCopyOfTheAppDoesNotServe() async throws {
        let folder = BridgeFolder()
        let first = Self.server(folder), second = Self.server(folder)
        try first.start()
        #expect(throws: BridgeServer.StartProblem.servedElsewhere) { try second.start() }
        first.stop()
        try second.start()
        #expect(second.isRunning && !first.isRunning)
        second.stop()
        #expect(!FileManager.default.fileExists(atPath: folder.place.path))
        #expect(throws: BridgeServer.StartProblem.failed(.pathTooLong)) {
            try BridgeServer(place: nil, build: Self.build, services: FakeServices(), allows: { _ in true }).start()
        }
    }

    @Test func anAnswerOverTheLineLimitIsAnErrorInstead() async throws {
        let folder = BridgeFolder()
        let server = Self.server(folder, FakeServices { _ in .success(.string(String(repeating: "x", count: BridgeLimits.maxLine))) })
        try server.start()
        defer { server.stop() }
        let helper = try RawHelper(folder.place)
        helper.hello(); _ = await helper.receive()
        helper.send(.request(id: 1, op: "status", args: [:], waitMs: 0))
        #expect(await helper.receive() == .answer(id: 1, .failure(BridgeError("tooBig"))))
    }
}
