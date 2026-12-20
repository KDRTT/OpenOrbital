import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// Stage C: the Apps, layout editor, action picker and special actions screens take their texts from the lookup. A tiny
/// made-up table is installed on a lookup of this test's own (`withTestLanguage`), so no other test sees it.
@Suite(.serialized)
struct AppsLayoutTextTests {
    private func withTable(_ body: () -> Void) {
        withTestLanguage(LanguageTable(
            id: "lang.xx.apps-test", language: "xx", languageName: "Test", plural: .oneOther,
            texts: [
                "settings.apps.part.cap": "Dop",
                "settings.apps.keep.cap": "Houd de dop op {app}",
                "settings.layout.keyList.two": "{first} en {second}",
                "settings.actionPicker.default": "Standaard",
            ],
            plurals: ["settings.layout.panel.sizeOption": [.one: "{count} toets", .other: "{count} toetsen"]]), body)
    }

    @Test func englishIsUnchanged() {
        let cap = DeviceSettingsView.focusParts.first { $0.part == .cap }!
        #expect(cap.name() == "Cap")
        #expect(cap.keepTitle("Claude") == "Keep the cap on Claude")
        #expect(DeviceSettingsView.keyList([12, 9]) == "9 and 12")
        #expect(DeviceSettingsView.keyList([3, 12, 9]) == "3, 9 and 12")
        #expect(Apps.describe(.builtIn) == "Default")
    }

    @Test func textsComeOutTranslated() {
        withTable {
            let cap = DeviceSettingsView.focusParts.first { $0.part == .cap }!
            #expect(cap.name() == "Dop")
            #expect(cap.keepTitle("Claude") == "Houd de dop op Claude")
            #expect(DeviceSettingsView.keyList([12, 9]) == "9 en 12")
            #expect(Apps.describe(.builtIn) == "Standaard")
            #expect(trPlural("settings.layout.panel.sizeOption", count: 2, one: "{count} key", other: "{count} keys") == "2 toetsen")
            #expect(trPlural("settings.layout.panel.sizeOption", count: 1, one: "{count} key", other: "{count} keys") == "1 toets")
        }
        #expect(DeviceSettingsView.focusParts.first { $0.part == .cap }!.name() == "Cap")
    }
}
