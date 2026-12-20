import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), finding 10: a recipe of a kind this version does not know, but written as a kind is, was
/// "can't read recipes of kind …". It now says, as a newer `formatVersion` does, that it was written for a newer Open
/// Orbital and to update. The code stays `unknown-kind`.
struct NewerKindTests {
    @Test func aWellFormedUnknownKindAsksForAnUpdate() throws {
        let data = try Data(contentsOf: DuplicateKeyTests.folder.appendingPathComponent("app/a39-future-kind.openorbital-recipe"))
        #expect(throws: RecipeError.unknownKind("macro")) { try RecipeValidator.read(data, source: .user) }
        let error = RecipeError.unknownKind("macro")
        #expect(error.isNewerKind && error.code == "unknown-kind" && error.path == "kind")
        #expect(error.description == "This recipe is of a kind this version doesn't know, “macro”: it was written for a newer Open Orbital. Update Open Orbital to use it.")
        #expect(RecipeError.newerVersion(3).description.contains("newer Open Orbital") && error.description.contains("Update Open Orbital"))
        let report = RecipeCheck.run(paths: ["m"]) { _ in data }
        #expect(report.lines == ["m: refused (code unknown-kind, path kind): \(error.description)"])
        // The review sheet's own sentence.
        #expect(Builder.phrase(for: error) == ReviewPhrase(.errorNewerKind, ["kind": .file(.value("macro"))]))
    }

    @Test func aKindThatIsNoKindKeepsItsSentence() {
        for kind in ["Robot", "robot arm", "", String(repeating: "a", count: 25), "1app"] {
            let error = RecipeError.unknownKind(kind)
            #expect(!error.isNewerKind, "\(kind)")
            #expect(error.description.hasPrefix("This version of Open Orbital can't read recipes of kind"), "\(kind)")
        }
        #expect(RecipeError.unknownKind("macro").description(for: .layout).hasPrefix("This version of Open Orbital can't read layouts"))
    }
}
