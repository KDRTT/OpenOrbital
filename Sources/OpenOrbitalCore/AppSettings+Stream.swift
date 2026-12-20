import Foundation

// What the user decided about the motion stream (docs/DESIGN-motion-stream.md, "The server"): the programs without a recipe
// that may connect, which apps also receive behind another app, and SolidCraft's older port.

/// A program the user let receive the cap's movement. Either this very executable with this very code (`team` nil), or every
/// program that Apple's certificate shows to be of `team` with this identifier, so an update of a signed app does not ask
/// again.
public struct StreamApproval: Hashable, Sendable, Identifiable {
    /// The hash of the program's code as macOS states it (`kSecCodeInfoUnique`), in hex; for a team's program the code that
    /// was allowed (shown, not compared).
    public var codeHash: String
    /// The executable's path (for a team's program: where it ran when it was allowed).
    public var path: String
    public var date: Date
    /// The developer team proven by an Apple-issued certificate, and the signature's identifier.
    public var team: String?
    public var identifier: String?

    /// The stored entry's key: one for each program, so the same code at two paths is kept twice.
    public var id: String { team.map { "team:\($0) \(identifier ?? "")" } ?? codeHash + " " + path }

    public init(codeHash: String, path: String, date: Date, team: String? = nil, identifier: String? = nil) {
        self.codeHash = codeHash; self.path = path; self.date = date; self.team = team; self.identifier = team == nil ? nil : identifier
    }

    /// What the user calls the program: the app's name for one in an app bundle, else the executable's file name.
    public static func name(ofPath path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let app = parts.last(where: { $0.hasSuffix(".app") && $0.count > 4 }) { return String(app.dropLast(4)) }
        return parts.last ?? path
    }
}

public extension AppSettings {
    static let streamApprovedKey = "stream.approved"
    static let navBridgePortKey = "navBridgePort"

    /// The programs the user approved, oldest first. Never in a backup: only the user, on this Mac, lets a program in.
    /// An entry written before 2026-12-16 is keyed by its hash alone and has no `hash` field.
    var streamApproved: [StreamApproval] {
        let stored = defaults.dictionary(forKey: Self.streamApprovedKey) ?? [:]
        return stored.compactMap { key, value in
            guard let entry = value as? [String: Any], let path = entry["path"] as? String, let date = entry["date"] as? Date else { return nil }
            let approval = StreamApproval(codeHash: entry["hash"] as? String ?? key, path: path, date: date,
                                          team: entry["team"] as? String, identifier: entry["identifier"] as? String)
            // A team's entry needs its identifier.
            return approval.team != nil && approval.identifier == nil ? nil : approval
        }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    func approveStream(_ approval: StreamApproval) {
        var stored = defaults.dictionary(forKey: Self.streamApprovedKey) ?? [:]
        // The older form of the same program goes, so it is listed once.
        stored = stored.filter { key, value in
            !((value as? [String: Any])?["hash"] == nil && approval.team == nil && key == approval.codeHash
              && ((value as? [String: Any])?["path"] as? String) == approval.path)
        }
        var entry: [String: Any] = ["hash": approval.codeHash, "path": approval.path, "date": approval.date]
        if let team = approval.team, let identifier = approval.identifier { entry["team"] = team; entry["identifier"] = identifier }
        stored[approval.id] = entry
        defaults.set(stored, forKey: Self.streamApprovedKey)
    }

    func withdrawStream(_ approval: StreamApproval) {
        var stored = defaults.dictionary(forKey: Self.streamApprovedKey) ?? [:]
        stored[approval.id] = nil
        // An entry of the older form, keyed by its hash.
        if approval.team == nil, ((stored[approval.codeHash] as? [String: Any])?["path"] as? String) == approval.path { stored[approval.codeHash] = nil }
        if stored.isEmpty { defaults.removeObject(forKey: Self.streamApprovedKey) } else { defaults.set(stored, forKey: Self.streamApprovedKey) }
    }

    /// Stored in users' settings: never change it.
    static func streamBackgroundKey(app: String) -> String { "stream.app.\(app).background" }

    /// "Also in the background" as the user set it; nil: the recipe's own default (`motion.background`).
    func streamBackground(app: String) -> Bool? { defaults.object(forKey: Self.streamBackgroundKey(app: app)) as? Bool }
    func setStreamBackground(_ value: Bool, app: String) { defaults.set(value, forKey: Self.streamBackgroundKey(app: app)) }

    /// SolidCraft's navigation bridge also listens on 127.0.0.1:8765, for a SolidCraft that does not use the socket yet. On
    /// by default (ruling 1 of the design).
    var navBridgePort: Bool {
        get { defaults.object(forKey: Self.navBridgePortKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.navBridgePortKey) }
    }
}
