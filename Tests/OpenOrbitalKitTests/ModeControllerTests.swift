import Testing
import Foundation
@testable import OpenOrbitalKit
import TDxDirect

@MainActor
final class EventLog { var events: [String] = [] }

@MainActor
final class FakeRoute: Route {
    let name: String
    let log: EventLog
    var startError: String?
    var isAvailable = true
    /// The first looks that do not see the device yet.
    var hiddenLooks = 0
    private var present = true
    var isDevicePresent: Bool {
        get { if hiddenLooks > 0 { hiddenLooks -= 1; return false }; return present }
        set { present = newValue }
    }
    /// A start that takes this long (as own mode's, which retries the device for up to 5 s).
    var startDelay: UInt64 = 0
    var onFailure: ((String) -> Void)?
    var onHandBackRequest: (() -> Void)?
    init(_ name: String, log: EventLog) { self.name = name; self.log = log }
    func start() async throws {
        log.events.append("\(name).start")
        if startDelay > 0 { try? await Task.sleep(nanoseconds: startDelay) }
        if let startError { throw RouteError(startError) }
    }
    func stop() { log.events.append("\(name).stop") }
}

@MainActor
final class FakeHelper: DriverHelperControl {
    let log: EventLog
    var releases = true
    var starts = true
    /// An `ensureRunning` that takes this long (as `/usr/bin/open` may).
    var ensureDelay: UInt64 = 0
    init(log: EventLog) { self.log = log }
    func releaseDevice() async -> Bool { log.events.append("helper.release"); return releases }
    func ensureRunning() async -> Bool {
        log.events.append("helper.ensureRunning")
        if ensureDelay > 0 { try? await Task.sleep(nanoseconds: ensureDelay) }
        return starts
    }
}

@MainActor
final class FakeHandBackGuard: HandBackGuard {
    let log: EventLog
    var isSet: Bool
    init(log: EventLog, set: Bool = false) { self.log = log; isSet = set }
    func helperReleased() { log.events.append("guard.set"); isSet = true }
    func helperBack() { if isSet { log.events.append("guard.clear") }; isSet = false }
}

@MainActor
struct ModeControllerTests {
    let log = EventLog()
    let official: FakeRoute, own: FakeRoute, helper: FakeHelper, controller: ModeController

    init() {
        official = FakeRoute("official", log: log)
        own = FakeRoute("own", log: log)
        helper = FakeHelper(log: log)
        controller = ModeController(official: official, own: own, helper: helper)
    }

    @Test func startsTheOfficialRouteWithTheDriverHelperRunning() async {
        #expect(await controller.start(.official) == .official)
        #expect(log.events == ["helper.ensureRunning", "official.start"])
        #expect(controller.state == .running(.official))
    }

    @Test func switchingToOwnModeStopsTheOfficialRouteAndFreesTheDevice() async {
        await controller.start(.official); log.events.removeAll()
        #expect(await controller.switchTo(.own))
        #expect(log.events == ["official.stop", "helper.release", "own.start"])
        #expect(controller.state == .running(.own))
    }

    @Test func leavingOwnModeHandsTheDeviceBack() async {
        await controller.start(.own); log.events.removeAll()
        #expect(await controller.switchTo(.official))
        #expect(log.events == ["own.stop", "helper.ensureRunning", "official.start"])
    }

    @Test func ownModeThatCannotStartFallsBackToTheOfficialRoute() async {
        own.startError = "device busy"
        #expect(await controller.start(.own) == .official)
        #expect(log.events == ["helper.release", "own.start", "helper.ensureRunning", "official.start"])
        #expect(controller.state == .running(.official))
        #expect(controller.lastError?.contains("device busy") == true)
    }

    @Test func aHelperThatWillNotQuitMeansNoOwnMode() async {
        helper.releases = false
        #expect(await controller.start(.own) == .official)
        #expect(!log.events.contains("own.start"))
        #expect(controller.lastError != nil)
    }

    @Test func shutdownFromOwnModeRestartsTheDriverHelper() async {
        await controller.start(.own); log.events.removeAll()
        await controller.shutdown()
        #expect(log.events == ["own.stop", "helper.ensureRunning"])
        #expect(controller.state == .stopped)
    }

    @Test func shutdownFromTheOfficialRouteLeavesTheHelperAlone() async {
        await controller.start(.official); log.events.removeAll()
        await controller.shutdown()
        #expect(log.events == ["official.stop"])
    }

    @Test func ownModeFailingLaterFallsBackToTheOfficialRoute() async {
        await controller.start(.own); log.events.removeAll()
        own.onFailure?("the screen stopped answering")
        for _ in 0..<50 where controller.state != .running(.official) { await Task.yield() }
        #expect(controller.state == .running(.official))
        #expect(log.events == ["own.stop", "helper.ensureRunning", "official.start"])
        #expect(controller.lastError?.contains("screen stopped answering") == true)
    }

    @Test func switchingToTheModeThatRunsDoesNothing() async {
        await controller.start(.official); log.events.removeAll()
        #expect(await controller.switchTo(.official))
        #expect(log.events.isEmpty)
    }

    @Test func aMissingDriverLeavesThingsStoppedWithAReason() async {
        official.startError = "3DxWare driver not found"
        #expect(await controller.start(.official) == nil)
        #expect(controller.state == .stopped)
        #expect(controller.lastError == "3DxWare driver not found")
    }

    /// A2 review F2: a fallback because the Enterprise's recipe is off is reported once, so the app saves 3DxWare mode; any
    /// other fallback is not (the user's choice of own mode stays for the next start).
    @Test func aFallbackBecauseTheRecipeIsOffIsReported() async {
        var reported = 0
        controller.onOwnModeUnavailable = { reported += 1 }
        await controller.start(.own)
        own.isAvailable = false                                  // the recipe goes off; the route fails
        own.onFailure?("the SpaceMouse Enterprise recipe was switched off")
        for _ in 0..<50 where controller.state != .running(.official) { await Task.yield() }
        #expect(controller.state == .running(.official) && reported == 1)
        own.isAvailable = true                                   // back on: nothing switches by itself
        for _ in 0..<10 { await Task.yield() }
        #expect(controller.state == .running(.official) && reported == 1)
        // Choosing own mode while the recipe is off: refused, reported.
        own.isAvailable = false
        #expect(await controller.switchTo(.own) == false)
        #expect(controller.state == .running(.official) && reported == 2)
        // A fallback for another reason is not reported.
        own.isAvailable = true
        await controller.switchTo(.own)
        own.onFailure?("the screen stopped answering")
        for _ in 0..<50 where controller.state != .running(.official) { await Task.yield() }
        #expect(controller.state == .running(.official) && reported == 2)
    }

    // MARK: The SpaceMouse goes and comes back

    private func settle(_ done: () -> Bool) async {
        for _ in 0..<2000 where !done() { try? await Task.sleep(nanoseconds: 1_000_000) }
    }
    private func unplug(_ reason: String = "the SpaceMouse Enterprise was unplugged") async {
        own.isDevicePresent = false
        own.onFailure?(reason)
        await settle { controller.state == .running(.official) }
    }

    @Test(arguments: ["the SpaceMouse Enterprise was unplugged", "the screen stopped answering"])
    func ownModeComesBackWithTheDevice(_ reason: String) async {
        controller.returnPause = 0.001
        await controller.start(.own)
        await unplug(reason)
        #expect(controller.waitsForDevice)
        own.isDevicePresent = true; log.events.removeAll()
        await controller.deviceConnected()
        #expect(controller.state == .running(.own) && !controller.waitsForDevice && controller.lastError == nil)
        #expect(log.events == ["official.stop", "helper.release", "own.start"])
        // Its other interfaces arrive too: nothing starts twice.
        log.events.removeAll()
        await controller.deviceConnected()
        #expect(log.events.isEmpty)
    }

    @Test func itWaitsUntilTheScreenIsThere() async {
        controller.returnPause = 0.001; controller.returnLooks = 1000
        await controller.start(.own)
        await unplug()
        let back = Task { await controller.deviceConnected() }
        try? await Task.sleep(nanoseconds: 10_000_000)
        #expect(controller.state == .running(.official))      // the helper is left alone meanwhile
        own.isDevicePresent = true
        await back.value
        #expect(controller.state == .running(.own))
    }

    @Test func aLaunchWithoutTheDeviceStartsOwnModeWhenItComes() async {
        controller.returnPause = 0.001
        own.isDevicePresent = false
        #expect(await controller.start(.own) == .official)
        own.isDevicePresent = true
        await controller.deviceConnected()
        #expect(controller.state == .running(.own))
    }

    @Test func theUsersChoiceEndsTheWait() async {
        controller.returnPause = 0.001
        // 3DxWare mode chosen while it already runs in own mode's place: from the menu, and from the settings.
        for choose in [{ @MainActor in _ = await self.controller.switchTo(.official) }, { @MainActor in self.controller.stopWaitingForDevice() }] {
            own.isDevicePresent = true
            await controller.switchTo(.own)
            await unplug()
            await choose()
            own.isDevicePresent = true
            await controller.deviceConnected()
            #expect(controller.state == .running(.official))
        }
        // Handed back on the device's own key: a replug changes nothing.
        await controller.switchTo(.own)
        own.onHandBackRequest?()
        await settle { controller.state == .running(.official) }
        await controller.deviceConnected()
        #expect(controller.state == .running(.official))
        // 3DxWare mode from the start: the same.
        await controller.start(.official)
        await controller.deviceConnected()
        #expect(controller.state == .running(.official))
    }

    /// The screen's failure is noticed only after some seconds; a quick replug comes first.
    @Test func aReplugBeforeTheFailureIsNoticedCounts() async {
        controller.returnPause = 0.001
        await controller.start(.own)
        await controller.deviceConnected()
        #expect(controller.state == .running(.own))
        log.events.removeAll()
        own.onFailure?("the screen stopped answering")
        await settle { log.events.contains("own.start") && controller.state == .running(.own) }
        #expect(controller.state == .running(.own) && log.events.contains("own.start"))
    }

    @Test func aDeviceThatKeepsDroppingOutIsLeftAlone() async {
        controller.returnPause = 0.001; controller.returnLooks = 2
        var time = Date(timeIntervalSince1970: 0)
        controller.now = { time }
        await controller.start(.own)
        for round in 1...4 {
            await unplug()
            own.isDevicePresent = true
            await controller.deviceConnected()
            #expect(controller.state == .running(round <= ModeController.maxReturns ? .own : .official))
        }
        time += 61
        await controller.deviceConnected()
        #expect(controller.state == .running(.own))
    }

    // Review of 0.9.3: a choice made while own mode comes back by itself is kept.

    @Test func threeDxWareChosenDuringTheReturnWins() async {
        controller.returnPause = 0.001
        await controller.start(.own)
        await unplug()
        own.isDevicePresent = true; own.startDelay = 100_000_000
        let back = Task { await controller.deviceConnected() }
        await settle { controller.isSwitching }
        #expect(controller.isSwitching && controller.state == .running(.official))
        #expect(await controller.choose(.official))
        await back.value
        #expect(controller.state == .running(.official) && !controller.waitsForDevice)
        await controller.deviceConnected()
        #expect(controller.state == .running(.official))
    }

    @Test func aReturnThatFailsDoesNotWaitOnceTheUserChose3DxWare() async {
        controller.returnPause = 0.001
        await controller.start(.own)
        await unplug()
        own.isDevicePresent = true; own.startDelay = 50_000_000; own.startError = "no"
        let back = Task { await controller.deviceConnected() }
        await settle { controller.isSwitching }
        controller.stopWaitingForDevice()                      // chosen in the settings
        await back.value
        #expect(controller.state == .running(.official) && !controller.waitsForDevice)
    }

    @Test func onlyTheLastOfTwoChoicesCounts() async {
        await controller.start(.official)
        own.startDelay = 50_000_000
        let first = Task { await controller.choose(.own) }
        await settle { controller.isSwitching }
        let second = Task { await controller.choose(.official) }
        await Task.yield()
        let third = Task { await controller.choose(.own) }
        let results = await [first.value, second.value, third.value]
        #expect(controller.state == .running(.own) && results.first == true && results.last == true)
    }

    @Test func ownModeChosenAgainWhileTheDeviceIsAwayKeepsWaiting() async {
        controller.returnPause = 0.001
        await controller.start(.own)
        await unplug()
        #expect(await controller.choose(.own) == false)
        #expect(controller.waitsForDevice)
        own.isDevicePresent = true
        await controller.deviceConnected()
        #expect(controller.state == .running(.own))
        // Chosen for the first time without a device: it fails, and nothing starts by itself later.
        await controller.choose(.official)
        own.isDevicePresent = false
        #expect(await controller.choose(.own) == false && !controller.waitsForDevice)
    }

    @Test func aReplugAtTheEndOfTheLooksCounts() async {
        controller.returnPause = 0.05; controller.returnLooks = 1
        await controller.start(.own)
        await unplug()
        own.isDevicePresent = true; own.hiddenLooks = 1        // the only look comes too early
        async let first: Void = controller.deviceConnected()
        async let second: Void = controller.deviceConnected()  // once more, during that look
        _ = await (first, second)
        #expect(controller.state == .running(.own))
    }

    @Test func nothingComesBackWhileTheAppQuitsOrTheRecipeIsOff() async {
        controller.returnPause = 0.001
        await controller.start(.own)
        own.isAvailable = false
        own.onFailure?("the SpaceMouse Enterprise recipe was switched off")
        await settle { controller.state == .running(.official) }
        #expect(!controller.waitsForDevice)
        own.isAvailable = true
        await controller.switchTo(.own)
        await unplug()
        await controller.shutdown()
        own.isDevicePresent = true
        await controller.deviceConnected()
        #expect(controller.state == .stopped && !controller.waitsForDevice)
    }

    @Test func keyTwelveOnTheDeviceHandsBackWithoutAnError() async {
        await controller.start(.own); log.events.removeAll()
        own.onHandBackRequest?()
        for _ in 0..<50 where controller.state != .running(.official) { await Task.yield() }
        #expect(controller.state == .running(.official))
        #expect(log.events == ["own.stop", "helper.ensureRunning", "official.start"])
        #expect(controller.lastError == nil)
    }
}

/// `OwnRoute.start` with an opener that never touches a device.
@MainActor
struct OwnRouteStartTests {
    struct Refused: Error {}

    /// A3 review (C): a start that lost to a `stop` tries to open the device no more.
    @Test func aStopWhileStartWaitsForTheDeviceEndsTheTries() async {
        nonisolated(unsafe) var tries = 0
        nonisolated(unsafe) var route: OwnRoute?
        let settings = AppSettings(defaults: UserDefaults(suiteName: "csm-test-\(UUID().uuidString)")!)
        route = OwnRoute(settings: settings, registry: Recipes.registry(), open: { _ in
            tries += 1
            MainActor.assumeIsolated { route?.stop() }     // the user switched back while the driver let go
            throw Refused()
        })
        await #expect(throws: RouteError.self) { try await route!.start() }
        #expect(tries == 1)
    }
}

/// The Enterprise's HID callback with made-up reports; nothing is opened.
@MainActor
struct DirectDeviceReportTests {
    @Test func everyReportReachesTheReader() {
        let device = TDxDirectDevice()
        var got: [[UInt8]] = []
        device.onReport = { got.append([UInt8]($0)) }
        let context = Unmanaged.passUnretained(device).toOpaque()
        func send(_ bytes: [UInt8]) {
            var bytes = bytes
            let count = bytes.count
            bytes.withUnsafeMutableBufferPointer {
                TDxDirectDeviceOnReport(context, kIOReturnSuccess, nil, kIOHIDReportTypeInput, UInt32($0.first ?? 0), $0.baseAddress!, count)
            }
        }
        // The measured device's four input reports at their full lengths, short ones, and an id nobody knows.
        let reports: [[UInt8]] = [[1] + Array(1...12), [3, 2, 0, 0, 0], [28, 13] + [UInt8](repeating: 0, count: 11), [29, 1], [1], [3], [28], [200, 9]]
        reports.forEach(send)
        #expect(got == reports)
    }

    @Test func theDeviceIsReadThroughThatCallback() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TDxDirect/TDxDirectDevice.m")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("IOHIDDeviceRegisterInputReportCallback(d->_hid, d->_reportBuffer, sizeof d->_reportBuffer, TDxDirectDeviceOnReport,"))
    }
}

/// Stage A2, step 8: each core device driver runs only while a switched-on device recipe names it.
@MainActor
struct DeviceDriverSwitchTests {
    struct Refused: Error {}
    static let enterprise = "openorbital.spacemouse-enterprise", cadMouse = "openorbital.cadmouse-pro-wireless"
    static let wireless = "openorbital.spacemouse-wireless"

    func route(_ registry: RecipeRegistry, open: @escaping (Bool) throws -> TDxDirectDevice) -> OwnRoute {
        OwnRoute(settings: AppSettings(defaults: Recipes.defaults()), registry: registry, open: open)
    }

    @Test func ownModeDoesNotTouchTheEnterpriseWhileItsRecipeIsOff() async {
        nonisolated(unsafe) var tries = 0
        for registry in [Recipes.registry(off: [Self.enterprise]), RecipeRegistry(), Recipes.registry(off: Set(Recipes.ids))] {
            let own = route(registry, open: { _ in tries += 1; throw Refused() })
            #expect(!own.isAvailable)
            await #expect(throws: RouteError("the SpaceMouse Enterprise recipe is switched off")) { try await own.start() }
            own.stop()
        }
        #expect(tries == 0)
        // Switched off while own mode waits for the device: no further try.
        let registry = Recipes.registry()
        let own = route(registry, open: { _ in tries += 1; registry.setSwitchedOff([Self.enterprise]); throw Refused() })
        #expect(own.isAvailable)
        await #expect(throws: RouteError("the SpaceMouse Enterprise recipe is switched off")) { try await own.start() }
        #expect(tries == 1)
    }

    @Test func switchingTheEnterpriseOffWhileOwnModeRunsHandsTheDeviceBack() async {
        let registry = Recipes.registry()
        let own = route(registry, open: { _ in throw Refused() })
        var failures: [String] = []
        own.onFailure = { failures.append($0) }
        own.holdsDevice = true                               // as after a successful open
        own.followRecipes()
        #expect(failures.isEmpty)
        registry.setSwitchedOff([Self.wireless, Self.cadMouse])
        own.followRecipes()
        #expect(failures.isEmpty)
        registry.setSwitchedOff([Self.enterprise])
        own.followRecipes(); own.followRecipes()
        #expect(failures == ["the SpaceMouse Enterprise recipe was switched off"])   // once; the mode controller stops the route
        own.stop()
        #expect(!own.holdsDevice)
        // The mode controller then hands back, and does not quit the helper for an own mode that can't start.
        let log = EventLog()
        let modes = ModeController(official: FakeRoute("official", log: log), own: own, helper: FakeHelper(log: log))
        let switched = await modes.switchTo(.own)
        #expect(!switched)
        #expect(log.events == ["helper.ensureRunning", "official.start"] && modes.state == .running(.official))
        #expect(modes.lastError == "Own mode could not start: the SpaceMouse Enterprise recipe is switched off.")
    }

    @Test func theReceiverRunsOnlyWithItsRecipeAndTheBridge() {
        func wanted(_ registry: RecipeRegistry, bridge: Bool = true) -> [Bool] {
            let w = OwnRoute.wanted(bridgeAllowed: bridge, registry: registry); return [w.bridge, w.receiver]
        }
        #expect(wanted(Recipes.registry()) == [true, true])
        #expect(wanted(Recipes.registry(), bridge: false) == [false, false])
        #expect(wanted(Recipes.registry(off: [Self.wireless])) == [true, false])
        #expect(wanted(Recipes.registry(off: ["openorbital.solidcraft"])) == [false, false])
        #expect(wanted(RecipeRegistry()) == [false, false])
        for id in Recipes.ids where ![Self.wireless, "openorbital.solidcraft"].contains(id) {
            #expect(wanted(Recipes.registry(off: [id])) == [true, true], "\(id)")
        }
    }

    @Test func aDriverSwitchStartsAndStopsWithItsRecipeAndEnd() {
        let registry = Recipes.registry()
        var log: [String] = []
        let led = DriverSwitch(DeviceDrivers.enterprise, registry: registry, start: { log.append("start") }, stop: { log.append("stop") })
        led.begin(); led.begin()
        #expect(log == ["start"] && led.isRunning)
        registry.setSwitchedOff([Self.cadMouse, Self.wireless])     // other devices: nothing changes
        #expect(log == ["start"])
        registry.setSwitchedOff([Self.enterprise])
        #expect(log == ["start", "stop"] && !led.isRunning)
        registry.setSwitchedOff([])
        #expect(log == ["start", "stop", "start"])
        led.end()
        #expect(log == ["start", "stop", "start", "stop"])
        registry.setSwitchedOff([Self.enterprise]); registry.setSwitchedOff([])   // an ended switch follows nothing
        #expect(log == ["start", "stop", "start", "stop"])
        // With no recipes at all, nothing starts.
        var none: [String] = []
        let bare = DriverSwitch(DeviceDrivers.cadMouse, registry: RecipeRegistry(), start: { none.append("start") }, stop: { none.append("stop") })
        bare.begin(); bare.condition = true; bare.end()
        #expect(none.isEmpty)
    }

    @Test func theCadMouseRunsWhileItIsConnectedAndItsRecipeIsOn() {
        let registry = Recipes.registry()
        var log: [String] = []
        let mouse = DriverSwitch(DeviceDrivers.cadMouse, registry: registry, start: { log.append("start") }, stop: { log.append("stop") })
        mouse.condition = false
        mouse.begin()
        #expect(log.isEmpty)
        mouse.condition = true                                   // connected
        #expect(log == ["start"])
        registry.setSwitchedOff([Self.cadMouse])
        #expect(log == ["start", "stop"])
        mouse.condition = false; mouse.condition = true          // connected again while off: still off
        #expect(log == ["start", "stop"])
        registry.setSwitchedOff([])
        #expect(log == ["start", "stop", "start"])
        mouse.condition = false                                  // unplugged
        #expect(log == ["start", "stop", "start", "stop"])
        mouse.end()
        #expect(log.count == 4)
    }

    /// A2 review F1: the CadMouse's start fails without Accessibility permission; the switch must not count it as running,
    /// and tries again on a device change, on `retry()` and by its timer, so scrolling starts once the permission is given.
    @Test func aFailedStartIsTriedAgainUntilItWorks() async throws {
        let registry = Recipes.registry()
        var granted = false, starts = 0, stops = 0
        let mouse = DriverSwitch(DeviceDrivers.cadMouse, registry: registry,
                                 start: { starts += 1; return granted }, stop: { stops += 1 })
        mouse.begin()
        #expect(starts == 1 && !mouse.isRunning && mouse.isWaitingToStart)
        mouse.condition = true                                   // a device change tries again
        #expect(starts == 2 && !mouse.isRunning)
        mouse.retry()
        #expect(starts == 3 && !mouse.isRunning)
        registry.setSwitchedOff([Self.cadMouse])                 // a failed driver is not stopped: it never ran
        #expect(stops == 0 && !mouse.isWaitingToStart)
        registry.setSwitchedOff([])
        granted = true                                           // the permission appears
        mouse.retry()
        #expect(mouse.isRunning && !mouse.isWaitingToStart)
        let runningStarts = starts
        mouse.condition = true; mouse.retry()                    // a running driver is not started twice
        #expect(starts == runningStarts)
        mouse.end()
        #expect(stops == 1)
        // By the timer alone.
        granted = false; starts = 0
        let timed = DriverSwitch(DeviceDrivers.cadMouse, registry: registry, start: { starts += 1; return granted }, stop: {})
        timed.retryInterval = 0.02
        timed.begin()
        // Waits for the condition, never for a fixed time: a busy machine fires the timer late.
        for _ in 0..<1500 where starts <= 1 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(starts > 1 && !timed.isRunning)
        granted = true
        for _ in 0..<1500 where !timed.isRunning { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(timed.isRunning)
        let settled = starts
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(starts == settled)                               // the timer stops once it runs
        timed.end()
    }

    /// A2 review F4: no CadMouse items in the menu while its recipe is off.
    @Test func theCadMouseMenuItemsFollowTheRecipe() {
        #expect(DeviceDrivers.cadMouse.showsMenuItems(connected: true, registry: Recipes.registry()))
        #expect(!DeviceDrivers.cadMouse.showsMenuItems(connected: false, registry: Recipes.registry()))
        #expect(!DeviceDrivers.cadMouse.showsMenuItems(connected: true, registry: Recipes.registry(off: [Self.cadMouse])))
    }

    @Test func aStoppedLEDControllerNeverOpensTheDevice() {
        final class Output: LEDOutput { var written: [UInt8] = []; var closed = 0
            func write(mask: UInt8) -> Bool { written.append(mask); return true }; func close() { closed += 1 } }
        var connects = 0
        let output = Output()
        let led = LEDController(file: AttentionFile(url: URL(fileURLWithPath: "/nonexistent/attention.log")), now: { 0 },
                                connect: { connects += 1; return output })
        led.setLocked(true); led.borrow(nil)
        #expect(connects == 0)                                   // never started (the Enterprise's recipe is off)
        let registry = Recipes.registry()
        let gate = DriverSwitch(DeviceDrivers.enterprise, registry: registry, start: { led.start() }, stop: { led.stop() })
        gate.begin()
        #expect(connects == 1 && output.written.last == 3)        // ring and the lock light
        registry.setSwitchedOff([Self.enterprise])
        #expect(output.written.last == 1 && output.closed == 1)  // the lock light goes out; the handle is closed
        led.borrow(nil); led.setLocked(false); led.apply(.stop)
        #expect(connects == 1)                                   // own mode giving its handle back opens nothing
        gate.end()
    }
}

/// A2 review F3: in 3DxWare mode the Navlib side follows the Enterprise's recipe too; switching it off releases the lock,
/// then closes the session, so the lock light and the lock state agree and the device is left alone.
@MainActor
struct OfficialRouteRecipeTests {
    @MainActor final class FakeController: OfficialController {
        let log: EventLog
        var isLocked = false
        var macLocked = false
        var onLockChanged: ((Bool) -> Void)?
        init(log: EventLog) { self.log = log }
        func start() { log.events.append("start") }
        func stop() { log.events.append("stop") }
        func setLocked(_ locked: Bool) { isLocked = locked; log.events.append("locked \(locked)"); onLockChanged?(locked) }
        func toggleLockFromDevice() { setLocked(!isLocked) }
    }

    @Test func theEnterpriseRecipeOffClosesTheSessionAfterReleasingTheLock() async throws {
        let log = EventLog(), registry = Recipes.registry()
        let route = OfficialRoute(settings: AppSettings(defaults: UserDefaults(suiteName: "official-\(UUID())")!), registry: registry)
        var made: FakeController?
        route.makeController = { _ in let fake = FakeController(log: log); made = fake; return fake }
        route.navlibAvailable = { true }
        var lights: [Bool] = []
        route.onLockChanged = { lights.append($0) }
        try await route.start()
        #expect(log.events == ["start"])
        route.toggleLock()
        #expect(route.isLocked && lights == [true])
        registry.setSwitchedOff([DeviceDriverSwitchTests.enterprise])
        #expect(log.events == ["start", "locked true", "locked false", "stop"])
        #expect(!route.isLocked && lights.last == false)
        registry.setSwitchedOff([])
        #expect(log.events.last == "start" && made?.isLocked == false)
        route.stop()
        #expect(log.events.last == "stop")
        // With the recipe off when the route starts, no session opens.
        log.events.removeAll()
        registry.setSwitchedOff([DeviceDriverSwitchTests.enterprise])
        try await route.start()
        #expect(log.events.isEmpty)
        route.stop()
        #expect(OfficialRoute.wanted(running: true, registry: Recipes.registry(off: [DeviceDriverSwitchTests.enterprise])) == false)
        #expect(OfficialRoute.wanted(running: true, registry: Recipes.registry()))
    }

}

@MainActor
extension ModeControllerTests {
    // MARK: Release review S1, S2, L4: the hand-back on every way out

    /// S1: the user picks own mode (the helper is quit, the device is still being opened) and quits right then.
    @Test func quittingDuringASwitchToOwnModeStillHandsBack() async {
        let guardian = FakeHandBackGuard(log: log)
        let controller = ModeController(official: official, own: own, helper: helper, handBack: guardian)
        own.startDelay = 300_000_000
        let switching = Task { await controller.switchTo(.own) }
        for _ in 0..<200 where !log.events.contains("own.start") { await Task.yield() }
        #expect(controller.helperReleasedByUs && controller.mustShutDownBeforeQuit)
        await controller.shutdown()
        _ = await switching.value
        #expect(log.events.contains("helper.ensureRunning"))
        #expect(log.events.firstIndex(of: "helper.ensureRunning")! > log.events.firstIndex(of: "own.start")!)
        #expect(!log.events.contains("official.start"))        // nothing starts once the quit began
        #expect(controller.state == .stopped && !controller.helperReleasedByUs && !guardian.isSet)
        #expect(!controller.mustShutDownBeforeQuit)
    }

    /// S1: a switch that never ends does not hold the quit for ever, and the helper is still started again.
    @Test func shutdownWaitsForASwitchOnlySoLong() async {
        let controller = ModeController(official: official, own: own, helper: helper)
        controller.shutdownWait = 0.2
        own.startDelay = 5_000_000_000
        let switching = Task { await controller.switchTo(.own) }
        for _ in 0..<200 where !log.events.contains("own.start") { await Task.yield() }
        await controller.shutdown()
        #expect(log.events.suffix(2) == ["own.stop", "helper.ensureRunning"])
        switching.cancel()
    }

    /// S2: the flag is set before the helper goes and cleared only once it runs again.
    @Test func theHandBackFlagFollowsTheHelper() async {
        let guardian = FakeHandBackGuard(log: log)
        let controller = ModeController(official: official, own: own, helper: helper, handBack: guardian)
        await controller.start(.own)
        #expect(log.events == ["guard.set", "helper.release", "own.start"] && guardian.isSet)
        helper.starts = false                                      // the helper will not start: the flag stays
        await controller.shutdown()
        #expect(guardian.isSet && controller.lastError != nil)
    }

    /// S2: a crash left the flag: the next launch starts the helper before anything else, unless own mode starts.
    @Test func aLaunchAfterACrashStartsTheHelperAgain() async {
        let guardian = FakeHandBackGuard(log: log, set: true)
        let controller = ModeController(official: official, own: own, helper: helper, handBack: guardian)
        #expect(controller.helperReleasedByUs)
        await controller.start(.official)
        #expect(log.events == ["helper.ensureRunning", "guard.clear", "official.start"])
        #expect(!guardian.isSet && !controller.helperReleasedByUs)

        log.events.removeAll()
        let again = FakeHandBackGuard(log: log, set: true)
        let ownStart = ModeController(official: official, own: own, helper: helper, handBack: again)
        await ownStart.start(.own)
        #expect(!log.events.contains("helper.ensureRunning") && again.isSet)
    }

    /// L4: choosing own mode with no Enterprise plugged in leaves 3DxWare's helper alone.
    @Test func noEnterpriseMeansTheHelperIsNotQuit() async {
        own.isDevicePresent = false
        #expect(await controller.start(.own) == .official)
        #expect(!log.events.contains("helper.release") && !log.events.contains("own.start"))
        #expect(!controller.helperReleasedByUs)
        #expect(controller.lastError?.contains("no SpaceMouse Enterprise") == true)
    }

    /// Fix review F2: the launch-time recovery runs under `busy`, so own mode chosen meanwhile can't end up running with the
    /// helper started again and the flag cleared.
    @Test func ownModeChosenDuringTheLaunchRecoveryWaits() async {
        let guardian = FakeHandBackGuard(log: log, set: true)
        let controller = ModeController(official: official, own: own, helper: helper, handBack: guardian)
        helper.ensureDelay = 200_000_000
        let launching = Task { await controller.start(.official) }
        for _ in 0..<200 where !log.events.contains("helper.ensureRunning") { await Task.yield() }
        #expect(await controller.switchTo(.own) == false)          // refused: the recovery is under way
        _ = await launching.value
        #expect(controller.state == .running(.official) && !guardian.isSet && !log.events.contains("own.start"))
        helper.ensureDelay = 0
        #expect(await controller.switchTo(.own))                    // afterwards it works, and sets the flag again
        #expect(controller.state == .running(.own) && guardian.isSet && controller.helperReleasedByUs)
    }

    /// Fix review F3: two quits close together hand back once.
    @Test func twoQuitsHandBackOnce() async {
        await controller.start(.own); log.events.removeAll()
        helper.ensureDelay = 100_000_000
        async let first: Void = controller.shutdown()
        async let second: Void = controller.shutdown()
        _ = await (first, second)
        #expect(log.events == ["own.stop", "helper.ensureRunning"])
        #expect(controller.state == .stopped && !controller.mustShutDownBeforeQuit)
    }

    /// Fix review F4: a helper that never answers does not hold the quit for ever; the flag stays for the watchdog and the
    /// next launch.
    @Test func theQuitHasADeadline() async {
        let guardian = FakeHandBackGuard(log: log)
        let controller = ModeController(official: official, own: own, helper: helper, handBack: guardian)
        await controller.start(.own)
        helper.ensureDelay = 60_000_000_000
        #expect(await controller.shutdown(within: 0.3) == false)
        // Returned while the hand-back still waits for the helper (no wall-clock bound: the main actor is shared by the
        // whole suite).
        #expect(controller.mustShutDownBeforeQuit && guardian.isSet && controller.helperReleasedByUs)
    }

    /// Fix review F4: a switch to own mode still retrying the device is told to stop at once.
    @Test func aQuitStopsARetryingStartAtOnce() async {
        own.startDelay = 300_000_000
        let switching = Task { await controller.switchTo(.own) }
        for _ in 0..<200 where !log.events.contains("own.start") { await Task.yield() }
        await controller.shutdown()
        _ = await switching.value
        let stops = log.events.indices.filter { log.events[$0] == "own.stop" }
        #expect(!stops.isEmpty && stops[0] < log.events.lastIndex(of: "helper.ensureRunning")!)
        #expect(!log.events.contains("official.start") && controller.state == .stopped)
    }

    @Test func nothingToHandBackMeansTheAppMayQuitAtOnce() async {
        #expect(!controller.mustShutDownBeforeQuit)
        await controller.start(.official)
        #expect(controller.mustShutDownBeforeQuit)
        await controller.shutdown()
        #expect(!controller.mustShutDownBeforeQuit)
    }
}

/// S2 and S4: the real guard's watchdog and the real helper control, without touching 3DconnexionHelper.
@MainActor
struct HandBackGuardTests {
    @Test func theWatchdogGetsEverythingAsArguments() {
        let flag = URL(fileURLWithPath: "/tmp/it's \"odd\"; rm -rf x/helper-released")
        let arguments = LiveHandBackGuard.watchdogArguments(flag: flag, helper: "/Applications/3DconnexionHelper.app")
        #expect(arguments == ["-c", LiveHandBackGuard.watchdogScript, "openorbital-handback-watchdog", flag.path,
                              "/Applications/3DconnexionHelper.app", "/usr/bin/open"])
        #expect(!LiveHandBackGuard.watchdogScript.contains("Applications") && !LiveHandBackGuard.watchdogScript.contains("kill"))
    }

    /// The watchdog itself, run for real with a stand-in for `open`: it waits while the app holds its pipe, and when the
    /// pipe closes (as it does when the app dies, however) it opens the helper only if the flag is still there.
    @Test func theWatchdogOpensTheHelperWhenItsPipeClosesAndTheFlagIsThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("handback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = folder.appendingPathComponent("Helper.app"), opened = folder.appendingPathComponent("opened")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        let opener = folder.appendingPathComponent("open.sh")
        try "#!/bin/sh\necho \"$@\" > '\(opened.path)'\n".write(to: opener, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)

        func watch(flagThere: Bool) throws -> String? {
            let flag = folder.appendingPathComponent("helper-released")
            try? FileManager.default.removeItem(at: opened)
            if flagThere { FileManager.default.createFile(atPath: flag.path, contents: Data()) } else { try? FileManager.default.removeItem(at: flag) }
            let (watchdog, input) = try LiveHandBackGuard.launchWatchdog(flag: flag, helper: helper.path, opener: opener.path)
            // The write end is close-on-exec: nothing else the app starts can hold the watchdog's pipe open.
            #expect(fcntl(input.fileDescriptor, F_GETFD) & FD_CLOEXEC != 0)
            usleep(200_000)
            #expect(watchdog.isRunning && !FileManager.default.fileExists(atPath: opened.path))   // waits while the app lives
            try input.close()                                                                    // the app is gone
            watchdog.waitUntilExit()
            return try? String(contentsOf: opened, encoding: .utf8)
        }
        #expect(try watch(flagThere: true) == "-g \(helper.path)\n")
        #expect(try watch(flagThere: false) == nil)
    }

    @Test func theFlagFileComesAndGoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("handback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // A helper path that does not exist: even a watchdog that outlived this test would open nothing.
        let guardian = LiveHandBackGuard(folder: folder, helperPath: folder.appendingPathComponent("none.app").path)
        #expect(!guardian.isSet)
        guardian.helperReleased()
        #expect(guardian.isSet && LiveHandBackGuard(folder: folder).isSet)    // the next launch sees it
        var info = stat()
        #expect(lstat(guardian.flag.path, &info) == 0 && info.st_mode & 0o777 == 0o600)
        #expect(lstat(folder.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
        guardian.helperReleased()                                            // again: the flag stays, one watchdog
        guardian.helperBack()
        #expect(!guardian.isSet)
    }

    /// S4: on a Mac without 3DxWare there is nothing to start, and no error.
    @Test func aMissingHelperIsNothingToStart() async {
        let helper = LiveDriverHelper(path: "/nonexistent/3DconnexionHelper.app", isInstalled: { false })
        let started = Date()
        #expect(await helper.ensureRunning())
        #expect(Date().timeIntervalSince(started) < 1)
    }
}
