import Foundation
import OpenOrbitalCore

// The window where the user answers an assistant's `watch_device` request (docs/history/DESIGN-mcp.md 3.10, stage E6). The
// assistant only asks; this window is the only place a session starts, after the user picked a device and clicked Allow,
// on the same `LearningSession` as "Add a Device…" (the same checks, the same refusals, the same ends, the same access to
// macOS, so never a second listener and never both at once). The window draws this model; the model draws nothing.

/// The consent buttons' wait, as on the review sheet: Allow works a short moment after the window came to the front, and
/// again after it went to the back. There is no default button: Return never allows.
public struct ConsentArming: Sendable {
    public static let delay: TimeInterval = 1
    private var armedAt: TimeInterval?
    public init() {}
    public mutating func becameKey(at now: TimeInterval) { armedAt = now }
    public mutating func resignedKey() { armedAt = nil }
    /// Another request is shown while the window is already in front (macOS does not say "in front" again): the wait starts over.
    public mutating func restart(at now: TimeInterval) { if armedAt != nil { armedAt = now } }
    public func isArmed(at now: TimeInterval) -> Bool { armedAt.map { now - $0 >= Self.delay } ?? false }
}

@MainActor
public final class AssistantWatchModel: ObservableObject {
    public enum Phase: Hashable, Sendable {
        /// The request waits for the user's answer (or there is none).
        case asking
        /// Allow did not start: the check refused the device (a code), macOS needs Input Monitoring, or it can't be opened.
        case refused(String), permission, cannotOpen
        case watching
        case ended(WatchDesk.EndReason)
    }

    public let desk: WatchDesk
    public let rules: LearningRules
    private let access: LearningAccess
    private let known: (Int, Int) -> LearningCheck.Known?
    private let now: () -> TimeInterval

    @Published public private(set) var request: WatchRequest?
    @Published public private(set) var devices: [LearnableDevice] = []
    @Published public var chosenID: String?
    @Published public private(set) var phase: Phase = .asking
    @Published public private(set) var watched: LearnableDevice?
    @Published public private(set) var secondsLeft = 0
    @Published public private(set) var offersMoreTime = false
    @Published public private(set) var changes: [String] = []
    @Published public private(set) var allowEnabled = false

    private var session: LearningSession?
    private var arming = ConsentArming()

    public init(desk: WatchDesk, access: LearningAccess, rules: LearningRules = .standard, known: @escaping (Int, Int) -> LearningCheck.Known?,
                now: @escaping () -> TimeInterval) {
        self.desk = desk; self.access = access; self.rules = rules; self.known = known; self.now = now
    }

    public var available: [LearnableDevice] { devices.filter(\.canBeAdded) }
    public var unavailable: [LearnableDevice] { devices.filter { !$0.canBeAdded } }
    public var isWatching: Bool { session?.isListening == true }
    /// Allow works: a request waits, a device that can be watched is picked, and the short wait is over.
    public var canAllow: Bool { phase != .watching && request != nil && available.contains { $0.id == chosenID } && allowEnabled }

    /// The window opens, or comes back: the request that waits now and the devices there are now.
    public func load() {
        if isWatching { return }
        let shown = request?.id
        request = desk.waiting
        if let request, request.id != shown {
            // A new question: what came of the last one goes from the window, and no device stays picked.
            phase = .asking; chosenID = nil; changes = []; watched = nil
            arming.restart(at: now()); refreshArming()
        }
        refreshDevices()
    }

    public func refreshDevices() {
        devices = LearningCheck.devices(access.allInterfaces(), known: known)
        if !available.contains(where: { $0.id == chosenID }) {
            let hinted = request?.hint.flatMap { hint in available.first { $0.vendorID == hint.vendorID && $0.productID == hint.productID } }
            chosenID = (hinted ?? (available.count == 1 ? available.first : nil))?.id
        }
    }

    // MARK: The wait before Allow

    public func becameKey() { arming.becameKey(at: now()); refreshArming() }
    public func resignedKey() { arming.resignedKey(); refreshArming() }
    private func refreshArming() { allowEnabled = arming.isArmed(at: now()) }

    // MARK: The user's answer

    /// Allow for 10 Minutes: the picked device is checked again and listened to; only then does the assistant hear anything.
    public func allow() {
        guard canAllow, let request, let device = available.first(where: { $0.id == chosenID }) else { return }
        let session = LearningSession(device: device, access: access, rules: rules, known: known, now: now,
                                      onReport: { [weak self] bytes, time in self?.desk.report(bytes, ms: Int((time * 1000).rounded())) },
                                      onEnd: { [weak self] end in self?.ended(end) })
        switch session.start() {
        case .listening:
            let interface = session.device.interface
            guard desk.began(request.id, device: WatchedDevice(vendorID: device.vendorID, productID: device.productID,
                                                               usagePage: interface?.primaryUsagePage ?? 0, usage: interface?.primaryUsage ?? 0,
                                                               name: device.name),
                             secondsLeft: session.secondsLeft) else {
                // The request went meanwhile (the switch, its time): nothing is watched.
                session.stop(.stopped); self.request = nil; phase = .ended(.expired); return
            }
            self.session = session
            watched = session.device
            phase = .watching
            tick()
        case .refused(let code): phase = .refused(code); refreshDevices()
        case .needsPermission: phase = .permission
        case .cannotOpen: phase = .cannotOpen
        case .gone: phase = .cannotOpen; refreshDevices()
        }
    }

    /// Don't Allow: the assistant hears "declined" and is not heard again for ten minutes.
    public func decline() {
        guard let request, phase != .watching else { return }
        desk.declined(request.id)
        self.request = nil
        phase = .ended(.declined)
    }

    /// Stop: the session ends now.
    public func stop() { session?.stop(.stopped) }
    /// 10 More Minutes: the user's click only.
    public func moreTime() { if isWatching { session?.extend(); tick() } }

    /// The window closes: a session ends; a request that waits stays in the menu.
    public func close() { session?.stop(.windowClosed) }

    /// A few times a second while the window is open (and from the app's timer while watching): the time, the changes,
    /// the wait before Allow, and an assistant that stopped asking.
    public func tick() {
        refreshArming()
        session?.tick()
        guard let session, session.isListening else { return }
        if desk.watching == nil || desk.endIfAssistantGone() {
            // Ended from the assistant's side (stop_watching, the switch, gone for a minute).
            session.stop(.stopped)
            return
        }
        secondsLeft = session.secondsLeft
        offersMoreTime = session.offersMoreTime
        desk.update(secondsLeft: secondsLeft)
        changes = desk.lastChanges()
    }

    private func ended(_ end: LearningSession.End) {
        let reason: WatchDesk.EndReason = switch end {
        case .stopped, .windowClosed, .leftStep: .stopped
        case .timeUp: .timeUp
        case .unplugged: .unplugged
        case .appQuit: .appQuit
        case .sleep: .sleep
        case .macLocked: .macLocked
        case .refused: .refused
        }
        // The first reason counts: when the assistant or the switch ended it, the desk knows already.
        desk.ended(reason)
        secondsLeft = 0; offersMoreTime = false
        session = nil
        request = nil
        phase = .ended(reason)
    }
}
