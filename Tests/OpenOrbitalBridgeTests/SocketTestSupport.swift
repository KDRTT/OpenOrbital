import Foundation
import Testing
@testable import OpenOrbitalBridge

/// A short folder for sockets (a Unix socket's path has at most 103 bytes), removed at the end.
final class SocketFolder {
    let url: URL
    init() throws {
        url = URL(fileURLWithPath: "/private/tmp/oo-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func place(_ name: String = "s.sock") -> SocketPlace { SocketPlace(folder: url.appendingPathComponent("in"), name: name) }
}

/// Values that arrive from other threads; `next` waits for one (the timeout is only a way out of a failing test).
final class Inbox<Value: Sendable>: @unchecked Sendable {
    private let condition = NSCondition()
    private var values: [Value] = []
    func put(_ value: Value) { condition.lock(); values.append(value); condition.broadcast(); condition.unlock() }
    func next(timeout: TimeInterval = 10) -> Value? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock(); defer { condition.unlock() }
        while values.isEmpty { if !condition.wait(until: deadline) { return nil } }
        return values.removeFirst()
    }
    var count: Int { condition.lock(); defer { condition.unlock() }; return values.count }
}

/// Delays a test runs by hand.
final class HandDelay: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [(seconds: TimeInterval, queue: DispatchQueue, body: @Sendable () -> Void)] = []
    let added = Inbox<TimeInterval>()
    var delay: LocalSocketConnection.Delay {
        { seconds, queue, body in self.lock.withLock { self.waiting.append((seconds, queue, body)) }; self.added.put(seconds) }
    }
    func fire() {
        let all = lock.withLock { () -> [(seconds: TimeInterval, queue: DispatchQueue, body: @Sendable () -> Void)] in defer { waiting = [] }; return waiting }
        for item in all { item.queue.async(execute: item.body) }
    }
}

/// A plain blocking client, as another process would be.
final class RawClient {
    let descriptor: Int32
    private var buffer = Data()
    private var open = true

    init(_ place: SocketPlace) throws {
        descriptor = try place.connect()
        _ = fcntl(descriptor, F_SETFL, 0)
        var limit = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
    deinit { close() }
    func close() { if open { Darwin.close(descriptor); open = false } }

    @discardableResult
    func write(_ text: String) -> Int { Data(text.utf8).withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress!, $0.count) } }

    /// The next line; nil when the other end closed.
    func line() -> String? {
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

extension LocalSocketConnection.Limits {
    static let test = LocalSocketConnection.Limits(maxLine: 1024, maxUnsent: 1 << 20)
}
