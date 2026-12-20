import CryptoKit
import Foundation
import Testing

/// Release review (2026-12-20), finding 9: the files the released format versions are tested with never change. Each file
/// under `Tests/Fixtures/stream/1/`, `stream/2/`, `recipes/` and `layout-2-review/` has its SHA-256 in
/// `Tests/Fixtures/released-fixtures.sha256`. A new file may be added, with a new line; a listed file never changes and
/// never goes, so a client or a contributor that tested against it keeps working.
struct ReleasedFixturesTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let pinnedFolders = ["Tests/Fixtures/stream/1", "Tests/Fixtures/stream/2", "Tests/Fixtures/recipes", "Tests/Fixtures/layout-2-review"]

    /// Path (from the repository's root) → hash, as the list says.
    static func list() throws -> [String: String] {
        let text = try String(contentsOf: root.appendingPathComponent("Tests/Fixtures/released-fixtures.sha256"), encoding: .utf8)
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { Issue.record("not a line: \(line)"); continue }
            let path = parts[1].trimmingCharacters(in: .whitespaces)
            #expect(out[path] == nil, "\(path) is listed twice")
            out[path] = String(parts[0])
        }
        return out
    }

    static func hash(_ path: String) throws -> String {
        SHA256.hash(data: try Data(contentsOf: root.appendingPathComponent(path))).map { String(format: "%02x", $0) }.joined()
    }

    @Test func everyReleasedFixtureIsUnchanged() throws {
        let list = try Self.list()
        #expect(list.count >= 74, "\(list.count)")
        for (path, hash) in list.sorted(by: { $0.key < $1.key }) {
            let now = try? Self.hash(path)
            #expect(now == hash, "\(path) \(now == nil ? "is gone" : "changed"): a released fixture never changes; add a new file instead")
        }
    }

    @Test func everyFileInAReleasedFolderIsListed() throws {
        let list = try Self.list()
        for folder in Self.pinnedFolders {
            let base = Self.root.appendingPathComponent(folder)
            let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])?
                .compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true } ?? []
            #expect(!files.isEmpty, "\(folder)")
            for file in files {
                let path = String(file.standardizedFileURL.path.dropFirst(Self.root.standardizedFileURL.path.count + 1))
                #expect(list[path] != nil, "\(path) is not in Tests/Fixtures/released-fixtures.sha256: add its line (shasum -a 256 \(path))")
            }
        }
    }
}
