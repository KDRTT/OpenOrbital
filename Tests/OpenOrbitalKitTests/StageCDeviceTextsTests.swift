import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

// Stage C: the device settings screens read their texts through the lookup. A tiny made-up language is installed in
// a lookup of this test's own (`withTestLanguage`), never on `Strings.shared`.

@Suite(.serialized) @MainActor struct StageCDeviceTextsTests {
    private func withMadeUpLanguage(_ body: () -> Void) {
        let table = LanguageTable(id: "lang.zz.core", language: "zz", languageName: "Zed", texts: [
            "settings.device.cadMouse.tab.scrolling": "Rollen",
            "settings.device.enterprise.tab.apps": "Programmas",
            "settings.device.shared.connectedVia": "Verbonden via {transport}",
            "settings.device.shared.batteryAge": "{percent} procent, {age}",
            "settings.device.shared.pickButton": "Kies een knop",
            "settings.store.exportLayout.failed": "Opslaan mislukt: {reason}",
        ])
        withTestLanguage(table, body)
    }

    @Test func englishIsUnchanged() {
        #expect(DeviceTab.scrolling.title == "Scrolling")
        #expect(DeviceTab.apps.title == "Apps")
        #expect(DeviceTab.cap.title == "Cap")
        #expect(DeviceSettingsView.batteryText(50, date: nil) == "50 %")
        #expect(DeviceSettingsView.batteryPercent(7) == "7 %")
    }

    @Test func storedTabValuesDoNotChange() {
        #expect(Set(DeviceTab.allCases.map(\.rawValue)) == ["Device", "Apps", "Screen", "Keys", "Special", "Scrolling", "Cap", "Buttons", "Tools"])
        withMadeUpLanguage {
            #expect(DeviceTab.scrolling.rawValue == "Scrolling")
            #expect(DeviceTab.apps.rawValue == "Apps")
        }
    }

    @Test func titlesAndPlaceholdersAreTranslated() {
        withMadeUpLanguage {
            #expect(DeviceTab.scrolling.title == "Rollen")
            #expect(DeviceTab.apps.title == "Programmas")
            #expect(DeviceTab.tools.title == "Tools")          // no entry: the English
            #expect(tr("settings.device.shared.connectedVia", "Connected · {transport}", ["transport": "USB"]) == "Verbonden via USB")
            #expect(tr("settings.store.exportLayout.failed", "Could not save the layout: {reason}", ["reason": "disk full"]) == "Opslaan mislukt: disk full")
        }
    }
}
