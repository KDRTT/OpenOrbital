import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

// Stage C: the block editor, block library, icon picker, line art and About texts go through the lookup. A tiny made-up
// language is installed on a lookup of this test's own (`withTestLanguage`); only keys of these files are in it, so other tests never see a difference.

@Suite(.serialized) struct BlockScreensTextTests {
    private func withMadeUpLanguage(_ body: () -> Void) {
        let table = LanguageTable(id: "lang.zz-blocks.core", language: "zz-blocks", languageName: "Test", plural: .oneOther, texts: [
            "settings.blockEditor.save": "Bewaar blok",
            "settings.blockEditor.appInFront": "{app} staat vooraan",
            "settings.blockLibrary.putOnKey": "Zet op toets {key}",
            "settings.about.notAffiliated": "Niet verbonden met Anthropic, 3Dconnexion of Apple.",
        ], plurals: [
            "settings.blockLibrary.sizes.single": [.one: "{size} toets", .other: "{size} toetsen"],
            "settings.iconPicker.count": [.one: "{count} pictogram", .other: "{count} pictogrammen"],
        ])
        withTestLanguage(table, body)
    }

    @Test func englishIsUnchanged() {
        #expect(DeviceSettingsView.sizesText([1]) == "1 key")
        #expect(DeviceSettingsView.sizesText([2]) == "2 keys")
        #expect(DeviceSettingsView.sizesText([1, 2]) == "1 or 2 keys")
        #expect(DeviceSettingsView.sizesText([1, 2, 3]) == "1, 2 or 3 keys")
        #expect(DeviceSettingsView.textTemplate(app: nil).name == "Text")
        #expect(DeviceSettingsView.newBlockTemplate(app: nil).name == "New block")
    }

    @Test func textsComeOutTranslated() {
        withMadeUpLanguage {
            #expect(tr("settings.blockEditor.save", "Save Block") == "Bewaar blok")
            #expect(tr("settings.blockEditor.appInFront", "{app} is in front", ["app": "Claude"]) == "Claude staat vooraan")
            #expect(tr("settings.about.notAffiliated", "Not affiliated with Anthropic, 3Dconnexion or Apple.").hasPrefix("Niet verbonden"))
            #expect(DeviceSettingsView.sizesText([1]) == "1 toets")
            #expect(DeviceSettingsView.sizesText([2]) == "2 toetsen")
            #expect(trPlural("settings.iconPicker.count", count: 1, one: "{count} icon", other: "{count} icons", [:]) == "1 pictogram")
            #expect(trPlural("settings.iconPicker.count", count: 5, one: "{count} icon", other: "{count} icons", [:]) == "5 pictogrammen")
        }
    }
}
