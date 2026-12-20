import Foundation
import Testing
@testable import OpenOrbitalCore

struct SourceTreeTests {
    @Test func onlyOnePlaceInTheSourcesKnowsTheBuildersFolder() throws {
        let root = try #require(SourceTree.root)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path))
        var found: [String] = []
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            if code.contains(where: { $0.contains("#filePath") || $0.contains("#file,") || $0.contains("#file)") }) { found.append(file.lastPathComponent) }
        }
        #expect(found == ["SourceTree.swift"])
    }

    @Test func thePackagedAppIsBuiltWithoutItAndCheckedForIt() throws {
        let script = try String(contentsOf: #require(SourceTree.root).appendingPathComponent("scripts/build.sh"), encoding: .utf8)
        let builds = script.split(separator: "\n").filter { $0.contains("swift build ") }
        #expect(!builds.isEmpty && builds.allSatisfy { $0.contains("$BUNDLED") })
        #expect(script.contains("BUNDLED=\"-Xswiftc -DOPENORBITAL_BUNDLED\"") && script.contains("holds the builder's home folder"))
        // Every binary that ships goes through `ship` (no debug map), and both bundles are checked before they are signed.
        for binary in ["$BIN", "$MCP_BIN", "$PANE_BIN"] { #expect(script.contains("ship \"\(binary)\"") && !script.contains("\ncp \"\(binary)\"")) }
        for bundle in ["$APP", "$PANE"] {
            let check = try #require(script.range(of: "no_home_folder \"\(bundle)\"")), sign = try #require(script.range(of: "codesign --force --sign - \"\(bundle)\""))
            #expect(check.lowerBound < sign.lowerBound)
        }
    }
}
