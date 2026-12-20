import Foundation
import Testing
@testable import OpenOrbitalCore

// Made-up languages in tests, without touching `Strings.shared`.
//
// Swift Testing runs suites in parallel, and `.serialized` only orders the tests inside one suite. A test that installed
// a table on `Strings.shared` and set its preference changed the language for every test running at that moment, so a
// test comparing English beside it failed now and then. Serialising the changing tests among themselves does not help
// against the English ones; serialising everything would slow the whole run down.
//
// So no test changes the shared lookup. A test that needs a language builds its own `Strings` and runs its code under
// `Strings.$override` (a task-local value): `tr`, `trPlural` and `StageBText` read `Strings.current`, which is that
// instance for this test's task and the tasks it starts, and `shared` for every other test. Nothing is installed or
// removed on `shared`, so there is nothing to put back and nothing another test can see. `TestLanguageGuardTests` fails
// when a test file changes `Strings.shared` again.

/// Runs `body` with `table` installed on a fresh lookup of its own and chosen, as `tr` sees it in this task only.
func withTestLanguage<T>(_ table: LanguageTable, _ body: () throws -> T) rethrows -> T {
    let strings = Strings(systemLanguages: [Strings.english])
    strings.install(table)
    strings.setPreference(table.language)
    return try Strings.$override.withValue(strings, operation: body)
}

struct TestLanguageGuardTests {
    /// No test file changes the shared lookup (install, remove, choose a language, set macOS's languages, or keep it in a
    /// variable to do so).
    @Test func noTestChangesTheSharedLookup() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let shared = "Strings" + ".shared"
        let changes = ["install", "remove", "removeAll", "setPreference", "setSystemLanguages"]
        let patterns = changes.map { "\(shared)\\s*\\.\\s*\($0)\\b" } + ["=\\s*\(shared)\\b", "\(shared)\\s*\\)"]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in patterns where text.range(of: pattern, options: .regularExpression) != nil {
                found.append("\(file.lastPathComponent): \(pattern)")
            }
            // A settings store made without its own lookup hands a chosen language to the shared one.
            if text.contains(".set" + "Language("), text.range(of: "SettingsStore\\((?!.*strings:)", options: .regularExpression) != nil {
                found.append("\(file.lastPathComponent): a SettingsStore without strings: in a file that chooses a language")
            }
        }
        #expect(found.isEmpty, "use withTestLanguage: \(found)")
    }

    @Test func aTestLanguageIsSeenInItsTaskOnly() {
        let table = LanguageTable(id: "lang.qq.guard", language: "qq", languageName: "Test", texts: ["test.guard.word": "QQ"])
        withTestLanguage(table) {
            #expect(tr("test.guard.word", "Word") == "QQ")
            #expect(Strings.shared.text("test.guard.word", english: "Word") == "Word")
        }
        #expect(tr("test.guard.word", "Word") == "Word")
    }
}
