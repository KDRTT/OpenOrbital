import Foundation
import OpenOrbitalMCP

/// The repository's own files, loaded once for every test.
let repoContent = MCPContent.load(MCPFileLocations.repository())

/// A test client that speaks MCP to the server through in-memory pipes: the server runs the real `StdioLoop` on its own
/// thread, exactly as the helper does on standard input and output.
final class MCPTestClient: @unchecked Sendable {
    static let modernMeta: JSONValue = [
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientInfo": ["name": "test-client", "version": "1.0"],
        "io.modelcontextprotocol/clientCapabilities": [:],
    ]

    private let toServer = Pipe()
    private let fromServer = Pipe()
    private let lock = NSCondition()
    private var lines: [String] = []
    private var outputClosed = false
    private var loopEnded = false
    private var nextID = 1

    /// By default each tool call happens a second after the last, so the rate limits only matter where a test sets the clock.
    init(content: MCPContent = repoContent, link: AppLink? = nil, maxLine: Int = StdioLoop.maxLineBytes,
         clock: (@Sendable () -> Double)? = nil) {
        let stepping = FakeClock()
        let clock = clock ?? { stepping.now += 1; return stepping.now }
        let server = MCPServer(content: content, link: link, clock: clock)
        let loop = StdioLoop(input: toServer.fileHandleForReading.fileDescriptor,
                             output: fromServer.fileHandleForWriting.fileDescriptor, server: server, maxLine: maxLine)
        let serverThread = Thread { [self] in
            loop.run()
            lock.lock(); loopEnded = true; lock.broadcast(); lock.unlock()
            try? fromServer.fileHandleForWriting.close()
        }
        serverThread.stackSize = 8 * 1024 * 1024
        serverThread.start()
        let reader = Thread { [self] in
            let handle = fromServer.fileHandleForReading
            var pending = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    lock.lock(); lines.append(line); lock.broadcast(); lock.unlock()
                }
            }
            lock.lock(); outputClosed = true; lock.broadcast(); lock.unlock()
        }
        reader.start()
    }

    deinit { closeInput() }

    /// Writes raw bytes, as a client would (no newline added).
    func write(_ text: String) { toServer.fileHandleForWriting.write(Data(text.utf8)) }
    func write(_ data: Data) { toServer.fileHandleForWriting.write(data) }

    func closeInput() { try? toServer.fileHandleForWriting.close() }

    /// The next line the server wrote, or nil after the timeout.
    func receiveLine(timeout: TimeInterval = 5) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        lock.lock(); defer { lock.unlock() }
        while lines.isEmpty {
            if outputClosed || !lock.wait(until: deadline) { return lines.isEmpty ? nil : lines.removeFirst() }
        }
        return lines.removeFirst()
    }

    func receive(timeout: TimeInterval = 5) -> JSONValue? {
        receiveLine(timeout: timeout).flatMap { try? JSONParser.parse($0, maxDepth: 64) }
    }

    /// True when the server's loop has returned (its input closed).
    func waitForEnd(timeout: TimeInterval = 2) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        lock.lock(); defer { lock.unlock() }
        while !loopEnded { if !lock.wait(until: deadline) { return loopEnded } }
        return true
    }

    /// Sends one message and returns the answer.
    @discardableResult
    func send(_ message: JSONValue) -> JSONValue? {
        write(message.serialized() + "\n")
        return receive()
    }

    /// A request in the 2026-07-28 form: `_meta` with the protocol version and the client's capabilities.
    func modern(_ method: String, _ params: JSONObject = JSONObject(), meta: JSONValue = MCPTestClient.modernMeta) -> JSONValue? {
        var withMeta = params
        withMeta["_meta"] = meta
        return request(method, withMeta)
    }

    /// A request with the params exactly as given (the older handshake era).
    func request(_ method: String, _ params: JSONObject? = nil) -> JSONValue? {
        let id = nextID
        nextID += 1
        var message: JSONObject = ["jsonrpc": "2.0", "id": .int(id), "method": .string(method)]
        if let params { message["params"] = .object(params) }
        return send(.object(message))
    }

    func notify(_ method: String, _ params: JSONObject? = nil) {
        var message: JSONObject = ["jsonrpc": "2.0", "method": .string(method)]
        if let params { message["params"] = .object(params) }
        write(message.serialized() + "\n")
    }

    /// `tools/call` in the modern form.
    func call(_ tool: String, _ arguments: JSONValue? = [:]) -> JSONValue? {
        var params: JSONObject = ["name": .string(tool)]
        if let arguments { params["arguments"] = arguments }
        return modern("tools/call", params)
    }

    /// Starts the older handshake and sends `notifications/initialized`.
    @discardableResult
    func initialize(_ version: String) -> JSONValue? {
        let answer = request("initialize", [
            "protocolVersion": .string(version), "capabilities": [:],
            "clientInfo": ["name": "test-client", "version": "1.0"],
        ])
        notify("notifications/initialized")
        return answer
    }
}

extension JSONObject {
    func serialized() -> String { JSONValue.object(self).serialized() }
}

extension JSONValue {
    /// Path lookup for tests: `value.at("result", "tools", 0, "name")`.
    func at(_ path: Any...) -> JSONValue? {
        var current: JSONValue? = self
        for step in path {
            if let key = step as? String { current = current?[key] }
            else if let index = step as? Int, let items = current?.arrayValue { current = index < items.count ? items[index] : nil }
            else { return nil }
        }
        return current
    }

    var errorCode: Int? { at("error", "code")?.intValue }
    var result: JSONValue? { self["result"] }

    /// The tool error's code (`noAppLink: …` → `noAppLink`), when the result is one.
    var toolErrorCode: String? {
        guard result?["isError"] == .bool(true), let text = at("result", "content", 0, "text")?.stringValue else { return nil }
        return text.components(separatedBy: ":").first
    }
}

/// A stand-in for the app: answers with what a test sets, and keeps what was asked.
final class FakeLink: AppLink, @unchecked Sendable {
    struct Asked { var op: BridgeOp, args: JSONObject, waitMs: Int, client: BridgeClientInfo }
    private let lock = NSLock()
    private var calls: [Asked] = []
    private let reply: @Sendable (BridgeOp, JSONObject) -> Result<JSONValue, BridgeClient.Failure>
    init(_ reply: @escaping @Sendable (BridgeOp, JSONObject) -> Result<JSONValue, BridgeClient.Failure>) { self.reply = reply }
    var asked: [Asked] { lock.withLock { calls } }
    func ask(_ op: BridgeOp, _ args: JSONObject, waitMs: Int, client: BridgeClientInfo) -> Result<JSONValue, BridgeClient.Failure> {
        lock.withLock { calls.append(Asked(op: op, args: args, waitMs: waitMs, client: client)) }
        return reply(op, args)
    }
}
