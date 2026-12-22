import Foundation
import OpenOrbitalCore

/// Switches between the two routes and guarantees the device is handed back to 3DxWare when it matters:
/// - leaving own mode always restarts 3DconnexionHelper (verified);
/// - if own mode cannot start or fails later, we fall back to the official route;
/// - own mode that ended because the SpaceMouse went away comes back when it is connected again (`deviceConnected`);
/// - quitting while in own mode hands the device back first, also when the quit comes in the middle of a switch;
/// - after a crash the hand-back guard's flag makes the next launch start 3DconnexionHelper again (`HandBackGuard`).
@MainActor
public final class ModeController {
    public enum State: Equatable, Sendable {
        case stopped
        case running(AppMode)
    }

    public private(set) var state: State = .stopped
    /// The last problem, in plain words (for the menu and the settings window). Cleared by the next successful start.
    public private(set) var lastError: String?
    public var onChange: (() -> Void)?
    /// Own mode could not start or stopped because the SpaceMouse Enterprise's recipe is switched off (A2 review, F2):
    /// the app then saves 3DxWare mode as the chosen mode, so the next settings change does not try own mode again, and
    /// switching the recipe back on does not bring own mode back by itself (the user chooses the mode).
    public var onOwnModeUnavailable: (() -> Void)?

    private let official: Route
    private let own: Route
    private let helper: DriverHelperControl
    private let handBack: HandBackGuard?
    private var busy = false
    /// Own mode quit (or was about to quit) 3DconnexionHelper and it has not been seen running again since. While this is
    /// true every way out starts it again. Read from the hand-back guard at launch: a crash left it set.
    public private(set) var helperReleasedByUs: Bool
    /// `shutdown` began: no switch starts anything any more.
    private var shuttingDown = false
    /// `shutdown` finished: the app may end.
    private var hasShutDown = false

    /// Own mode is the chosen mode but does not run: the SpaceMouse was unplugged (or stopped answering), or was not there
    /// when the app started. It starts again when the SpaceMouse is connected. Any switch the user makes ends the wait.
    public private(set) var waitsForDevice = false
    /// The SpaceMouse was connected again while own mode still counted as running: a lost screen is noticed only after some
    /// seconds of failed writes, and a quick replug comes before that.
    private var reconnectedWhileRunning = false
    private var returning = false
    /// The SpaceMouse was connected once more while `deviceConnected` was already looking for it.
    private var connectedAgain = false
    /// Counts the user's choices of a mode: a choice made while a switch runs counts after it, and only the last one does.
    private var choices = 0
    /// Counts what ends the wait for the SpaceMouse while `deviceConnected` may be switching.
    private var waitsEnded = 0
    /// When own mode came back by itself, lately: a device that keeps dropping out must not make 3DconnexionHelper quit and
    /// start for ever.
    private var returns: [Date] = []
    static let maxReturns = 3
    static let returnsWindow: TimeInterval = 60
    /// The pause between looks at a device that was just connected (its interfaces come one by one), and how often to look.
    var returnPause: TimeInterval = 1
    var returnLooks = 15
    var now: () -> Date = { Date() }

    /// How long `shutdown` waits for a switch in progress (own mode's start retries the device for up to 5 s).
    public var shutdownWait: TimeInterval = 10

    public init(official: Route, own: Route, helper: DriverHelperControl, handBack: HandBackGuard? = nil) {
        self.official = official
        self.own = own
        self.helper = helper
        self.handBack = handBack
        helperReleasedByUs = handBack?.isSet ?? false
        official.onFailure = { [weak self] message in self?.routeFailed(.official, message) }
        own.onFailure = { [weak self] message in self?.routeFailed(.own, message) }
        own.onHandBackRequest = { [weak self] in
            guard let self, self.state == .running(.own) else { return }
            Task { @MainActor in await self.switchTo(.official) }
        }
    }

    /// Starts in `mode` (the saved one at app start). Returns the mode that is actually running, or nil.
    @discardableResult
    public func start(_ mode: AppMode) async -> AppMode? {
        // The last run ended without its hand-back (a crash, a Force Quit; `helperReleasedByUs` came from the guard's flag):
        // the switch gives 3DxWare its helper back first, under `busy` like every other step (`startOfficial`, also when own
        // mode can't start and falls back). Own mode that starts would quit it again, so it keeps the flag.
        await switchTo(mode)
        if mode == .own, state != .running(.own), own.isAvailable, !shuttingDown { waitsForDevice = true }
        if case let .running(running) = state { return running }
        return nil
    }

    /// A switch is in progress: `state` is still the mode before it.
    public var isSwitching: Bool { busy }

    /// Waits until no switch is in progress. False when the app quits meanwhile: then nothing is to be changed any more.
    public func settled() async -> Bool {
        while busy, !shuttingDown { try? await Task.sleep(nanoseconds: 50_000_000) }
        return !shuttingDown
    }

    /// The user chose `mode`. As `switchTo`, but a switch in progress (own mode that comes back by itself takes up to some
    /// seconds) is waited for, so the choice is not lost. False when the mode does not run, or a later choice took its place.
    @discardableResult
    public func choose(_ mode: AppMode) async -> Bool {
        choices += 1
        let mine = choices
        var waited = waitsForDevice
        if mode == .official { stopWaitingForDevice() }
        guard await settled(), mine == choices else { return false }
        waited = waited || waitsForDevice
        if await switchTo(mode) { return true }
        // Own mode chosen again while its SpaceMouse is still away: it keeps waiting for it.
        if waited, mode == .own, mine == choices, own.isAvailable, !shuttingDown { waitsForDevice = true }
        return false
    }

    /// The SpaceMouse Enterprise was connected (called for each of its interfaces). Own mode that waits for it starts again,
    /// once the device is really there.
    public func deviceConnected() async {
        if state == .running(.own), !waitsForDevice { reconnectedWhileRunning = true; return }
        if returning { connectedAgain = true; return }
        guard waitsForDevice else { return }
        returning = true
        defer { returning = false }
        connectedAgain = false
        var looks = 0
        while looks < returnLooks || connectedAgain {
            looks += 1
            if connectedAgain { connectedAgain = false; looks = 1 }     // connected once more: the looks start again
            try? await Task.sleep(nanoseconds: UInt64(returnPause * 1_000_000_000))
            guard waitsForDevice, !shuttingDown else { return }         // the user chose a mode meanwhile, or the app quits
            guard !busy, own.isDevicePresent else { continue }
            returns.removeAll { now().timeIntervalSince($0) > Self.returnsWindow }
            guard returns.count < Self.maxReturns else {
                AppLog.log(.mode, "the SpaceMouse keeps dropping out: own mode stays off until it is connected again later")
                return
            }
            returns.append(now())
            AppLog.log(.mode, "the SpaceMouse is back: own mode starts again")
            let ended = waitsEnded
            if await switchTo(.own) { return }
            guard ended == waitsEnded, own.isAvailable, !shuttingDown else { return }    // the user chose a mode meanwhile
            waitsForDevice = true
            guard connectedAgain else { return }
        }
    }

    /// The user chose 3DxWare mode while it already ran in own mode's place.
    public func stopWaitingForDevice() { waitsForDevice = false; waitsEnded += 1 }

    /// True when `mode` is running afterwards. A failed own mode falls back to the official route and returns false.
    @discardableResult
    public func switchTo(_ mode: AppMode) async -> Bool {
        guard !busy, !shuttingDown else { return false }
        busy = true
        defer { busy = false }
        waitsForDevice = false
        if state == .running(mode) { return true }
        reconnectedWhileRunning = false

        let previous = state
        AppLog.log(.mode, "switching to \(mode.rawValue) (was \(Self.describe(previous)))")
        stopCurrent()
        lastError = nil
        let started: Bool
        switch mode {
        case .official: started = await startOfficial()
        case .own: started = await startOwn()
        }
        if shuttingDown {
            // The app quits while this switch ran: start nothing more; `shutdown` hands the device back.
            if started, mode == .own { own.stop() } else if started { official.stop() }
            state = .stopped
            return false
        }
        if started { state = .running(mode) }
        else if mode == .own {
            // Could not take over the device: go back to the official route so 3DxWare keeps working.
            _ = previous
            let fellBack = await startOfficial()
            state = fellBack ? .running(.official) : .stopped
            if !own.isAvailable { onOwnModeUnavailable?() }
        } else { state = .stopped }
        AppLog.log(.mode, started ? "\(mode.rawValue) mode runs" : "\(mode.rawValue) mode did not start; now \(Self.describe(state))"
                 + (lastError.map { ": " + $0 } ?? ""))
        onChange?()
        return started
    }

    /// True until `shutdown` has handed everything back: the app must not end before (`applicationShouldTerminate`).
    public var mustShutDownBeforeQuit: Bool { !hasShutDown && (state != .stopped || busy || helperReleasedByUs) }

    /// Hand-back on quit: stop whatever runs; if own mode was running, or a switch to it had already quit the helper, start
    /// 3DconnexionHelper again and verify. A switch in progress is waited for (at most `shutdownWait` seconds, without
    /// blocking the main thread), and nothing starts after this began.
    /// Every caller waits for the same one: two quits close together stop and restart nothing twice.
    public func shutdown() async {
        if let shutdownTask { await shutdownTask.value; return }
        let task = Task { await performShutdown() }
        shutdownTask = task
        await task.value
    }

    /// As `shutdown`, but returns after at most `seconds` whatever happened (the app must end: `.terminateLater` has no
    /// deadline of its own). True when the hand-back finished. When it did not, the flag stays set: the watchdog and the
    /// next launch start the helper.
    public func shutdown(within seconds: TimeInterval) async -> Bool {
        let outcome = Outcome()
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            Task { @MainActor in
                await self.shutdown()
                if outcome.settle() { done.resume(returning: true) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
                if outcome.settle() { NSLog("[OpenOrbital] the hand-back did not finish within %.0f s; quitting anyway", seconds); done.resume(returning: false) }
            }
        }
    }

    /// The first of two racing ends wins.
    @MainActor private final class Outcome {
        private var settled = false
        func settle() -> Bool { defer { settled = true }; return !settled }
    }

    private var shutdownTask: Task<Void, Never>?

    private func performShutdown() async {
        shuttingDown = true
        waitsForDevice = false
        // A switch to own mode still retrying the device gives up at once (`OwnRoute.stop` bumps its generation; safe when
        // own mode is not running).
        if busy { own.stop() }
        var waited: TimeInterval = 0
        while busy, waited < shutdownWait {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 0.05
        }
        let wasOwn = state == .running(.own)
        stopCurrent()
        // A switch to own mode still waiting for the device: its start gives up (`OwnRoute.stop` is safe when not running).
        if !wasOwn, helperReleasedByUs { own.stop() }
        if wasOwn || helperReleasedByUs {
            let back = await helperBack()
            AppLog.log(.helper, back ? "hand-back on quit: 3DconnexionHelper runs" : "hand-back on quit FAILED: 3DconnexionHelper did not start")
            if !back { lastError = tr("error.mode.helperNotRestarted", "3DconnexionHelper did not start again. Open it from Applications.") }
        }
        state = .stopped
        hasShutDown = true
        AppLog.log(.mode, "stopped")
        onChange?()
    }

    /// Starts 3DconnexionHelper again (or finds it running, or not installed); only then is the hand-back done.
    private func helperBack() async -> Bool {
        let ok = await helper.ensureRunning()
        if ok {
            helperReleasedByUs = false
            handBack?.helperBack()
        }
        return ok
    }

    private func stopCurrent() {
        switch state {
        case .running(.official): official.stop()
        case .running(.own): own.stop()
        case .stopped: break
        }
    }

    private func startOfficial() async -> Bool {
        guard await helperBack() else {
            lastError = tr("error.mode.helperNotRunning", "3DconnexionHelper is not running and could not be started. Is 3DxWare installed?")
            return false
        }
        do { try await official.start(); return true }
        catch { lastError = error.localizedDescription; return false }
    }

    private func startOwn() async -> Bool {
        guard own.isAvailable else {
            lastError = tr("error.mode.ownStartOff", "Own mode could not start: {reason}.", ["reason": OwnRoute.offMessage])
            return false
        }
        // No SpaceMouse Enterprise: nothing to take, so 3DxWare keeps its helper (L4).
        guard own.isDevicePresent else {
            lastError = tr("error.mode.ownNoDevice", "Own mode could not start: no SpaceMouse Enterprise is connected.")
            return false
        }
        // Remembered before the helper goes: from here on every way out (a quit, a crash) starts it again.
        helperReleasedByUs = true
        handBack?.helperReleased()
        let released = await helper.releaseDevice()
        guard !shuttingDown else { return false }            // the app quits: start nothing (`shutdown` hands back)
        guard released else {
            lastError = tr("error.mode.helperWontQuit", "3DconnexionHelper would not quit, so the screen is still taken.")
            return false
        }
        do { try await own.start(); return true }
        catch { lastError = tr("error.mode.ownStartFailed", "Own mode could not start: {reason}", ["reason": error.localizedDescription]); return false }
    }

    private func routeFailed(_ mode: AppMode, _ message: String) {
        guard state == .running(mode), !shuttingDown else { return }
        AppLog.log(.error, "\(mode.rawValue) mode failed: \(message)")
        lastError = message
        if mode == .own {
            // Before the hand-back, which takes a moment: a device that is connected again meanwhile is not missed.
            if !busy, own.isAvailable { waitsForDevice = true }
            Task { @MainActor in await self.fallBackFromOwn(message) }
        }
        else { onChange?() }
    }

    private func fallBackFromOwn(_ message: String) async {
        guard !busy, !shuttingDown else { return }
        busy = true
        defer { busy = false }
        own.stop()
        let ok = await startOfficial()
        state = ok ? .running(.official) : .stopped
        lastError = tr("error.mode.ownStopped", "Own mode stopped ({reason}); back to 3DxWare.", ["reason": message])
        AppLog.log(.mode, "own mode stopped, fell back: now \(Self.describe(state))")
        if !own.isAvailable { waitsForDevice = false; onOwnModeUnavailable?() }
        onChange?()
        if reconnectedWhileRunning {
            reconnectedWhileRunning = false
            Task { @MainActor in await self.deviceConnected() }
        }
    }

    /// "own", "official" or "stopped", for the log.
    static func describe(_ state: State) -> String {
        switch state {
        case .running(let mode): mode.rawValue
        case .stopped: "stopped"
        }
    }
}
