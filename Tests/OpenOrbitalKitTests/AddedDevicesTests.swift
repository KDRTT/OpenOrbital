import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// HID interfaces made up for a test: no device is looked for, opened or read.
@MainActor
final class FakeHIDInputs: HIDInputs {
    final class Listener: HIDListener {
        let onReport: ([UInt8]) -> Void
        var closed = 0
        init(_ onReport: @escaping ([UInt8]) -> Void) { self.onReport = onReport }
        func close() { closed += 1 }
    }
    var present: [HIDInterface] = []
    var refuses = false
    /// The wait after a watch begins ends at once, unless a test ends it itself (`settled`).
    var settlesAtOnce = true
    var watched: [Set<DeviceIDs>] = []
    var changed: (() -> Void)?, settled: (() -> Void)?
    var listeners: [(id: UInt64, listener: Listener)] = []

    func interfaces(_ ids: DeviceIDs) -> [HIDInterface] { present.filter { $0.vendorID == ids.vendorID && $0.productID == ids.productID } }
    func watch(_ ids: Set<DeviceIDs>, changed: @escaping () -> Void, settled: @escaping () -> Void) {
        watched.append(ids); self.changed = changed; self.settled = settled
        if settlesAtOnce, !ids.isEmpty { settled() }
    }
    func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener? {
        guard !refuses else { return nil }
        let listener = Listener(onReport)
        listeners.append((interface.registryID, listener))
        return listener
    }
    var openIDs: [UInt64] { listeners.filter { $0.listener.closed == 0 }.map(\.id) }
    /// A device report, to whoever still listens.
    func report(_ bytes: [UInt8]) { listeners.filter { $0.listener.closed == 0 }.forEach { $0.listener.onReport(bytes) } }
}

enum MadeUp {
    /// The six-key fixture's device (0x1209:0x0001): its vendor interface, unless something else is given.
    static func interface(_ id: UInt64 = 1, vendor: Int = 0x1209, product: Int = 1, source: Int? = nil, transport: String = "USB", location: Int? = 0x100,
                          page: Int = 0xFF00, usage: Int = 1, _ descriptor: [UInt8] = Descriptors.vendor) -> HIDInterface {
        HIDInterface(registryID: id, vendorID: vendor, productID: product, vendorIDSource: source, transport: transport, locationID: location,
                     primaryUsagePage: page, primaryUsage: usage, descriptor: descriptor)
    }
    static func keyboard(_ id: UInt64 = 2, location: Int? = 0x100) -> HIDInterface { interface(id, location: location, page: 1, usage: 6, Descriptors.bootKeyboard) }
    static func mediaKeys(_ id: UInt64 = 3, location: Int? = 0x100) -> HIDInterface { interface(id, location: location, page: 0x0C, usage: 1, Descriptors.consumerOnly) }
}

/// The check of a whole physical device (docs/history/DESIGN-device-recipe.md, ruling 4; "Apple over Bluetooth").
struct DeviceCheckTests {
    typealias C = DeviceInterfaceCheck
    static let recipe = try! DeviceFixture.read(DeviceFixture.base).device!
    func check(_ interfaces: HIDInterface...) -> C.DeviceVerdict { C.checkDevice(interfaces, recipe: Self.recipe) }

    @Test func oneRefusedInterfaceRefusesTheDevice() {
        guard case .open(let open, _) = check(MadeUp.interface(), MadeUp.mediaKeys()) else { Issue.record("not allowed"); return }
        #expect(open.map(\.registryID) == [1])                       // only the interface the recipe names
        #expect(check(MadeUp.interface(), MadeUp.keyboard()) == .refused(.keyboard, by: MadeUp.keyboard()))
        #expect(check(MadeUp.keyboard(), MadeUp.interface()).refusal == .keyboard)
        #expect(check(MadeUp.interface(), MadeUp.interface(4, page: 1, usage: 2, Descriptors.mouse)).refusal == .mouse)
        let unreadable = MadeUp.interface(5, page: 0xFF01, [])
        #expect(check(MadeUp.interface(), unreadable).refusal == .descriptorUnreadable(.empty))
        #expect(check() == .noInterface && check(MadeUp.mediaKeys()) == .noInterface)
    }

    @Test func appleAndBuiltInAndBluetoothNumberedDevicesAreRefused() {
        #expect(check(MadeUp.interface(vendor: 0x05AC)).refusal == .appleDevice)
        #expect(check(MadeUp.interface(vendor: 0x004C, source: 1, transport: "Bluetooth")).refusal == .appleDevice)
        // macOS's own name of Bluetooth Low Energy (`kIOHIDTransportBluetoothLowEnergyValue`) has spaces.
        #expect(check(MadeUp.interface(source: 2, transport: "Bluetooth Low Energy")).refusal == nil)
        #expect(check(MadeUp.interface(source: 2, transport: "Bluetooth")).refusal == nil)
        // Over Bluetooth a vendor id nobody says the source of could be a company id; over USB macOS never gives one.
        for transport in ["Bluetooth", "Bluetooth Low Energy", "BluetoothLowEnergy"] {
            #expect(check(MadeUp.interface(transport: transport)).refusal == .vendorIDSource, "\(transport)")
        }
        #expect(check(MadeUp.interface(source: 2)).refusal == nil && check(MadeUp.interface()).refusal == nil)
        for transport in ["SPI", "FIFO", "I2C", "Virtual", "AirPlay", "", "usb"] {
            #expect(check(MadeUp.interface(transport: transport)).refusal == .transport, "\(transport)")
        }
        #expect(check(MadeUp.interface(source: 1, transport: "Bluetooth")).refusal == .vendorIDSource)
        #expect(check(MadeUp.interface(source: 7)).refusal == .vendorIDSource)
        #expect(check(MadeUp.interface(source: 2, transport: "BluetoothLowEnergy")).refusal == nil)
        #expect(C.Refusal.transport.code == "transport" && C.Refusal.vendorIDSource.code == "vendor-id-source")
    }

    @Test func interfacesAreGroupedByWhereTheDeviceIs() {
        let a = MadeUp.interface(1, location: 1), b = MadeUp.keyboard(2, location: 2), loose = MadeUp.mediaKeys(3, location: nil)
        #expect(C.physicalDevices([a, b]).map { $0.map(\.registryID) } == [[1], [2]])
        #expect(C.physicalDevices([a, b, loose]).map { $0.map(\.registryID) } == [[1, 3], [2, 3]])      // it could be either's
        #expect(C.physicalDevices([loose, MadeUp.mediaKeys(4, location: 0)]).map { $0.map(\.registryID) } == [[3, 4]])
        #expect(C.physicalDevices([]).isEmpty)
    }

    @Test func theMeasuredEnterpriseIsAllowed() throws {
        let m = try MeasuredInterface.load("spacemouse-enterprise")
        let interface = HIDInterface(registryID: 9, vendorID: m.vendorID, productID: m.productID, transport: m.transport, locationID: 0x1113000,
                                     primaryUsagePage: m.primaryUsagePage, primaryUsage: m.primaryUsage, descriptor: m.bytes)
        #expect(C.checkDevice([interface], recipe: BuiltInDevices.enterprise) == .open([interface], warnings: []))
        let lines = DeviceCheckText.lines(interface)
        #expect(lines.count == 3 && lines[0].contains("256f:c633") && lines[0].contains("usage page 0x1 usage 0x8"))
        #expect(lines[1] == "descriptor (\(m.bytes.count) bytes): " + m.reportDescriptor.joined())
        #expect(lines[2] == "descriptor check: nothing a recipe may not read")
        #expect(DeviceCheckText.lines(MadeUp.keyboard())[2] == "descriptor check: refused (keyboard)")
    }

    /// The receiver is not measured: a refusal is logged and changes nothing (it also serves mice).
    @MainActor @Test func theReceiversCheckIsOnlyLogged() {
        let w = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless), bridge = FakeBridge()
        w.navBridge = bridge
        w.interfaces = { [] }
        #expect(w.logCheck().isEmpty)                                 // not plugged in: asked again when it is
        w.interfaces = { [MadeUp.interface(1, vendor: 0x256F, product: 0xC652),
                          MadeUp.interface(2, vendor: 0x256F, product: 0xC652, page: 1, usage: 2, Descriptors.mouse)] }
        #expect(w.logCheck() == ["receiver check (logged only): refused (mouse) by the interface on usage page 0x1 usage 0x2"])
        #expect(w.logCheck().isEmpty)                                 // once
        w.received([3, 2, 0])
        #expect(bridge.views == ["fit"])
    }
}

/// The generic, listen-only driver (stage D, part 1).
@MainActor
struct AddedDevicesTests {
    typealias D = DeviceFixture

    @MainActor final class Env {
        var sent: [String] = [], media: [MediaKey] = [], scrolled: [Int] = [], time = 0.0
        let inputs = FakeHIDInputs(), bridge = FakeBridge(), defaults = Recipes.defaults()
        let registry: RecipeRegistry
        private(set) var controller: StandaloneController!, driver: AddedDeviceDriver!
        init(_ recipes: [ValidatedRecipe]) {
            registry = try! RecipeRegistry(Recipes.builtIn + recipes)
            controller = StandaloneController(device: FakeDevice(), hooks: .init(
                send: { [unowned self] shortcut, _ in sent.append(shortcut.description); return true },
                scroll: { [unowned self] pixels, _ in scrolled.append(pixels) }, handBack: {}, now: { [unowned self] in time },
                media: { [unowned self] in media.append($0); return true }), settings: defaults, registry: registry)
            controller.solidCraft?.navBridge = bridge
            controller.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
            driver = AddedDeviceDriver(host: controller, registry: registry, inputs: inputs, settings: defaults)
        }
    }

    func recipe(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> ValidatedRecipe {
        var object = D.base
        change(&object)
        return try D.read(object)
    }
    func sixKeys(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> Env { Env([try recipe(change)]) }

    @Test func onlyRecipesWithInputAndNoCoreDriverAreServed() throws {
        #expect(AddedDeviceDriver.served(by: Recipes.registry()).isEmpty)                     // the built-in ones have drivers
        let env = try sixKeys()
        #expect(AddedDeviceDriver.served(by: env.registry).map(\.settingsKey) == ["exampleSixKeys"])
        env.registry.setSwitchedOff(["com.example.sixkeys"])
        #expect(AddedDeviceDriver.served(by: env.registry).isEmpty)
        // An unknown driver name provides nothing; its keys are still read. A core driver's device never is.
        #expect(AddedDeviceDriver.served(by: try RecipeRegistry([try recipe { $0["driver"] = "acme" }])).count == 1)
        let receiver = try recipe { $0["match"] = ["vendorId": "0x256F", "productId": "0xC652", "usagePage": "0xFF01"] }
        #expect(AddedDeviceDriver.served(by: try RecipeRegistry([receiver])).isEmpty)
        #expect(AddedDeviceDriver.served(by: try RecipeRegistry([try recipe { $0["input"] = nil; $0["pairs"] = []; D.first("keys", ["canHold": false])(&$0) }])).isEmpty)
    }

    @Test func itListensToTheInterfaceTheRecipeNamesAndStops() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface(), MadeUp.mediaKeys()]
        env.driver.start()
        #expect(env.inputs.openIDs == [1] && env.driver.states == ["exampleSixKeys": .listening])
        #expect(env.inputs.watched == [Set([DeviceIDs(vendorID: 0x1209, productID: 1)])])
        env.driver.sync()
        #expect(env.inputs.listeners.count == 1)                                              // opened once
        env.registry.setSwitchedOff(["com.example.sixkeys"]); env.driver.sync()
        #expect(env.inputs.openIDs.isEmpty && env.driver.states.isEmpty && env.inputs.watched.last?.isEmpty == true)
        env.registry.setSwitchedOff([]); env.driver.sync()
        #expect(env.inputs.openIDs == [1])
        env.driver.stop()
        #expect(env.inputs.openIDs.isEmpty && env.inputs.listeners.allSatisfy { $0.listener.closed == 1 } && env.inputs.watched.last?.isEmpty == true)
    }

    @Test func aDeviceWithAKeyboardIsNeverOpened() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface(), MadeUp.keyboard()]
        env.driver.start()
        #expect(env.inputs.listeners.isEmpty && env.driver.states == ["exampleSixKeys": .refused(.keyboard)])
        // The keyboard is another device with the same ids, plugged in elsewhere: the first one is fine.
        env.inputs.present = [MadeUp.interface(), MadeUp.keyboard(location: 0x200)]
        env.driver.sync()
        #expect(env.inputs.openIDs == [1] && env.driver.states == ["exampleSixKeys": .listening])
    }

    @Test func interfacesThatArriveOneByOne() throws {
        let env = try sixKeys()
        env.driver.start()
        #expect(env.driver.states == ["exampleSixKeys": .notConnected])
        env.inputs.present = [MadeUp.interface()]
        env.inputs.changed?()
        env.driver.sync()                                                                     // a settings change meanwhile
        #expect(env.inputs.listeners.isEmpty)                                                 // the rest may still come
        env.inputs.settled?()
        #expect(env.inputs.openIDs == [1])
        // A keyboard interface that shows up late: the device is let go at once.
        env.inputs.present.append(MadeUp.keyboard())
        env.inputs.changed?()
        #expect(env.inputs.openIDs.isEmpty)
        env.inputs.settled?()
        #expect(env.driver.states == ["exampleSixKeys": .refused(.keyboard)])
        // Unplugged and plugged in again.
        env.inputs.present = []
        env.inputs.changed?(); env.inputs.settled?()
        env.inputs.present = [MadeUp.interface(8)]
        env.inputs.changed?(); env.inputs.settled?()
        #expect(env.inputs.openIDs == [8])
        env.inputs.present = []
        env.inputs.changed?()
        #expect(env.inputs.openIDs.isEmpty)
    }

    /// A device that arrives while the driver starts, or while another recipe is added, is not opened half there.
    @Test func theWaitStartsAgainWithEveryNewWatch() throws {
        let other = try recipe {
            $0["id"] = "com.example.other"; $0["settingsKey"] = "exampleOther"
            $0["match"] = ["vendorId": "0x1209", "productId": "0x0002", "usagePage": "0xFF00"]
        }
        let env = Env([try recipe(), other])
        env.registry.setSwitchedOff(["com.example.other"])
        env.inputs.settlesAtOnce = false
        env.inputs.present = [MadeUp.interface(1), MadeUp.interface(2, product: 2, location: 0x200)]
        env.driver.start()
        #expect(env.inputs.listeners.isEmpty && env.driver.states == ["exampleSixKeys": .notConnected])
        env.inputs.settled?()
        #expect(env.inputs.openIDs == [1])
        env.registry.setSwitchedOff([]); env.driver.sync()                                     // the set changes
        #expect(env.inputs.openIDs == [1] && env.driver.states["exampleOther"] == .notConnected)
        env.inputs.changed?()                                                                  // still arriving
        env.registry.setSwitchedOff(["com.example.sixkeys"]); env.driver.sync()                // and changes again meanwhile
        #expect(env.inputs.openIDs.isEmpty)
        env.inputs.settled?()
        #expect(env.inputs.openIDs == [2])
    }

    /// The Mac locks between two reports of a cap that sends push and tilt apart: the push before the lock is gone.
    @Test func aLockedMacDropsTheCapsLastPush() throws {
        let twoReports = try recipe {
            func axis(_ name: String, _ byte: Int) -> [String: Any] { ["axis": name, "byte": byte, "size": 2, "signed": true, "full": 350] }
            $0["input"] = ["reports": [
                ["id": 1, "minLength": 7, "axes": [axis("x", 1), axis("y", 3), axis("z", 5)]],
                ["id": 4, "minLength": 7, "axes": [axis("pitch", 1), axis("roll", 3), axis("yaw", 5)]],
                ["id": 2, "minLength": 2, "bits": (1...6).map { ["key": "key\($0)", "byte": 1, "bit": $0 - 1] }]]]
        }
        let env = Env([twoReports])
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        env.inputs.report([1, 0x5E, 1, 0, 0, 0, 0]); env.time = 0.016                           // x fully right
        env.controller.macLocked = true; env.driver.macLockChanged()
        env.controller.macLocked = false; env.driver.macLockChanged()
        env.inputs.report([4, 0, 0, 0, 0, 0, 0]); env.time = 0.032
        env.inputs.report([4, 0, 0, 0, 0, 0, 0])
        #expect(env.bridge.lines.isEmpty)
    }

    @Test func aRefusedOpenIsTriedAgain() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface()]; env.inputs.refuses = true
        var told = 0
        env.driver.onStatesChanged = { told += 1 }
        env.driver.start()
        #expect(env.driver.states == ["exampleSixKeys": .cannotOpen] && told == 1)
        env.inputs.refuses = false
        env.driver.sync()
        #expect(env.driver.states == ["exampleSixKeys": .listening] && told == 2)
    }

    @Test func keysRunTheRecipesActionsThenTheUsers() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        // Key 1 starts a pair (with key 2: mute), so alone it acts on its release: Escape to the app in front.
        env.inputs.report([2, 0b1]); #expect(env.sent.isEmpty)
        env.inputs.report([2, 0]); #expect(env.sent == ["escape"])
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0b11]); env.inputs.report([2, 0])
        #expect(env.media == [.mute] && env.sent == ["escape"])
        // The user's layouts for this device win, per app.
        LayoutStore.save(Layout(id: "any", name: "Any", device: "exampleSixKeys", keys: ["key1": .keystroke("cmd+z", .frontApp)]), to: env.defaults)
        LayoutStore.save(Layout(id: "xcode", name: "Xcode", device: "exampleSixKeys", app: "com.apple.dt.Xcode",
                                keys: ["key1": .keystroke("cmd+b", .frontApp)]), to: env.defaults)
        env.driver.sync()
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0])
        env.controller.frontmostChanged(bundleID: "com.apple.dt.Xcode", pid: 8)
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0])
        #expect(env.sent == ["escape", KeyShortcut("cmd+z")!.description, KeyShortcut("cmd+b")!.description])
    }

    @Test func theCapReachesTheModules() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        env.inputs.report(capReport([350, 0, 0, 0, 0, 0])); env.time = 0.016
        env.inputs.report(capReport([350, 0, 0, 0, 0, 0]))
        #expect(env.bridge.lines.contains(#"{"t":"mode","mode":"pan","on":true}"#))
        // SolidCraft loses the cap: nothing more goes to it.
        env.controller.frontmostChanged(bundleID: "com.apple.dt.Xcode", pid: 8)
        let lines = env.bridge.lines.count
        env.time = 0.032; env.inputs.report(capReport([350, 0, 0, 0, 0, 0]))
        #expect(env.bridge.lines.count == lines)
    }

    /// Older SpaceMice send the push and the tilt in two reports: each keeps what the other said.
    @Test func axesInTwoReportsAreJoined() {
        var cap = CapMotion()
        cap.apply([.init(.x, 10), .init(.y, 20), .init(.z, 30)])
        cap.apply([.init(.pitch, 1), .init(.roll, 2), .init(.yaw, 3)])
        cap.apply([.init(.x, 0)])
        let values: [Int] = [cap.x, cap.y, cap.z, cap.pitch, cap.roll, cap.yaw], joined: [Int] = [0, 20, 30, 1, 2, 3]
        #expect(values == joined)
    }

    @Test func aLockedMacLetsNothingThrough() throws {
        let env = try sixKeys()
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        env.inputs.report([2, 0b1])                                                           // held back when the Mac locks
        env.controller.macLocked = true; env.driver.macLockChanged()
        env.inputs.report(capReport([350, 0, 0, 0, 0, 0]))
        env.inputs.report([2, 0b10]); env.inputs.report([2, 0b1])
        env.controller.macLocked = false; env.driver.macLockChanged()
        env.inputs.report([2, 0])
        #expect(env.sent.isEmpty && env.media.isEmpty && env.bridge.lines.isEmpty)
        env.inputs.report([2, 0b1]); env.inputs.report([2, 0])
        #expect(env.sent == ["escape"])
    }

    /// A device without report ids: the driver puts the 0 in front, so the recipe counts bytes as always.
    @Test func aDeviceWithoutReportIDsItsLockKeyAndItsBattery() throws {
        let recipe = try recipe {
            $0["has"] = ["battery": true]; $0["pairs"] = []; $0["drawings"] = []; $0["translations"] = nil
            $0["keys"] = [["id": "lock", "label": "Lock", "job": "lock"], ["id": "v1", "label": "V1", "job": "showScreen", "shows": "V1"]]
            $0["input"] = ["reports": [["id": 0, "minLength": 3, "bits": [["key": "lock", "byte": 1, "bit": 0], ["key": "v1", "byte": 1, "bit": 1]],
                                        "battery": ["byte": 2, "max": 200]]]]
        }
        let env = Env([recipe])
        env.controller.frontmostChanged(bundleID: "com.apple.dt.Xcode", pid: 8)
        env.inputs.present = [MadeUp.interface()]
        var battery: [String] = []
        env.driver.onBattery = { battery.append("\($0) \($1)") }
        env.driver.start()
        env.inputs.report([1, 100]); env.inputs.report([0, 100])
        #expect(env.controller.isLocked && battery == ["exampleSixKeys 50", "exampleSixKeys 50"])
        #expect(env.controller.shownLayer == nil)
        env.inputs.report([2, 100]); env.inputs.report([0, 100])                              // V1: its screen
        #expect(env.controller.shownLayer == "claude")
        env.inputs.report([2, 100])                                                           // V1 again: leave its screen
        #expect(env.controller.shownLayer == nil)
    }

    @Test func anInterfaceHasOneReaderAndTheRecipeThatNamesTheUsageWins() throws {
        let page = try recipe(), usage = try recipe {
            $0["id"] = "com.example.usage"; $0["settingsKey"] = "exampleUsage"
            $0["match"] = ["vendorId": "0x1209", "productId": "0x0001", "usagePage": "0xFF00", "usage": "0x0001"]
        }
        let env = Env([page, usage])
        env.inputs.present = [MadeUp.interface()]
        env.driver.start()
        #expect(env.inputs.listeners.count == 1 && env.driver.states == ["exampleUsage": .listening, "exampleSixKeys": .notConnected])
    }

    /// Design, "How the validator enforces the device rules", 3: the generic driver listens, shared, and nothing else.
    @Test func theDriversSourcesCanNeitherWriteNorTakeADevice() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenOrbitalKit")
        for file in ["AddedDevices.swift", "AddedDevicesController.swift", "LiveHIDInputs.swift", "HIDInterfaceReader.swift"] {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for word in ["SetReport", "SetValue", "Seize", "IOUSB", "IOServiceOpen", "IOHIDManager", "TDxDirect", "Transaction", "GetReport"] {
                #expect(!text.contains(word), "\(file) mentions \(word)")
            }
            if file != "LiveHIDInputs.swift" { #expect(!text.contains("IOHIDDeviceOpen"), "\(file)") }
        }
        let live = try String(contentsOf: folder.appendingPathComponent("LiveHIDInputs.swift"), encoding: .utf8)
        #expect(live.components(separatedBy: "IOHIDDeviceOpen(").count == 2 && live.contains("IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))"))
    }
}

/// Added devices run in every mode (stage D, part 2): own mode's controller has them while it runs, else one without a screen.
@MainActor
struct AddedDevicesControllerTests {
    @MainActor final class Env {
        var sent: [String] = [], log: [String] = [], claims: (() -> String)?
        let inputs = FakeHIDInputs(), settings = AppSettings(defaults: Recipes.defaults()), registry: RecipeRegistry
        let device = FakeDevice(), ownDevice = FakeDevice()
        var bridges: [FakeBridge] = [], openBridges = 0, hostsMade = 0, hostsStopped = 0
        private(set) var added: AddedDevicesController!
        init(_ recipes: [ValidatedRecipe]) {
            registry = try! RecipeRegistry(Recipes.builtIn + recipes)
            added = AddedDevicesController(settings: settings, registry: registry, inputs: inputs, alone: { [unowned self] in
                hostsMade += 1
                let controller = AloneHost.controller(hooks: hooks("alone"), media: nil, settings: settings, registry: registry)
                controller.frontmostChanged(bundleID: "io.tangencylabs.solidcraft", pid: 7)
                return AloneHost(controller: controller, openBridge: { [unowned self] claims, _ in
                    let bridge = FakeBridge()
                    bridges.append(bridge); openBridges += 1; self.claims = claims
                    return (bridge, { [unowned self] in openBridges -= 1 })
                }, stop: { [unowned self] in hostsStopped += 1 })
            })
        }
        func hooks(_ who: String) -> StandaloneController.Hooks {
            var time = 0.0
            return .init(send: { [unowned self] shortcut, _ in sent.append("\(who) \(shortcut.description)"); return true }, scroll: { _, _ in },
                         handBack: { [unowned self] in log.append("\(who) handBack") }, now: { time += 0.016; return time })
        }
        func ownController() -> StandaloneController {
            let controller = StandaloneController(device: ownDevice, hooks: hooks("own"), settings: settings.defaults, registry: registry)
            controller.frontmostChanged(bundleID: "com.apple.dt.Xcode", pid: 8)
            return controller
        }
        func pressKey1() { inputs.report([2, 0b1]); inputs.report([2, 0]) }
        func pushCap() { inputs.report(capReport([350, 0, 0, 0, 0, 0])); inputs.report(capReport([350, 0, 0, 0, 0, 0])) }
    }

    func env(plugged: Bool = true, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> Env {
        let env = Env([try AddedDevicesTests().recipe(change)])
        if plugged { env.inputs.present = [Self.named(MadeUp.interface())] }
        return env
    }
    /// The bridge claims a device by the product name it gives itself (`AddedDevicesController.syncBridge`).
    static func named(_ interface: HIDInterface, _ name: String = "Six Keys") -> HIDInterface { var named = interface; named.product = name; return named }

    @Test func aDeviceWorksWithoutOwnModeAndWithoutTheEnterprise() throws {
        let env = try env()
        env.added.start()
        #expect(env.added.states == ["exampleSixKeys": .listening] && env.hostsMade == 1)
        env.pressKey1()
        #expect(env.sent == ["alone escape"])
        env.pushCap()
        #expect(env.bridges.count == 1 && !env.bridges[0].lines.isEmpty && env.added.bridgeState == "connected")
        env.inputs.present = []; env.inputs.changed?(); env.inputs.settled?()                  // unplugged
        #expect(env.inputs.openIDs.isEmpty && env.added.alone == nil && env.hostsStopped == 1 && env.openBridges == 0)
        #expect(env.added.bridgeState == "off")
    }

    @Test func withoutSuchADeviceNothingIsMade() throws {
        let env = try env(plugged: false)
        env.added.start(); env.added.applySettings(); env.added.sleep(); env.added.wake(); env.added.ownModeChanged(nil)
        #expect(env.hostsMade == 0 && env.added.states == ["exampleSixKeys": .notConnected])
        let none = Env([])
        none.added.start()
        #expect(none.hostsMade == 0 && none.inputs.watched.isEmpty && none.added.states.isEmpty)
    }

    /// The device stays open while the mode changes; a key held over the change runs nothing.
    @Test func ownModesControllerHasTheDevicesWhileItRuns() throws {
        let env = try env()
        env.added.start()
        env.inputs.report([2, 0b1])
        let own = env.ownController()
        env.added.ownModeChanged(own)
        #expect(env.openBridges == 0 && env.added.alone == nil && env.hostsStopped == 1)        // the port is own mode's
        env.inputs.report([2, 0])
        #expect(env.sent.isEmpty)
        env.pressKey1()
        #expect(env.sent == ["own escape"] && env.inputs.listeners.count == 1 && env.hostsMade == 1)
        env.added.ownModeChanged(nil)
        env.pressKey1()
        #expect(env.sent == ["own escape", "alone escape"] && env.hostsMade == 2 && env.inputs.listeners.count == 1)
        #expect(!env.ownDevice.closed && env.log.isEmpty)                                       // own mode's device is never touched
    }

    /// Approved, updated and removed at run time: the registry's notice is all the driver needs.
    @Test func anAddedRecipeStartsAndARemovedOneStops() throws {
        let env = Env([])
        env.added.start()
        env.inputs.present = [MadeUp.interface()]
        env.registry.setUserRecipes([try AddedDevicesTests().recipe()])
        #expect(env.added.states == ["exampleSixKeys": .listening] && env.hostsMade == 1)
        env.registry.setUserRecipes([try AddedDevicesTests().recipe { D.first("keys", ["default": "key:space@front"])(&$0) }])
        env.pressKey1()
        #expect(env.inputs.listeners.count == 2 && env.inputs.openIDs == [1] && env.sent == ["alone space"])
        env.registry.setUserRecipes([])
        #expect(env.inputs.openIDs.isEmpty && env.added.alone == nil && env.added.states.isEmpty)
    }
    typealias D = DeviceFixture

    /// `OwnRoute.stop` gives the devices back, so none of them keeps talking to a controller that stopped.
    @Test func aStoppedOwnModeLetsGoOfTheAddedDevices() throws {
        let env = try env()
        let route = OwnRoute(settings: env.settings, registry: env.registry, open: { _ in throw RouteError("never") })
        route.onController = { env.added.ownModeChanged($0) }
        env.added.start()
        let own = env.ownController()
        route.adopt(own)
        #expect(env.added.driver.host === own)
        route.stop()
        #expect(env.added.driver.host !== own && env.added.driver.host === env.added.alone?.controller && env.ownDevice.closed)
        env.pressKey1()
        #expect(env.sent == ["alone escape"])
        var told = 0
        route.onController = { _ in told += 1 }
        route.stop()                                                                          // nothing ran: nothing to tell
        #expect(told == 0)
    }

    @Test func quitAndSleepLetEveryDeviceGo() throws {
        let env = try env()
        env.added.start()
        env.added.sleep()
        #expect(env.inputs.openIDs.isEmpty && env.added.alone == nil && env.openBridges == 0 && env.inputs.watched.last?.isEmpty == true)
        env.added.applySettings()
        env.registry.setSwitchedOff(["openorbital.music"])                                     // still asleep
        #expect(env.inputs.openIDs.isEmpty)
        env.added.wake()
        #expect(env.inputs.openIDs == [1])
        env.added.end()
        #expect(env.inputs.openIDs.isEmpty && env.added.alone == nil && env.openBridges == 0)
        env.registry.setSwitchedOff([]); env.added.wake(); env.added.applySettings()
        #expect(env.inputs.openIDs.isEmpty)                                                   // nothing starts after the end
    }

    @Test func aLockedMacLetsNothingThroughWithoutOwnModeEither() throws {
        let env = try env()
        env.added.macLocked = true                                                            // locked before the device came
        env.added.start()
        env.pressKey1(); env.pushCap()
        #expect(env.sent.isEmpty && env.bridges.allSatisfy(\.lines.isEmpty))
        env.added.macLocked = false
        env.inputs.report([2, 0b1])                                                           // held when the Mac locks
        env.added.macLocked = true; env.added.macLocked = false
        env.inputs.report([2, 0])
        #expect(env.sent.isEmpty)
        env.pressKey1()
        #expect(env.sent == ["alone escape"])
    }

    @Test func theBridgeNeedsACapItsSettingAndSolidCraft() throws {
        let keysOnly = try env { $0["has"] = [String: Any](); $0["input"] = ["reports": [["id": 2, "minLength": 2, "bits": [["key": "key1", "byte": 1, "bit": 0]]]]] }
        keysOnly.added.start()
        #expect(keysOnly.hostsMade == 1 && keysOnly.bridges.isEmpty)
        let env = try env()
        env.settings.navBridge = false
        env.added.start()
        #expect(env.openBridges == 0)
        env.settings.navBridge = true; env.added.applySettings()
        #expect(env.openBridges == 1)
        env.settings.navBridgePort = false; env.added.applySettings()                         // the port is this bridge
        #expect(env.openBridges == 0)
        env.settings.navBridgePort = true; env.added.applySettings()
        #expect(env.openBridges == 1)
        env.registry.setSwitchedOff(["openorbital.solidcraft"])
        #expect(env.openBridges == 0)
        env.registry.setSwitchedOff([])
        #expect(env.openBridges == 1)
    }

    /// The name a device gives itself goes into a line of JSON. A name that is not plain text as it is would claim nothing
    /// (SolidCraft matches the device's own name): such a device's cap is not bridged, or SolidCraft could get it twice.
    @Test func theClaimedNameIsPlainText() throws {
        #expect(AddedDevicesController.plain("Six\"},{Keys\n é 3D_pad-1.0") == "SixKeys  3D_pad-1.0")
        let env = try env()
        env.inputs.present[0].product = "Six\"},{Keys\n é 3D_pad-1.0"
        env.added.start()
        env.pushCap()
        #expect(env.openBridges == 0 && env.claims == nil && env.added.claimedName == "")
        let unnamed = try self.env()
        unnamed.inputs.present[0].product = ""
        unnamed.added.start()
        #expect(unnamed.openBridges == 0)
        let plain = try self.env()
        plain.added.start()
        #expect(plain.claims?() == "Six Keys")
    }

    /// Two devices with a cap: only the one the bridge's hello names sends its movement through the bridge; SolidCraft
    /// reads the other itself. When the named one goes, the bridge opens again for the other.
    @Test func solidCraftGetsTheMovementOfOneDeviceOnce() throws {
        let one = try env()
        one.added.start(); one.pushCap()
        let alone = one.bridges[0].lines.count
        #expect(alone > 0)
        let other = try AddedDevicesTests().recipe { $0["id"] = "com.example.other"; $0["settingsKey"] = "exampleOther"
            $0["match"] = ["vendorId": "0x1209", "productId": "0x0002", "usagePage": "0xFF00"] }
        let two = Env([try AddedDevicesTests().recipe(), other])
        two.inputs.present = [Self.named(MadeUp.interface()), Self.named(MadeUp.interface(5, product: 2, location: 0x200), "Other Pad")]
        two.added.start()
        #expect(two.added.states == ["exampleSixKeys": .listening, "exampleOther": .listening] && two.claims?() == "Six Keys")
        two.pushCap()                                                                          // both devices move
        #expect(two.bridges.count == 1 && two.bridges[0].lines.count == alone)
        two.inputs.present.removeFirst(); two.inputs.changed?(); two.inputs.settled?()
        #expect(two.openBridges == 1 && two.bridges.count == 2 && two.claims?() == "Other Pad")

        // SolidCraft looks for "Six Keys" inside the names and so leaves "SIX KEYS Pro" alone too: its cap comes through the bridge.
        let alike = Env([try AddedDevicesTests().recipe(), other])
        alike.inputs.present = [Self.named(MadeUp.interface()), Self.named(MadeUp.interface(5, product: 2, location: 0x200), "SIX KEYS Pro (é)")]
        alike.added.start()
        alike.pushCap()
        #expect(alike.claims?() == "Six Keys" && alike.bridges.count == 1 && alike.bridges[0].lines.count > alone)
    }

    /// Without a screen nothing is drawn and nothing that feeds a screen runs.
    @Test func theControllerWithoutAScreenDrawsNothing() throws {
        let env = try env(), device = FakeDevice()
        let controller = StandaloneController(device: device, hooks: env.hooks("x"), settings: env.settings.defaults, registry: env.registry, drawsScreen: false)
        controller.start()
        controller.perform(.showLayer("music")); controller.pressScreenKey("V2")
        controller.macLocked = true; controller.macLocked = false
        controller.redrawIfNeeded()
        #expect(device.frames == 0 && device.brightness == nil && controller.screenState.page != "music")
        controller.stop()
        #expect(device.frames == 0 && device.brightness == nil)
    }
}
