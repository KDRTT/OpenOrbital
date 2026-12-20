import Foundation
import Testing
import OpenOrbitalCore
@testable import OpenOrbitalKit

// Stage C: the setup checks, mode messages and device texts go through the lookup. A tiny made-up language is
// installed on a lookup of this test's own (`withTestLanguage`), with keys no other test compares in English.

@MainActor
@Suite(.serialized) struct KitStringsTests {
    private func withTable(_ texts: [String: String], _ body: () -> Void) {
        let table = LanguageTable(id: "lang.xx.kittest", language: "xx", languageName: "Test", texts: texts)
        withTestLanguage(table, body)
    }

    @Test func setupTextsAreTranslatedWithPlaceholders() {
        withTable(["setup.usage.working": "XX {age} XX", "setup.usage.age.minutes": "{n} mm",
                   "setup.hooks.title": "Ring XX"]) {
            let items = SetupChecks.items(for: FakeProbe(), mode: .official)
            #expect(items.first { $0.id == "usage" }?.detail == "XX 2 mm XX")
            #expect(items.first { $0.id == "hooks" }?.title == "Ring XX")
            #expect(items.first { $0.id == "driver" }?.title == "3DxWare driver")   // untranslated falls back to English
        }
    }

    @Test func englishIsUnchangedWithoutATable() {
        let items = SetupChecks.items(for: FakeProbe(), mode: .official)
        #expect(items.first { $0.id == "usage" }?.detail == "Working. Last numbers 2 min ago.")
    }

    @Test func modeMessageIsTranslated() {
        withTable(["error.mode.ownStopped": "XX ({reason}) XX"]) {
            #expect(tr("error.mode.ownStopped", "Own mode stopped ({reason}); back to 3DxWare.", ["reason": "r"]) == "XX (r) XX")
        }
    }
}
