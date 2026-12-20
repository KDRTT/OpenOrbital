import Foundation
import Testing
@testable import OpenOrbitalMCP

/// scripts/build.sh puts the helper and its files where the helper looks for them (docs/history/DESIGN-mcp.md, 1.1 and 7.2).
/// The script itself is not run by the tests.
@Suite struct MCPBuildScriptTests {
    @Test func theBuildScriptBundlesEveryResourceAndSignsTheHelperFirst() throws {
        let script = try String(contentsOf: MCPFileLocations.repositoryRoot.appendingPathComponent("scripts/build.sh"), encoding: .utf8)
        #expect(script.contains("Contents/Helpers"))
        #expect(script.contains("Contents/Resources/MCP"))
        #expect(script.contains("--identifier com.kdrtt.openorbital.mcp"))
        for folder in ["guides", "schemas", "examples"] { #expect(script.contains("MCP/\(folder)")) }
        for entry in ResourceCatalog.entries where entry.folder == .examples { #expect(script.contains(entry.file)) }
        let signHelper = try #require(script.range(of: "--identifier com.kdrtt.openorbital.mcp"))
        let signApp = try #require(script.range(of: "--entitlements Resources/OpenOrbital.entitlements"))
        #expect(signHelper.lowerBound < signApp.lowerBound, "the helper is signed before the app seals it")
        // A helper with the process tests' hooks is never put in the app.
        let check = try #require(script.range(of: "grep -q OPENORBITAL_MCP_ \"$MCP_BIN\"")), copy = try #require(script.range(of: "ship \"$MCP_BIN\""))
        #expect(check.lowerBound < copy.lowerBound)
    }
}
