import Foundation
import OpenOrbitalBridge
import OpenOrbitalCore
import Security

// Who is at the other end of the motion stream's socket, and one client's line handling
// (docs/DESIGN-motion-stream.md, "The server"). Nothing here trusts what the client says about itself.

/// A program that connected, as macOS describes the running code. Good enough to choose whose screen and whose cap movement
/// it is, and never a permission for more: a program can connect and then become another one (`exec`).
public struct StreamProgram: Hashable, Sendable {
    public var pid: pid_t
    /// The signature's identifier: for an app its bundle id.
    public var identifier: String
    /// The executable's path, every link resolved.
    public var path: String
    /// The hash of the code (`kSecCodeInfoUnique`), in hex: another build has another one.
    public var codeHash: String
    /// Signed with an Apple-issued certificate of a team. That proves the team, not the identifier: anybody can sign ad hoc,
    /// and any team can sign, with any identifier.
    public var isProven: Bool { team != nil }
    /// The developer team, only when Apple's certificate shows it (a Developer ID program). Any team can sign with any
    /// identifier: a recipe's `team` says which one is the app's.
    public var team: String?

    public init(pid: pid_t, identifier: String, path: String, codeHash: String, team: String?) {
        self.pid = pid; self.identifier = identifier; self.path = path; self.codeHash = codeHash; self.team = team
    }

    /// What one program is across its runs: a proven one by its team and identifier (an update keeps them), any other by its
    /// code at its path.
    public var key: String { team.map { "team:\($0) \(identifier)" } ?? codeHash + " " + path }

    public var name: String { StreamApproval.name(ofPath: path) }

    /// Reads it from the socket's credentials; nil for code without a valid signature (nothing to recognise it by later).
    /// Slow: never on the main thread.
    public static func read(_ peer: PeerCredentials) -> StreamProgram? {
        var code: SecCode?, copy: SecStaticCode?, found: CFDictionary?
        guard let identity = PeerCheck.identity(of: peer),
              SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: peer.auditToken] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &copy) == errSecSuccess, let copy,
              SecCodeCopySigningInformation(copy, [], &found) == errSecSuccess,
              let hash = (found as? [CFString: Any])?[kSecCodeInfoUnique] as? Data, !hash.isEmpty else { return nil }
        // The team in the signature counts only when Apple's certificate carries it too.
        let team = identity.teamID.flatMap { PeerCheck.allows(peer, .signed(identifier: identity.identifier, team: $0)) ? $0 : nil }
        return StreamProgram(pid: peer.pid, identifier: identity.identifier, path: identity.executable,
                             codeHash: hash.map { String(format: "%02x", $0) }.joined(), team: team)
    }
}

/// The connection as the stream uses it (`LocalSocketConnection`; a fake in tests).
protocol StreamPipe: AnyObject, Sendable {
    var unsentBytes: Int { get }
    @discardableResult func send(_ line: Data) -> Bool
    /// Sends `last`, then closes.
    func finish(_ last: Data?)
}

extension LocalSocketConnection: StreamPipe {}

/// One connection's reading side. Lines are read and checked on the connection's own queue, so a flood never reaches the
/// main thread: only a message the limits let through does. After a close no line counts, whatever still arrives.
final class StreamClient: @unchecked Sendable {
    let id: UInt64
    let program: StreamProgram
    let pipe: StreamPipe
    private let lock = NSLock()
    private var session = StreamSession(recipe: nil)
    /// No line counts any more (the session said close, or the hub closed it).
    private var closed = false
    /// The connection was finished: its last line written and the socket closed. Once.
    private var finished = false

    init(id: UInt64, program: StreamProgram, pipe: StreamPipe) { self.id = id; self.program = program; self.pipe = pipe }

    /// One line; what the main thread has to hear of it, in order: the session's outcome, then (version 2) the notices of
    /// what was refused, to be sent as events. A close stops the counting at once, but the last line is written by the main
    /// thread (`StreamHub.received`, then `close`), after every event queued before it, so no notice is overtaken.
    func receive(_ line: Data, now: TimeInterval) -> [StreamSession.Outcome] {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return [] }
        let outcome = session.receive(line, now: now)
        let notices = session.takeNotices()
        switch outcome {
        case .close:
            closed = true
            return [outcome]
        case .ignored, .notices: return notices.isEmpty ? [] : [.notices(notices)]
        case .hello, .show, .context, .unavailable, .held: return [outcome] + (notices.isEmpty ? [] : [.notices(notices)])
        }
    }

    /// What the app may say follows this recipe from now on; what it gets of what it asked for.
    func use(_ recipe: AppRecipe?) -> StreamServerMessage.Grant? { lock.withLock { session.use(recipe) } }
    var hasHeld: Bool { lock.withLock { !closed && session.hasHeld } }
    func due(now: TimeInterval) -> [StreamSession.Outcome] { lock.withLock { closed ? [] : session.due(now: now) } }

    /// Writes `last` and closes, once; later calls do nothing.
    func close(_ last: StreamServerMessage?) {
        let first = lock.withLock { () -> Bool in defer { closed = true; finished = true }; return !finished }
        if first { pipe.finish(last.map { Data($0.line.utf8) }) }
    }
}
