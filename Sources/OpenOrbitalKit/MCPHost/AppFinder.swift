import AppKit

/// Finds installed apps by name, for `list_apps` (docs/history/DESIGN-mcp.md 3.4): the assistant needs an app's exact bundle id.
/// It looks only at the names in the Applications folders, gives at most ten, and never a path.
public struct AppFinder: Sendable {
    public struct Found: Hashable, Sendable {
        public var bundleID: String
        public var name: String
    }

    public static let limit = 10
    let folders: [URL]
    /// When to stop looking, in seconds.
    let within: TimeInterval

    public init(folders: [URL] = AppFinder.applicationFolders, within: TimeInterval = 2) { self.folders = folders; self.within = within }

    public static var applicationFolders: [URL] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"].map { URL(fileURLWithPath: $0) }
            + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Apps whose shown name holds `query`, ignoring case and accents: names that start with it first, then by name.
    public func search(_ query: String) -> [Found] {
        let end = ProcessInfo.processInfo.systemUptime + within
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var found: [Found] = [], seen = Set<String>()
        for folder in folders {
            for file in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() where file.hasSuffix(".app") {
                guard ProcessInfo.processInfo.systemUptime < end else { break }
                let url = folder.appendingPathComponent(file)
                let shown = FileManager.default.displayName(atPath: url.path)
                let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
                guard name.range(of: query, options: options) != nil || file.dropLast(4).range(of: query, options: options) != nil,
                      let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any], let id = info["CFBundleIdentifier"] as? String,
                      LayoutValidator.isAllowedBundleID(id), seen.insert(id.lowercased()).inserted else { continue }
                found.append(Found(bundleID: id, name: name))
            }
        }
        func starts(_ app: Found) -> Bool { app.name.range(of: query, options: options.union(.anchored)) != nil }
        return Array(found.sorted { starts($0) != starts($1) ? starts($0) : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.prefix(Self.limit))
    }
}
