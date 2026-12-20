import Foundation

/// One chat in the Claude desktop app's Code tab.
public struct ClaudeSession: Equatable, Sendable {
    /// The app's own id (`local_<uuid>`); the deep link `claude://code/continue?session=<id>` opens it.
    public let id: String
    /// The Claude Code CLI session id behind it; the hooks report this one.
    public let cliID: String?
    public let title: String
    public let lastActivity: Date
    public let lastFocused: Date
    /// A turn is running right now (inferred: activity newer than the last finished turn, and recent).
    public let working: Bool
    /// The last turn stopped and waits for you (the app's own summary says "blocked").
    public let needsYou: Bool

    public init(id: String, cliID: String? = nil, title: String, lastActivity: Date, lastFocused: Date, working: Bool, needsYou: Bool) {
        self.id = id; self.cliID = cliID; self.title = title; self.lastActivity = lastActivity
        self.lastFocused = lastFocused; self.working = working; self.needsYou = needsYou
    }
}

/// Where the list of recent Code-tab sessions comes from.
@MainActor
public protocol SessionSource: AnyObject {
    /// The newest `count` sessions that are not archived, most recently active first.
    func latest(_ count: Int) -> [ClaudeSession]
}

/// For tests and `CSM_FAKE_SESSIONS=1`.
@MainActor
public final class FakeSessionSource: SessionSource {
    public var sessions: [ClaudeSession]
    public init(_ sessions: [ClaudeSession] = []) { self.sessions = sessions }
    public func latest(_ count: Int) -> [ClaudeSession] { Array(sessions.prefix(count)) }
}

/// Reads the metadata files the Claude desktop app keeps for its Code tab:
/// `~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_<uuid>.json`.
/// This is an internal, undocumented format (seen 2026-10-25, Claude 3.6556.2): only a few fields are read,
/// and anything unexpected simply means "no sessions". Files are decoded again only when their modification date changes.
///
/// The folder is walked and the files read on a queue of their own, never on the main thread (the screen asks every
/// 0.7 s): `latest` returns the list the last walk made and starts the next walk if none runs. A walk looks at
/// `maxFiles` files at most and skips a file larger than `maxBytes`. Two files with the same session id count once, the
/// one with the newest activity.
nonisolated public final class DesktopSessionSource: SessionSource, @unchecked Sendable {
    private struct Entry { var modified: Date; var session: ClaudeSession? }

    /// Files looked at, at most, in one walk.
    static let maxFiles = 2000
    /// A session file larger than this is not read (they are about 2 KB).
    static let maxBytes = 256 * 1024
    /// Sessions kept from a walk, newest first.
    static let kept = 50

    private let root: URL
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var published: [ClaudeSession] = []
    private var walking = false
    // Touched only on `queue`.
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.claude-sessions", qos: .utility)
    private var cache: [String: Entry] = [:]

    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    }

    public init(root: URL = DesktopSessionSource.defaultRoot, now: @escaping @Sendable () -> Date = Date.init) {
        self.root = root; self.now = now
    }

    public func latest(_ count: Int) -> [ClaudeSession] {
        lock.lock()
        let list = published, start = !walking
        if start { walking = true }
        lock.unlock()
        if start {
            queue.async { [self] in
                let fresh = walk()
                lock.lock(); published = fresh; walking = false; lock.unlock()
            }
        }
        return Array(list.prefix(count))
    }

    /// Walks the folder now, on the caller's thread, and publishes the result (tests).
    func walkNow() -> [ClaudeSession] {
        let fresh = queue.sync { walk() }
        lock.lock(); published = fresh; lock.unlock()
        return fresh
    }

    /// On `queue`: the sessions in the folder, one per id, newest activity first.
    private func walk() -> [ClaudeSession] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { cache = [:]; return [] }
        var seen = Set<String>()
        var looked = 0
        for case let url as URL in walker {
            looked += 1
            if looked > Self.maxFiles { break }
            let name = url.lastPathComponent
            guard name.hasPrefix("local_"), name.hasSuffix(".json"),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate else { continue }
            seen.insert(url.path)
            if let old = cache[url.path], old.modified == modified { continue }
            let session = (values.fileSize ?? 0) <= Self.maxBytes ? Self.read(url).flatMap { Self.parse($0, now: now()) } : nil
            cache[url.path] = Entry(modified: modified, session: session)
        }
        for path in cache.keys where !seen.contains(path) { cache[path] = nil }
        return Self.newestPerID(cache.values.compactMap(\.session)).prefix(Self.kept).map { $0 }
    }

    /// At most `maxBytes` of a file.
    private static func read(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    /// One session per id (the newest activity wins), newest activity first.
    nonisolated static func newestPerID(_ sessions: [ClaudeSession]) -> [ClaudeSession] {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { $0.lastActivity >= $1.lastActivity ? $0 : $1 })
        return byID.values.sorted { $0.lastActivity != $1.lastActivity ? $0.lastActivity > $1.lastActivity : $0.id < $1.id }
    }

    private struct Raw: Decodable {
        var sessionId: String?
        var cliSessionId: String?
        var title: String?
        var lastActivityAt: Double?
        var lastFocusedAt: Double?
        var lastTurnEdgeAt: Double?
        var isArchived: Bool?
        var postTurnSummary: Summary?
        struct Summary: Decodable { var status_category: String? }
    }

    /// Longest time a turn may stay quiet and still count as running.
    nonisolated static let workingWindow: TimeInterval = 120

    /// nil for archived or unreadable files.
    nonisolated static func parse(_ data: Data, now: Date) -> ClaudeSession? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data),
              let id = raw.sessionId, id.hasPrefix("local_"), raw.isArchived != true,
              let activityMs = raw.lastActivityAt else { return nil }
        let activity = Date(timeIntervalSince1970: activityMs / 1000)
        let focused = Date(timeIntervalSince1970: (raw.lastFocusedAt ?? activityMs) / 1000)
        let edge = raw.lastTurnEdgeAt ?? 0
        let working = activityMs > edge && now.timeIntervalSince(activity) < workingWindow
        let blocked = raw.postTurnSummary?.status_category == "blocked"
        let title = (raw.title?.isEmpty == false ? raw.title : nil) ?? "Untitled"
        return ClaudeSession(id: id, cliID: raw.cliSessionId, title: title, lastActivity: activity, lastFocused: focused,
                             working: working, needsYou: blocked && !working)
    }
}
