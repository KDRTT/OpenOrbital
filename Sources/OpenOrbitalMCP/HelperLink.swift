import Foundation

extension BridgeClient {
    /// The helper's way to the app: the user's socket, and only an app of the same signature behind it
    /// (docs/history/DESIGN-mcp.md 1.2). A debug build can be sent to a test's socket (`TestHooks`); a release build cannot.
    static func forHelper(_ content: MCPContent) -> BridgeClient {
        #if DEBUG
        if let client = TestHooks.client(content) { return client }
        #endif
        let policy = PeerCheck.policyForApp(own: PeerCheck.ownIdentity())
        return BridgeClient(places: MCPPaths.socketCandidates(), helper: BridgeBuild(version: content.version, build: content.build),
                            isStale: { content.isStale }, allows: { PeerCheck.allows($0, policy) })
    }
}

extension MCPContent {
    /// True when the app bundle around this helper is another version than the one this process was started from: the app
    /// was updated and the AI client still runs the old helper.
    var isStale: Bool {
        guard let infoPlist, let now = Self.version(infoPlist) else { return false }
        return now != (version, build)
    }
}
