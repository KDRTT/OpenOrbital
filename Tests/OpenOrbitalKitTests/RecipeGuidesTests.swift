import Testing
import Foundation
@testable import OpenOrbitalCore

/// The guides in `docs/recipes/` cannot drift from the app: each names a schema that exists, the recipes README names
/// every schema and every guide, and the first code block of each guide is the content of a fixture file that the
/// app's own checks accept (docs/history/PLAN-open-platform.md, step B13).
struct RecipeGuidesTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var guides: URL { root.appendingPathComponent("docs/recipes") }
    static var fixtures: URL { root.appendingPathComponent("Tests/Fixtures/recipes") }
    static var schemas: URL { root.appendingPathComponent("Schemas") }

    /// The guides that describe a file format. README is the index; mcp.md is a setup page, not a format.
    static let notFormats: Set<String> = ["README.md", "mcp.md"]

    static func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    static func formatGuides() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: guides, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" && !notFormats.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The names `Schemas/<name>.schema.json` that `text` mentions.
    static func schemaNames(in text: String) -> Set<String> {
        var names = Set<String>()
        var rest = text[...]
        while let start = rest.range(of: "Schemas/") {
            let tail = rest[start.upperBound...]
            let name = tail.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
            if name.hasSuffix(".schema.json") { names.insert(String(name)) }
            rest = tail
        }
        return names
    }

    @Test func thereAreGuidesForEveryFormat() throws {
        let names = try Self.formatGuides().map(\.lastPathComponent)
        #expect(names == ["app.md", "backup.md", "device.md", "icons.md", "language.md", "screen.md"], "\(names)")
    }

    @Test func everyGuideNamesASchemaThatExists() throws {
        for guide in try Self.formatGuides() {
            let named = Self.schemaNames(in: try Self.text(guide))
            #expect(!named.isEmpty, "\(guide.lastPathComponent) names no schema")
            for name in named {
                #expect(FileManager.default.fileExists(atPath: Self.schemas.appendingPathComponent(name).path),
                        "\(guide.lastPathComponent) names \(name), which is not in Schemas/")
            }
        }
    }

    @Test func theRecipesReadmeNamesEverySchemaAndEveryGuide() throws {
        let readme = try Self.text(Self.guides.appendingPathComponent("README.md"))
        let named = Self.schemaNames(in: readme)
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.schemas.path).filter { $0.hasSuffix(".schema.json") }
        #expect(files.count >= 5)
        for file in files { #expect(named.contains(file), "README.md does not name Schemas/\(file)") }
        for name in named { #expect(files.contains(name), "README.md names Schemas/\(name), which does not exist") }
        let guides = try FileManager.default.contentsOfDirectory(atPath: Self.guides.path).filter { $0.hasSuffix(".md") && $0 != "README.md" }
        for guide in guides { #expect(readme.contains("](\(guide))"), "README.md does not link \(guide)") }
    }

    @Test func eachSchemaIsTheOneItsGuideNamesForItsKind() throws {
        // A guide names the schema of its own format first.
        let expected = ["app.md": "recipe-app-1.schema.json", "device.md": "recipe-device-1.schema.json",
                        "icons.md": "recipe-icons-1.schema.json", "language.md": "recipe-language-1.schema.json", "screen.md": "layout-1.schema.json", "backup.md": "backup-1.schema.json"]
        for guide in try Self.formatGuides() {
            #expect(Self.schemaNames(in: try Self.text(guide)).contains(expected[guide.lastPathComponent] ?? "?"), "\(guide.lastPathComponent)")
        }
    }

    /// The first code block of a guide: its fence must be json.
    static func firstExample(of guide: String) throws -> Data {
        let start = try #require(guide.range(of: "```"))
        #expect(guide[start.upperBound...].hasPrefix("json\n"), "the first code block is not json")
        let body = try #require(guide.range(of: "```json\n"))
        let end = try #require(guide.range(of: "\n```", range: body.upperBound..<guide.endIndex))
        return Data(guide[body.upperBound..<end.lowerBound].utf8)
    }

    @Test func theFirstExampleOfEveryGuideIsAFixtureTheAppAccepts() throws {
        let fixtureFiles = try FileManager.default.contentsOfDirectory(at: Self.fixtures, includingPropertiesForKeys: nil)
            .filter { ["openorbital-recipe", "openorbital-layout", "openorbital-backup"].contains($0.pathExtension) }
        for guide in try Self.formatGuides() {
            let name = guide.lastPathComponent
            let text = try Self.text(guide)
            let example = try JSONSerialization.jsonObject(with: Self.firstExample(of: text)) as? NSDictionary
            #expect(example != nil, "\(name): the first example is not a JSON object")
            let match = try fixtureFiles.first { try (JSONSerialization.jsonObject(with: Data(contentsOf: $0)) as? NSDictionary) == example }
            let fixture = try #require(match, "\(name): its first example is not the content of any fixture in Tests/Fixtures/recipes/")
            // The guide says which file it is.
            #expect(text.contains(fixture.lastPathComponent), "\(name) does not name \(fixture.lastPathComponent)")
            // And the app accepts that file, as a user's file, through the checks its extension names.
            let data = try Data(contentsOf: fixture)
            switch fixture.pathExtension {
            case "openorbital-recipe": _ = try RecipeValidator.read(data, source: .user)
            case "openorbital-layout": _ = try LayoutValidator.read(data, device: DeviceKind.spaceMouseEnterprise.settingsKey)
            default: _ = try Backup.read(data)
            }
        }
    }

    @Test func theSmallBackupHoldsWhatItsGuideSays() throws {
        let checked = try Backup.read(Data(contentsOf: Self.fixtures.appendingPathComponent("backup-1-small.openorbital-backup")))
        #expect(checked.backup.recipes.isEmpty && checked.backup.settings.count == 2 && checked.leftOut.isEmpty)
    }
}
