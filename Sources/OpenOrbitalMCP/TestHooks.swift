#if DEBUG
import Foundation

// For the tests of the helper process only (docs/history/DESIGN-mcp.md 7.4), and compiled out of release builds: the whole file is
// inside `#if DEBUG`. `MCPPackageTests` checks that, `scripts/build.sh` refuses a helper that holds these names.
enum TestHooks {
    /// The socket of a test's stand-in for the app, and whether any process of this user may serve it.
    static let socketName = "OPENORBITAL_MCP_SOCKET"
    static let peerName = "OPENORBITAL_MCP_TEST_PEER"

    static func client(_ content: MCPContent) -> BridgeClient? {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment[socketName], path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path)
        let place = SocketPlace(folder: url.deletingLastPathComponent(), name: url.lastPathComponent)
        let anyPeer = environment[peerName] == "1"
        let policy = PeerCheck.policyForApp(own: PeerCheck.ownIdentity())
        return BridgeClient(places: [place], helper: BridgeBuild(version: content.version, build: content.build), isStale: { content.isStale },
                            allows: { anyPeer || PeerCheck.allows($0, policy) })
    }
}
#endif
