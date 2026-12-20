import Foundation
import Testing
@testable import OpenOrbitalBridge

/// The listener and its connections over real sockets in a temporary folder (docs/history/DESIGN-mcp.md 1.2).
@Suite struct LocalSocketTests {
    typealias Connection = LocalSocketConnection

    private func listener(_ place: SocketPlace, limits: Connection.Limits = .test, max: Int = 4, delay: HandDelay = HandDelay(),
                          log: Inbox<LocalSocketListener.Event> = Inbox(), check: @escaping @Sendable (PeerCredentials) -> LocalSocketListener.Verdict = { _ in .accept },
                          accepted: @escaping @Sendable (Connection) -> Void) -> LocalSocketListener {
        LocalSocketListener(place: place, configuration: .init(limits: limits, maxConnections: max, busyLine: Data("busy".utf8)),
                            delay: delay.delay, log: { log.put($0) }, check: check, accepted: accepted)
    }

    private func mode(_ path: String) -> mode_t? { var info = stat(); return lstat(path, &info) == 0 ? info.st_mode & 0o777 : nil }

    @Test func linesGoBothWaysAndTheFilesAreTheUsersOnly() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>()
        let server = listener(place) { connection in
            connection.start(onLine: { connection.send(Data("echo ".utf8) + $0) }, onClose: { closes.put($0) })
        }
        try server.start()
        #expect(mode(place.folder.path) == 0o700 && mode(place.path) == 0o600)
        let client = try RawClient(place)
        client.write("one\ntw")
        client.write("o\n")
        #expect(client.line() == "echo one" && client.line() == "echo two")
        client.close()
        #expect(closes.next() == .peerClosed)
        server.stop()
        #expect(mode(place.path) == nil, "the socket file is gone after a stop")
        #expect(throws: SocketPlace.Problem.self) { try place.connect() }
    }

    @Test func stoppingClosesEveryConnectionAndItCanStartAgain() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>(), opened = Inbox<Int>()
        let server = listener(place) { $0.start(onLine: { _ in }, onClose: { closes.put($0) }); opened.put(1) }
        try server.start()
        let client = try RawClient(place)
        #expect(opened.next() == 1)
        server.stop()
        #expect(closes.next() == .closedHere)
        #expect(client.line() == nil)
        try server.start()
        let again = try RawClient(place)
        #expect(opened.next() == 1)
        again.close()
        server.stop()
    }

    @Test func aFolderOpenToOthersIsClosedAndALinkIsRefused() throws {
        let folder = try SocketFolder(), place = folder.place()
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        let server = listener(place) { _ in }
        try server.start()
        #expect(mode(place.folder.path) == 0o700)
        server.stop()

        let real = folder.url.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        let link = SocketPlace(folder: folder.url.appendingPathComponent("link"), name: "s")
        try FileManager.default.createSymbolicLink(at: link.folder, withDestinationURL: real)
        #expect(throws: SocketPlace.Problem.badFolder) { try listener(link) { _ in }.start() }
    }

    @Test func aLeftOverSocketIsReplacedAServedOneIsNotAndAFileIsNeverRemoved() throws {
        let folder = try SocketFolder(), place = folder.place()
        // Left behind: bound by a socket that is closed, as after a crash.
        let (stale, _, lock) = try place.listen()
        close(stale); SocketPlace.unlock(lock)
        #expect(place.fileID() != nil)
        let first = listener(place) { _ in }
        try first.start()
        // A second copy of the app.
        #expect(throws: SocketPlace.Problem.inUse) { try listener(place) { _ in }.start() }
        #expect(first.isRunning && place.fileID() != nil)
        first.stop()

        try Data("mine".utf8).write(to: URL(fileURLWithPath: place.path))
        #expect(throws: SocketPlace.Problem.notASocket) { try listener(place) { _ in }.start() }
        #expect(try String(contentsOfFile: place.path, encoding: .utf8) == "mine")
    }

    @Test func aStopRemovesOnlyItsOwnSocketFile() throws {
        let folder = try SocketFolder(), place = folder.place()
        let first = listener(place) { _ in }
        try first.start()
        // Somebody else's socket at the path (our file deleted by hand).
        unlink(place.path)
        let other = try SocketPlace.makeSocket()
        defer { close(other) }
        #expect(try place.withAddress { bind(other, $0, $1) } == 0)
        first.stop()
        #expect(place.fileID() != nil, "the other one's file stays")
    }

    /// A copy of the lock's descriptor, as a child process has while it starts, does not keep the place taken.
    @Test func aCopyOfTheLockDoesNotOutliveTheStop() throws {
        let folder = try SocketFolder(), place = folder.place()
        let (live, file, lock) = try place.listen()
        let copy = dup(lock)
        defer { close(copy) }
        place.remove(file)
        close(live)
        SocketPlace.unlock(lock)
        let next = listener(place) { _ in }
        try next.start()
        next.stop()
    }

    /// Review L3: a live socket whose queue is full refuses a connection as a dead one does.
    @Test func aLiveSocketWithAFullQueueIsNotTakenAsLeftOver() throws {
        let folder = try SocketFolder(), place = folder.place()
        let (live, file, lock) = try place.listen(backlog: 1)              // never accepts
        defer { close(live); SocketPlace.unlock(lock) }
        var waiting: [Int32] = []
        defer { waiting.forEach { close($0) } }
        while waiting.count < 100, let one = try? place.connect() { waiting.append(one) }
        #expect(waiting.count < 100, "the queue is full now")
        #expect(throws: SocketPlace.Problem.inUse) { try listener(place) { _ in }.start() }
        #expect(place.fileID() == file)
    }

    /// Review L1: closing inside a line's handler is final, whatever else the same read brought.
    @Test(arguments: [false, true]) func noLineIsDeliveredAfterCloseOrFinish(_ finish: Bool) throws {
        let folder = try SocketFolder(), place = folder.place(), got = Inbox<String>(), closes = Inbox<Connection.CloseReason>()
        let server = listener(place) { connection in
            connection.start(onLine: {
                got.put(String(decoding: $0, as: UTF8.self))
                if finish { connection.finish(Data("bye".utf8)) } else { connection.close() }
            }, onClose: { closes.put($0) })
        }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        client.write("one\ntwo\nthree\n")
        #expect(closes.next() == .closedHere)
        #expect(got.next() == "one" && got.count == 0)
        #expect(client.line() == (finish ? "bye" : nil))
    }

    /// Review L2: the process that was checked runs another program, which keeps the socket.
    @Test func aPeerThatBecomesAnotherProgramIsClosed() throws {
        let folder = try SocketFolder(), place = folder.place(), got = Inbox<String>(), closes = Inbox<Connection.CloseReason>()
        let server = listener(place) { connection in
            connection.start(onLine: { got.put(String(decoding: $0, as: UTF8.self)); connection.send(Data("go".utf8)) }, onClose: { closes.put($0) })
        }
        try server.start()
        defer { server.stop() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-MSocket", "-e", """
        $^F = 100; socket(S, PF_UNIX, SOCK_STREAM, 0); connect(S, sockaddr_un($ARGV[0])) or die; syswrite(S, "one\\n"); sysread(S, $x, 10);
        $n = fileno(S); exec("/bin/sh", "-c", "echo two >&$n; read x <&$n");
        """, place.path]
        try process.run()
        #expect(got.next() == "one")
        #expect(closes.next() == .peerChanged)
        #expect(got.count == 0, "the new program's line is not delivered")
        process.waitUntilExit()
    }

    /// Review L4: `stop` from the listener's own callbacks.
    @Test(arguments: ["accepted", "log", "check"]) func stopFromACallbackDoesNotHang(_ from: String) throws {
        let folder = try SocketFolder(), place = folder.place(), done = Inbox<Int>()
        nonisolated(unsafe) var server: LocalSocketListener?
        let stop: @Sendable (String) -> Void = { if $0 == from { server?.stop(); done.put(1) } }
        server = LocalSocketListener(place: place, configuration: .init(limits: .test, maxConnections: 4), log: { _ in stop("log") },
                                     check: { _ in stop("check"); return .accept }, accepted: { connection in stop("accepted"); connection.start(onLine: { _ in }) })
        try server!.start()
        let client = try RawClient(place)
        #expect(done.next() == 1)
        #expect(client.line() == nil)
        #expect(!server!.isRunning && place.fileID() == nil)
    }

    @Test func aPathThatIsTooLongIsRefused() {
        let place = SocketPlace(folder: URL(fileURLWithPath: "/private/tmp/" + String(repeating: "x", count: 90)), name: "s.sock")
        #expect(!place.fits)
        #expect(throws: SocketPlace.Problem.pathTooLong) { try listener(place) { _ in }.start() }
        #expect(SocketPlace(folder: URL(fileURLWithPath: "/" + String(repeating: "x", count: 100)), name: "s").fits, "103 bytes")
        #expect(!SocketPlace(folder: URL(fileURLWithPath: "/" + String(repeating: "x", count: 101)), name: "s").fits)
    }

    @Test func aFifthConnectionIsRefusedAndAPlaceComesFree() throws {
        let folder = try SocketFolder(), place = folder.place(), opened = Inbox<Int>(), closes = Inbox<Connection.CloseReason>()
        let server = listener(place) { $0.start(onLine: { _ in }, onClose: { closes.put($0) }); opened.put(1) }
        try server.start()
        defer { server.stop() }
        var clients: [RawClient] = []
        for _ in 0..<4 { clients.append(try RawClient(place)); #expect(opened.next() == 1) }
        let fifth = try RawClient(place)
        #expect(fifth.line() == "busy" && fifth.line() == nil)
        clients[0].close()
        #expect(closes.next() == .peerClosed)
        let again = try RawClient(place)
        #expect(opened.next() == 1)
        again.close()
    }

    @Test func aRefusedPeerGetsTheLineAndNothingItSendsIsRead() throws {
        let folder = try SocketFolder(), place = folder.place(), log = Inbox<LocalSocketListener.Event>()
        let server = listener(place, log: log, check: { peer in
            #expect(peer.pid == getpid() && peer.uid == getuid() && peer.auditToken.count == 32)
            return .refuse(line: Data("no".utf8))
        }) { _ in Issue.record("a refused peer never becomes a connection") }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        client.write("hello\n")
        #expect(client.line() == "no" && client.line() == nil)
        #expect(log.next() == .refused(pid: getpid()))
    }

    @Test func aCheckThatEndsAfterTheStopAdmitsNobody() throws {
        let folder = try SocketFolder(), place = folder.place()
        let inCheck = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let server = listener(place, check: { _ in inCheck.signal(); goOn.wait(); return .accept }) { _ in Issue.record("too late") }
        try server.start()
        let client = try RawClient(place)
        inCheck.wait()
        server.stop()
        goOn.signal()
        #expect(client.line() == nil)
        #expect(server.connectionCount == 0)
    }

    @Test func aTooLongLineClosesTheConnection() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>(), got = Inbox<Int>()
        let server = listener(place) { $0.start(onLine: { got.put($0.count) }, onClose: { closes.put($0) }) }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        client.write(String(repeating: "a", count: 1024) + "\n" + String(repeating: "b", count: 1025))
        #expect(got.next() == 1024)
        #expect(closes.next() == .lineTooLong)
        #expect(got.count == 0 && client.line() == nil)
    }

    @Test func aPeerThatSaysNothingIsClosedAndOneThatSpokeIsNot() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>(), got = Inbox<String>()
        let delay = HandDelay()
        let server = listener(place, limits: .init(maxLine: 1024, maxUnsent: 1024, firstLineWithin: 2), delay: delay) { connection in
            connection.start(onLine: { got.put(String(decoding: $0, as: UTF8.self)); connection.send($0) }, onClose: { closes.put($0) })
        }
        try server.start()
        defer { server.stop() }
        let silent = try RawClient(place)
        silent.write("half a line")
        #expect(delay.added.next() == 2)
        delay.fire()
        #expect(closes.next() == .silent && silent.line() == nil)
        let speaks = try RawClient(place)
        #expect(delay.added.next() == 2)
        speaks.write("hi\n")
        #expect(got.next() == "hi")
        delay.fire()
        speaks.write("still here\n")
        #expect(speaks.line() == "hi" && speaks.line() == "still here")
    }

    @Test func aPeerThatNeverReadsIsClosedAtTheLimitAndNothingWaitsOnIt() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>(), opened = Inbox<Connection>()
        let server = listener(place, limits: .init(maxLine: 1024, maxUnsent: 64 * 1024)) {
            $0.start(onLine: { _ in }, onClose: { closes.put($0) }); opened.put($0)
        }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        let connection = try #require(opened.next())
        let line = Data(repeating: 0x61, count: 1000)
        var taken = 0
        while connection.send(line) { taken += 1; if taken > 100_000 { break } }
        #expect(taken >= 60 && taken < 100_000)
        #expect(closes.next() == .tooMuchUnsent)
        #expect(!connection.send(line) && connection.unsentBytes == 0)
        client.close()
    }

    /// What stage F's motion needs: the sender learns when everything was taken, so it sends the newest state only.
    @Test func whenDrainedSaysWhenThereIsRoomForTheNewestState() throws {
        let folder = try SocketFolder(), place = folder.place(), opened = Inbox<Connection>(), drained = Inbox<Int>()
        let server = listener(place, limits: .init(maxLine: 1 << 20, maxUnsent: 1 << 20)) { $0.start(onLine: { _ in }); opened.put($0) }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        let connection = try #require(opened.next())
        connection.whenDrained { drained.put(0) }
        #expect(drained.next() == 0, "nothing waits: at once")
        let big = Data(repeating: 0x62, count: 900_000)      // more than the kernel takes without a reader
        #expect(connection.send(big))
        connection.whenDrained { drained.put(1) }
        #expect(client.line()?.utf8.count == 900_000)
        #expect(drained.next() == 1 && connection.unsentBytes == 0)
    }

    @Test func finishSendsWhatWaitsAndThenCloses() throws {
        let folder = try SocketFolder(), place = folder.place(), closes = Inbox<Connection.CloseReason>(), delay = HandDelay()
        let server = listener(place, delay: delay) { connection in
            connection.start(onLine: { _ in
                connection.send(Data(repeating: 0x63, count: 200_000))
                connection.finish(Data("bye".utf8))
                #expect(!connection.send(Data("after".utf8)))
            }, onClose: { closes.put($0) })
        }
        try server.start()
        defer { server.stop() }
        let client = try RawClient(place)
        client.write("go\n")
        #expect(client.line()?.utf8.count == 200_000)
        #expect(client.line() == "bye" && client.line() == nil)
        #expect(closes.next() == .closedHere)

        // One that does not read is closed when the time is up.
        let deaf = try RawClient(place)
        deaf.write("go\n")
        _ = delay.added.next(); _ = delay.added.next()
        delay.fire()
        #expect(closes.next() == .closedHere)
    }
}
