import Foundation
import Testing
@testable import OpenOrbitalCore

// Stage C: the labels of actions, keys and Core errors go through the lookup. The tests use keys no other test reads,
// and the language is installed on a lookup of this test's own (`withTestLanguage`).

@Suite(.serialized) struct ActionLabelsTranslationTests {
    private func withMadeUpLanguage(_ texts: [String: String], _ body: () -> Void) {
        withTestLanguage(LanguageTable(id: "lang.xx.actionlabels.test", language: "xx", languageName: "Test", texts: texts), body)
    }

    @Test func englishIsUnchanged() {
        #expect(CapAxis.yaw.label == "Rotation Z")
        #expect(ActionText.describe(.showLayer("no-such-layer")) == "Show screen no-such-layer")
    }

    @Test func labelsPlaceholdersAndErrorsAreTranslated() {
        withMadeUpLanguage([
            "action.axis.rotationZ": "Draai Z",
            "action.describe.showScreen": "Toon scherm {id}",
            "error.layout.noDisplayKey": "{kind}: geen toets {key}",
        ]) {
            #expect(CapAxis.yaw.label == "Draai Z")
            #expect(ActionText.describe(.showLayer("no-such-layer")) == "Toon scherm no-such-layer")
            let layout = Layout(id: "t", name: "t", device: "d", blocks: [Block(kind: "action", keys: [13])])
            #expect(layout.problems.contains("action: geen toets 13"))
        }
        #expect(CapAxis.yaw.label == "Rotation Z")
    }
}
