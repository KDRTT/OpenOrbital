import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// Stage D, part 1: own mode runs from the raw reports as the device's recipe describes them.
@MainActor
struct RecipeInputPathTests {
    typealias A = InputReportReaderAgreementTests

    func controller(registry: RecipeRegistry = Recipes.registry()) -> (StandaloneController, FakeBridge) {
        let c = StandaloneController(device: FakeDevice(), hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                     settings: Recipes.defaults(), registry: registry)
        let bridge = FakeBridge()
        c.solidCraft?.navBridge = bridge
        c.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
        return (c, bridge)
    }

    /// The required step of the switch-over (docs/history/DESIGN-device-recipe.md, difference 2): a held view key waits for its own
    /// release. A report-28 code the recipe doesn't know, and other keys' releases, leave it waiting.
    @Test func aHeldViewKeyFiresOnItsOwnReleaseOnly() {
        for (key, view) in [("topBottom", "top"), ("frontBack", "front"), ("rightLeft", "right")] {
            let (c, bridge) = controller()
            c.handle(report: A.report3([key]))
            c.handle(report: [28, 200]); c.handle(report: [28, 0])
            c.handle(report: [28, A.code("enter")]); c.handle(report: [28, 0])
            c.handle(report: A.report3([key, "esc"])); c.handle(report: A.report3([key]))
            #expect(bridge.views.isEmpty, "\(key)")
            c.handle(report: A.report3([]))
            #expect(bridge.views == [view], "\(key)")
        }
    }

    @Test func theModuleIsToldNoReleaseWithoutAKey() {
        let (c, bridge) = controller()
        _ = c.solidCraft?.keyEvent(.topBottom, down: true)
        _ = c.solidCraft?.keyEvent(.frontBack, down: false)
        #expect(bridge.views.isEmpty)
        _ = c.solidCraft?.keyEvent(.topBottom, down: false)
        #expect(bridge.views == ["top"])
    }

    @Test func everyKeyOfTheRecipeReachesTheController() {
        let (c, _) = controller()
        var log: [String] = []
        c.keyTrace = { log.append($0) }
        c.specialActions = SpecialActions(pairs: [:])
        for (key, code) in A.enterpriseCodes {
            log = []
            c.handle(report: [28, UInt8(code)]); c.handle(report: [28, 0])
            #expect(log.count == 2 && log[0].contains("key=\(key) down=yes") && log[1].contains("key=\(key) down=no"), "\(key): \(log)")
        }
        #expect(EnterpriseKeyID.allCases.compactMap(\.displayNumber) == Array(1...12) && EnterpriseKeyID.lock.displayNumber == nil)
        // Reports the recipe doesn't know, short ones and none at all do nothing.
        log = []
        for bytes in [[], [28], [3], [29, 1], [23, 50], [28, 250]] as [[UInt8]] { c.handle(report: bytes) }
        #expect(log.isEmpty)
    }

    /// Without any recipe the built-in one still reads the device (own mode itself doesn't start then).
    @Test func theControllerReadsWithTheRecipeInUseElseTheBuiltInOne() {
        #expect(StandaloneController.enterpriseRecipe(in: Recipes.registry())?.id == "openorbital.spacemouse-enterprise")
        #expect(StandaloneController.enterpriseRecipe(in: RecipeRegistry())?.id == "openorbital.spacemouse-enterprise")
        #expect(StandaloneController.enterpriseRecipe(in: Recipes.registry(off: Set(Recipes.ids)))?.input != nil)
    }

    // MARK: SpaceMouse Wireless

    func wireless() -> (SpaceMouseWirelessController, FakeBridge) {
        let controller = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless), bridge = FakeBridge()
        controller.navBridge = bridge
        return (controller, bridge)
    }

    @Test func theWirelesssReportsReachTheBridgeAndTheBattery() throws {
        let (w, bridge) = wireless()
        var battery: [Int] = []
        w.onBattery = { battery.append($0) }
        w.received([23, 86, 0]); w.received([23, 200, 0]); w.received([27, 1]); w.received([])
        #expect(battery == [86])
        w.received([3, 2, 0]); w.received([3, 2, 0]); w.received([3, 0, 0])
        #expect(bridge.views == ["fit"])
        w.received([3, 3, 0]); w.received([3, 0, 0])                         // both at once: left wins
        #expect(bridge.views == ["fit", "iso"])
        w.bridgeWanted = { false }                                          // another app has the cap
        w.received([3, 1, 0]); w.received([3, 0, 0])
        #expect(bridge.views == ["fit", "iso"])
        // Without a recipe nothing is read.
        let none = SpaceMouseWirelessController(recipe: nil)
        none.navBridge = bridge; none.received([3, 1, 0])
        #expect(bridge.views == ["fit", "iso"])
    }

    @Test func aLockedMacLetsOnlyTheBatteryThrough() {
        let (w, bridge) = wireless()
        var battery: [Int] = [], sent: [String] = []
        w.onBattery = { battery.append($0) }
        w.send = { sent.append($0.description) }
        w.received([3, 1, 0])
        w.macLocked = true
        w.received([3, 3, 0]); w.received([3, 0, 0]); w.received([23, 40, 0]); w.received(capReport([350, 0, 0, 0, 0, 0]))
        #expect(bridge.views == ["iso"] && battery == [40] && sent.isEmpty)
        w.macLocked = false
        w.received([3, 2, 0])
        #expect(bridge.views == ["iso", "fit"])
    }
}
