import Testing
import Foundation
@testable import OpenOrbitalCore

/// Stage D ruling (docs/history/DESIGN-device-recipe.md, "Ruling for stage D"): the `has.pointer` rule applies to every recipe. A
/// pointer or a wheel is read by a core driver, so `has.pointer` or `has.wheel` needs a driver this app has and that
/// provides it; an unknown driver name no longer counts. `input` on a pointer device stays refused, and at run time
/// `DeviceInterfaceCheck` refuses any interface whose descriptor shows a pointer or a wheel, whatever the recipe says.
struct PointerRuleTests {
    typealias D = DeviceFixture

    @Test func aPointerOrAWheelNeedsAKnownDriverThatProvidesIt() {
        let noInput: (inout [String: Any]) -> Void = { $0.removeValue(forKey: "input"); $0["pairs"] = []; D.first("keys", ["canHold": false])(&$0) }
        for part in ["pointer", "wheel"] {
            // No driver, an unknown one, or a known one without it: refused.
            #expect(D.error { noInput(&$0); $0["has"] = [part: true] } == .needsDriver(part, at: "has.\(part)"))
            #expect(D.error { noInput(&$0); $0["driver"] = "acme-mouse"; $0["has"] = [part: true] } == .needsDriver(part, at: "has.\(part)"))
            #expect(D.error { noInput(&$0); $0["match"] = ["vendorId": "0x256F", "productId": "0xC652", "usagePage": "0xFF00"]
                $0["driver"] = "tdx-receiver"; $0["has"] = [part: true] } == .needsDriver(part, at: "has.\(part)"))
            // `false` asks for nothing.
            #expect(D.error { noInput(&$0); $0["driver"] = "acme-mouse"; $0["has"] = [part: false] } == nil)
        }
        // The CadMouse's driver provides both.
        #expect(D.error { noInput(&$0); $0["match"] = ["vendorId": "0x256F", "productId": "0xC654"]; $0["driver"] = "tdx-cadmouse"
            $0["has"] = ["pointer": true, "wheel": true] } == nil)
        // With input as well, the pointer is refused first (it would be refused for the input next).
        #expect(D.error { $0["driver"] = "acme-mouse"; $0["has"] = ["pointer": true] } == .needsDriver("pointer", at: "has.pointer"))
        // An unknown driver without a pointer still loads with input, as before; the interface check guards the device.
        #expect(D.error { $0["driver"] = "acme" } == nil)
    }

    @Test func theBuiltInRecipesStillLoad() {
        #expect(BuiltInDevices.cadMouse.has.pointer && BuiltInDevices.cadMouse.has.wheel && BuiltInDevices.cadMouse.input == nil)
        #expect(!BuiltInDevices.enterprise.has.pointer && !BuiltInDevices.wireless.has.wheel)
    }
}
