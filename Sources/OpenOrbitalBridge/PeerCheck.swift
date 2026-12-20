import Foundation
import Security

// Who is at the other end of a Unix socket (docs/history/DESIGN-mcp.md 1.2; docs/DESIGN-motion-stream.md, "Choosing the stream's
// transport"). The kernel gives the peer's user and audit token; the token names one process (its pid cannot be reused
// under it), and Security gives that process's code signature. Nothing here trusts what the peer says about itself.

/// What the kernel says about the process at the other end.
public struct PeerCredentials: Hashable, Sendable {
    public var uid: uid_t
    public var pid: pid_t
    /// The audit token's 32 bytes, for `SecCodeCopyGuestWithAttributes`.
    public var auditToken: Data

    public init(uid: uid_t, pid: pid_t, auditToken: Data) { self.uid = uid; self.pid = pid; self.auditToken = auditToken }

    /// `SOL_LOCAL`: the level of the options of a Unix socket (`sys/un.h`).
    private static let level: Int32 = 0

    /// Reads them from a connected socket; nil when the kernel does not give them (the peer is gone already).
    public init?(socket descriptor: Int32) {
        var user: uid_t = 0, group: gid_t = 0
        guard getpeereid(descriptor, &user, &group) == 0 else { return nil }
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, Self.level, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == socklen_t(MemoryLayout<audit_token_t>.size) else { return nil }
        // The token's sixth value is the process id (`audit_token_to_pid`).
        self.init(uid: user, pid: pid_t(bitPattern: token.val.5), auditToken: withUnsafeBytes(of: &token) { Data($0) })
    }
}

/// The code signature of a process: valid when this value exists.
public struct CodeIdentity: Hashable, Sendable {
    /// The signature's identifier. For a signed app its bundle id; proven only together with `teamID` (anybody can sign
    /// ad hoc with any identifier).
    public var identifier: String
    /// The team of an Apple-issued certificate; nil for an ad-hoc signature.
    public var teamID: String?
    public var isAdHoc: Bool
    /// The main executable's path, with every link resolved.
    public var executable: String

    public init(identifier: String, teamID: String?, isAdHoc: Bool, executable: String) {
        self.identifier = identifier; self.teamID = teamID; self.isAdHoc = isAdHoc; self.executable = executable
    }
}

/// Which process may be at the other end.
public enum PeerPolicy: Hashable, Sendable {
    /// Signed with this identifier by this team's Apple certificate.
    case signed(identifier: String, team: String)
    /// Only for a build that is itself signed ad hoc (docs/history/DESIGN-mcp.md, ruling 7): exactly this executable, and, when
    /// given, the requirement the app's own sealed resources hold for it (its code hash).
    case adHoc(executable: String, requirement: String?)
    /// Nobody: this build's own signature says nothing to compare with.
    case nobody
}

public enum PeerCheck {
    public static let appIdentifier = "com.kdrtt.openorbital"
    public static let helperIdentifier = "com.kdrtt.openorbital.mcp"
    /// The helper's place in the app bundle, under `Contents`.
    public static let helperPath = "Helpers/openorbital-mcp"

    /// The requirement text for a signed peer; nil when the team id does not look like one (it goes into the text).
    public static func requirement(identifier: String, team: String) -> String? {
        func plain(_ text: String, _ extra: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 155 && text.unicodeScalars.allSatisfy { $0.isASCII && (extra.unicodeScalars.contains($0) || $0.properties.numericType != nil || ("a"..."z").contains($0) || ("A"..."Z").contains($0)) }
        }
        guard plain(identifier, ".-"), plain(team, "") else { return nil }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    // MARK: A peer

    /// The peer's running code, when its signature is valid now.
    private static func code(_ peer: PeerCredentials) -> SecCode? {
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: peer.auditToken] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        return code
    }

    /// Who the peer is by its code signature; nil when it has none that is valid.
    public static func identity(of peer: PeerCredentials) -> CodeIdentity? { code(peer).flatMap(identity) }

    private static func identity(_ code: SecCode) -> CodeIdentity? {
        var copy: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &copy) == errSecSuccess, let copy else { return nil }
        return identity(copy)
    }

    private static func identity(_ code: SecStaticCode) -> CodeIdentity? {
        var found: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &found) == errSecSuccess,
              let info = found as? [CFString: Any], let identifier = info[kSecCodeInfoIdentifier] as? String,
              let executable = info[kSecCodeInfoMainExecutable] as? URL, let path = realPath(executable.path) else { return nil }
        let flags = (info[kSecCodeInfoFlags] as? NSNumber)?.uint32Value ?? 0
        return CodeIdentity(identifier: identifier, teamID: info[kSecCodeInfoTeamIdentifier] as? String,
                            isAdHoc: flags & SecCodeSignatureFlags.adhoc.rawValue != 0, executable: path)
    }

    /// True when the peer is the same user and passes the policy. Slow (it reads the code's signature): never on the main
    /// thread.
    public static func allows(_ peer: PeerCredentials, _ policy: PeerPolicy, uid: uid_t = getuid()) -> Bool {
        guard peer.uid == uid, let code = code(peer) else { return false }
        func meets(_ text: String) -> Bool {
            var requirement: SecRequirement?
            return SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
                && requirement != nil && SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
        switch policy {
        case .signed(let identifier, let team): return requirement(identifier: identifier, team: team).map(meets) ?? false
        case .adHoc(let executable, let sealed):
            guard identity(code)?.executable == executable else { return false }
            return sealed.map(meets) ?? true
        case .nobody: return false
        }
    }

    // MARK: The two sides

    /// This process's own signature.
    public static func ownIdentity() -> CodeIdentity? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return identity(code)
    }

    /// What the app asks of a helper that connects: the helper of its own team or, for an ad-hoc build, the helper inside
    /// this very bundle with the code hash the bundle's seal holds.
    public static func policyForHelpers(own: CodeIdentity?) -> PeerPolicy {
        guard let own else { return .nobody }
        if let team = own.teamID { return .signed(identifier: helperIdentifier, team: team) }
        guard own.isAdHoc, let contents = contents(ofExecutable: own.executable, in: "MacOS"),
              let sealed = sealedRequirement(contents: contents, path: helperPath) else { return .nobody }
        return .adHoc(executable: contents.appendingPathComponent(helperPath).path, requirement: sealed)
    }

    /// What the helper asks of the app it connects to, so a process that made the socket first cannot pose as the app.
    public static func policyForApp(own: CodeIdentity?) -> PeerPolicy {
        guard let own else { return .nobody }
        if let team = own.teamID { return .signed(identifier: appIdentifier, team: team) }
        guard own.isAdHoc, let contents = contents(ofExecutable: own.executable, in: "Helpers") else { return .nobody }
        return .adHoc(executable: contents.appendingPathComponent("MacOS/OpenOrbital").path, requirement: nil)
    }

    /// `<bundle>/Contents` for an executable in `<bundle>/Contents/<folder>/`; nil elsewhere.
    static func contents(ofExecutable path: String, in folder: String) -> URL? {
        let place = URL(fileURLWithPath: path).deletingLastPathComponent()
        let contents = place.deletingLastPathComponent()
        guard place.lastPathComponent == folder, contents.lastPathComponent == "Contents" else { return nil }
        return contents
    }

    /// The requirement that the bundle's seal (`_CodeSignature/CodeResources`) holds for a piece of code inside it, read
    /// only when the whole seal is intact.
    static func sealedRequirement(contents: URL, path: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(contents.deletingLastPathComponent() as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
              let data = try? Data(contentsOf: contents.appendingPathComponent("_CodeSignature/CodeResources")),
              let seal = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entry = (seal["files2"] as? [String: Any])?[path] as? [String: Any] else { return nil }
        return entry["requirement"] as? String
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
