import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

// The Configure picker's second level (frames C01 and C02): which modes an app offers, choosing a mode edits the mode's layout
// only, making and removing a mode's screen, a refused mode id, and an app without modes left as it was.

struct ModePickerTests {
    static let device = DeviceKind.spaceMouseEnterprise.settingsKey
    static let solid = ModuleCatalog.solidCraftApp
    static let xcode = "com.apple.dt.Xcode"

    func model() -> DeviceLayouts {
        var layouts = DeviceLayouts(device: Self.device)
        layouts.addApp(Self.xcode, name: "Xcode")
        layouts.setDisplayKey(1, to: .keystroke("cmd+b", .frontApp), label: "Build", in: .app(Self.xcode))
        layouts.setDisplayKey(2, to: .keystroke("e", .frontApp), label: "Extrude", in: .app(Self.solid))
        layouts.setSideKey("esc", to: .keystroke("cmd+.", .frontApp), in: .app(Self.solid))
        return layouts
    }

    static let solidModes = ["model", "sketch", "sheetmetal", "assemble", "inspect", "surface", "weldments", "form", "insert", "annotate", "manage", "view", "assemblemode", "drawing", "render", "drawinglayout", "drawingannotate", "drawingparts", "drawingreview"]

    @Test func theModesOfAnAppAreItsRecipesThenTheStoredOnes() {
        var layouts = model()
        #expect(layouts.offeredModes(forApp: Self.xcode).isEmpty)                      // no recipe list, none stored: none
        #expect(layouts.offeredModes(forApp: Self.solid) == Self.solidModes)
        let r1 = layouts.addMode("plugin.maker", forApp: Self.solid)
        #expect(r1 != nil)
        let r2 = layouts.addMode("draft", forApp: Self.xcode)
        #expect(r2 != nil)
        #expect(layouts.offeredModes(forApp: Self.solid) == Self.solidModes + ["plugin.maker"])
        #expect(layouts.offeredModes(forApp: Self.xcode) == ["draft"])                  // stored only
        let r3 = layouts.addMode("sketch", forApp: Self.solid)
        #expect(r3 != nil)                   // a recipe's mode is not listed twice
        #expect(layouts.offeredModes(forApp: Self.solid).filter { $0 == "sketch" }.count == 1)
        #expect(AppModes.label("sheetmetal", forApp: Self.solid) == "Sheet Metal")
        #expect(AppModes.label("plugin.maker", forApp: Self.solid) == "plugin.maker")     // no label: the id as stored
    }

    @Test func choosingAModeEditsTheModesLayoutAndLeavesTheAppsAlone() throws {
        var layouts = model()
        let added = layouts.addMode("sketch", forApp: Self.solid)
        let scope = try #require(added)
        #expect(scope == .appContext(Self.solid, context: "sketch"))
        let before = layouts.layouts
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let beforeData = try encoder.encode(before)
        layouts.setDisplayKey(2, to: .keystroke("l", .frontApp), label: "Line", in: scope)
        layouts.setSideKey("esc", to: .keystroke("cmd+z", .frontApp), in: scope)
        #expect(layouts.layouts == before)
        #expect(try encoder.encode(layouts.layouts) == beforeData)                // the app's own layout, byte for byte
        #expect(layouts.shownScreen(scope).blocks.contains { $0.labels[2] == "Line" })
        #expect(layouts.sideKey("esc", in: scope) == .keystroke("cmd+z", .frontApp))
        #expect(layouts.sideKey("esc", in: .app(Self.solid)) == .keystroke("cmd+.", .frontApp))
    }

    @Test func aModeWithoutAScreenGetsACopyOfTheApps() {
        var layouts = model()
        #expect(!layouts.modeHasScreen("sheetmetal", forApp: Self.solid))
        let r4 = layouts.makeModeScreen("sheetmetal", forApp: Self.solid)
        #expect(r4)
        #expect(layouts.modeHasScreen("sheetmetal", forApp: Self.solid))
        #expect(layouts.screen(.appContext(Self.solid, context: "sheetmetal")).blocks == layouts.screen(.app(Self.solid)).blocks)
        #expect(layouts.sideKey("esc", in: .appContext(Self.solid, context: "sheetmetal")) == .builtIn)   // side keys start empty
        let r5 = layouts.makeModeScreen("sheetmetal", forApp: Self.solid)
        #expect(!r5)             // once
    }

    @Test func aModeThatOnlyHoldsSideKeysStillGetsAScreen() {
        var layouts = model()
        let scope = LayoutScope.appContext(Self.solid, context: "model")
        layouts.setSideKey("esc", to: .keystroke("cmd+z", .frontApp), in: scope)
        #expect(!layouts.modeHasScreen("model", forApp: Self.solid))
        let r6 = layouts.makeModeScreen("model", forApp: Self.solid)
        #expect(r6)
        #expect(layouts.modeHasScreen("model", forApp: Self.solid))
        #expect(layouts.sideKey("esc", in: scope) == .keystroke("cmd+z", .frontApp))   // kept
    }

    @Test func removingAModesScreenGoesBackToTheAppsScreen() {
        var layouts = model()
        layouts.makeModeScreen("sketch", forApp: Self.solid)
        let r7 = layouts.removeContext("sketch", forApp: Self.solid)
        #expect(r7)
        #expect(!layouts.modeHasScreen("sketch", forApp: Self.solid))
        #expect(layouts.offeredModes(forApp: Self.solid).contains("sketch"))           // still offered: it is the recipe's
        let r8 = layouts.removeContext("sketch", forApp: Self.solid)
        #expect(!r8)
        layouts.addMode("draft", forApp: Self.xcode)
        layouts.removeContext("draft", forApp: Self.xcode)
        #expect(layouts.offeredModes(forApp: Self.xcode).isEmpty)                      // a stored-only mode is gone
    }

    @Test func aRefusedModeIdChangesNothingAndHasOneLineOfRule() {
        var layouts = model()
        let before = layouts
        for bad in ["", "Sketch", "1sketch", "sheet metal", "a@b", "-x", "ske_tch", String(repeating: "a", count: 41)] {
            let r9 = layouts.addMode(bad, forApp: Self.solid)
            #expect(r9 == nil, "\(bad)")
        }
        let r10 = layouts.addMode("sketch", forApp: "")
        #expect(r10 == nil)
        #expect(layouts == before)
        let r11 = layouts.addMode("  sketch ", forApp: Self.solid)
        #expect(r11 == .appContext(Self.solid, context: "sketch"))   // spaces around are not part of it
        #expect(!AppModes.rule.contains("\n") && !AppModes.rule.contains("⟨"))
    }

    @Test func anAppWithoutModesKeepsItsPlainChoice() {
        var layouts = model()
        let appsBefore = layouts.apps
        layouts.addMode("sketch", forApp: Self.solid)
        #expect(layouts.apps == appsBefore)                                             // the app list is the same
        #expect(layouts.offeredModes(forApp: Self.xcode).isEmpty)                      // so Xcode stays a plain entry
        #expect(layouts.offeredModes(forApp: "com.anthropic.claudefordesktop").isEmpty)
        #expect(LayoutScope(text: Self.xcode) == .app(Self.xcode))
    }

    @Test func theNewKeysExist() throws {
        for key in ["settings.configure.addMode", "settings.configure.addMode.title", "settings.configure.addMode.field",
                    "settings.configure.addMode.placeholder", "settings.configure.addMode.button", "settings.configure.addMode.rule",
                    "settings.configure.addMode.detail", "settings.configure.removeMode.button", "settings.configure.removeMode.title",
                    "settings.configure.removeMode.detail", "settings.configure.removeMode.confirm"] {
            #expect(StageBText.english(key) != nil, "\(key)")
        }
    }
}
