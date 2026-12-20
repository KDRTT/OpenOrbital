import Testing
import Foundation
import Darwin
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit
@testable import OpenOrbitalSettingsUI

/// A bridge client made of a plain BSD socket, so a test controls exactly what it sends and whether it reads.
final class LoopbackClient {
    let fd: Int32

    /// Connects to 127.0.0.1:`port`. `receiveBuffer`: a small kernel buffer, for a client that never reads.
    init(port: UInt16, receiveBuffer: Int32? = nil) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        if var size = receiveBuffer { setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size)) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = port.bigEndian
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        // No close here: a class whose init throws after all its properties are set still runs deinit, which closes the
        // socket. Closing it twice could close a descriptor another test opened meanwhile (it broke the MCP tests' pipes
        // on Swift 6.3, 2026-12-19).
        guard result == 0 else { throw POSIXError(.ECONNREFUSED) }
    }

    deinit { Darwin.close(fd) }

    /// This end's port.
    var localPort: UInt16 {
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        return UInt16(bigEndian: address.sin_port)
    }

    func send(_ text: String) { send(Data(text.utf8)) }
    func send(_ data: Data) { _ = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, data.count, 0) } }

    /// What arrived so far, without waiting; `closed` once the server closed the connection.
    var received = Data()
    private(set) var closed = false
    func poll() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(fd, &chunk, chunk.count, MSG_DONTWAIT)
            if count > 0 { received.append(contentsOf: chunk[0..<count]); continue }
            if count == 0 || (errno != EAGAIN && errno != EWOULDBLOCK) { closed = true }
            return
        }
    }
    var lines: [String] { String(decoding: received, as: UTF8.self).split(separator: "\n").map(String.init) }
}

/// Ports seen by a fake lookup, which runs off the main thread.
final class Ports: @unchecked Sendable {
    private let lock = NSLock()
    private var ports: Set<UInt16> = []
    func insert(_ port: UInt16) { lock.lock(); ports.insert(port); lock.unlock() }
    func contains(_ port: UInt16) -> Bool { lock.lock(); defer { lock.unlock() }; return ports.contains(port) }
}

/// Holds fake lookups until the test opens it, so no test depends on how long a lookup takes. Lookups run off the main
/// thread and block there; `open` lets them through, now and later.
final class Gate: @unchecked Sendable {
    private let condition = NSCondition()
    private var isOpen = false
    private var waiting = 0
    func pass() {
        condition.lock(); waiting += 1
        while !isOpen { condition.wait() }
        waiting -= 1; condition.unlock()
    }
    func open() { condition.lock(); isOpen = true; condition.broadcast(); condition.unlock() }
    /// Lookups blocked at the gate now.
    var blocked: Int { condition.lock(); defer { condition.unlock() }; return waiting }
}

/// Task A6: the listener on 127.0.0.1 accepts only bridge clients of the same user, closes everything else, limits
/// connections, and drops a client that doesn't read. Every test runs on a free loopback port, never 8765.
@MainActor
@Suite(.serialized)
struct NavBridgeServerTests {
    static let solidCraftHello = #"{"app":"solidcraft","t":"hello","version":"0.20.0"}"# + "\n"   // as serde_json writes it
    /// What SolidCraft gets back: the hello as ever, and since 2026-12-16 the question for its state (it ignores the field
    /// when it does not know it).
    static let helloToSolidCraft = #"{"t":"hello","server":"Open Orbital","device":"SpaceMouse Enterprise","state":1}"#

    /// A server on a free loopback port. Its hello timeout is far longer than any test, so a silent connection a test
    /// holds is never closed by a slow machine (the test of the timeout sets its own).
    func server(_ change: (inout NavBridgeLimits) -> Void = { _ in }) async throws -> NavBridgeServer {
        var limits = NavBridgeLimits()
        limits.helloTimeout = 600
        change(&limits)
        let server = NavBridgeServer(port: 0, limits: limits)
        server.start()
        try await until { (server.listeningPort ?? 0) != 0 && server.isListening }
        let port = try #require(server.listeningPort)
        try #require(port != 0 && port != NavBridgeServer.defaultPort)
        return server
    }

    struct TimedOut: Error, CustomStringConvertible {
        let line: Int
        var description: String { "waited in vain (the condition at line \(line) never held)" }
    }

    /// Waits (letting the main queue run) until `condition` holds. The limit is only there so a broken server fails
    /// instead of hanging: it is far beyond what any step takes, also on a busy machine. Reaching it fails the test
    /// loudly, at the line that waited.
    func until(_ seconds: Double = 30, line: Int = #line, _ condition: () -> Bool) async throws {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < end else { throw TimedOut(line: line) }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// A free loopback port below macOS's ephemeral range (49152–65535): the sockets other tests open (`port: 0`, and
    /// every client's own end) are given ports from that range only, so none of them can take this one while it is free
    /// between two servers.
    static func quietPort() throws -> UInt16 {
        for _ in 0..<200 {
            let port = UInt16.random(in: 20000...39999)
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            defer { Darwin.close(fd) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = port.bigEndian
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            if bound == 0 { return port }
        }
        throw POSIXError(.EADDRINUSE)
    }

    /// The added devices' bridge stops when own mode starts its own: the port is free only once the cancel is done.
    @Test func aBridgeWaitsForAPortThatIsJustLetGo() async throws {
        let port = try Self.quietPort()
        var limits = NavBridgeLimits()
        limits.helloTimeout = 600
        let first = NavBridgeServer(port: port, limits: limits)
        first.start()
        defer { first.stop() }
        try await until { first.isListening }
        let second = NavBridgeServer(port: port)
        second.maxRetries = .max
        var failed = false
        second.log = { if $0.contains("in use") { failed = true } }
        second.start()
        defer { second.stop() }
        try await until { failed }
        #expect(failed && !second.isListening)
        first.stop()
        try await until { second.isListening }
        #expect(second.isListening && second.listeningPort == port)
    }

    @Test func solidCraftsHelloMakesAClientAndTheWireIsUnchanged() async throws {
        let server = try await server()
        defer { server.stop() }
        let client = try LoopbackClient(port: server.listeningPort!)
        try await until { server.connectionCount == 1 }
        server.send([#"{"t":"zoom","d":1.0000}"#])            // not a client yet: nothing goes out (the first line
        #expect(!server.hasClient)                              // it gets below is the server's hello)
        client.send(Self.solidCraftHello)
        try await until { server.hasClient }
        #expect(server.hasClient && server.clientCount == 1)
        server.send([#"{"t":"mode","mode":"pan","on":true}"#, #"{"t":"axis","x":1.000,"y":2.000}"#])
        try await until { client.poll(); return client.lines.count >= 3 }
        #expect(client.lines == [Self.helloToSolidCraft, #"{"t":"mode","mode":"pan","on":true}"#, #"{"t":"axis","x":1.000,"y":2.000}"#])
        // SolidCraft sends nothing more; a later JSON line is read and dropped, as before.
        client.send(#"{"t":"ping"}"# + "\n")
        // The robot-arm demo's hello counts as well; and the hello may arrive in pieces. Once the demo is a client, the
        // server has long read the ping: the first client must still be one.
        let demo = try LoopbackClient(port: server.listeningPort!)
        demo.send(#"{"t":"hel"#)
        try await until { server.connectionCount == 2 }
        demo.send(#"lo","client":"Robot Arm demo"}"# + "\r\n")
        try await until { server.clientCount == 2 }
        client.poll()
        #expect(server.clientCount == 2 && !client.closed)
        // Stage F, F1: what each client calls itself, for the log and the Cap tab. SolidCraft alone needs no mention.
        #expect(server.clientNames == ["solidcraft", "Robot Arm demo"])
        #expect(NavBridgeServer.claim(of: server.clientNames) == "Robot Arm demo")
        #expect(NavBridgeServer.claim(of: ["solidcraft"]) == nil && NavBridgeServer.claim(of: []) == nil)
        // A client without a name never passes for SolidCraft, in the Cap tab or in the log.
        #expect(NavBridgeServer.claim(of: [nil]) == "" && NavBridgeServer.claim(of: ["solidcraft", nil]) == "" && NavBridgeServer.claim(of: [nil, "Evil"]) == "Evil")
        var log: [String] = []
        server.log = { log.append($0) }
        server.now = { 1e9 }                                                      // past the log's one line a second
        let silent = try LoopbackClient(port: server.listeningPort!)
        silent.send(#"{"t":"hello"}"# + "\n")
        try await until { server.clientCount == 3 }
        #expect(server.clientNames.last == .some(nil) && log.contains { $0.contains("gives no name") }, "\(log)")
        #expect(SettingsStore.bridgeConnected(claim: nil) == "Connected")
        #expect(SettingsStore.bridgeConnected(claim: "") == "Connected: a program that gives no name")
        #expect(SettingsStore.bridgeConnected(claim: "Evil") == "Connected: a program that calls itself “Evil”")
    }

    @Test func whatIsNotABridgeClientIsClosed() async throws {
        let server = try await server()
        defer { server.stop() }
        let port = server.listeningPort!
        let refused = [
            "GET / HTTP/1.1\r\nHost: 127.0.0.1:8765\r\nUpgrade: websocket\r\n\r\n",                  // a browser
            "POST /x HTTP/1.1\r\n",
            String(decoding: [0x00, 0xFF, 0x13, 0x37, 0x0A], as: UTF8.self),                         // binary noise
            #"{"t":"axis","x":1}"# + "\n",                                                           // no hello first
            "{not json}\n",
            "{" + String(repeating: "x", count: 5000),                                               // an over-long line
        ]
        for text in refused {
            let client = try LoopbackClient(port: port)
            client.send(text)
            try await until { client.poll(); return client.closed }
            #expect(client.closed, "\(text.prefix(20))")
            #expect(client.received.isEmpty, "\(text.prefix(20))")                                  // not even the hello
            try await until { server.connectionCount == 0 }
            #expect(server.connectionCount == 0 && !server.hasClient)
        }
    }

    @Test func aSilentConnectionIsClosedAfterTheHelloTimeout() async throws {
        let server = try await server { $0.helloTimeout = 0.2 }
        defer { server.stop() }
        let client = try LoopbackClient(port: server.listeningPort!)
        try await until { client.poll(); return client.closed }    // never said hello: closed by the timeout
        #expect(client.closed && client.received.isEmpty)
        try await until { server.connectionCount == 0 }
        #expect(server.connectionCount == 0 && !server.hasClient)
    }

    /// A6 review B3: when four are open, a newcomer takes the place of the oldest that has not said hello.
    @Test func aFullListenerClosesTheOldestSilentConnection() async throws {
        let server = try await server()
        defer { server.stop() }
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        solidCraft.send(Self.solidCraftHello)
        try await until { server.hasClient }
        var silent: [LoopbackClient] = []
        for _ in 0..<3 {
            silent.append(try LoopbackClient(port: server.listeningPort!))
            try await until { server.connectionCount == silent.count + 1 }
        }
        let newcomer = try LoopbackClient(port: server.listeningPort!)
        try await until { silent[0].poll(); return silent[0].closed }
        #expect(silent[0].closed)                                     // the oldest silent one
        newcomer.send(Self.solidCraftHello)
        try await until { server.clientCount == 2 }
        solidCraft.poll(); silent[1].poll()
        #expect(server.clientCount == 2 && server.connectionCount == 4 && !solidCraft.closed && !silent[1].closed)
    }

    /// … and if all four said hello, the oldest client.
    @Test func aFullListenerOfClientsClosesTheOldestClient() async throws {
        let server = try await server()
        defer { server.stop() }
        var clients: [LoopbackClient] = []
        for n in 1...4 {
            let client = try LoopbackClient(port: server.listeningPort!)
            client.send(Self.solidCraftHello)
            clients.append(client)
            try await until { server.clientCount == n }
        }
        let fifth = try LoopbackClient(port: server.listeningPort!)
        fifth.send(Self.solidCraftHello)
        try await until { clients[0].poll(); return clients[0].closed }
        try await until { server.clientCount == 4 }
        clients[1].poll()
        #expect(clients[0].closed && !clients[1].closed && server.clientCount == 4 && server.connectionCount == 4)
    }

    /// A6 review B4: the user lookup runs off the main thread, nothing is read before its answer, and at most
    /// `maxLookups` run or wait at once: the rest are closed.
    @Test func userLookupsRunAsideAndAreLimited() async throws {
        let server = try await server()
        let gate = Gate()
        defer { gate.open(); server.stop() }
        server.peerUID = { _, _ in gate.pass(); return getuid() }
        var clients: [LoopbackClient] = []
        for n in 1...2 {
            let client = try LoopbackClient(port: server.listeningPort!)
            client.send(Self.solidCraftHello)                       // sent at once, read only after the lookup
            clients.append(client)
            try await until { server.lookups == n && gate.blocked == n }
        }
        #expect(server.lookups == 2 && server.connectionCount == 2 && !server.hasClient)
        let third = try LoopbackClient(port: server.listeningPort!)  // two are waiting for their check: closed
        third.send(Self.solidCraftHello)
        try await until { third.poll(); return third.closed }
        #expect(third.closed && third.received.isEmpty && server.connectionCount == 2 && !server.hasClient)
        gate.open()
        try await until { server.clientCount == 2 && server.lookups == 0 }
        #expect(server.clientCount == 2 && server.lookups == 0)
    }

    /// Final check 1: a flood from another user can't push out SolidCraft, connected or still waiting for its lookup.
    @Test func anotherUsersFloodPushesNobodyOut() async throws {
        let server = try await server()
        defer { server.stop() }
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        solidCraft.send(Self.solidCraftHello)
        try await until { server.hasClient }
        var silent: [LoopbackClient] = []
        for n in 2...4 { silent.append(try LoopbackClient(port: server.listeningPort!)); try await until { server.checkedCount == n } }
        let other = getuid() + 1
        server.peerUID = { _, _ in other }
        var flood: [LoopbackClient] = []
        for _ in 0..<12 { flood.append(try LoopbackClient(port: server.listeningPort!)) }
        try await until { flood.forEach { $0.poll() }; return flood.allSatisfy(\.closed) }
        solidCraft.poll(); silent.forEach { $0.poll() }
        #expect(flood.allSatisfy(\.closed) && !solidCraft.closed && !silent.contains(where: \.closed))
        #expect(server.clientCount == 1 && server.checkedCount == 4)
    }

    @Test func anotherUsersFloodCantPushOutAConnectionStillBeingChecked() async throws {
        let server = try await server()
        let gate = Gate(), mine = Ports()
        defer { gate.open(); server.stop() }
        let own = getuid()
        // SolidCraft's check waits at the gate; the flood's checks answer "another user" at once.
        server.peerUID = { port, _ in
            guard mine.contains(port) else { return own + 1 }
            gate.pass(); return own
        }
        let solidCraft = try LoopbackClient(port: server.listeningPort!)
        mine.insert(solidCraft.localPort)
        solidCraft.send(Self.solidCraftHello)
        try await until { gate.blocked == 1 }
        var flood: [LoopbackClient] = []
        for _ in 0..<12 { flood.append(try LoopbackClient(port: server.listeningPort!)) }
        try await until { flood.forEach { $0.poll() }; return flood.allSatisfy(\.closed) }
        solidCraft.poll()
        #expect(flood.allSatisfy(\.closed) && !solidCraft.closed && server.connectionCount == 1 && !server.hasClient)
        gate.open()                                                // SolidCraft's check answers after the flood
        try await until { server.hasClient }
        solidCraft.poll()
        #expect(server.clientCount == 1 && server.connectionCount == 1 && !solidCraft.closed)
    }

    /// Final check 2: answers that come late and out of order reach only the connection they were asked for. Each
    /// connection's check waits at its own gate; the test opens them in the opposite order.
    @Test func lateAnswersReachOnlyTheirOwnConnection() async throws {
        let server = try await server()
        let firstGate = Gate(), secondGate = Gate(), firstPorts = Ports()
        defer { firstGate.open(); secondGate.open(); server.stop() }
        let own = getuid()
        server.peerUID = { port, _ in
            if firstPorts.contains(port) { firstGate.pass() } else { secondGate.pass() }
            return own
        }
        var first: LoopbackClient? = try LoopbackClient(port: server.listeningPort!)
        firstPorts.insert(first!.localPort)
        try await until { firstGate.blocked == 1 }
        first = nil                                                // closed while its check runs
        let second = try LoopbackClient(port: server.listeningPort!)
        second.send(Self.solidCraftHello)
        try await until { secondGate.blocked == 1 }
        #expect(!server.hasClient)                                 // no answer yet: nothing read
        secondGate.open()                                          // the second answers first
        try await until { server.hasClient }
        #expect(server.clientCount == 1)
        firstGate.open()                                           // the first's answer comes late
        try await until { server.lookups == 0 && server.connectionCount == 1 }
        #expect(server.clientCount == 1 && server.connectionCount == 1 && server.lookups == 0)
        server.send([#"{"t":"view","name":"top"}"#])
        try await until { second.poll(); return second.lines.count >= 2 }
        server.send([#"{"t":"view","name":"fit"}"#])               // a marker: everything before it has arrived
        try await until { second.poll(); return second.lines.count >= 3 }
        #expect(second.lines == [Self.helloToSolidCraft, #"{"t":"view","name":"top"}"#, #"{"t":"view","name":"fit"}"#])
    }

    /// Final check 3: a hello flood by a program of the same user writes at most a few log lines and `onChange` calls a
    /// second, and the last state is always delivered.
    ///
    /// The server's clock and its "later" are the test's: the flood happens within one instant of that clock, so the
    /// counts do not depend on how busy the machine is.
    @Test func aHelloFloodIsThrottled() async throws {
        let server = try await server()
        defer { server.stop() }
        var clock: TimeInterval = 1000, scheduled: [@MainActor () -> Void] = []
        server.now = { clock }
        server.later = { _, work in scheduled.append(work) }
        var lines = 0, states: [Bool] = []
        server.log = { _ in lines += 1 }
        server.onChange = { states.append(server.hasClient) }
        var clients: [LoopbackClient] = []
        for _ in 0..<40 {
            let client = try LoopbackClient(port: server.listeningPort!)
            client.send(Self.solidCraftHello)
            clients.append(client)
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        try await until { server.hasClient && server.lookups == 0 }
        // One instant: one log line of each kind at most, the first change at once and every other one in one delivery.
        #expect(lines <= 2, "\(lines) lines")
        #expect(states == [true] && scheduled.count == 1)
        clock += 0.25
        scheduled.removeFirst()()
        #expect(states == [true, true] && scheduled.isEmpty)
        clients.removeAll()                                         // all close
        try await until { !server.hasClient }
        try await until { scheduled.count == 1 }                    // the clients going: one delivery, still to come
        #expect(states.count == 2 && lines <= 3)
        clock += 0.25
        scheduled.removeFirst()()
        #expect(states.last == false && scheduled.isEmpty)          // the last state arrives
    }

    @Test func theTableIsReadAgainWhenItGrew() {
        var reads = 0
        let grows: (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int>) -> Int32 = { buffer, size in
            guard buffer != nil else { size.pointee = 1000; return 0 }
            reads += 1
            if size.pointee < 7000 { errno = ENOMEM; return -1 }      // grew past the first room (5,346 bytes)
            size.pointee = 2500; return 0
        }
        #expect(LoopbackPeer.table(read: grows)?.size == 2500 && reads == 2)
        reads = 0
        let full: (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int>) -> Int32 = { buffer, size in
            guard buffer != nil else { size.pointee = 1000; return 0 }
            reads += 1; errno = ENOMEM; return -1
        }
        #expect(LoopbackPeer.table(read: full) == nil && reads == 2)
        let denied: (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int>) -> Int32 = { buffer, size in
            guard buffer != nil else { size.pointee = 1000; return 0 }
            errno = EPERM; return -1
        }
        #expect(LoopbackPeer.table(read: denied) == nil)
    }

    @Test func onlyTheSameUser() async throws {
        let server = try await server()
        defer { server.stop() }
        // The real lookup finds this process's own socket, as this user.
        let mine = try LoopbackClient(port: server.listeningPort!)
        #expect(LoopbackPeer.uid(clientPort: mine.localPort, serverPort: server.listeningPort!) == getuid())
        #expect(LoopbackPeer.uid(clientPort: mine.localPort, serverPort: 1) == nil)          // no such connection
        mine.send(Self.solidCraftHello)
        try await until { server.hasClient }
        #expect(server.hasClient)
        // Another user, and a user that can't be found: closed before anything is read or sent.
        for uid: uid_t? in [getuid() + 1, nil] {
            server.peerUID = { _, _ in uid }
            let other = try LoopbackClient(port: server.listeningPort!)
            other.send(Self.solidCraftHello)
            try await until { other.poll(); return other.closed }
            #expect(other.closed && other.received.isEmpty)
            #expect(server.clientCount == 1)
        }
    }

    /// A line every millisecond, about 4 kB each (forty times the cap's real rate), until `stop` or 8 MB.
    func flood(_ server: NavBridgeServer, while going: () -> Bool) async throws -> Int {
        let line = #"{"t":"axis","x":"# + String(repeating: "1", count: 4000) + "}"
        var sent = 0
        while going(), sent < 8 * 1024 * 1024 {
            server.send([line]); sent += line.utf8.count + 1
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        return sent
    }

    @Test func aClientThatNeverReadsIsDroppedAndOneThatReadsIsNot() async throws {
        let server = try await server()
        defer { server.stop() }
        let slow = try LoopbackClient(port: server.listeningPort!, receiveBuffer: 4096)
        slow.send(Self.solidCraftHello)
        try await until { server.hasClient }
        let sent = try await flood(server) { server.hasClient }
        #expect(!server.hasClient && server.connectionCount == 0)
        #expect(sent < 8 * 1024 * 1024)                             // dropped long before: what it held stayed bounded
        // A client that reads is never dropped, however much goes to it: 2 MB in rounds of 32 kB, each sent once the client
        // has what went before and the server counts none of it as waiting (so nothing depends on how fast this machine
        // hands the bytes over).
        let reader = try LoopbackClient(port: server.listeningPort!)
        reader.send(Self.solidCraftHello)
        try await until { server.hasClient }
        try await until { reader.poll(); return reader.lines.count >= 1 }        // the server's hello
        let line = #"{"t":"axis","x":"# + String(repeating: "1", count: 4000) + "}"
        var total = reader.received.count, expected = total
        reader.received.removeAll()
        while total < 2 * 1024 * 1024 {
            for _ in 0..<8 { server.send([line]); expected += line.utf8.count + 1 }   // 32 kB, half of what may wait
            try await until { reader.poll(); total += reader.received.count; reader.received.removeAll(); return total >= expected }
            try await until { server.unsentBytes == 0 }          // the network stack said it took them, too
            #expect(server.hasClient)
        }
        #expect(server.hasClient && total >= 2 * 1024 * 1024)
    }

    /// The design asked whether another program can listen on the port while Open Orbital serves (the listener allows
    /// local endpoint reuse): it can't, on 127.0.0.1 or on every address, with or without SO_REUSEADDR and SO_REUSEPORT.
    @Test func noSecondListenerWhileServing() async throws {
        let server = try await server()
        defer { server.stop() }
        for any in [false, true] {
            for (reuseAddress, reusePort) in [(false, false), (true, false), (false, true), (true, true)] {
                let fd = socket(AF_INET, SOCK_STREAM, 0)
                defer { Darwin.close(fd) }
                var one: Int32 = 1
                if reuseAddress { setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size)) }
                if reusePort { setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size)) }
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_addr.s_addr = any ? INADDR_ANY : inet_addr("127.0.0.1")
                address.sin_port = server.listeningPort!.bigEndian
                let bound = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                #expect(bound != 0, "any \(any), SO_REUSEADDR \(reuseAddress), SO_REUSEPORT \(reusePort)")
            }
        }
    }

    @Test func stopClosesEverything() async throws {
        let server = try await server()
        let client = try LoopbackClient(port: server.listeningPort!)
        client.send(Self.solidCraftHello)
        try await until { server.hasClient }
        server.stop()
        try await until { client.poll(); return client.closed }
        #expect(client.closed && !server.hasClient && server.connectionCount == 0)
    }
}

/// The reader alone.
struct BridgeClientReaderTests {
    /// Stage F, F1: the name a client gives itself is another program's text: cut at 40 characters and cleaned.
    @Test func theClaimedNameIsCutAndCleaned() {
        func name(_ hello: String) -> String? {
            var reader = BridgeClientReader()
            #expect(reader.claimedName == nil)
            #expect(reader.feed(Data((hello + "\n").utf8)) == .hello)
            return reader.claimedName
        }
        #expect(name(#"{"t":"hello","app":"solidcraft"}"#) == "solidcraft")
        #expect(name(#"{"t":"hello","client":"Robot Arm demo"}"#) == "Robot Arm demo")
        #expect(name(#"{"t":"hello"}"#) == nil && name(#"{"t":"hello","app":7}"#) == nil && name(#"{"t":"hello","app":""}"#) == nil)
        // A useless `app` does not hide the name in `client`.
        #expect(name(#"{"t":"hello","app":"","client":"Evil"}"#) == "Evil" && name(#"{"t":"hello","app":7,"client":"Evil"}"#) == "Evil")
        #expect(name(#"{"t":"hello","app":" ","client":" "}"#) == nil)
        #expect(name(#"{"t":"hello","app":"a\u202Eb\nc"}"#) == "a\u{FFFD}b\u{FFFD}c")
        #expect(name(#"{"t":"hello","app":""# + String(repeating: "x", count: 60) + #""}"#) == String(repeating: "x", count: 40) + "…")
    }

    @Test func outcomes() {
        var reader = BridgeClientReader(maxLine: 64)
        #expect(reader.feed(Data(#"{"t":"hel"#.utf8)) == .fine)
        #expect(reader.feed(Data(#"lo"}"#.utf8 + Data("\n".utf8))) == .hello && reader.saidHello)
        #expect(reader.feed(Data("\n{\"t\":\"x\"}\r\n".utf8)) == .fine)
        #expect(reader.feed(Data("nope\n".utf8)) == .refuse("a line that is not a JSON object"))
        var http = BridgeClientReader()
        #expect(http.feed(Data("GET / HTTP/1.1\r\n".utf8)) == .refuse("does not start with a JSON object"))
        var long = BridgeClientReader(maxLine: 64)
        #expect(long.feed(Data(("{" + String(repeating: "a", count: 64)).utf8)) == .refuse("a line longer than 64 bytes"))
        var array = BridgeClientReader()
        #expect(array.feed(Data("[1]\n".utf8)) == .refuse("does not start with a JSON object"))
        var notHello = BridgeClientReader()
        #expect(notHello.feed(Data((#"{"t":"axis"}"# + "\n").utf8)) == .refuse("the first line is not a hello"))
    }
}
