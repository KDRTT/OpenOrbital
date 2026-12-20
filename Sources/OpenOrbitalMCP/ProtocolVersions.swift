import Foundation

// The MCP revisions the helper speaks (docs/history/DESIGN-mcp.md, 1.5, and its fact check of 2026-12-13). Modern: 2026-07-28,
// stateless, version and capabilities in each request's `_meta`. Legacy: the `initialize` handshake of 2025-11-25,
// 2025-06-18 and 2025-03-26.

public enum ProtocolVersions {
    public static let modern = ["2026-07-28"]
    public static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26"]
    /// Newest first: the `supported` list of UnsupportedProtocolVersionError and `supportedVersions` of server/discover.
    public static let supported = modern + legacy
    /// What `initialize` answers when the client asks for a revision the helper does not know (the legacy rule: the
    /// server proposes the newest it supports).
    public static let newestLegacy = "2025-11-25"

    public static func features(_ version: String) -> ProtocolFeatures {
        ProtocolFeatures(
            modern: modern.contains(version),
            titles: version != "2025-03-26",
            structuredContent: version != "2025-03-26",
            compositionAtRoot: modern.contains(version))
    }
}

/// What a revision has, as far as this server's answers differ.
public struct ProtocolFeatures: Sendable, Equatable {
    /// `resultType`, `serverInfo` in each result's `_meta`, `ttlMs` and `cacheScope`.
    public let modern: Bool
    /// `title` on tools, resources, prompts and the server's identity (2025-06-18 and later).
    public let titles: Bool
    /// `outputSchema` and `structuredContent` (2025-06-18 and later).
    public let structuredContent: Bool
    /// Any JSON Schema keyword at the root of an `inputSchema` (2026-07-28).
    public let compositionAtRoot: Bool
}

/// JSON-RPC and MCP error codes the server uses.
public enum RPCError {
    public static let parse = -32700
    public static let invalidRequest = -32600
    public static let methodNotFound = -32601
    public static let invalidParams = -32602
    public static let unsupportedProtocolVersion = -32022
    /// Resource not found before 2026-07-28 (that revision uses -32602).
    public static let legacyResourceNotFound = -32002
}
