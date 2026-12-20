import Testing
import Foundation

/// The JSON Schemas in `Schemas/` (docs/history/PLAN-open-platform.md): each file parses, names its own `$id` after its file name,
/// and the draft it is written for.
struct SchemaFileTests {
    static let base = "https://kdrtt.github.io/OpenOrbital/schemas/"

    static func refs(_ node: Any) -> [String] {
        if let object = node as? [String: Any] {
            let own: [String] = (object["$ref"] as? String).map { [$0] } ?? []
            return own + object.values.flatMap(refs)
        }
        return (node as? [Any])?.flatMap(refs) ?? []
    }

    @Test func everySchemaParsesAndNamesItsIdAndDraft() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(files.count >= 5)
        for file in files {
            let name = file.lastPathComponent
            guard let schema = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
                Issue.record("\(name) is not a JSON object"); continue
            }
            #expect(schema["$schema"] as? String == "https://json-schema.org/draft/2020-12/schema", "\(name)")
            // The project's GitHub Pages address, chosen 2026-12-20 by the maintainer; it never changes after release.
            #expect(schema["$id"] as? String == Self.base + name, "\(name): \(schema["$id"] ?? "no $id")")
            // Any `$ref` is inside the file, or another schema at the same base.
            for ref in Self.refs(schema) {
                #expect(ref.hasPrefix("#/") || ref.hasPrefix(Self.base), "\(name): \(ref)")
            }
            #expect(name.hasSuffix(".schema.json"), "\(name)")
        }
    }
}
