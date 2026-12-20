import Foundation
import Testing
@testable import OpenOrbitalBridge

/// Who is at the other end (docs/history/DESIGN-mcp.md 1.2). The peer here is the test process itself, over a real socket pair;
/// the helper and the app as separate, really signed processes are in `MCPHelperProcessTests`.
@Suite struct PeerCheckTests {
    private static func ownCredentials() throws -> PeerCredentials {
        var pair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { pair.forEach { close($0) } }
        return try #require(PeerCredentials(socket: pair[0]))
    }

    @Test func theKernelNamesThePeer() throws {
        let peer = try Self.ownCredentials()
        #expect(peer.uid == getuid() && peer.pid == getpid() && peer.auditToken.count == 32)
    }

    @Test func thePeersSignatureIsReadFromItsTokenAndEveryOtherPolicyRefuses() throws {
        let peer = try Self.ownCredentials()
        let own = try #require(PeerCheck.ownIdentity()), seen = try #require(PeerCheck.identity(of: peer))
        #expect(own == seen)
        #expect(PeerCheck.allows(peer, .adHoc(executable: own.executable, requirement: nil)))
        #expect(!PeerCheck.allows(peer, .adHoc(executable: own.executable, requirement: nil), uid: getuid() + 1), "another user")
        #expect(!PeerCheck.allows(peer, .adHoc(executable: "/usr/bin/true", requirement: nil)))
        #expect(!PeerCheck.allows(peer, .adHoc(executable: own.executable, requirement: "cdhash H\"0000000000000000000000000000000000000000\"")))
        #expect(!PeerCheck.allows(peer, .adHoc(executable: own.executable, requirement: "not a requirement")))
        #expect(!PeerCheck.allows(peer, .signed(identifier: PeerCheck.helperIdentifier, team: "ABCDE12345")))
        #expect(!PeerCheck.allows(peer, .nobody))
        var forged = peer
        forged.auditToken = Data(repeating: 0, count: 32)
        #expect(!PeerCheck.allows(forged, .adHoc(executable: own.executable, requirement: nil)), "a token that names nobody")
    }

    @Test func theRequirementTakesOnlyPlainNames() {
        #expect(PeerCheck.requirement(identifier: "com.kdrtt.openorbital.mcp", team: "ABCDE12345")
            == "identifier \"com.kdrtt.openorbital.mcp\" and anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\"")
        for team in ["", "A\" or true", "A B", "Ａ1"] { #expect(PeerCheck.requirement(identifier: "x", team: team) == nil, "\(team)") }
        #expect(PeerCheck.requirement(identifier: "x\" or \"", team: "ABCDE12345") == nil)
    }

    @Test func thePolicyFollowsThisBuildsOwnSignature() {
        let signed = CodeIdentity(identifier: PeerCheck.appIdentifier, teamID: "ABCDE12345", isAdHoc: false,
                                  executable: "/Applications/OpenOrbital.app/Contents/MacOS/OpenOrbital")
        #expect(PeerCheck.policyForHelpers(own: signed) == .signed(identifier: PeerCheck.helperIdentifier, team: "ABCDE12345"))
        #expect(PeerCheck.policyForApp(own: signed) == .signed(identifier: PeerCheck.appIdentifier, team: "ABCDE12345"))
        // Neither a team nor ad hoc (a certificate of one's own), no signature, or an ad-hoc build outside a bundle: nobody.
        var other = signed
        other.teamID = nil
        #expect(PeerCheck.policyForHelpers(own: other) == .nobody && PeerCheck.policyForApp(own: other) == .nobody)
        #expect(PeerCheck.policyForHelpers(own: nil) == .nobody && PeerCheck.policyForApp(own: nil) == .nobody)
        let loose = CodeIdentity(identifier: "openorbital-mcp", teamID: nil, isAdHoc: true, executable: "/tmp/openorbital-mcp")
        #expect(PeerCheck.policyForApp(own: loose) == .nobody && PeerCheck.policyForHelpers(own: loose) == .nobody)
        let inside = CodeIdentity(identifier: PeerCheck.helperIdentifier, teamID: nil, isAdHoc: true,
                                  executable: "/x/OpenOrbital.app/Contents/Helpers/openorbital-mcp")
        #expect(PeerCheck.policyForApp(own: inside) == .adHoc(executable: "/x/OpenOrbital.app/Contents/MacOS/OpenOrbital", requirement: nil))
    }
}
