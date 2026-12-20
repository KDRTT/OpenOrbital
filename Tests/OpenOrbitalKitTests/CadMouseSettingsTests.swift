import Testing
import Foundation
@testable import OpenOrbitalKit

struct CadMouseSettingsTests {
    private func freshDefaults() -> UserDefaults {
        let name = "test.cadmouse.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsAreSmoothWithCADAppsLeftAlone() {
        let settings = CadMouseSettings.load(from: freshDefaults())
        #expect(settings.smoothScrolling)
        #expect(settings.style == .smooth)
        #expect(settings.excludedApps.contains("io.tangencylabs.solidcraft"))
        #expect(settings.action(for: .middle) == .passThrough)
        #expect(settings.action(for: .thumbBack) == .shortcut(KeyShortcut("cmd+[")!))
    }

    @Test func savedSettingsComeBackUnderTheDeviceKeys() {
        let defaults = freshDefaults()
        var settings = CadMouseSettings()
        settings.speed = 1.5; settings.glide = false; settings.excludedApps = ["com.example"]; settings.style = .native
        settings.buttons[.radial] = .nothing
        settings.buttons[.thumbForward] = ButtonAction(text: "ctrl+right")
        settings.save(to: defaults)
        #expect(defaults.double(forKey: "device.cadMouseProWireless.speed") == 1.5)
        #expect(defaults.string(forKey: "device.cadMouseProWireless.button.radial") == "none")
        #expect(CadMouseSettings.load(from: defaults) == settings)
    }

    @Test func aWrongPlasticityIdSavedEarlierIsCorrected() {
        let defaults = freshDefaults()
        defaults.set(["com.plasticity.desktop", "com.example"], forKey: "device.cadMouseProWireless.excludedApps")
        #expect(CadMouseSettings.load(from: defaults).excludedApps == ["com.electron.plasticity", "com.example"])
        #expect(CadMouseSettings().excludedApps.contains("com.electron.plasticity"))
    }

    @Test func buttonActionsReadTheirText() {
        #expect(ButtonAction(text: "default") == .passThrough)
        #expect(ButtonAction(text: "none") == .nothing)
        #expect(ButtonAction(text: "cmd+[").text == "cmd+[")
        #expect(ButtonAction(text: "nonsense+key") == .passThrough)
        #expect(ButtonAction.presets.allSatisfy { ButtonAction(text: $0.text).text == $0.text })
    }

    @Test func eventButtonsMapToTheMeasuredButtons() {
        #expect(CadMouseButton(eventButton: 2) == .middle)
        #expect(CadMouseButton(eventButton: 3) == .thumbBack)
        #expect(CadMouseButton(eventButton: 4) == .thumbForward)
        #expect(CadMouseButton(eventButton: 0) == nil)
        #expect(CadMouseButton.radial.eventButton == nil)
    }
}

struct EnterpriseKeyActionTests {
    @Test func onlyReassignableKeysAreStoredAndDefaultsClearTheEntry() {
        let name = "test.keys.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        var keys = EnterpriseKeyActions()
        keys.actions[.menu] = .shortcut(KeyShortcut("cmd+shift+4")!)
        keys.actions[.alt] = .nothing
        keys.actions[.lock] = .nothing                 // not reassignable: ignored
        keys.save(to: defaults)
        #expect(defaults.string(forKey: "device.spaceMouseEnterprise.key.menu") == "cmd+shift+4")
        #expect(defaults.string(forKey: "device.spaceMouseEnterprise.key.lock") == nil)
        let loaded = EnterpriseKeyActions.load(from: defaults)
        #expect(loaded.action(for: .menu) == .shortcut(KeyShortcut("cmd+shift+4")!) && loaded.action(for: .alt) == .nothing)
        #expect(loaded.isAssigned(.menu) && !loaded.isAssigned(.fit) && !loaded.isAssigned(.lock))
        var cleared = loaded; cleared.actions[.menu] = nil
        cleared.save(to: defaults)
        #expect(defaults.string(forKey: "device.spaceMouseEnterprise.key.menu") == nil)
    }

    @Test func everyKeyHasAWordedDefaultAndTheDrawingNamesEveryKey() {
        #expect(EnterpriseKeyID.allCases.count == 31)
        #expect(EnterpriseKeyID.allCases.allSatisfy { !$0.builtIn.isEmpty })
        #expect(EnterpriseKeyID.allCases.filter(\.isDisplayKey).count == 12)
    }
}
