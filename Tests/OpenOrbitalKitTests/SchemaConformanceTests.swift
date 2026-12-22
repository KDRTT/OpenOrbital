import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), findings 3, 4 and 12: the schemas in `Schemas/` and the app's validator agree.
///
/// - Every fixture and every recipe that comes with the app passes its schema.
/// - A file its schema refuses, the app refuses too: a schema is never stricter than the app.
/// - A file its schema accepts and the app refuses is on a frozen list, `schemaValidAppRefused`, with the rule the schema
///   cannot say (and the guides list under "Rules the schema cannot express"). The list may only change on purpose: a new
///   negative fixture is added to it, and an entry whose rule the schema learns moves to `schemaRefused`.
///
/// The schemas are checked by `SchemaCheck` (in Swift, here: nothing to install, and an unknown keyword fails).
struct SchemaConformanceTests {
    static let root = RecipeGuidesTests.root
    static let fixtures = root.appendingPathComponent("Tests/Fixtures")

    /// Files that pass their schema and are refused by the app, by name, with the rule.
    static let schemaValidAppRefused: [String: String] = [
        "a25-trans-extra-key.openorbital-recipe": "a translation of a text the recipe does not have (not-translatable)",
        "a35-dup-json-key.openorbital-recipe": "a key twice in one object (duplicate-key: a schema reads the parsed object)",
        "a36-dup-run.openorbital-recipe": "a key twice in one object (duplicate-key)",
        "a37-dup-run2.openorbital-recipe": "a key twice in one object (duplicate-key)",
        "a38-builtin-app-clash.openorbital-recipe": "a clash with a built-in recipe (set-aside)",
        "mismatch-terminal-replaces-claude.openorbital-recipe": "replaces a built-in recipe for another app (unknown-replacement)",
        "solidcraft-other-team.openorbital-recipe": "a replacement with another team than the built-in recipe's (replacement-team)",
        "d06-terminal-default.openorbital-recipe": "an input bit names a key the recipe does not have (bad-device)",
        "d08-wireless-receiver.openorbital-recipe": "a clash with a built-in device (set-aside)",
        "l03-3pulse.openorbital-layout": "more than two pulsing tiles in one file (too-many)",
        "language-1-core-key-in-recipe.openorbital-recipe": "a key of the app's own texts in a recipe's language file (not-translatable)",
        "language-1-field-length.openorbital-recipe": "a text longer than its field allows (text-length)",
        "language-1-id.openorbital-recipe": "the id follows the language and what it translates (language-id)",
        "language-1-key.openorbital-recipe": "a text key that is not a key (bad-text-key)",
        "language-1-markup.openorbital-recipe": "markup in a text (markup)",
        "language-1-placeholder.openorbital-recipe": "placeholders other than the English text's (bad-placeholder)",
        "language-1-placeholder-bomb.openorbital-recipe": "more than 20 placeholders (bad-placeholder)",
        "language-1-placeholder-name.openorbital-recipe": "a placeholder the English text does not have (bad-placeholder)",
        "language-1-plural-forms.openorbital-recipe": "the plural forms of the language's family (bad-plural)",
        "language-1-plural-in-recipe.openorbital-recipe": "plural forms for a text that has none (bad-plural)",
        "language-1-recipe-key-in-core.openorbital-recipe": "a recipe's key in a core file (bad-text-key)",
    ]

    /// Files that their schema refuses (and the app too). Frozen with the verdicts of Python's `jsonschema` 4.25.1, so this
    /// list also shows that `SchemaCheck` reads the schemas as the standard tool does.
    static let schemaRefused: Set<String> = [
        "a01-empty-label.openorbital-recipe", "a02-empty-hint.openorbital-recipe", "a03-plus-alone.openorbital-recipe",
        "a04-sizes-missing-keys.openorbital-recipe", "a05-https-userinfo.openorbital-recipe", "a06-module-claude.openorbital-recipe",
        "a07-module-action.openorbital-recipe", "a08-v1-with-stream.openorbital-recipe", "a12-cmd-cap.openorbital-recipe",
        "a20-v2-contextFrom.openorbital-recipe", "a22-v2-stream-nomotion.openorbital-recipe", "a26-open-http.openorbital-recipe",
        "a27-open-mailto.openorbital-recipe", "a28-media-lower.openorbital-recipe", "a29-trans-lang-bad.openorbital-recipe",
        "a30-module-openorbital.openorbital-recipe", "a31-icon-uppercase-prefix.openorbital-recipe",
        "a32-callsForUser-false-noprovider.openorbital-recipe", "a33-screen-V4.openorbital-recipe", "a34-null-name.openorbital-recipe",
        "d02-yubikey.openorbital-recipe", "d03-nopage.openorbital-recipe", "d04-lowerhex.openorbital-recipe", "d07-settingskey-3dx.openorbital-recipe",
        "l02-empty-label.openorbital-layout", "l11-userinfo-http.openorbital-layout", "l12-sms.openorbital-layout",
        "l13-context-noapp.openorbital-layout", "l14-key13.openorbital-layout", "l15-big-name.openorbital-layout",
        "language-1-checked.openorbital-recipe", "language-1-direction.openorbital-recipe", "language-1-empty.openorbital-recipe",
        "language-1-family.openorbital-recipe", "language-1-invisible.openorbital-recipe", "language-1-language-name.openorbital-recipe",
        "language-1-length.openorbital-recipe", "language-1-tag.openorbital-recipe", "language-1-text-rule.openorbital-recipe",
        "language-1-too-many.openorbital-recipe", "language-1-translates.openorbital-recipe",
    ]

    /// Files with no schema: a format version or kind this version does not have. The app refuses each.
    static let noSchema: Set<String> = [
        "a09-v3.openorbital-recipe", "a11-fv-float.openorbital-recipe", "a16-kind-device-v2.openorbital-recipe",
        "a24-format-missing-version.openorbital-recipe", "a39-future-kind.openorbital-recipe", "l04-v3.openorbital-layout",
    ]

    /// The schema file for a file, by its extension and header; nil when there is none.
    static func schemaName(_ url: URL, _ object: [String: Any]) -> String? {
        let version = { (key: String) in object[key].flatMap(RecipeValidator.Fields.int) }
        switch url.pathExtension {
        case "openorbital-layout": return version("version").map { "layout-\($0).schema.json" }
        case "openorbital-backup": return version("formatVersion").map { "backup-\($0).schema.json" }
        default:
            guard let kind = object["kind"] as? String, let number = version("formatVersion") else { return nil }
            return "recipe-\(kind)-\(number).schema.json"
        }
    }

    static func schemas() throws -> [String: SchemaCheck] {
        let folder = root.appendingPathComponent("Schemas")
        var out: [String: SchemaCheck] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            out[file.lastPathComponent] = try SchemaCheck(contentsOf: file)
        }
        return out
    }

    /// The schema's errors for a file; nil when no schema applies.
    static func schemaErrors(_ url: URL, _ schemas: [String: SchemaCheck]) throws -> [String]? {
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
              let name = schemaName(url, object), let schema = schemas[name] else { return nil }
        return try schema.errors(object)
    }

    /// Every file with one of the formats' extensions under `folder`, all levels.
    static func files(_ folder: URL) -> [URL] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { ["openorbital-recipe", "openorbital-layout", "openorbital-backup"].contains($0.pathExtension) }
            .sorted { $0.path < $1.path }
    }

    /// The files that must pass: the fixtures of valid files, the shipped recipes and language files, the community folder.
    static func validFiles() -> [URL] {
        let negative = ["/release-review/", "/language-1-refused/"]
        return (files(fixtures) + files(root.appendingPathComponent("Resources")) + files(root.appendingPathComponent("Recipes")))
            .filter { url in !negative.contains { url.path.contains($0) } }
    }

    /// The files that are meant to be refused.
    static func negativeFiles() -> [URL] {
        files(fixtures.appendingPathComponent("release-review")) + files(fixtures.appendingPathComponent("recipes/language-1-refused"))
    }

    /// True when the app refuses the file, as `--validate-recipe` says (a screen file for the device it names).
    static func appRefuses(_ url: URL, builtIns: [ValidatedRecipe]) -> Bool {
        RecipeCheck.run(paths: [url.lastPathComponent], builtIns: builtIns) { _ in try? Data(contentsOf: url) }.status != 0
    }

    @Test func everyFixtureAndBuiltInRecipePassesItsSchema() throws {
        let schemas = try Self.schemas()
        let files = Self.validFiles()
        #expect(files.count >= 30, "\(files.count)")
        #expect(files.contains { $0.path.hasSuffix("Resources/Recipes/openorbital.claude.openorbital-recipe") })
        #expect(files.contains { $0.path.hasSuffix("Resources/Languages/nl.core.openorbital-recipe") })
        for file in files {
            var errors = try Self.schemaErrors(file, schemas)
            if file.lastPathComponent == "openorbital.cad-icons.openorbital-recipe" {
                // The app's own icon set has the prefix the schema keeps from everybody else: that, and nothing more.
                #expect(errors?.count == 1 && errors.map { "\($0)".contains("prefix") } == true, "\(errors.map { "\($0)" } ?? "no schema")")
                errors = []
            }
            #expect(errors == [], "\(file.lastPathComponent): \(errors.map { "\($0)" } ?? "no schema")")
        }
    }

    @Test func theSchemaAndTheAppAgreeOnEveryNegativeFile() throws {
        let schemas = try Self.schemas()
        let builtIns = RecipeCheck.builtInRecipes()
        var refusedBySchema = Set<String>(), validButRefused = Set<String>(), withoutSchema = Set<String>()
        for file in Self.negativeFiles() {
            let name = file.lastPathComponent
            let refused = Self.appRefuses(file, builtIns: builtIns)
            switch try Self.schemaErrors(file, schemas) {
            case nil:
                withoutSchema.insert(name)
                #expect(refused, "\(name) has no schema and the app reads it")
            case let errors? where !errors.isEmpty:
                refusedBySchema.insert(name)
                #expect(refused, "\(name): the schema refuses it (\(errors)) and the app does not: a schema is never stricter")
            default:
                if refused { validButRefused.insert(name) }
            }
        }
        #expect(refusedBySchema == Self.schemaRefused, "schema refuses: \(refusedBySchema.sorted())")
        #expect(validButRefused == Set(Self.schemaValidAppRefused.keys),
                "new: \(validButRefused.subtracting(Self.schemaValidAppRefused.keys).sorted()); gone: \(Set(Self.schemaValidAppRefused.keys).subtracting(validButRefused).sorted())")
        #expect(withoutSchema == Self.noSchema, "\(withoutSchema.sorted())")
    }

    /// The reserved module names in the app schemas are the validator's.
    @Test func theSchemasReservedModulesAreTheValidators() throws {
        func names(_ node: Any?) -> Set<String>? {
            ((node as? [String: Any])?["not"] as? [String: Any])?["enum"].flatMap { $0 as? [String] }.map(Set.init)
        }
        for name in ["recipe-app-1.schema.json", "recipe-app-2.schema.json"] {
            let data = try Data(contentsOf: Self.root.appendingPathComponent("Schemas/" + name))
            let schema = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let module = (schema["properties"] as? [String: Any])?["module"]
            #expect(names(module) == RecipeValidator.reservedModules, "\(name)")
            let rules = schema["allOf"] as? [[String: Any]] ?? []
            let user: [Set<String>] = rules.compactMap { rule in
                names(((rule["then"] as? [String: Any])?["properties"] as? [String: Any])?["module"])
            }
            #expect(user == [RecipeValidator.reservedUserModules], "\(name)")
        }
    }

    /// A screen file's key numbers: the schema says 1 to 12, as the validator does for the SpaceMouse Enterprise.
    @Test func theScreenFilesKeyRangeIsTheValidators() throws {
        let schemas = try Self.schemas()
        func file(_ key: Int) -> [String: Any] {
            ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise",
             "blocks": [["kind": "action", "keys": [key], "actions": [String(key): "media:mute"]]]]
        }
        for key in [1, 12, 13, 64] {
            let schemaOK = try #require(schemas["layout-1.schema.json"]).errors(file(key)).isEmpty
            let appOK = (try? LayoutValidator.readFile(LayoutFixture.data(file(key)), device: "spaceMouseEnterprise", known: .init(commands: [], layers: [], blockKinds: []))) != nil
            #expect(schemaOK == appOK && appOK == (key <= 12), "key \(key)")
        }
    }

    /// The checker itself: an unknown keyword is an error, not a pass.
    @Test func theCheckerRefusesAKeywordItDoesNotKnow() throws {
        #expect(throws: SchemaCheck.Unsupported.self) { try SchemaCheck(["format": "email"]).errors("a") }
        #expect(throws: SchemaCheck.Unsupported.self) { try SchemaCheck(["unevaluatedProperties": false]).errors([:] as [String: Any]) }
        #expect(try SchemaCheck(["type": "integer"]).errors(NSNumber(value: true)) != [])
        #expect(try SchemaCheck(["minLength": 2]).errors("é") != [])          // one code point
        #expect(try SchemaCheck(["pattern": "b"]).errors("abc") == [])         // anywhere in the text, as JSON Schema says
    }
}
