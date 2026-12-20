import Foundation

// The window where the user answers an assistant's `read_app_menus` request (docs/history/DESIGN-mcp.md 3.6, stage E7). It says which
// assistant asks, for which app, and what would be sent; it reads the app's menus (nothing leaves the Mac by reading), shows the
// exact list, and sends that list only when the user clicks Send. Consent is per request: the next request asks again.

@MainActor
public final class AssistantMenusModel: ObservableObject {
    public enum Phase: Equatable, Sendable {
        case idle, reading
        /// The exact list that would be sent.
        case ready(MenuList)
        case notTrusted, notRunning, failed
        case sent, declined
    }

    public let desk: MenuDesk
    private let reader: (String) async -> MenuReading
    private let appName: (String) -> String?
    private let now: () -> TimeInterval

    @Published public private(set) var request: MenuRequest?
    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var sendEnabled = false
    private var arming = ConsentArming()

    /// `reader`: `MenuReader.read` in the app, a fake in tests. `appName`: the app's name from macOS.
    public init(desk: MenuDesk, reader: @escaping (String) async -> MenuReading, appName: @escaping (String) -> String?, now: @escaping () -> TimeInterval) {
        self.desk = desk; self.reader = reader; self.appName = appName; self.now = now
    }

    /// The app's name as macOS gives it, else its bundle id.
    public var name: String { request.map { appName($0.bundleID) ?? $0.bundleID } ?? "" }

    public var canSend: Bool { if case .ready(let list) = phase { request != nil && sendEnabled && list.count > 0 } else { false } }

    /// The window opens: the request that waits now, and its app's menus read.
    public func load() async {
        guard phase != .reading else { return }
        let shown = request?.id
        request = desk.waiting
        guard let request else { phase = .idle; return }
        if request.id != shown { arming.restart(at: now()); refresh() }
        phase = .reading
        let reading = await reader(request.bundleID)
        guard self.request?.id == request.id else { return }
        switch reading {
        case .read(let bar): phase = .ready(MenuFilter.filter(bar))
        case .notTrusted: phase = .notTrusted
        case .notRunning: phase = .notRunning
        case .failed: phase = .failed
        }
        refresh()
    }

    public func becameKey() { arming.becameKey(at: now()); refresh() }
    public func resignedKey() { arming.resignedKey(); refresh() }
    public func refresh() { sendEnabled = arming.isArmed(at: now()) }

    /// Send to Assistant: exactly the list shown.
    public func send() {
        guard canSend, let request, case .ready(let list) = phase else { return }
        phase = desk.send(request.id, list: list, appName: name) ? .sent : .idle
        self.request = nil
    }

    /// Don't Send: this app is not asked about again for ten minutes.
    public func decline() {
        guard let request else { return }
        desk.declined(request.id)
        self.request = nil
        phase = .declined
    }
}
