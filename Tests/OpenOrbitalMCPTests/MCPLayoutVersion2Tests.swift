import Foundation
import OpenOrbitalCore
import Testing
@testable import OpenOrbitalMCP

/// Layouts of format version 2 (every screen of one app in one file) through the helper's offline tools.
@Suite struct MCPLayoutVersion2Tests {
    @Test func bothLayoutVersionsAreServedAndTheFirstStaysTheDefault() throws {
        let client = MCPTestClient()
        let plain = try MCPOfflineToolTests.structured(client, "get_recipe_format", ["kind": "layout", "part": "schema"])
        #expect(plain["formatVersion"] == 1 && plain["formatVersions"] == [1, 2])
        let format = try MCPOfflineToolTests.structured(client, "get_recipe_format", ["kind": "layout", "formatVersion": 2])
        #expect(format["formatVersion"] == 2 && format["formatVersions"] == [1, 2])
        #expect(format["resources"] == ["openorbital://guides/screen.md", "openorbital://schemas/layout-2.schema.json",
                                        "openorbital://examples/layout-2-example.openorbital-layout"])
        let schema = try String(contentsOf: MCPFileLocations.repositoryRoot.appendingPathComponent("Schemas/layout-2.schema.json"), encoding: .utf8)
        #expect(format["schema"] == (try JSONParser.parse(schema, maxDepth: 64)))
        #expect(format["guide"]?.stringValue?.contains("## Version 2: every screen of one app in one file") == true)
        let example = try #require(format.at("example", "untrusted")?.stringValue)
        #expect(try JSONParser.parse(example, maxDepth: 64)["version"] == 2)
        #expect(client.call("get_recipe_format", ["kind": "layout", "formatVersion": 3])?.toolErrorCode == "badArguments")
        #expect(LayoutFile.newestVersion == 2, "a version 3 needs its schema and example here")
    }

    @Test func theCheckSaysOnWhichScreenEachPointSits() throws {
        let client = MCPTestClient()
        let example = try MCPOfflineToolTests.fixture("layout-2-example.openorbital-layout")
        let checked = try MCPOfflineToolTests.structured(client, "validate_recipe", ["recipe": .string(example)])
        #expect(checked["valid"] == true && checked["kind"] == "layout" && checked["formatVersion"] == 2 && checked["device"] == "spaceMouseEnterprise")
        #expect(checked["screens"] == [["context": .null], ["context": "teach"], ["context": "run"]])
        let points = try #require(checked["sensitivePoints"]?.arrayValue)
        #expect(points.map { $0["screen"] } == [.null, .null, "teach", "teach", "run"])
        #expect(points.map { $0["kind"] } == ["opensLink", "keystrokeToOtherApp", "keystrokeToOtherApp", "keystrokeToOtherApp", "systemAction"])
        // A version 1 file says its version and no screens.
        let one = try MCPOfflineToolTests.structured(client, "validate_recipe", ["recipe": .string(try MCPOfflineToolTests.fixture("layout-1-example.openorbital-layout"))])
        #expect(one["formatVersion"] == 1 && one["screens"] == nil && one.at("sensitivePoints", 0, "screen") == nil)
    }

    @Test func aRefusalNamesTheScreenInItsPath() throws {
        let client = MCPTestClient()
        let bad = #"{"format":"openorbital.layout","version":2,"app":"com.example.robotarm","device":"spaceMouseEnterprise","screens":[{"blocks":[]},{"context":"teach","blocks":[{"kind":"action","keys":[2,9]}]}]}"#
        let result = try MCPOfflineToolTests.structured(client, "validate_recipe", ["recipe": .string(bad)])
        #expect(result["valid"] == false && result["kind"] == "layout")
        #expect(result.at("error", "code") == "bad-block-keys" && result.at("error", "path") == "screens[1].blocks[0].keys")
        let twice = #"{"format":"openorbital.layout","version":2,"app":"com.example.robotarm","device":"spaceMouseEnterprise","screens":[{},{}]}"#
        let second = try MCPOfflineToolTests.structured(client, "validate_recipe", ["recipe": .string(twice)])
        #expect(second.at("error", "code") == "missing" && second.at("error", "path") == "screens[1].context")
    }

    /// The check and the sheet show the same points: one collector for the whole file, a chain across screens once, with
    /// the screens it spans, and the notes of library blocks no screen uses.
    @Test func theCheckSeesAChainAcrossScreensOnce() throws {
        let client = MCPTestClient()
        let spread = #"{"format":"openorbital.layout","version":2,"app":"com.example.robotarm","device":"spaceMouseEnterprise","screens":[{"blocks":[{"kind":"action","keys":[1],"actions":{"1":"open:com.apple.Terminal"}}]},{"context":"a","blocks":[{"kind":"action","keys":[2],"actions":{"2":"key:cmd+v"}}]},{"context":"b","blocks":[{"kind":"action","keys":[3],"actions":{"3":"key:return"}}]}],"builtBlocks":[{"id":"b-p","name":"P","behaviour":{"action":"key:cmd+v"}},{"id":"b-r","name":"R","behaviour":{"action":"key:return"}}]}"#
        let checked = try MCPOfflineToolTests.structured(client, "validate_recipe", ["recipe": .string(spread)])
        let points = try #require(checked["sensitivePoints"]?.arrayValue)
        #expect(points.first?["kind"] == "canPasteAndRun" && points.first?["severity"] == "risky" && points.first?["screens"] == ["a", "b"])
        #expect(points.first?.at("steps", 0, "where") == "screen a: key 2")
        #expect(points.filter { $0["kind"] == "canPasteAndRun" }.count == 1)
        #expect(points.contains { $0["kind"] == "opens" && $0["screen"] == .null })
    }
}

