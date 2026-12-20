import Foundation
import Testing
@testable import OpenOrbitalMCP

/// Release review (2026-12-20), finding 8: the MCP helper's contract with assistants. Every tool's input and output schema
/// is stored in `Tests/Fixtures/mcp/tool-schemas.json` and compared byte for byte, like `releasedIdentifiersNeverChange`:
/// a change to a schema is made on purpose, by writing the file again
/// (`OPENORBITAL_WRITE_TOOL_SCHEMAS=1 swift test --filter MCPContractTests`) and saying why in the commit. And the error
/// codes docs/recipes/mcp.md calls stable are the server's.
struct MCPContractTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let snapshot = root.appendingPathComponent("Tests/Fixtures/mcp/tool-schemas.json")

    /// One line per tool, in the catalog's order: its name, `inputSchema` and `outputSchema` (null when it has none).
    static func snapshotText() -> String {
        let lines = ToolCatalog.all.map { tool in
            JSONValue.string(tool.name).serialized() + ": "
                + JSONValue.object(JSONObject(["inputSchema": tool.inputSchema, "outputSchema": tool.outputSchema ?? .null])).serialized()
        }
        return "{\n" + lines.joined(separator: ",\n") + "\n}\n"
    }

    @Test func everyToolsSchemasAreTheStoredOnes() throws {
        let text = Self.snapshotText()
        if ProcessInfo.processInfo.environment["OPENORBITAL_WRITE_TOOL_SCHEMAS"] == "1" {
            try Data(text.utf8).write(to: Self.snapshot)
        }
        let stored = try String(contentsOf: Self.snapshot, encoding: .utf8)
        #expect(stored == text, "a tool's schema changed: if on purpose, write the file again (see this test's comment)")
        // The file is JSON, and names every tool once.
        let object = try #require(try JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [String: Any])
        #expect(Set(object.keys) == Set(ToolCatalog.all.map(\.name)) && object.count == ToolCatalog.all.count)
    }

    /// The codes docs/recipes/mcp.md promises not to change. A client may key on them; every other code may change, and a
    /// client treats a code it does not know as `failed`.
    static let stableCodes: [String] = [
        "appUnreachable", "notTrusted", "restartClient", "busy", "timedOut", "failed", "unknownOperation", "notYetAvailable",
        "noAppLink", "tooManyRequests", "rateLimited", "tooBig", "badArguments", "unknownDevice", "unknownRecipe", "notEligible",
        "noScreen", "validationFailed", "invalidRecipe", "invalidLayout", "tooManyProposals", "declinedRecently", "inReview",
        "alreadyAdded", "otherKind", "clash", "cannotAdd", "appMismatch", "assistantsOff", "unknownProposal", "unknownBlock",
        "declined",
    ]

    /// Codes that exist today and may change: they belong to parts that are new or temporary.
    static let mayChangeCodes: [String] = [
        "deviceRecipesLater", "unknownKeptLink", "misplacedKeptLink", "unknownWatch", "sessionBusy", "addingDevice", "notAskedAgain",
        "appNotRunningTarget", "requestOpen", "requestExpired", "unknownRequest", "missingFile",
    ]

    @Test func theStableCodesAreTheServersAndTheGuideListsThem() throws {
        // Every code the server has a sentence for is in one list or the other, and no code is in both.
        let known = Set(ServerText.sentences.keys).union(["noAppLink", "missingFile"])
        #expect(Set(Self.stableCodes).union(Self.mayChangeCodes) == known,
                "unlisted: \(known.subtracting(Self.stableCodes).subtracting(Self.mayChangeCodes).sorted())")
        #expect(Set(Self.stableCodes).isDisjoint(with: Self.mayChangeCodes))
        // The guide names each, in its own list.
        let guide = try String(contentsOf: Self.root.appendingPathComponent("docs/recipes/mcp.md"), encoding: .utf8)
        let start = try #require(guide.range(of: "\n## Error codes\n"))
        let section = guide[start.upperBound...].prefix { _ in true }
        let stablePart = try #require(section.range(of: "**May change**")).lowerBound
        for code in Self.stableCodes { #expect(section[..<stablePart].contains("`\(code)`"), "\(code)") }
        for code in Self.mayChangeCodes { #expect(section[stablePart...].contains("`\(code)`"), "\(code)") }
    }
}
