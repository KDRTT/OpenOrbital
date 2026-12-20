import Foundation
import CoreServices
import OpenOrbitalCore

/// A pure debounce (docs/history/DESIGN-stage-B.md 4.1): every poke moves the deadline to `delay` seconds later; it is due once
/// that time has passed without a new poke. Times come from the caller (a monotonic clock), so tests move them.
public struct Debouncer: Sendable, Equatable {
    public let delay: TimeInterval
    public private(set) var deadline: TimeInterval?

    public init(delay: TimeInterval) { self.delay = delay }

    /// Something happened at `now`.
    public mutating func poke(at now: TimeInterval) { deadline = now + delay }

    /// True (once) when the quiet time has passed; the deadline is then cleared.
    public mutating func fire(at now: TimeInterval) -> Bool {
        guard let deadline, now >= deadline else { return false }
        self.deadline = nil
        return true
    }
}

/// Watches the Recipes folder (docs/history/DESIGN-stage-B.md 4.1): an FSEvents stream with file events and the watch root, on
/// a private serial queue, debounced by 1 second. The events are only a doorbell: when the quiet time has passed,
/// `onChange` is called on that queue, and the caller scans the whole folder. A folder that is deleted or moved is made
/// again (empty) and watched anew. Reads nothing itself.
public final class RecipeFolderWatcher: @unchecked Sendable {
    public let folders: AppFolders
    public let queue = DispatchQueue(label: "com.kdrtt.openorbital.recipes.watch", qos: .utility)
    private let clock: @Sendable () -> TimeInterval
    private var debouncer: Debouncer
    private var stream: FSEventStreamRef?
    /// Called on `queue` once the folder has been quiet for the debounce time.
    private let onChange: @Sendable () -> Void

    public init(folders: AppFolders, delay: TimeInterval = 1, clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                onChange: @escaping @Sendable () -> Void) {
        self.folders = folders; self.clock = clock; self.onChange = onChange
        debouncer = Debouncer(delay: delay)
    }

    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }

    /// Starts watching (makes the folder when it is not there), then rings once: a file that arrived after the caller's last
    /// scan and before the stream ran gives no event.
    public func start() { queue.async { self.startStream(); self.noted(rootChanged: false) } }

    public func stop() {
        queue.sync {
            guard let stream else { return }
            FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    /// Rings the doorbell by hand (the app's start, the settings opening, the Mac waking, the pane's request).
    public func poke() { queue.async { self.noted(rootChanged: false) } }

    private func startStream() {
        _ = try? folders.make(.recipes)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, _, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<RecipeFolderWatcher>.fromOpaque(info).takeUnretainedValue()
            var root = false
            for index in 0..<count where flags[index] & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 { root = true }
            watcher.noted(rootChanged: root)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(nil, callback, &context, [folders.recipes.path] as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
    }

    /// On `queue`: an event (or a poke). Restarts the quiet time; a deleted or moved folder is made again.
    private func noted(rootChanged: Bool) {
        if rootChanged {
            if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); self.stream = nil }
            startStream()
        }
        debouncer.poke(at: clock())
        queue.asyncAfter(deadline: .now() + debouncer.delay + 0.01) { [weak self] in
            guard let self else { return }
            if self.debouncer.fire(at: self.clock()) { self.onChange() }
        }
    }
}

/// Loads the approved recipes and reads the Recipes folder, off the main thread (docs/history/DESIGN-stage-B.md 4.3): a load
/// runs `RecipeApprovals.load()` on its own serial queue (the registry posts its one change notice there; listeners hop to
/// the main thread), then hands the scan to `onResult` on the main thread. A folder with a file still being written is
/// read again when the scan asks. Waiting files never reach the registry: only `load()`'s approved recipes do.
public final class RecipeLoader: @unchecked Sendable {
    public let approvals: RecipeApprovals
    public let queue = DispatchQueue(label: "com.kdrtt.openorbital.recipes.load", qos: .userInitiated)
    private let onResult: @MainActor @Sendable (RecipeFolderScan.Result, [RecipeProblem]) -> Void
    private var watcher: RecipeFolderWatcher?

    public init(approvals: RecipeApprovals, onResult: @escaping @MainActor @Sendable (RecipeFolderScan.Result, [RecipeProblem]) -> Void) {
        self.approvals = approvals; self.onResult = onResult
    }

    /// One load, awaited (at start: before own mode starts, so keys never flash "unavailable").
    public func loadNow() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.loadOnQueue()
                done.resume()
            }
        }
    }

    /// A load soon (a doorbell); returns at once.
    public func requestLoad() { queue.async { self.loadOnQueue() } }

    /// Watches the Recipes folder from now on.
    public func startWatching() {
        let watcher = RecipeFolderWatcher(folders: approvals.folders) { [weak self] in self?.requestLoad() }
        self.watcher = watcher
        watcher.start()
    }

    private func loadOnQueue() {
        let (scan, problems) = approvals.load()
        if let again = scan.scanAgainAfter { queue.asyncAfter(deadline: .now() + again) { [weak self] in self?.loadOnQueue() } }
        let onResult = self.onResult
        DispatchQueue.main.async { MainActor.assumeIsolated { onResult(scan, problems) } }
    }
}

/// The order at start (docs/history/DESIGN-stage-B.md 4.3): the approved recipes are loaded before own mode starts.
@MainActor
public enum AppStartup {
    public static func run(loadRecipes: () async -> Void, startController: () async -> Void) async {
        await loadRecipes()
        await startController()
    }
}
