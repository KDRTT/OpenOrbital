import Foundation

/// Cuts a stream of bytes into lines (docs/history/DESIGN-mcp.md 1.3; docs/DESIGN-motion-stream.md, "Transport and framing"):
/// newline-delimited, each line at most `maxLine` bytes without its newline. Never holds more than `maxLine` bytes plus
/// the chunk it was given: a line that grows past the limit stops the framer for good, and the caller closes the
/// connection. Empty lines are skipped. Pure: no I/O, no clock.
public struct LineFramer: Sendable {
    public let maxLine: Int
    private var buffer = Data()
    /// True once a line was too long: nothing more is taken.
    public private(set) var overflowed = false

    public init(maxLine: Int) { self.maxLine = maxLine }

    /// Bytes held for a line that has not ended yet.
    public var pendingBytes: Int { buffer.count }

    /// Takes the next bytes and calls `line` for every line that ended in them, in order. False when a line is longer than
    /// the limit (the lines before it were delivered).
    @discardableResult
    public mutating func feed(_ bytes: UnsafeBufferPointer<UInt8>, line: (Data) -> Void) -> Bool {
        guard !overflowed else { return false }
        var start = 0
        while start < bytes.count {
            let rest = UnsafeBufferPointer(rebasing: bytes[start...])
            let end = rest.firstIndex(of: 0x0A)
            let part = UnsafeBufferPointer(rebasing: rest[..<(end ?? rest.count)])
            guard buffer.count + part.count <= maxLine else {
                overflowed = true
                buffer = Data()
                return false
            }
            buffer.append(part)
            guard let end else { return true }
            if !buffer.isEmpty { line(buffer) }
            buffer = Data()
            start += end + 1
        }
        return true
    }

    /// The same for bytes in an array or in `Data`.
    @discardableResult
    public mutating func feed(_ bytes: some Collection<UInt8>, line: (Data) -> Void) -> Bool {
        Array(bytes).withUnsafeBufferPointer { feed($0, line: line) }
    }
}
