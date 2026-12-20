import Testing
import Foundation
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// What "Add a Device…" may read, and the window's model, without a window and without a device.
@MainActor
final class FakeLearningAccess: LearningAccess {
    var present: [HIDInterface] = []
    var permission: InputMonitoring = .granted
    var asks = 0, allowsWhenAsked = true, refuses = false
    var changed: (() -> Void)?
    var listeners: [FakeHIDInputs.Listener] = []
    var events: [String] = []

    func allInterfaces() -> [HIDInterface] { events.append("read"); return present }
    func watch(changed: @escaping () -> Void) { self.changed = changed }
    func stopWatching() { changed = nil }
    func inputMonitoring() -> InputMonitoring { events.append("permission"); return permission }
    func askInputMonitoring() -> Bool { asks += 1; if allowsWhenAsked { permission = .granted }; return allowsWhenAsked }
    func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener? {
        events.append("open \(interface.registryID)")
        guard !refuses else { return nil }
        let listener = FakeHIDInputs.Listener(onReport)
        listeners.append(listener)
        return listener
    }
    var open: [FakeHIDInputs.Listener] { listeners.filter { $0.closed == 0 } }
    func report(_ bytes: [UInt8]) { open.forEach { $0.onReport(bytes) } }
    /// Unplugs (or plugs in again) and tells the session.
    func set(_ interfaces: [HIDInterface]) { present = interfaces; changed?() }
}

enum LearnFixture {
    static func axes(_ id: UInt64 = 10, location: Int = 0x1400_0000, product: Int = 1, transport: String = "USB", name: String = "Six Keys") -> HIDInterface {
        HIDInterface(registryID: id, vendorID: 0x1209, productID: product, transport: transport, locationID: location, product: name,
                     manufacturer: "Example Labs", primaryUsagePage: 1, primaryUsage: 8, descriptor: Descriptors.multiAxis)
    }
    static func keyboard(_ id: UInt64, vendor: Int = 0x04D9, product: Int = 2, location: Int = 0x1500_0000) -> HIDInterface {
        HIDInterface(registryID: id, vendorID: vendor, productID: product, locationID: location, product: "Keys", primaryUsagePage: 1, primaryUsage: 6,
                     descriptor: Descriptors.bootKeyboard)
    }
}

@MainActor
struct LearningCheckTests {
    @Test func theListHasWhatCanBeAddedFirstAndLeavesOutWhatIsBuiltIn() {
        let composite = [LearnFixture.axes(20, location: 0x2000, product: 7), LearnFixture.keyboard(21, vendor: 0x1209, product: 7, location: 0x2000)]
        let apple = HIDInterface(registryID: 30, vendorID: 0x05AC, productID: 3, primaryUsagePage: 0xFF00, primaryUsage: 1, descriptor: Descriptors.vendor)
        let builtIn = HIDInterface(registryID: 40, vendorID: 0x1209, productID: 9, transport: "SPI", primaryUsagePage: 0xFF00, primaryUsage: 1, descriptor: Descriptors.vendor)
        let supported = LearnFixture.axes(50, location: 0x3000, product: 0xC633)
        let list = LearningCheck.devices([LearnFixture.keyboard(5), apple, builtIn, supported] + composite + [LearnFixture.axes()]) { _, product in product == 0xC633 ? .supported : nil }
        #expect(list.map(\.refusal) == [nil, "keyboard", "apple-device", "keyboard", "supported"])
        #expect(list[0].name == "Six Keys" && list[0].brand == "Example Labs" && list[0].connection == .usb && list[0].interface?.registryID == 10)
        // One refused interface refuses the whole device: the keyboard half of the composite one.
        #expect(list[3].productID == 7 && list[3].interface == nil)
        // A vendor id over Bluetooth that does not come from the USB-IF names another maker.
        #expect(LearningCheck.devices([LearnFixture.axes(transport: "Bluetooth")]) { _, _ in nil }.first?.refusal == "vendor-id-source")
        // Two of the same model are two devices, by where they are plugged in.
        #expect(LearningCheck.devices([LearnFixture.axes(1, location: 0x10), LearnFixture.axes(2, location: 0x20)]) { _, _ in nil }.count == 2)
    }
}

@MainActor
struct AddDeviceModelTests {
    @MainActor final class Env {
        let access = FakeLearningAccess()
        var time: TimeInterval = 1000
        var reviewed: [Data] = [], approve = false, added: [String] = []
        var known: LearningCheck.Known?
        var rules = LearningRules.standard
        lazy var model: AddDeviceModel = {
            let model = AddDeviceModel(access: access, rules: rules, known: { [unowned self] _, _ in self.known }, taken: { [] }, now: { [unowned self] in self.time },
                                       review: { [unowned self] data, _ in self.reviewed.append(data); return self.approve })
            model.onAdded = { [unowned self] in self.added.append($0) }
            return model
        }()
        init() { access.present = [LearnFixture.axes(), LearnFixture.keyboard(5)] }
        func keys(_ bytes: [UInt8]) { access.report([3] + bytes) }
        /// To step 3, listening.
        func listen() { model.refreshDevices(); model.goOn(); model.start() }
    }

    @Test func onlyStartListensAndTheDeviceIsCheckedFirst() {
        let env = Env(), model = env.model
        model.refreshDevices()
        #expect(model.chosen?.name == "Six Keys" && model.unavailable.count == 1 && env.access.listeners.isEmpty)
        model.goOn()
        #expect(model.step == .before && model.name == "Six Keys" && model.brand == "Example Labs" && env.access.listeners.isEmpty)
        // Since step 1 the device showed a keyboard part: refused, and nothing was opened.
        env.access.present.append(LearnFixture.keyboard(11, vendor: 0x1209, product: 1, location: 0x1400_0000))
        model.start()
        #expect(model.before == .refused("keyboard") && model.step == .before && !env.access.events.contains { $0.hasPrefix("open") })
        env.access.present.removeLast()
        // Then the permission, before anything opens.
        env.access.permission = .denied
        model.start()
        #expect(model.before == .permission && env.access.listeners.isEmpty)
        env.access.permission = .notAsked; env.access.allowsWhenAsked = false
        model.start()
        #expect(model.before == .permission && env.access.asks == 1 && env.access.listeners.isEmpty)
        env.access.permission = .granted; env.access.refuses = true
        model.start()
        #expect(model.before == .cannotOpen)
        env.access.refuses = false
        model.windowBecameKey()                                                                   // only after a missing permission
        #expect(env.access.listeners.isEmpty)
        env.access.events = []
        model.start()
        #expect(model.step == .keys && model.listening == .on && env.access.open.count == 1)
        #expect(env.access.events.firstIndex(of: "permission")! < env.access.events.firstIndex(of: "open 10")!)
    }

    @Test func keysAreAddedNamedSkippedAndUndone() {
        let env = Env(), model = env.model
        env.listen()
        env.keys([0b100, 0, 0, 0])
        #expect(model.keys.map(\.name) == ["Key 1"] && model.naming == "key1" && model.keyPrompt == .heard("key1") && model.lit == ["key1"])
        #expect(!model.continueIsDefault)
        env.keys([0, 0, 0, 0])
        #expect(model.lit.isEmpty)
        model.rename("key1", to: "  Fit  ")
        env.keys([0, 0b1, 0, 0])                                                                  // the next key confirms the name
        #expect(model.keys.map(\.name) == ["Fit", "Key 2"] && model.naming == "key2")
        env.keys([0, 0, 0, 0]); env.keys([0b100, 0, 0, 0])
        #expect(model.keyPrompt == .known("key1") && model.naming == nil && model.keys.count == 2)
        env.keys([0, 0, 0, 0])
        // Two new keys at once: nothing is added until both are up.
        env.keys([0, 0, 0b11, 0])
        #expect(model.keyPrompt == .two && model.keys.count == 2)
        env.keys([0, 0, 0b01, 0])
        #expect(model.keyPrompt == .two)
        env.keys([0, 0, 0, 0])
        #expect(model.keyPrompt == .waiting)
        // Skip This Key ignores it until Undo.
        env.keys([0, 0, 0, 0b1000]); env.keys([0, 0, 0, 0])
        model.skipKey()
        #expect(model.keys.count == 2)
        env.keys([0, 0, 0, 0b1000]); env.keys([0, 0, 0, 0])
        #expect(model.keys.count == 2)
        model.undo()
        #expect(model.keys.map(\.id) == ["key1", "key2", "key3"])
        model.rename("key3", to: "")                                                               // empty: back to "Key n"
        model.rename("key2", to: String(repeating: "x", count: 60))
        #expect(model.keys[2].name == "Key 3" && model.keys[1].name.count == 40)
        model.remove("key2")
        #expect(model.keys.map(\.id) == ["key1", "key3"])
        model.undo(); model.undo()
        #expect(model.keys.map(\.name) == ["Fit", "Key 2", "Key 3"])
        // Ids are never given twice, also after an undo.
        env.keys([0, 0, 0b100, 0]); env.keys([0, 0, 0, 0])
        #expect(model.keys.last?.id == "key4")
    }

    @Test func theSessionEndsOnTimeUnplugStopAndLeavingAndNeverStartsByItself() {
        let env = Env(), model = env.model
        env.listen()
        model.tick()
        #expect(model.secondsLeft == 600 && !model.offersMoreTime && !model.nothingHeard)
        env.time += 15; model.tick()
        #expect(model.nothingHeard)
        env.keys([0, 0, 0, 0])                                                                     // any report counts as heard
        model.tick()
        #expect(!model.nothingHeard && model.keys.isEmpty)
        env.time += 470; model.tick()
        #expect(model.offersMoreTime && model.secondsLeft == 115)
        model.moreTime()
        #expect(model.secondsLeft == 600 && !model.offersMoreTime)
        env.time += 600; model.tick()
        #expect(model.listening == .timeUp && env.access.open.isEmpty && model.offersMoreTime)
        env.keys([1, 0, 0, 0])
        #expect(model.keys.isEmpty)                                                                 // closed: nothing comes in
        model.moreTime()                                                                           // after the time is up: a new session
        #expect(model.listening == .on && env.access.open.count == 1)
        // Unplugged: Listen Again waits for the device.
        let device = env.access.present
        env.access.set([])
        #expect(model.listening == .unplugged && env.access.open.isEmpty && !model.deviceIsThere)
        model.listenAgain()
        #expect(env.access.open.isEmpty)
        env.access.present = device
        model.listenAgain()
        #expect(model.listening == .on)
        model.stop()
        #expect(model.listening == .stopped && env.access.open.isEmpty)
        model.listenAgain()
        LearningSession.endAll(.macLocked)                                                         // quit, sleep and lock end it too
        #expect(model.listening == .stopped && env.access.open.isEmpty && !LearningSession.anyListening)
        model.listenAgain()
        model.goBack()                                                                              // Go Back from step 3
        #expect(model.step == .before && env.access.open.isEmpty)
        model.start()
        model.close()                                                                               // the window closes
        #expect(env.access.open.isEmpty && env.access.listeners.allSatisfy { $0.closed == 1 })
    }

    @Test func theCapIsTaughtAndTheRecipeGoesToTheReviewOnly() async throws {
        let env = Env(), model = env.model
        env.listen()
        env.keys([0b1, 0, 0, 0]); env.keys([0, 0, 0, 0])
        model.rename("key1", to: "Fit")
        model.goOn()
        #expect(model.step == .cap && model.movement == .right && model.state(of: .right) == .now && model.state(of: .away) == .next)
        let peaks = [350, -300, -350, -320, -350, 340]
        for (n, movement) in CapMovement.allCases.enumerated() {
            if movement == .tiltAway {
                for bytes in CapTeacherTests.push([0: 340, 1: -330]) { env.access.report(bytes) }      // two at once
                #expect(model.capPrompt == .unclear && model.movement == .tiltAway)
            }
            if movement == .turn {
                for bytes in CapTeacherTests.push([0: 350]) { env.access.report(bytes) }                 // the right one again
                #expect(model.capPrompt == .same(.right))
            }
            for bytes in CapTeacherTests.push([n: peaks[n]]) { env.access.report(bytes) }
            #expect(model.cap[movement] != nil, "\(movement)")
        }
        #expect(model.capPrompt == .done && model.capComplete && CapMovement.allCases.allSatisfy { model.state(of: $0) == .learned })
        model.teach(.up)
        #expect(model.state(of: .up) == .now && model.capPrompt == .asking)
        model.skipMovement()
        #expect(model.state(of: .up) == .skipped && model.capComplete && model.capPrompt == .done)
        model.goOn()
        #expect(model.step == .drawing && env.access.open.isEmpty && model.sketch.keys["key1"] != nil && model.sketch.cap != nil)
        let place = model.sketch.keys["key1"]
        model.move("key1", x: 1, y: 0)
        #expect(model.sketch.keys["key1"]?.x == place.map { $0.x + 1 } && model.canUndo)
        model.undo()
        #expect(model.sketch.keys["key1"] == place && !model.canUndo)
        model.goOn()
        #expect(model.step == .summary && model.capCount == 5 && model.placedCount == 1)
        model.name = " "
        #expect(!model.canReview)
        model.name = "My Pad"
        await model.startReview()
        #expect(env.reviewed.count == 1 && env.added.isEmpty && model.step == .summary && model.keys.count == 1)  // Cancel there: all kept
        let recipe = try RecipeValidator.read(env.reviewed[0], source: .user)
        let device = try #require(recipe.device)
        #expect(device.name == "My Pad" && device.keys.map(\.label) == ["Fit"] && device.has.cap?.count == 5 && device.match.usagePage == 1)
        env.approve = true
        await model.startReview()
        #expect(env.added == ["device-1209-0001"])
    }

    @Test func aDeviceWithoutKeysNeedsACapAndSkippingTheCapDropsIt() throws {
        let env = Env(), model = env.model
        env.listen()
        model.goOn()
        #expect(!model.canSkipCap)
        model.goBack()
        env.keys([0b1, 0, 0, 0]); env.keys([0, 0, 0, 0])
        model.goOn()
        for bytes in CapTeacherTests.push([0: 350]) { env.access.report(bytes) }
        model.skipCap()
        #expect(model.step == .drawing && model.capSkipped && model.capCount == 0 && model.sketch.cap == nil && model.cap.count == 1)
        model.skipDrawing()
        #expect(model.step == .summary)
        let made = try #require(model.made())
        #expect(try RecipeValidator.read(made.data, source: .user).device?.has.cap == nil)
        #expect(model.asksBeforeClosing)
    }

    /// A recipe approved while the device is taught, or a part that can't be read: the lesson ends at once, and the
    /// driver of added devices opens nothing of a device that is being taught.
    @Test func aDeviceThatMayNoLongerBeTaughtEndsTheLessonAndTheDriverWaits() throws {
        let env = Env(), model = env.model
        env.listen()
        #expect(LearningSession.isTeaching(DeviceIDs(vendorID: 0x1209, productID: 1)))
        env.known = .added                                                                         // approved in the review sheet
        model.tick()
        #expect(model.listening == .refused && model.refusedNow == "added" && env.access.open.isEmpty)
        env.known = nil
        model.listenAgain()
        #expect(model.listening == .on)
        // A keyboard part appears on the same device: checked again when a device comes or goes.
        env.access.set(env.access.present + [LearnFixture.keyboard(11, vendor: 0x1209, product: 1, location: 0x1400_0000)])
        #expect(model.listening == .refused && model.refusedNow == "keyboard" && env.access.open.isEmpty)

        let added = try AddedDevicesTests().sixKeys()
        added.inputs.present = [MadeUp.interface()]
        var teaching = true
        added.driver.teaching = { _ in teaching }
        added.driver.start()
        #expect(added.inputs.openIDs.isEmpty && added.driver.states == ["exampleSixKeys": .refused("being-taught")])
        teaching = false; added.driver.sync()
        #expect(added.inputs.openIDs == [1] && added.driver.states == ["exampleSixKeys": .listening])
    }

    @Test func choosingAnotherDeviceForgetsWhatWasTaught() {
        let env = Env(), model = env.model
        env.access.present.append(LearnFixture.axes(60, location: 0x1600_0000, product: 2, name: "Other"))
        env.listen()
        env.keys([0b1, 0, 0, 0]); env.keys([0, 0, 0, 0])
        model.goBack(); model.goBack()
        model.goOn()                                                                               // the same device: all kept
        #expect(model.keys.count == 1)
        model.chooseAnother()
        model.chosenID = model.available.first { $0.productID == 2 }?.id
        model.goOn()
        #expect(model.picked?.productID == 2 && model.keys.isEmpty && model.cap.isEmpty && !model.canUndo && model.listening == .off)
        model.start()
        env.keys([0b10, 0, 0, 0])
        #expect(model.keys.map(\.id) == ["key1"])                                                  // numbered from 1 again
    }

    @Test func theNameBeingTypedIsKeptBeforeTheNextKeyAndDroppedByUndo() {
        let env = Env(), model = env.model
        env.listen()
        env.keys([0b1, 0, 0, 0]); env.keys([0, 0, 0, 0])
        model.draft = "Play"
        env.keys([0b10, 0, 0, 0]); env.keys([0, 0, 0, 0])                                          // the next key
        #expect(model.keys.map(\.name) == ["Play", "Key 2"] && model.naming == "key2")
        model.draft = "Half typed"
        model.undo()                                                                               // takes back key 2, not the name
        #expect(model.keys.map(\.name) == ["Play"] && model.naming == nil)
        model.commitNaming()
        #expect(model.keys.map(\.name) == ["Play"])                                                // nothing is kept after the undo
        model.beginNaming("key1")                                                                  // a click on its name in the list
        #expect(model.naming == "key1" && model.draft == "Play" && model.keyPrompt == .waiting)
        model.draft = "Fit"
        model.commitNaming()
        #expect(model.keys.map(\.name) == ["Fit"])
        model.undo()
        #expect(model.keys.map(\.name) == ["Play"])
    }

    @Test func teachingStopsAtTheMostKeysARecipeHolds() {
        let env = Env()
        env.rules.maxKeys = 2
        let model = env.model
        #expect(LearningRules.standard.maxKeys == 128)
        env.listen()
        for bit in 0..<3 { env.keys([1 << bit, 0, 0, 0]); env.keys([0, 0, 0, 0]) }
        #expect(model.keys.count == 2 && model.keyPrompt == .full)
        model.remove("key2")
        env.keys([0b100, 0, 0, 0])
        #expect(model.keys.count == 2 && model.keyPrompt == .heard("key3"))
    }

    /// Thousands of fields of thousands of values: what Start does with the descriptor stays small.
    @Test func aHostileDescriptorCostsLittleAtStart() throws {
        var bytes: [UInt8] = [0x05, 0x01, 0x09, 0x08, 0xA1, 0x01]
        for report in 1...190 {
            bytes += [0x85, UInt8(report), 0x15, 0x00, 0x25, 0x01]
            for size: UInt8 in Array(repeating: 1, count: 10) { bytes += [0x75, size, 0x96, 0x00, 0x30, 0x81, 0x02] }
        }
        bytes += [0xC0]
        let descriptor = try HIDDescriptor.parse(bytes)
        #expect(descriptor.fields.count > 1_000)
        #expect(CapTeacher(descriptor).setupSteps <= CapTeacher.maxPlaces + 1)
        #expect(LearningDecoder(descriptor).setupSteps <= LearningDecoder.maxPlaces + 1)
    }

    /// 3Dconnexion's devices can be taught; an added one is left to 3DxWare while 3DconnexionHelper runs.
    @Test func a3DconnexionDeviceIsLeftTo3DxWareWhileItRuns() throws {
        let env = Env(), model = env.model
        env.access.present = [LearnFixture.axes(70, product: 0xC635)].map { var i = $0; i.vendorID = 0x256F; return i }
        model.refreshDevices()
        #expect(model.available.count == 1 && model.isThreeDxWareDevice)
        #expect(DeviceDrivers.is3DxWareDevice(vendorID: 0x046D, productID: 0xC626) && !DeviceDrivers.is3DxWareDevice(vendorID: 0x046D, productID: 0xC077))

        let tdx = try AddedDevicesTests().sixKeys { $0["match"] = ["vendorId": "0x256F", "productId": "0xC635", "usagePage": "0xFF00"] }
        tdx.inputs.present = [MadeUp.interface(vendor: 0x256F, product: 0xC635)]
        var running = true
        tdx.driver.helperRunning = { running }
        tdx.driver.start()
        #expect(tdx.inputs.openIDs.isEmpty && tdx.driver.states == ["exampleSixKeys": .refused("3dxware-running")])
        #expect(DeviceReason.text(.refused("3dxware-running"))?.contains("3DxWare") == true)
        running = false; tdx.driver.sync()
        #expect(tdx.inputs.openIDs == [1])
        // Another maker's device runs whatever 3DxWare does.
        let other = try AddedDevicesTests().sixKeys()
        other.inputs.present = [MadeUp.interface()]
        other.driver.helperRunning = { true }
        other.driver.start()
        #expect(other.inputs.openIDs == [1])
    }

    /// The model's sources open nothing themselves; the live access listens shared only, through `LiveHIDInputs`.
    @Test func theLearningSourcesCanNeitherWriteNorTakeADevice() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/OpenOrbitalKit/AddDeviceModel.swift", "Sources/OpenOrbitalKit/LearningSession.swift", "Sources/OpenOrbitalKit/LiveLearningAccess.swift",
                     "Sources/OpenOrbitalCore/LearningCheck.swift"] {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for word in ["SetReport", "SetValue", "Seize", "IOUSB", "IOServiceOpen", "IOHIDManager", "TDxDirect", "Transaction", "GetReport", "IOHIDDeviceOpen"] {
                #expect(!text.contains(word), "\(file) mentions \(word)")
            }
        }
    }
}
