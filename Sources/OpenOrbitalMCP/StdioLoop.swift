import Foundation

// The stdio transport (MCP 2026-07-28, "stdio"): one JSON-RPC message per line on standard input, one per line on
// standard output, logs only on standard error, exit when standard input closes. A line longer than the limit is
// dropped as it arrives (never held in memory whole) and answered with one error. A last line without its newline
// when input closes is not a message and is dropped.

public struct StdioLoop: Sendable {
    /// The longest line read (design 3.0: a request line over 4 MiB is refused).
    public static let maxLineBytes = 4 * 1024 * 1024

    /// Calls that ask the app at the same time; the next line is read when there is room again.
    static let maxWaiting = 8

    private let input: Int32
    private let output: Int32
    private let server: MCPServer
    private let maxLine: Int
    /// One answer at a time on the output, whichever thread made it.
    private let writing = NSLock()
    private let room = DispatchSemaphore(value: StdioLoop.maxWaiting)
    private let waiting = DispatchGroup()
    private let calls = DispatchQueue(label: "com.kdrtt.openorbital.mcp.calls", attributes: .concurrent)
    /// How long answers that are on their way may still take after the input closed.
    private let grace: TimeInterval

    public init(input: Int32, output: Int32, server: MCPServer, maxLine: Int = StdioLoop.maxLineBytes, grace: TimeInterval = 0.8) {
        self.input = input; self.output = output; self.server = server; self.maxLine = maxLine; self.grace = grace
    }

    /// Reads until the input closes (or the output does), and gives answers on their way a moment. Returns normally in both
    /// cases.
    public func run() {
        read()
        _ = waiting.wait(timeout: .now() + grace)
    }

    private func read() {
        var buffer = [UInt8]()
        var dropping = false
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return
            }
            if count == 0 { return }
            var start = 0
            for i in 0..<count where chunk[i] == 0x0A {
                if dropping || buffer.count + (i - start) > maxLine {
                    dropping = false
                    guard send(MCPServer.lineTooLong(limit: maxLine)) else { return }
                } else {
                    buffer.append(contentsOf: chunk[start..<i])
                    guard handle(buffer) else { return }
                }
                buffer.removeAll(keepingCapacity: buffer.count <= 1024 * 1024)
                start = i + 1
            }
            if !dropping && start < count {
                buffer.append(contentsOf: chunk[start..<count])
                if buffer.count > maxLine {
                    dropping = true
                    buffer = []
                }
            }
        }
    }

    /// False when the output is gone.
    private func handle(_ line: [UInt8]) -> Bool {
        var bytes = line[...]
        if bytes.last == 0x0D { bytes = bytes.dropLast() }
        guard bytes.contains(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0D }) else { return true }
        switch server.take(line: Data(bytes)) {
        case .nothing: return true
        case .answer(let answer): return send(answer)
        case .later(let work):
            room.wait()
            calls.async(group: waiting) {
                if let answer = work() { _ = send(answer) }
                room.signal()
            }
            return true
        }
    }

    private func send(_ answer: Data) -> Bool {
        var data = answer
        data.append(0x0A)
        writing.lock(); defer { writing.unlock() }
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let written = write(output, raw.baseAddress! + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }

    /// The helper's whole life: load the files, then answer until standard input closes.
    public static func runHelper() {
        signal(SIGPIPE, SIG_IGN)
        let logger: @Sendable (String) -> Void = { message in
            FileHandle.standardError.write(Data(("openorbital-mcp: " + message + "\n").utf8))
        }
        let content = MCPContent.load(MCPFileLocations.forThisProcess())
        if !content.missing.isEmpty { logger("missing files: " + content.missing.joined(separator: ", ")) }
        logger("ready (\(content.version), \(content.build))")
        let server = MCPServer(content: content, link: BridgeClient.forHelper(content), log: logger)
        StdioLoop(input: STDIN_FILENO, output: STDOUT_FILENO, server: server).run()
        logger("input closed; exiting")
    }
}
