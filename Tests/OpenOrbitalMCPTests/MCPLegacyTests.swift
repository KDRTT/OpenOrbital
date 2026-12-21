import Foundation
import Testing
@testable import OpenOrbitalMCP

/// The older handshake (`initialize`, `notifications/initialized`) for 2025-11-25, 2025-06-18 and 2025-03-26.
@Suite struct MCPLegacyTests {
    @Test(arguments: ProtocolVersions.legacy)
    func initializeAgreesOnTheRequestedRevision(_ version: String) throws {
        let client = MCPTestClient()
        let result = try #require(client.initialize(version)?.result)
        #expect(result["protocolVersion"] == .string(version))
        #expect(result.at("capabilities", "tools")?.objectValue != nil)
        #expect(result.at("serverInfo", "name") == "openorbital-mcp")
        #expect(result["instructions"]?.stringValue == ServerText.instructions)
        #expect(result["resultType"] == nil, "results of the older revisions have no resultType")
        #expect((result.at("serverInfo", "title") != nil) == (version != "2025-03-26"))

        let list = try #require(client.request("tools/list")?.result)
        #expect(list["resultType"] == nil)
        #expect(list["ttlMs"] == nil)
        #expect(list["_meta"] == nil)
        let tools = try #require(list["tools"]?.arrayValue)
        #expect(tools.count == 16)
        for tool in tools {
            #expect(tool.at("inputSchema", "type") == "object")
            #expect(tool.at("inputSchema", "oneOf") == nil, "no composition at the root before 2026-07-28")
            #expect(tool.at("annotations", "readOnlyHint")?.boolValue != nil)
        }
        let status = try #require(client.request("tools/call", ["name": "get_status", "arguments": [:]])?.result)
        #expect(status["isError"] == false)
        #expect(status.at("content", 1, "text")?.stringValue?.hasPrefix(UntrustedText.openTag) == true)
        if version == "2025-03-26" {
            #expect(tools.allSatisfy { $0["outputSchema"] == nil && $0["title"] == nil })
            #expect(status["structuredContent"] == nil, "2025-03-26 had no structuredContent: the JSON is in the text only")
        } else {
            #expect(tools.contains { $0["outputSchema"] != nil })
            #expect(status.at("structuredContent", "app", "reason") == "noAppLink")
        }
        #expect(client.request("ping")?.result == [:])
    }

    @Test func anUnknownRevisionIsAnsweredWithTheNewestOlderOne() throws {
        let client = MCPTestClient()
        #expect(client.initialize("2024-11-05")?.at("result", "protocolVersion") == "2025-11-25")
        let other = MCPTestClient()
        #expect(other.initialize("2026-07-28")?.at("result", "protocolVersion") == "2025-11-25")
    }

    @Test func initializeNeedsAProtocolVersion() {
        let client = MCPTestClient()
        #expect(client.request("initialize", ["capabilities": [:]])?.errorCode == -32602)
    }

    @Test func requestsBeforeTheHandshakeAreRefused() {
        let client = MCPTestClient()
        #expect(client.request("tools/list")?.errorCode == -32602)
        #expect(client.request("ping")?.errorCode == -32602)
    }

    @Test func discoverIsNotPartOfTheOlderRevisions() {
        let client = MCPTestClient()
        client.initialize("2025-11-25")
        #expect(client.request("server/discover")?.errorCode == -32601)
        // A modern request is still served by its own revision on the same connection.
        #expect(client.modern("server/discover")?.at("result", "resultType") == "complete")
    }

    @Test func aMissingResourceIsTheOlderCode() {
        let client = MCPTestClient()
        client.initialize("2025-06-18")
        #expect(client.request("resources/read", ["uri": "openorbital://nothing"])?.errorCode == -32002)
        #expect(client.request("resources/read", ["uri": "openorbital://guides/app.md"])?.at("result", "contents", 0, "mimeType") == "text/markdown")
    }

    @Test func titlesFollowTheRevision() throws {
        let old = MCPTestClient()
        old.initialize("2025-03-26")
        #expect(old.request("resources/list")?.at("result", "resources", 0, "title") == nil)
        #expect(old.request("prompts/list")?.at("result", "prompts", 0, "title") == nil)
        let newer = MCPTestClient()
        newer.initialize("2025-06-18")
        #expect(newer.request("resources/list")?.at("result", "resources", 0, "title") != nil)
        #expect(newer.request("prompts/list")?.at("result", "prompts", 0, "title") != nil)
    }

    @Test func theUnavailableToolsAnswerTheSameInTheOlderRevisions() {
        let client = MCPTestClient()
        client.initialize("2025-11-25")
        #expect(client.request("tools/call", ["name": "list_devices", "arguments": [:]])?.toolErrorCode == "noAppLink")
    }
}
