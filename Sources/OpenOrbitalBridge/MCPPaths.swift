import Foundation

/// Where the app's socket for the MCP helper is (docs/history/DESIGN-mcp.md 1.2). One function, used by both sides, so they
/// cannot disagree. The home folder comes from the user database, never from the environment: a client that starts the
/// helper cannot point it somewhere else.
public enum MCPPaths {
    public static let socketName = "app.sock"

    /// The places, in order: the user's Application Support folder, then the user's temporary folder (for a home folder
    /// whose path is too long for a socket). Only places whose path fits.
    public static func socketCandidates(home: String? = homeFolder(), temporary: String? = temporaryFolder()) -> [SocketPlace] {
        let first = home.map { SocketPlace(folder: URL(fileURLWithPath: $0).appendingPathComponent("Library/Application Support/OpenOrbital/MCP", isDirectory: true), name: socketName) }
        let second = temporary.map { SocketPlace(folder: URL(fileURLWithPath: $0).appendingPathComponent("OpenOrbital-MCP", isDirectory: true), name: socketName) }
        return [first, second].compactMap { $0 }.filter(\.fits)
    }

    public static func homeFolder() -> String? {
        var entry = passwd(), found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16 * 1024)
        guard getpwuid_r(getuid(), &entry, &buffer, buffer.count, &found) == 0, found != nil, let home = entry.pw_dir else { return nil }
        let path = String(cString: home)
        return path.hasPrefix("/") ? path : nil
    }

    /// The user's own temporary folder, as the system names it (`getconf DARWIN_USER_TEMP_DIR`).
    public static func temporaryFolder() -> String? {
        var buffer = [CChar](repeating: 0, count: 1024)
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard length > 1, length <= buffer.count else { return nil }
        return String(decoding: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
