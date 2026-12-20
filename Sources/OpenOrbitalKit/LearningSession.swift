import Foundation
import OpenOrbitalCore

// "Add a Device…": listening to one device while the user teaches it (docs/history/DESIGN-device-recipe.md, "Stage D, part 2";
// DESIGN-mcp.md 3.10 and 7.3). Listen-only: the interface is opened shared through `HIDInputs.listen`, never seized and never
// written. The whole device is checked again right before it is opened. A session lasts 10 minutes unless the user gives it
// more; it ends on Stop, time up, unplugging, closing the window, quitting, sleep and locking the Mac, and never starts again
// by itself. Stage E's `watch_device` drives the same session (`AssistantWatchModel`): one session at a time for the whole
// app, so an assistant never watches during a lesson, nor the other way round.

/// The numbers of "Add a Device…", in one place.
public struct LearningRules: Sendable {
    /// How long one session listens.
    public var sessionLength: TimeInterval = 600
    /// From how much time left "10 More Minutes" shows.
    public var moreTimeFrom: TimeInterval = 120
    /// No report for this long after listening started: "Nothing heard yet".
    public var nothingHeardAfter: TimeInterval = 15
    /// Ask macOS for Input Monitoring before opening (true), or only say so when opening fails without it (false).
    public var askInputMonitoringFirst = true
    /// At most this many reports of the cap step are kept to settle the axes' lengths (`CapTeacher.settled`).
    public var keptCapReports = 20_000
    /// The most keys taught: the validator's limit for a recipe.
    public var maxKeys = RecipeValidator.maxKeys

    public static let standard = LearningRules()
    public init() {}
}

/// Input Monitoring for Open Orbital, as macOS says it now.
public enum InputMonitoring: Hashable, Sendable { case granted, denied, notAsked }

/// What a learning session needs from macOS (`LiveLearningAccess`; a fake in tests).
@MainActor
public protocol LearningAccess: AnyObject {
    /// Every HID interface now, from the IORegistry. Opens nothing.
    func allInterfaces() -> [HIDInterface]
    /// Tells when any HID interface comes or goes, until `stopWatching`.
    func watch(changed: @escaping () -> Void)
    func stopWatching()
    func inputMonitoring() -> InputMonitoring
    /// Asks macOS (it may show its own question once); true when allowed.
    func askInputMonitoring() -> Bool
    /// Listens to one interface, shared with every other program. Nil when macOS refuses.
    func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener?
}

@MainActor
public final class LearningSession {
    /// `refused`: the check found the device can no longer be taught (`refusal` says why), or a recipe for it was added
    /// meanwhile, so the app would act on it while it is taught.
    public enum End: String, Hashable, Sendable { case stopped, timeUp, unplugged, windowClosed, leftStep, appQuit, sleep, macLocked, refused }
    public enum Opening: Hashable, Sendable {
        case listening
        /// The check right before opening refused the device (a refusal code, "supported" or "added").
        case refused(String)
        case needsPermission
        case cannotOpen
        /// The device is no longer there.
        case gone
    }

    public let rules: LearningRules
    private let access: LearningAccess
    private let known: (Int, Int) -> LearningCheck.Known?
    private let now: () -> TimeInterval
    /// One report with its id (or a 0) as byte 0, and the seconds since listening started.
    private let onReport: ([UInt8], TimeInterval) -> Void
    private let onEnd: (End) -> Void

    public private(set) var device: LearnableDevice
    private var listener: HIDListener?
    private var startedAt: TimeInterval = 0
    private var endsAt: TimeInterval = 0
    public private(set) var lastReport: TimeInterval?
    /// Nil while listening or before it started.
    public private(set) var ended: End?
    /// Why the session ended `.refused`: a refusal code, "supported" or "added".
    public private(set) var refusal: String?
    private var noReportIDs = false

    public init(device: LearnableDevice, access: LearningAccess, rules: LearningRules = .standard, known: @escaping (Int, Int) -> LearningCheck.Known?,
                now: @escaping () -> TimeInterval, onReport: @escaping ([UInt8], TimeInterval) -> Void, onEnd: @escaping (End) -> Void) {
        self.device = device; self.access = access; self.rules = rules; self.known = known; self.now = now
        self.onReport = onReport; self.onEnd = onEnd
    }

    public var isListening: Bool { listener != nil }
    /// Seconds since listening started, on the clock the reports carry.
    public var elapsed: TimeInterval { now() - startedAt }
    /// Seconds left, rounded up; 0 when not listening.
    public var secondsLeft: Int { isListening ? max(0, Int((endsAt - now()).rounded(.up))) : 0 }
    public var offersMoreTime: Bool { isListening && endsAt - now() <= rules.moreTimeFrom }
    /// Listening, and not one report came in `nothingHeardAfter` seconds.
    public var nothingHeard: Bool { isListening && lastReport == nil && now() - startedAt >= rules.nothingHeardAfter }

    /// Start: the whole device is checked again, then the permission, then the interface is opened shared. Nothing is
    /// opened when a step before says no.
    public func start() -> Opening {
        guard listener == nil else { return .listening }
        // One session per way into macOS (the app has one): a lesson and an assistant's watching never run together.
        guard !Self.open.contains(where: { $0.session?.isListening == true && $0.session?.access === access }) else { return .refused("busy") }
        guard let interfaces = LearningCheck.find(device, in: access.allInterfaces()) else { return .gone }
        let checked = LearningCheck.check(interfaces, known: known)
        guard let interface = checked.interface, checked.canBeAdded else { return .refused(checked.refusal ?? "descriptor-unreadable") }
        if rules.askInputMonitoringFirst {
            switch access.inputMonitoring() {
            case .granted: break
            case .denied: return .needsPermission
            case .notAsked: guard access.askInputMonitoring() else { return .needsPermission }
            }
        }
        let descriptor = try? HIDDescriptor.parse(interface.descriptor)
        noReportIDs = descriptor?.reports.allSatisfy { $0.id == 0 } ?? false
        let opened = access.listen(to: interface) { [weak self] bytes in self?.received(bytes) }
        guard let opened else { return access.inputMonitoring() == .denied ? .needsPermission : .cannotOpen }
        device = checked
        listener = opened
        startedAt = now(); endsAt = startedAt + rules.sessionLength; lastReport = nil; ended = nil
        Self.open.append(Weak(self))
        access.watch { [weak self] in self?.devicesChanged() }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        return .listening
    }

    /// "10 More Minutes": the time is back at the full length.
    public func extend() { if isListening { endsAt = now() + rules.sessionLength } }

    /// Time passed (the window calls this; tests call it with their own clock). A recipe approved meanwhile (here, in the
    /// review sheet or from another way in) makes the app act on the device: the lesson ends at once. The rest of the
    /// check can't change while the device stays (`devicesChanged` runs it whole when a device comes or goes), so only
    /// the cheap part runs this often.
    public func tick() {
        guard isListening else { return }
        if let known = known(device.vendorID, device.productID) { refuse(known == .supported ? "supported" : "added"); return }
        if now() >= endsAt { end(.timeUp) }
    }

    public func stop(_ reason: End = .stopped) { if isListening { end(reason) } }

    private func received(_ bytes: [UInt8]) {
        guard isListening, !bytes.isEmpty else { return }
        let time = now()
        guard time < endsAt else { end(.timeUp); return }
        lastReport = time
        // Byte 0 is the report id, as a recipe counts bytes; a device without ids sends none, so a 0 stands in for it.
        onReport(noReportIDs ? [0] + bytes.prefix(HIDDescriptor.maxReportBytes) : Array(bytes.prefix(1 + HIDDescriptor.maxReportBytes)), time - startedAt)
    }

    /// A HID interface came or went: the session ends when its device is gone, and when the whole device, checked again,
    /// can no longer be taught (a part was added, or a recipe for it).
    func devicesChanged() {
        guard isListening else { return }
        guard let interfaces = LearningCheck.find(device, in: access.allInterfaces()),
              interfaces.contains(where: { $0.registryID == device.interface?.registryID }) else { end(.unplugged); return }
        let checked = LearningCheck.check(interfaces, known: known)
        if !checked.canBeAdded { refuse(checked.refusal ?? "descriptor-unreadable") }
    }

    private func refuse(_ code: String) { refusal = code; end(.refused) }

    private func end(_ reason: End) {
        listener?.close(); listener = nil
        access.stopWatching()
        Self.open.removeAll { $0.session == nil || $0.session === self }
        ended = reason
        onEnd(reason)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    // Every open session, so the app can end them all at quit, sleep and lock.
    private struct Weak { weak var session: LearningSession?; init(_ session: LearningSession) { self.session = session } }
    private static var open: [Weak] = []
    public static var anyListening: Bool { open.contains { $0.session?.isListening == true } }
    /// Posted when a session starts or ends: the driver of added devices leaves a device alone while it is taught.
    public static let didChange = Notification.Name("OpenOrbital.LearningSession.didChange")
    /// A device with these ids is being taught now: nothing in the app acts on it (`AddedDeviceDriver`).
    public static func isTeaching(_ ids: DeviceIDs) -> Bool {
        open.contains { $0.session?.isListening == true && $0.session?.device.vendorID == ids.vendorID && $0.session?.device.productID == ids.productID }
    }
    /// Quit, sleep or lock: every session ends now (before the app hands devices back at quit).
    public static func endAll(_ reason: End) { for item in open { item.session?.stop(reason) } }
}
