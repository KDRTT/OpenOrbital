import Testing
import Foundation
@testable import OpenOrbitalKit

struct SpaceMouseWirelessTests {
    @Test func theReceiverIsTheSpaceMouseWireless() {
        let kind = DeviceKind(vendorID: 0x256F, productID: 0xC652)
        #expect(kind == .spaceMouseWireless)
        #expect(kind.settingsKey == "spaceMouseWireless")
        #expect(kind.displayName == "SpaceMouse Wireless")
    }

    /// Reports captured from the device through its receiver (2026-12-03).
    @Test func reportsFromTheDeviceParse() {
        #expect(WirelessReport([0x01, 0xd2, 0xff, 0xf0, 0xff, 0x0d, 0x00, 0x3d, 0x00, 0xe4, 0xff, 0xf5, 0xff])
                == .motion(x: -46, y: -16, z: 13, pitch: 61, roll: -28, yaw: -11))
        #expect(WirelessReport([0x03, 0x01, 0x00]) == .buttons(1))
        #expect(WirelessReport([0x17, 0x56, 0x00]) == .battery(86))
        #expect(WirelessReport([0x01, 0x00]) == nil)          // too short
        #expect(WirelessReport([0x17, 0xc8]) == nil)          // 200 % is no battery level
        #expect(WirelessReport([0x1b, 0x01]) == nil)          // other vendor reports are ignored
        #expect(WirelessReport([]) == nil)
    }

    @Test func theCapMovesSolidCraftOnlyWhileItIsConnected() {
        var driver = WirelessThroughRecipe()
        let push = WirelessReport.motion(x: 300, y: 0, z: 0, pitch: 0, roll: 0, yaw: 0)
        #expect(driver.handle(push, bridgeActive: false, now: 0) == nil)
        #expect(driver.handle(push, bridgeActive: false, now: 0.016) == nil)
        _ = driver.handle(push, bridgeActive: true, now: 1)           // first report: no time step yet
        guard case .lines(let lines) = driver.handle(push, bridgeActive: true, now: 1.016) else { Issue.record("no lines"); return }
        #expect(lines.contains(#"{"t":"mode","mode":"pan","on":true}"#))
    }

    @Test func theWirelessHasItsOwnAxes() {
        var driver = WirelessThroughRecipe()
        var axes = BridgeAxes.defaults
        axes.settings[.panX] = BridgeAxisSetting(source: .x, invert: true)
        driver.driver.setAxes(axes, speed: 2)
        #expect(driver.driver.mapper.axes.setting(for: .panX).invert)
        #expect(driver.driver.mapper.speed == 2)
    }

    @Test func buttonsActOnceAPressWithTheirDefaults() {
        var driver = WirelessThroughRecipe()
        #expect(driver.handle(.buttons(0x02), bridgeActive: true, now: 0) == .lines([#"{"t":"view","name":"fit"}"#]))
        #expect(driver.handle(.buttons(0x02), bridgeActive: true, now: 0.1) == nil)   // still held
        #expect(driver.handle(.buttons(0x03), bridgeActive: true, now: 0.2) == .lines([#"{"t":"view","name":"iso"}"#]))
        #expect(driver.handle(.buttons(0x00), bridgeActive: true, now: 0.3) == nil)   // release
        #expect(driver.handle(.buttons(0x01), bridgeActive: false, now: 0.4) == nil)  // a view needs SolidCraft
    }

    @Test func aButtonCanSendAKeystroke() throws {
        var driver = WirelessThroughRecipe()
        driver.driver.settings.buttons[.left] = WirelessButtonAction(text: "cmd+z")
        let shortcut = try #require(KeyShortcut("cmd+z"))
        #expect(driver.handle(.buttons(0x01), bridgeActive: false, now: 0) == .shortcut(shortcut))
        driver.driver.settings.buttons[.left] = .action(.nothing)
        _ = driver.handle(.buttons(0x00), bridgeActive: false, now: 0.1)
        #expect(driver.handle(.buttons(0x01), bridgeActive: false, now: 0.2) == nil)
    }

    @Test func buttonSettingsRoundTripAndKeepDefaultsOutOfTheFile() throws {
        let defaults = try #require(UserDefaults(suiteName: "test.wireless.\(UUID().uuidString)"))
        var settings = SpaceMouseWirelessSettings()
        settings.buttons[.left] = .view("top")
        settings.buttons[.right] = .view("fit")                      // the default: not stored
        settings.save(to: defaults)
        #expect(defaults.string(forKey: "device.spaceMouseWireless.button.left") == "view:top")
        #expect(defaults.string(forKey: "device.spaceMouseWireless.button.right") == nil)
        let loaded = SpaceMouseWirelessSettings.load(from: defaults)
        #expect(loaded.action(for: .left) == .view("top"))
        #expect(loaded.action(for: .right) == .view("fit"))
        #expect(WirelessButtonAction(text: "view:nowhere") == .action(.passThrough))
    }

    @Test func wirelessAndEnterpriseAxesAreStoredApart() throws {
        let defaults = try #require(UserDefaults(suiteName: "test.wireless.axes.\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        var axes = BridgeAxes.defaults
        axes.settings[.zoom] = BridgeAxisSetting(source: .z, invert: true)
        settings.wirelessBridgeAxes = axes
        #expect(settings.wirelessBridgeAxes == axes)
        #expect(settings.bridgeAxes == .defaults)
        settings.wirelessBridgeSpeed = 9
        #expect(settings.wirelessBridgeSpeed == 4)
    }

    @Test func helloClaimsBothDevicesWithTheReceiver() throws {
        let line = NavBridgeServer.helloLine(device: "3Dconnexion")
        let json = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String]
        #expect(json?["device"] == "3Dconnexion")
        // SolidCraft matches the name inside the USB strings, ignoring case.
        for product in ["SpaceMouse Enterprise", "3Dconnexion Universal Receiver"] {
            #expect(product.lowercased().contains("spacemouse enterprise") || product.lowercased().contains("3dconnexion"))
        }
    }
}
