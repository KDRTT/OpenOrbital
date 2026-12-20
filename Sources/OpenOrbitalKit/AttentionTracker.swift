import Foundation

/// Events the Claude Code hook script writes (one JSON line each, see scripts/claude-attention.sh).
public enum AttentionEvent: String, Sendable, CaseIterable {
    case notification       // Claude needs permission or input
    case stop               // a response finished
    case userPromptSubmit   // you answered
    case preToolUse         // a tool is about to run (so a permission was given)
}

/// One line of the event file: what happened, and in which Claude Code session (the CLI session id), if known.
public struct AttentionRecord: Equatable, Sendable {
    public var event: AttentionEvent
    public var session: String?
    public init(event: AttentionEvent, session: String? = nil) { self.event = event; self.session = session }
}

/// Which sessions wait for you right now (per session, from the same hook events). Pure logic, tested.
/// A session counts as waiting when it asked for you (`Notification`) or finished a response (`Stop`); it stops waiting
/// when you answer (`UserPromptSubmit`, `PreToolUse`) or look at it (`acknowledge`). In the Claude desktop app the
/// `Notification` hook rarely fires (none in 40 minutes of real use on 2026-10-25), so `Stop` is the signal that matters.
public struct SessionAttention: Sendable {
    private var waitingSince: [String: TimeInterval] = [:]
    public var timeout: TimeInterval = 15 * 60
    public init() {}

    public mutating func apply(_ record: AttentionRecord, at now: TimeInterval) {
        guard let session = record.session, !session.isEmpty else { return }
        switch record.event {
        case .notification, .stop: waitingSince[session] = now
        case .userPromptSubmit, .preToolUse: waitingSince[session] = nil
        }
    }

    /// You looked at it: stop showing it as waiting (a new notification shows it again).
    public mutating func acknowledge(_ session: String) { waitingSince[session] = nil }

    public func waiting(at now: TimeInterval) -> Set<String> {
        Set(waitingSince.filter { now - $0.value <= timeout }.keys)
    }
}

/// Turns hook events into the ring's attention state. Pure logic, tested.
public struct AttentionTracker: Sendable {
    public private(set) var attention: LEDState.Attention = .none
    /// A pulse that nobody answers stops after this long.
    public var waitingTimeout: TimeInterval = 15 * 60

    public init() {}

    public mutating func apply(_ event: AttentionEvent, at now: TimeInterval) {
        switch event {
        case .notification: attention = .waiting(since: now)
        case .stop: attention = .celebrating(since: now)
        case .userPromptSubmit, .preToolUse:
            if case .waiting = attention { attention = .none }
        }
    }

    /// Call regularly: ends blinks and old pulses.
    public mutating func tick(at now: TimeInterval) {
        switch attention {
        case .none: break
        case let .waiting(since): if now - since > waitingTimeout { attention = .none }
        case let .celebrating(since):
            if now - since >= LEDState.blinkPeriod * Double(LEDState.blinkCount) { attention = .none }
        }
    }

    public mutating func clear() { attention = .none }
}

/// Reads new lines from the event file. Remembers how far it has read; starts at the end so old events are not replayed.
public final class AttentionFile: @unchecked Sendable {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenOrbital/attention.log")
    }

    private let url: URL
    private var offset: UInt64?

    public init(url: URL = AttentionFile.defaultURL) { self.url = url }

    /// New events since the last call. The first call only marks the current end of the file.
    public func poll() -> [AttentionEvent] { pollRecords().map(\.event) }

    public func pollRecords() -> [AttentionRecord] {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64 else {
            offset = nil
            return []
        }
        guard let start = offset else { offset = size; return [] }
        let from = size < start ? 0 : start             // the script trims the file when it grows: read again from the top
        offset = size
        guard size > from, let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        try? handle.seek(toOffset: from)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = json["event"] as? String, let event = AttentionEvent(rawValue: name) else { return nil }
            return AttentionRecord(event: event, session: json["session"] as? String)
        }
    }
}
