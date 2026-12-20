import Testing
import Foundation
@testable import OpenOrbitalKit
import OpenOrbitalCore
import TDxDirect

/// Release review S3, S5, S7, S8, S9: what can be checked without a device. Nothing here opens one.
@MainActor
struct DeviceSafetyTests {
    // MARK: S3: an unplugged Enterprise, a failed frame

    @Test func aRemovedDeviceIsToldOnceAndNeverAfterClose() {
        let device = TDxDirectDevice()
        var told = 0
        device.onRemoved = { told += 1 }
        device.deviceWentAway(); device.deviceWentAway()
        #expect(told == 1)
        let closed = TDxDirectDevice()
        closed.onRemoved = { told += 1 }
        closed.close()
        closed.deviceWentAway()
        #expect(told == 1)
    }

    /// A device that was never opened fails every write, as an unplugged one does: each failure is reported on the main
    /// thread, and the 30th ends own mode.
    @Test func everyFailedWriteIsReportedAndThirtyEndOwnMode() async {
        let adapter = DirectDeviceAdapter(TDxDirectDevice())
        var failed = 0, gaveUp = 0
        adapter.onWriteFailed = { failed += 1 }
        adapter.onTooManyFailures = { gaveUp += 1 }
        let frame = [UInt16](repeating: 0, count: 640 * 150)
        for _ in 0..<30 {
            let before = failed
            _ = adapter.write(frame: frame)
            for _ in 0..<400 where failed == before { try? await Task.sleep(nanoseconds: 5_000_000) }
        }
        #expect(failed == 30 && gaveUp == 1 && adapter.failuresInARow == 30)
        #expect(!adapter.write(frame: frame))
    }

    @Test func aFailedFrameIsWrittenAgainOnTheNextTick() {
        let device = FakeDevice()
        let controller = StandaloneController(device: device, hooks: .init(send: { _, _ in true }, scroll: { _, _ in }, handBack: {}, now: { 0 }),
                                              settings: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        controller.start()
        controller.redrawIfNeeded()
        let written = device.frames
        controller.redrawIfNeeded()
        #expect(device.frames == written)                      // nothing changed: nothing written
        controller.screenWriteFailed()
        controller.redrawIfNeeded()
        #expect(device.frames == written + 1)                  // the same screen again
        controller.redrawIfNeeded()
        #expect(device.frames == written + 1)
    }

    // MARK: S5: two Enterprises

    @Test func withTwoEnterprisesTheLowestLocationIsUsedForEverything() {
        #expect(TDxDirectDevice.chosenIndex(ofLocations: []) == -1)
        #expect(TDxDirectDevice.chosenIndex(ofLocations: [0x1420_0000]) == 0)
        #expect(TDxDirectDevice.chosenIndex(ofLocations: [0x1420_0000, 0x1410_0000]) == 1)
        #expect(TDxDirectDevice.chosenIndex(ofLocations: [-1, 0x1420_0000]) == 1)      // a known place wins
        #expect(TDxDirectDevice.chosenIndex(ofLocations: [0x1410_0000, -1, 0x1420_0000]) == 0)
        #expect(TDxDirectDevice.chosenIndex(ofLocations: [-1, -1]) == 0)
    }

    @Test func keysAndCapArePairedWithTheScreenByLocation() {
        let paired = TDxDirectDevice.hidMatching(forLocation: 0x1410_0000) as NSDictionary
        #expect(paired[kIOHIDLocationIDKey] as? Int == 0x1410_0000)
        #expect(paired[kIOHIDVendorIDKey] as? Int == 0x256F && paired[kIOHIDProductIDKey] as? Int == 0xC633)
        let any = TDxDirectDevice.hidMatching(forLocation: -1) as NSDictionary
        #expect(any[kIOHIDLocationIDKey] == nil && any.count == 2)
    }

    // MARK: S7: the bridge only while the device is held

    @Test func aRefusedSeizeKeepsTheBridgeOffAndSaysWhy() {
        #expect(OwnRoute.holdNotice(seizeWanted: true, exclusive: true) == nil)
        #expect(OwnRoute.holdNotice(seizeWanted: false, exclusive: false) == nil)
        #expect(OwnRoute.holdNotice(seizeWanted: true, exclusive: false)?.contains("could not be held") == true)
        // A device opened without the seize (as a refused one is) says so.
        #expect(!TDxDirectDevice().isExclusive)
    }

    // MARK: S8, S9: the SpaceMouse Wireless's receiver

    static let receiver = (vendor: 0x256F, product: 0xC652)
    func receiverInterface(_ id: UInt64, page: Int = 0xFF00, usage: Int = 1, _ descriptor: [UInt8] = Descriptors.vendor) -> HIDInterface {
        MadeUp.interface(id, vendor: Self.receiver.vendor, product: Self.receiver.product, page: page, usage: usage, descriptor)
    }

    @Test func theReceiverIsNotSeizedWhenItsInterfaceIsAMouseOrKeyboard() {
        let recipe = BuiltInDevices.wireless
        let typed = SpaceMouseWirelessController.self
        // Its vendor interface beside a mouse interface it does not seize: fine (it also serves mice).
        #expect(typed.seizeRefusal([receiverInterface(1), receiverInterface(2, page: 1, usage: 2, Descriptors.mouse)], recipe: recipe) == nil)
        // The interface it would seize carries a mouse or a keyboard: refused.
        #expect(typed.seizeRefusal([receiverInterface(1, Descriptors.vendor + Descriptors.mouse)], recipe: recipe) == .mouse)
        #expect(typed.seizeRefusal([receiverInterface(1, Descriptors.vendor + Descriptors.bootKeyboard)], recipe: recipe) == .keyboard)
        // An unreadable descriptor is no reason to refuse here (only what it must never hold is).
        #expect(typed.seizeRefusal([receiverInterface(1, [])], recipe: recipe) == nil)
        #expect(typed.seizeRefusal([receiverInterface(1, Descriptors.vendor + Descriptors.mouse)], recipe: nil) == nil)
    }

    @Test func aRefusedReceiverIsNeverOpenedAndSaysWhy() {
        let w = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless)
        var told = 0
        w.onProblem = { told += 1 }
        w.interfaces = { [self.receiverInterface(1, Descriptors.vendor + Descriptors.mouse)] }
        w.usbPresent = { true }
        w.start()                                    // refused before any IOKit call
        #expect(w.problem == SpaceMouseWirelessController.refusedText(.mouse) && told == 1)
        #expect(!w.isPresent)
        w.stop()
        #expect(w.problem == nil)
    }

    /// Release fix review F5: the first run on a real receiver logs the interface it would seize, byte for byte, with the
    /// check's verdict, once per run.
    @Test func theSeizedInterfaceIsLoggedWithItsVerdict() {
        let w = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless)
        w.usbPresent = { true }
        let lines = w.logSeizedInterface([receiverInterface(1, [0x06, 0x00, 0xFF]), receiverInterface(2, page: 1, usage: 2, Descriptors.mouse)])
        #expect(lines == ["receiver page 0xFF00 usage 0x1, descriptor (3 bytes): 0600FF; seize check: allowed: seized"])
        #expect(w.logSeizedInterface([receiverInterface(1)]).isEmpty)                              // once per run
        let refused = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless)
        #expect(refused.logSeizedInterface([receiverInterface(1, Descriptors.vendor + Descriptors.mouse)]).first?.hasSuffix("seize check: refused (mouse): not seized") == true)
        let none = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless)
        none.usbPresent = { true }
        #expect(none.logSeizedInterface([]) == ["receiver: no interface on page 0xFF00 (0 other HID interfaces, USB device present)"])
    }

    @Test func aReceiverWithoutItsInterfaceIsNotReady() {
        let typed = SpaceMouseWirelessController.self
        #expect(!typed.isNotReady([], usbPresent: false))                                  // not plugged in
        #expect(typed.isNotReady([], usbPresent: true))                                   // the "empty interface 0"
        #expect(typed.isNotReady([receiverInterface(2, page: 1, usage: 2, Descriptors.mouse)], usbPresent: true))
        #expect(!typed.isNotReady([receiverInterface(1)], usbPresent: true))

        let w = SpaceMouseWirelessController(recipe: BuiltInDevices.wireless)
        w.interfaces = { [] }
        w.usbPresent = { true }
        #expect(w.checkReceiver() && w.problem == SpaceMouseWirelessController.notReadyText)
        w.interfaces = { [self.receiverInterface(1)] }
        #expect(w.checkReceiver() && w.problem == nil)                                   // plugged in again: fine
        #expect(SpaceMouseWirelessController.notReadyText.contains("unplug it and plug it in again"))
    }

    /// Release fix review B1: after a failed write only the host-side abort runs; no request goes to the device (a
    /// clear-stall sends CLEAR_FEATURE to it, a new write command that needs a test on a secondary device first).
    @Test func aFailedWriteSendsNothingToTheDevice() throws {
        let root = try #require(SourceTree.root)
        for file in ["Sources/TDxDirect/TDxDirectDevice.m", "Sources/TDxDirect/TDxLEDControl.m"] {
            let code = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            #expect(!code.contains { $0.contains("clearStall") || $0.contains("resetWith") || $0.contains("USBDeviceReEnumerate") }, "\(file)")
        }
    }

    // MARK: Architecture review 10: who may seize a device

    /// Only own mode's two drivers may hold a HID device exclusively (CLAUDE.md, "Device safety"). Any other file that
    /// names the seize option, or opens a device or a manager with its value (1) written as a number, fails here.
    @Test func onlyTheTwoOwnModeDriversMaySeizeADevice() throws {
        let root = try #require(SourceTree.root)
        let allowed: Set<String> = ["Sources/TDxDirect/TDxDirectDevice.m", "Sources/OpenOrbitalKit/SpaceMouseWireless.swift"]
        let byName = try NSRegularExpression(pattern: "seize[_ ]?device|kIOHIDOptionsTypeSeize", options: [.caseInsensitive])
        let byNumber = try NSRegularExpression(pattern: #"IOHID(Device|Manager)Open\s*\([^;]*,\s*(IOOptionBits\s*\(\s*)?(1|0x0*1)\s*\)?\s*\)"#)
        var found: [String] = []
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)!
        for case let file as URL in files where ["swift", "m", "mm", "h", "c", "cpp"].contains(file.pathExtension) {
            let relative = String(file.path.dropFirst(root.path.count + 1))
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            if byNumber.firstMatch(in: text, range: range) != nil { found.append(relative + " (by number)") }
            if !allowed.contains(relative), byName.firstMatch(in: text, range: range) != nil { found.append(relative) }
        }
        #expect(found.isEmpty, "\(found)")
        // The two that may do it still do (else this guard has lost its subject).
        for file in allowed {
            #expect(try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).contains("kIOHIDOptionsTypeSeizeDevice"))
        }
    }
}
