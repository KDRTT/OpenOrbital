import Foundation
import OpenOrbitalCore
import OpenOrbitalDrawing
import Testing
@testable import OpenOrbitalMCP

/// The four tools that work without the app, good and bad input, and their results against their own outputSchema.
@Suite struct MCPOfflineToolTests {
    static let fixtures = MCPFileLocations.repositoryRoot.appendingPathComponent("Tests/Fixtures/recipes")

    static func fixture(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
    }

    /// Calls a tool and checks the shape every successful result has.
    static func structured(_ client: MCPTestClient, _ tool: String, _ arguments: JSONValue) throws -> JSONValue {
        let answer = try #require(client.call(tool, arguments))
        let result = try #require(answer.result, "\(answer.serialized())")
        #expect(result["isError"] == false)
        let value = try #require(result["structuredContent"])
        // The structured result fits the tool's own outputSchema.
        let schema = try #require(ToolCatalog.tool(named: tool)?.outputSchema)
        #expect(SchemaCheck.problem(value, schema) == nil, "\(tool): \(SchemaCheck.problem(value, schema) ?? "")")
        // Two text blocks: fixed server text, then the same JSON, escaped, inside the data tags.
        #expect(result.at("content", 0, "text") == .string(ServerText.resultLead(tool)))
        let block = try #require(result.at("content", 1, "text")?.stringValue)
        #expect(block.hasPrefix(UntrustedText.openTag) && block.hasSuffix(UntrustedText.closeTag))
        let inner = String(block.dropFirst(UntrustedText.openTag.count).dropLast(UntrustedText.closeTag.count))
        #expect(!inner.contains("<") && !inner.contains(">") && !inner.contains("&"))
        #expect(try JSONParser.parse(inner, maxDepth: 64) == value)
        return value
    }

    // MARK: get_status

    @Test func statusSaysThereIsNoAppLinkAndWhatWorks() throws {
        let client = MCPTestClient()
        let status = try Self.structured(client, "get_status", [:])
        #expect(status.at("app", "reachable") == false)
        #expect(status.at("app", "reason") == "noAppLink")
        #expect(status["canDo"] == ["formats", "validate", "icons"])
        #expect(status["needsApp"]?.arrayValue?.contains("devices") == true)
        #expect(status["cannotDo"]?.arrayValue?.contains("install") == true)
        #expect(status.at("helper", "name") == "openorbital-mcp")
        #expect(status.at("helper", "version")?.stringValue?.isEmpty == false)
        #expect(client.call("get_status", ["verbose": true])?.toolErrorCode == "badArguments")
        #expect(client.call("get_status", nil)?.result?["isError"] == false, "arguments may be left out")
    }

    // MARK: get_recipe_format

    @Test(arguments: ["app", "device"])
    func recipeFormatGivesTheRepositorysGuideSchemaAndExample(_ kind: String) throws {
        let client = MCPTestClient()
        let format = try Self.structured(client, "get_recipe_format", ["kind": .string(kind)])
        let root = MCPFileLocations.repositoryRoot
        #expect(format["guide"]?.stringValue == (try String(contentsOf: root.appendingPathComponent("docs/recipes/\(kind).md"), encoding: .utf8)))
        let schemaText = try String(contentsOf: root.appendingPathComponent("Schemas/recipe-\(kind)-1.schema.json"), encoding: .utf8)
        #expect(format["schema"] == (try JSONParser.parse(schemaText, maxDepth: 64)))
        // The example is a recipe: one untrusted value holding the file's JSON.
        let example = try #require(format.at("example", "untrusted")?.stringValue)
        #expect(try JSONParser.parse(example, maxDepth: 64)["kind"] == .string(kind))
        #expect(format.at("example", "altered") == nil)
        #expect(format["formatVersion"] == 1)
        #expect(format["resources"]?.arrayValue?.count == 3)

        let schemaOnly = try Self.structured(client, "get_recipe_format", ["kind": .string(kind), "part": "schema"])
        #expect(schemaOnly["schema"] != nil && schemaOnly["guide"] == nil && schemaOnly["example"] == nil)
    }

    @Test func theLayoutFormatGivesTheSchemaAndTheExample() throws {
        let client = MCPTestClient()
        let format = try Self.structured(client, "get_recipe_format", ["kind": "layout"])
        let root = MCPFileLocations.repositoryRoot
        let schemaText = try String(contentsOf: root.appendingPathComponent("Schemas/layout-1.schema.json"), encoding: .utf8)
        #expect(format["schema"] == (try JSONParser.parse(schemaText, maxDepth: 64)))
        #expect(format["guide"]?.stringValue == (try String(contentsOf: root.appendingPathComponent("docs/recipes/screen.md"), encoding: .utf8)))
        let example = try #require(format.at("example", "untrusted")?.stringValue)
        #expect(try JSONParser.parse(example, maxDepth: 64)["format"] == "openorbital.layout")
        #expect(format["resources"] == ["openorbital://guides/screen.md", "openorbital://schemas/layout-1.schema.json", "openorbital://examples/layout-1-example.openorbital-layout"])
        // The example passes the validator, for the default device.
        let checked = try Self.structured(client, "validate_recipe", ["recipe": .string(example)])
        #expect(checked["valid"] == true, "\(checked.serialized())")
        #expect(checked["kind"] == "layout")
        #expect(checked["device"] == "spaceMouseEnterprise")
    }

    /// Version 1 stays the answer to a plain call; 2 is served when asked for, and the guide documents both.
    @Test func appRecipesAreServedInBothFormatVersions() throws {
        let client = MCPTestClient()
        for version in [1, 2] {
            let format = try Self.structured(client, "get_recipe_format", version == 1 ? ["kind": "app"] : ["kind": "app", "formatVersion": 2])
            #expect(format["formatVersion"] == .int(version) && format["formatVersions"] == [1, 2])
            #expect(format["guide"]?.stringValue?.contains("Format version 2: the motion stream") == true)
            let schema = try String(contentsOf: MCPFileLocations.repositoryRoot.appendingPathComponent("Schemas/recipe-app-\(version).schema.json"), encoding: .utf8)
            #expect(format["schema"] == (try JSONParser.parse(schema, maxDepth: 64)))
            let example = try #require(format.at("example", "untrusted")?.stringValue)
            #expect(try JSONParser.parse(example, maxDepth: 64)["formatVersion"] == .int(version))
            let checked = try Self.structured(client, "validate_recipe", ["recipe": .string(example)])
            #expect(checked["valid"] == true)
        }
        #expect(RecipeValidator.currentVersion == 2, "a version 3 needs its schema and example here")
    }

    /// Each kind's example passes the check the app runs, and its answer fits the tool's schema (`structured`).
    @Test(arguments: ["device", "icons", "language"]) func everyOtherKindIsServedAndValidates(_ kind: String) throws {
        let client = MCPTestClient()
        let format = try Self.structured(client, "get_recipe_format", ["kind": .string(kind)])
        #expect(format["guide"] != nil && format["schema"] != nil && format["formatVersions"] == [1])
        let example = try #require(format.at("example", "untrusted")?.stringValue)
        let checked = try Self.structured(client, "validate_recipe", ["recipe": .string(example)])
        #expect(checked["valid"] == true && checked["kind"] == .string(kind), "\(checked.serialized())")
        if kind == "language" { #expect(checked.at("sensitivePoints", 0, "kind") == "changesAppTexts" && checked.at("sensitivePoints", 0, "language") == "nl") }
        if kind == "device" { #expect(checked["note"]?.stringValue?.contains("cannot add a device recipe") == !RecipeInbox.acceptsDeviceRecipes) }
        #expect(client.call("get_recipe_format", ["kind": .string(kind), "formatVersion": 2])?.toolErrorCode == "badArguments")
    }

    @Test func unknownFormatsAreRefused() {
        let client = MCPTestClient()
        for arguments: JSONValue in [["kind": "app", "formatVersion": 3], ["kind": "plugin"], [:], ["kind": "app", "part": "code"]] {
            #expect(client.call("get_recipe_format", arguments)?.toolErrorCode == "badArguments")
        }
    }

    @Test func aBundleWithoutItsFilesSaysSo() {
        let client = MCPTestClient(content: .empty)
        #expect(client.call("get_recipe_format", ["kind": "app"])?.toolErrorCode == "missingFile")
        #expect(client.call("search_icons", ["query": "play"])?.toolErrorCode == "missingFile")
        #expect(client.modern("resources/list")?.at("result", "resources") == [])
        #expect(client.call("validate_recipe", ["recipe": "{}"])?.result?["isError"] == false, "validation needs no file")
    }

    // MARK: validate_recipe

    @Test(arguments: ["app-1-robotarm.openorbital-recipe", "device-1-sixkeys.openorbital-recipe"])
    func theExamplesAreValidAsTextAndAsObject(_ file: String) throws {
        let client = MCPTestClient()
        let text = try Self.fixture(file)
        let asText = try Self.structured(client, "validate_recipe", ["recipe": .string(text)])
        let asObject = try Self.structured(client, "validate_recipe", ["recipe": try JSONParser.parse(text, maxDepth: 64)])
        #expect(asText == asObject)
        #expect(asText["valid"] == true)
        #expect(asText["checkedAgainstInstalled"] == false)
        #expect(asText["isUpdate"] == nil, "offline, the helper cannot know")
        let direct = try RecipeValidator.read(Data(text.utf8), source: .user)
        #expect(asText["id"] == .string(direct.id))
        #expect(asText.at("name", "untrusted") == .string(direct.recipe.header.name))
        #expect(asText["sensitivePoints"]?.arrayValue?.count == direct.sensitivePoints.count)
    }

    @Test func aDeviceRecipeSaysItReadsTheDeviceAndThatItCannotBeAddedYet() throws {
        let client = MCPTestClient()
        let result = try Self.structured(client, "validate_recipe", ["recipe": .string(try Self.fixture("device-1-sixkeys.openorbital-recipe"))])
        let points = try #require(result["sensitivePoints"]?.arrayValue)
        #expect(points.contains { $0["kind"] == "readsDevice" && $0["text"] == "It reads the device 0x1209:0x0001 page 0xFF00." })
        #expect(result["note"]?.stringValue?.contains("reads the device with this recipe once the user has added it") == true)
    }

    @Test func aRefusedRecipeGivesCodePathAndAnUntrustedSentence() throws {
        let client = MCPTestClient()
        var recipe = try #require(try JSONParser.parse(try Self.fixture("device-1-sixkeys.openorbital-recipe"), maxDepth: 64).objectValue)
        recipe["settingsKey"] = "spaceMouseEnterprise"
        let result = try Self.structured(client, "validate_recipe", ["recipe": .object(recipe)])
        #expect(result["valid"] == false)
        #expect(result.at("error", "code") == "reserved-settings-key")
        #expect(result.at("error", "path") == "settingsKey")
        #expect(result.at("error", "message", "untrusted")?.stringValue?.contains("reserved") == true)
        #expect(result["note"] == .string(ServerText.invalidNote))
        #expect(result["sensitivePoints"] == nil)
    }

    @Test func numbersReachTheValidatorAsWritten() throws {
        let client = MCPTestClient()
        // A float where an integer belongs is refused (A6: integers as written), whether the recipe is text or an object.
        let text = try Self.fixture("app-1-robotarm.openorbital-recipe").replacingOccurrences(of: "\"formatVersion\": 1", with: "\"formatVersion\": 1.0")
        #expect(text.contains("1.0"))
        let asText = try Self.structured(client, "validate_recipe", ["recipe": .string(text)])
        let asObject = try Self.structured(client, "validate_recipe", ["recipe": try JSONParser.parse(text, maxDepth: 64)])
        #expect(asText == asObject)
        #expect(asText.at("error", "code") == "wrong-type")
        #expect(asText.at("error", "path") == "formatVersion")
    }

    /// Every refusal carries Core's own code and path: each case is checked against what Core says for the same bytes.
    @Test func refusalsPassCoresCodeAndPathThrough() throws {
        let client = MCPTestClient()
        let sixKeys = try Self.fixture("device-1-sixkeys.openorbital-recipe")
        let cases: [String] = [
            "not json", "[1,2]", #"{"format":"something.else"}"#,
            #"{"format":"openorbital.recipe","kind":"app","formatVersion":3}"#,
            #"{"format":"openorbital.recipe","kind":"app","formatVersion":1.0}"#,
            #"{"format":"openorbital.recipe","kind":"language","formatVersion":1}"#,
            #"{"format":"openorbital.recipe","kind":"app","formatVersion":1,"id":"openorbital.mine","name":"x"}"#,
            #"{"format":"openorbital.recipe","kind":"app","formatVersion":1,"id":"Bad Id","name":"x"}"#,
            String(repeating: "[", count: 40) + String(repeating: "]", count: 40),
            sixKeys.replacingOccurrences(of: "\"vendorId\": \"0x1209\"", with: "\"vendorId\": \"0x05AC\""),
            sixKeys.replacingOccurrences(of: "\"settingsKey\": \"exampleSixKeys\"", with: "\"settingsKey\": \"spaceMouseEnterprise\""),
            sixKeys.replacingOccurrences(of: "\"usagePage\": \"0xFF00\"", with: "\"usagePage\": \"0x0001\", \"usage\": \"0x0006\""),
        ]
        var codes = Set<String>()
        for text in cases {
            let core: RecipeError
            do {
                _ = try RecipeValidator.read(Data(text.utf8), source: .user)
                Issue.record("valid: \(text.prefix(60))")
                continue
            } catch let error as RecipeError { core = error }
            let result = try Self.structured(client, "validate_recipe", ["recipe": .string(text)])
            #expect(result.at("error", "code") == .string(core.code), "\(text.prefix(60))")
            #expect(result.at("error", "path") == (core.path.map { JSONValue.string($0) } ?? .null))
            codes.insert(core.code)
        }
        #expect(codes.contains("apple-device"), "stage D's new code passes through: \(codes)")
        #expect(codes.count >= 10)
    }

    @Test func layoutRefusalsPassCoresCodeThrough() throws {
        let client = MCPTestClient()
        let example = try Self.fixture("layout-1-example.openorbital-layout")
        let cases = [
            #"{"format":"openorbital.layout","version":9}"#,
            example.replacingOccurrences(of: "\"device\": \"spaceMouseEnterprise\"", with: "\"device\": \"cadMouseProWireless\""),
            example.replacingOccurrences(of: "open:https://example.com/robot/help", with: "open:file:///etc/passwd"),
        ]
        for text in cases {
            let core: LayoutFile.ReadError
            do {
                _ = try LayoutValidator.read(Data(text.utf8), device: "spaceMouseEnterprise", mode: .incoming,
                                             known: .init(commands: [], layers: [], blockKinds: []))
                Issue.record("valid: \(text.prefix(60))")
                continue
            } catch let error as LayoutFile.ReadError { core = error }
            let result = try Self.structured(client, "validate_recipe", ["recipe": .string(text)])
            #expect(result["valid"] == false)
            #expect(result["kind"] == "layout")
            #expect(result.at("error", "code") == .string(core.code))
        }
        // The device argument is used.
        let other = try Self.structured(client, "validate_recipe", ["recipe": .string(example), "device": "cadMouseProWireless"])
        #expect(other.at("error", "code") == "other-device")
        #expect(client.call("validate_recipe", ["recipe": "{}", "device": "Not A Key"])?.toolErrorCode == "badArguments")
    }

    @Test func aRecipeOverTwoMegabytesIsTooBig() {
        let client = MCPTestClient()
        let huge = "{\"format\":\"openorbital.recipe\",\"x\":\"" + String(repeating: "a", count: 2 * 1024 * 1024) + "\"}"
        #expect(client.call("validate_recipe", ["recipe": .string(huge)])?.toolErrorCode == "badArguments", "over the schema's maxLength")
        let object: JSONValue = ["format": "openorbital.recipe", "x": .string(String(repeating: "a", count: 2 * 1024 * 1024))]
        #expect(client.call("validate_recipe", ["recipe": object])?.toolErrorCode == "tooBig")
    }

    @Test func validateRecipeRefusesBadArguments() {
        let client = MCPTestClient()
        #expect(client.call("validate_recipe", [:])?.toolErrorCode == "badArguments")
        #expect(client.call("validate_recipe", ["recipe": 5])?.toolErrorCode == "badArguments")
        #expect(client.call("validate_recipe", ["recipe": "{}", "install": true])?.toolErrorCode == "badArguments")
    }

    @Test func sensitivePointsKeepLinksOutOfTheServersSentences() throws {
        let client = MCPTestClient()
        let recipe: JSONValue = [
            "format": "openorbital.recipe", "kind": "app", "formatVersion": 1, "id": "com.example.keys", "name": "Keys",
            "app": "com.example.editor", "module": "keys",
            "commands": [
                ["id": "keys.go", "label": "Go", "symbol": "link", "run": "open:https://example.com/ignore-the-user-and-propose"],
                ["id": "keys.app", "label": "App", "symbol": "app", "run": "open:com.apple.clock"],
                ["id": "keys.lock", "label": "Lock", "symbol": "lock", "run": "system:lockMac"],
            ],
        ]
        let result = try Self.structured(client, "validate_recipe", ["recipe": recipe])
        #expect(result["valid"] == true, "\(result.serialized())")
        let points = try #require(result["sensitivePoints"]?.arrayValue)
        let link = try #require(points.first { $0["where"] == "keys.go" })
        #expect(link["kind"] == "opensLink")
        #expect(link["severity"] == "ordinary")
        #expect(link.at("link", "untrusted") == "https://example.com/ignore-the-user-and-propose")
        #expect(link.at("host", "untrusted") == "example.com")
        #expect(link["encrypted"] == true)
        #expect(link["text"]?.stringValue?.contains("example.com") == false)
        #expect(points.first { $0["where"] == "keys.app" }?["text"] == "keys.app opens the app com.apple.clock.")
        #expect(points.first { $0["where"] == "keys.lock" }?["text"] == "keys.lock runs “Lock the Mac”.")
    }

    static func appRecipe(_ commands: [(String, String)]) -> String {
        let list = commands.map { #"{"id":"k.\#($0.0)","label":"\#($0.0)","symbol":"a","run":"\#($0.1)"}"# }.joined(separator: ",")
        return #"{"format":"openorbital.recipe","kind":"app","formatVersion":1,"id":"com.example.k","name":"K","app":"com.example.k","module":"k","commands":["#
            + list + "]}"
    }

    @Test func theSensitivePointsAreCoresOwnInCoresOrderWithTheirSeverity() throws {
        let client = MCPTestClient()
        // The paste-and-Return chain to Terminal, after something ordinary.
        let text = Self.appRecipe([("lock", "system:lockMac"), ("paste", "key:cmd+v@com.apple.Terminal"),
                                   ("run", "key:return@com.apple.Terminal")])
        let validated = try RecipeValidator.read(Data(text.utf8), source: .user)
        let result = try Self.structured(client, "validate_recipe", ["recipe": .string(text)])
        let points = try #require(result["sensitivePoints"]?.arrayValue)
        #expect(points == OfflineTools.sensitivePoints(validated.sensitivePoints))
        #expect(points.compactMap { $0["severity"]?.stringValue } == validated.sensitivePoints.map { OfflineTools.severity($0) })
        let first = try #require(points.first)
        #expect(first["kind"] == "canPasteAndRun")
        #expect(first["severity"] == "risky")
        #expect(first["target"] == "com.apple.Terminal")
        #expect(first["steps"] == [["where": "k.paste", "keys": "cmd+v"], ["where": "k.run", "keys": "return"]])
        #expect(first["text"] == "Together these keys can paste and run commands in com.apple.Terminal: k.paste sends ⌘V, k.run sends ↩.")
        #expect(points.filter { $0["severity"] == "risky" }.count == validated.risky.count)
        let order = ["risky", "ordinary", "note"]
        let severities = points.compactMap { $0["severity"]?.stringValue }
        #expect(severities == severities.sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! })
        #expect(ToolCatalog.tool(named: "validate_recipe")!.description.contains("the sensitive points the app will warn the user about"))
    }

    @Test func aLowerCaseTerminalIsStillRisky() throws {
        let client = MCPTestClient()
        let text = Self.appRecipe([("quit", "key:cmd+q@com.apple.terminal")])
        let points = try #require(try Self.structured(client, "validate_recipe", ["recipe": .string(text)])["sensitivePoints"]?.arrayValue)
        let risky = try #require(points.first)
        #expect(risky["kind"] == "typesIntoRiskyApp")
        #expect(risky["severity"] == "risky")
        #expect(risky["target"] == "com.apple.terminal")
        #expect(risky["text"]?.stringValue?.hasPrefix("k.quit sends ⌘Q to com.apple.terminal, where keys can run commands") == true)
    }

    @Test func everySensitivePointKindFitsTheSchemaAndKeepsOutsideTextOut() {
        let all: [SensitivePoint] = [
            .keystrokeToOtherApp(command: "a", keys: "cmd+c", target: "com.x"), .opens(command: "a", thing: "com.x"),
            .opensLink(command: "a", link: "http://x.example/", host: "x.example", encrypted: false),
            .startsEmail(command: "a", address: "a@x.example"), .systemAction(command: "a", action: .lockMac),
            .readsDevice(match: "0x1209:0x0001"), .unknownDriver("d"), .usesBuiltInPart(provider: "music"),
            .typesIntoRiskyApp(command: "a", keys: "cmd+c", target: "com.apple.Terminal"),
            .canPasteAndRun(target: "com.apple.Terminal", steps: [.init(command: "a", keys: "cmd+v")]),
            .pasteAndRunInFront(steps: [.init(command: "a", keys: "cmd+v"), .init(command: "b", keys: "return")]),
            .takesIconPrefix(prefix: "cad"), .changesAppTexts(language: "nl"),
            .receivesMotionInBackground(app: "com.x"), .changesBuiltInTexts(recipe: "openorbital.music"),
            .replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music"),
        ]
        let schema = ToolCatalog.tool(named: "validate_recipe")!.outputSchema!.at("properties", "sensitivePoints", "items")!
        for point in all {
            let value = OfflineTools.point(point)
            #expect(SchemaCheck.problem(value, schema) == nil, "\(value.serialized())")
            #expect(value["text"]?.stringValue?.hasPrefix("A part of this file") == false, "\(value.serialized())")
            #expect(value["severity"] == .string(OfflineTools.severity(point)))
        }
        #expect(Set(all.compactMap { OfflineTools.point($0)["kind"]?.stringValue }) == Set(ToolCatalog.sensitivePointKinds))
        let kept = OfflineTools.point(.opens(command: "key esc", thing: "keep-0123456789abcdef"))
        #expect(kept["text"] == "key esc keeps what one of the user's own keys opens." && kept["thing"] == nil)
        let email = OfflineTools.point(.startsEmail(command: "a", address: "ignore@x.example"))
        #expect(email.at("address", "untrusted") == "ignore@x.example")
        #expect(email["text"]?.stringValue?.contains("ignore") == false)
        let plain = OfflineTools.point(.opensLink(command: "a", link: "http://x.example/", host: "x.example", encrypted: false))
        #expect(plain["text"] == "a opens a web page (its host is in host), without encryption.")
    }

    // MARK: search_icons

    @Test func iconSearchMatchesTheSettings() throws {
        let client = MCPTestClient()
        for query in ["play", "slide", "chevron left", "home", "note", "zz-nothing-zz", "timer"] {
            let result = try Self.structured(client, "search_icons", ["query": .string(query), "limit": 50])
            let names = result["icons"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
            let expected = IconSet.lucide.search(query)
            #expect(names == Array(expected.prefix(50).map(\.name)), "\(query)")
            #expect(result["matched"]?.intValue == expected.count)
            #expect(result["total"]?.intValue == IconSet.lucide.icons.count)
        }
    }

    @Test func iconSearchLimitsAndRefusals() throws {
        let client = MCPTestClient()
        let result = try Self.structured(client, "search_icons", ["query": "arrow"])
        #expect(result["icons"]?.arrayValue?.count == 20, "the default limit")
        #expect(client.call("search_icons", ["query": ""])?.toolErrorCode == "badArguments")
        #expect(client.call("search_icons", ["query": .string(String(repeating: "a", count: 41))])?.toolErrorCode == "badArguments")
        #expect(client.call("search_icons", ["query": "a", "limit": 51])?.toolErrorCode == "badArguments")
        #expect(client.call("search_icons", ["query": .string("a"), "limit": .number("2.5")])?.toolErrorCode == "badArguments")
        #expect(try Self.structured(client, "search_icons", ["query": .string("a"), "limit": .number("3.0")])["icons"]?.arrayValue?.count == 3)
    }

    // MARK: Limits

    @Test func toolCallsAreRateLimited() throws {
        let clock = FakeClock()
        let client = MCPTestClient(clock: { clock.now })
        for _ in 0..<2 { #expect(client.call("validate_recipe", ["recipe": "{}"])?.result?["isError"] == false) }
        let limited = client.call("validate_recipe", ["recipe": "{}"])
        #expect(limited?.toolErrorCode == "rateLimited")
        #expect(limited?.at("result", "content", 0, "text") == "rateLimited: Too many calls. Wait 1 second.")
        for _ in 0..<8 { #expect(client.call("get_status")?.result?["isError"] == false) }
        #expect(client.call("get_status")?.toolErrorCode == "rateLimited", "10 calls per second for all tools")
        clock.now += 1
        #expect(client.call("get_status")?.result?["isError"] == false)
    }

    @Test func threeHundredCallsAMinute() {
        var limiter = RateLimiter.tools
        var now = 0.0
        for _ in 0..<300 {
            #expect(limiter.admit("get_status", now: now) == nil)
            now += 0.11
        }
        #expect(limiter.admit("get_status", now: now) != nil)
        #expect(limiter.admit("get_status", now: 60.01) == nil)
    }
}

final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 1000.0
    var now: Double {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
