import ApplicationServices
import AppKit
import Foundation

/// Where the usage percentage comes from.
public protocol UsageSource: Sendable {
    /// Current usage 0...100, or nil when unknown.
    func currentPercent() -> Int?
    /// Which limit `currentPercent` is about, when the source knows (it can differ from the chosen one: see `UsageWindow.shown`).
    func shownWindow() -> UsageWindow?
}

public extension UsageSource {
    func shownWindow() -> UsageWindow? { nil }
}

/// Test data: climbs 7 % every call and wraps at 100. Turned on with CSM_FAKE_USAGE=1.
public final class FakeUsageSource: UsageSource, @unchecked Sendable {
    private let lock = NSLock()
    private var value = 56

    public init() {}

    public func currentPercent() -> Int? {
        lock.lock(); defer { lock.unlock() }
        value = (value + 7) % 101
        return value
    }
}


/// Reads the usage that Claude Code's status line saves (see scripts/claude-statusline.sh).
/// The file is written only while Claude Code runs, so a file older than `maxAge` counts as unknown.
public final class StatusLineUsageSource: UsageSource, @unchecked Sendable {
    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OpenOrbital/usage.json")
    }

    private struct Stored: Decodable {
        var updated: Double?
        var five_hour: Double?
        var seven_day: Double?
    }

    private let fileURL: URL
    private let maxAge: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var chosen: UsageWindow

    public init(fileURL: URL = StatusLineUsageSource.defaultFileURL, window: UsageWindow = .fiveHour,
                maxAge: TimeInterval = 12 * 3600, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileURL = fileURL; self.chosen = window; self.maxAge = maxAge; self.now = now
    }

    public var window: UsageWindow {
        get { lock.lock(); defer { lock.unlock() }; return chosen }
        set { lock.lock(); chosen = newValue; lock.unlock() }
    }

    public func currentPercent() -> Int? { percent(for: window) }

    /// Both windows of a fresh file (a missing window is nil); nil when the file is missing, broken or old.
    public func reading() -> (fiveHour: Int?, weekly: Int?)? {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let updated = stored.updated,
              now().timeIntervalSince1970 - updated <= maxAge
        else { return nil }
        func clamp(_ v: Double?) -> Int? { v.map { Int(min(max($0, 0), 100).rounded()) } }
        return (clamp(stored.five_hour), clamp(stored.seven_day))
    }

    public func percent(for window: UsageWindow) -> Int? {
        guard let r = reading() else { return nil }
        return window == .fiveHour ? r.fiveHour : r.weekly
    }
}

/// Reads the usage straight from the Claude desktop app's window: the prompt toolbar has a button whose accessibility
/// description reads "Usage: 45% of session limit, Resets in 3 hr 49 min" (seen 2026-10-25, Claude 3.6556.2). It is the number
/// the app itself shows, it is live, and it needs no login token. It only exists while the Claude window is open on a chat,
/// and it covers the limit the app shows there: the session (5-hour) limit, or the weekly one on plans without a 5-hour limit
/// (Ultra). Needs the Accessibility permission the app already asks for.
public final class ClaudeAppUsageSource: UsageSource, @unchecked Sendable {
    private let lock = NSLock()
    private var chosen: UsageWindow
    private var cachedPercent: Int?
    private var cachedWindow: UsageWindow?
    private var cachedPlan: String?
    // Everything below is touched only on `queue`: Accessibility calls into another app can stall, so they never run on the main thread.
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.claude-usage", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var usageElement: AXUIElement?
    private var accountElement: AXUIElement?
    private var preparedPID: pid_t?
    private var lastSearch = Date.distantPast
    private let searchEvery: TimeInterval

    public init(window: UsageWindow = .fiveHour, searchEvery: TimeInterval = 20, pollEvery: TimeInterval = 2, autostart: Bool = true) {
        chosen = window; self.searchEvery = searchEvery
        guard autostart else { return }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)      // a busy Claude window must not hold us up
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: pollEvery)
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.resume()
        self.timer = timer
    }

    deinit { timer?.cancel() }

    public var window: UsageWindow {
        get { lock.lock(); defer { lock.unlock() }; return chosen }
        set { lock.lock(); chosen = newValue; lock.unlock() }
    }

    /// The plan of the account the Claude app is on right now ("Pro", "Max", …), as of the last reading; nil when unknown.
    public var planName: String? { lock.lock(); defer { lock.unlock() }; return cachedPlan }

    /// "Usage: 45% of session limit, Resets in 3 hr 49 min" → 45; since about December 2026 the Claude app says
    /// "Usage: 37% of 5-hour limit, Resets Sun 1:20 AM" (seen 2026-12-12). The 5-hour limit only; other wording → nil.
    public static func parse(_ description: String) -> Int? {
        guard let reading = parseReading(description), reading.window == .fiveHour else { return nil }
        return reading.percent
    }

    /// Like `parse`, for either limit: "Usage: 12% of weekly limit, …" → (.weekly, 12). Plans without a 5-hour limit (Ultra)
    /// can only show a weekly number there. The weekly wording is a guess ("weekly", "7-day", "week" limit) until it is seen.
    public static func parseReading(_ description: String) -> (window: UsageWindow, percent: Int)? {
        guard description.hasPrefix("Usage:"), let percent = description.firstIndex(of: "%") else { return nil }
        let window: UsageWindow
        if description.contains("session limit") || description.contains("5-hour limit") { window = .fiveHour }
        else if description.contains("weekly limit") || description.contains("7-day limit") || description.contains("week limit") { window = .weekly }
        else { return nil }
        let digits = description[..<percent].reversed().prefix { $0.isNumber }.reversed()
        guard let value = Int(String(digits)) else { return nil }
        return (window, min(max(value, 0), 100))
    }

    static let planWords: Set<String> = ["Free", "Pro", "Max", "Ultra", "Team", "Enterprise"]

    /// The account button's title is the name followed by the plan: "Jane Doe Pro" → "Pro".
    public static func parsePlan(_ title: String) -> String? {
        let words = title.split(separator: " ").map(String.init)
        guard words.count >= 2, let last = words.last, planWords.contains(last) else { return nil }
        return last
    }

    /// The last reading of the background poll (never blocks), for the chosen window; nil when the app shows the other one.
    public func currentPercent() -> Int? { percent(for: window) }

    /// The last reading for `window`, or nil when the Claude app shows the other limit (or nothing).
    public func percent(for window: UsageWindow) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return cachedWindow == window ? cachedPercent : nil
    }

    private func publish(_ reading: (window: UsageWindow, percent: Int)?, plan: String?) {
        lock.lock(); cachedPercent = reading?.percent; cachedWindow = reading?.window; cachedPlan = plan; lock.unlock()
    }

    /// Runs on `queue`. Reads both labels fresh each time (the account can be switched); a stale element means "search again".
    func refresh() {
        guard AXIsProcessTrusted() else { publish(nil, plan: nil); return }
        var stale = false, reading: (window: UsageWindow, percent: Int)?, plan: String?
        if let account = accountElement {
            if let title = Self.string(account, "AXTitle"), let found = Self.parsePlan(title) { plan = found } else { stale = true }
        }
        if let usageElement {
            if let text = Self.string(usageElement, "AXDescription"), let value = Self.parseReading(text) { reading = value } else { stale = true }
        }
        if !stale, usageElement != nil || accountElement != nil { publish(reading, plan: plan); return }

        guard Date().timeIntervalSince(lastSearch) >= (stale ? 3 : searchEvery),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        else { publish(reading, plan: plan); return }
        lastSearch = Date()
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if preparedPID != app.processIdentifier {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, true as CFTypeRef)
            preparedPID = app.processIdentifier
            lastSearch = .distantPast                         // the page needs a moment; search on the next tick
            publish(nil, plan: nil)
            return
        }
        usageElement = nil; accountElement = nil
        var windows: CFTypeRef?
        if AXUIElementCopyAttributeValue(root, "AXWindows" as CFString, &windows) == .success, let list = windows as? [AXUIElement] {
            var budget = Self.maxNodes
            for window in list { Self.search(window, depth: 0, usage: &usageElement, account: &accountElement, budget: &budget) }
        }
        reading = usageElement.flatMap { Self.string($0, "AXDescription") }.flatMap(Self.parseReading)
        plan = accountElement.flatMap { Self.string($0, "AXTitle") }.flatMap(Self.parsePlan)
        publish(reading, plan: plan)
    }

    /// Elements looked at, at most, in one search of Claude's windows (as `MenuReader.maxNodes`).
    static let maxNodes = 4000

    private static func search(_ element: AXUIElement, depth: Int, usage: inout AXUIElement?, account: inout AXUIElement?, budget: inout Int) {
        if depth > 45 || budget <= 0 || (usage != nil && account != nil) { return }
        budget -= 1
        if usage == nil, let text = string(element, "AXDescription"), parseReading(text) != nil { usage = element }
        if account == nil, string(element, "AXRole") == "AXPopUpButton",
           let title = string(element, "AXTitle"), parsePlan(title) != nil { account = element }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { return }
        for child in list where budget > 0 { search(child, depth: depth + 1, usage: &usage, account: &account, budget: &budget) }
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value as? String : nil
    }
}

/// Tries the live number from the Claude app first, then Claude Code's status line (which can be old).
public final class CombinedUsageSource: UsageSource, @unchecked Sendable {
    public let app: ClaudeAppUsageSource
    public let statusLine: StatusLineUsageSource

    public init(app: ClaudeAppUsageSource, statusLine: StatusLineUsageSource) {
        self.app = app; self.statusLine = statusLine
    }

    public var window: UsageWindow {
        get { statusLine.window }
        set { statusLine.window = newValue; app.window = newValue }
    }

    /// The chosen window, except: a plan without a 5-hour limit (Ultra) shows the weekly one, and so does a fresh status line
    /// that has a weekly number but no 5-hour one while the Claude app gives no 5-hour number either (Ultra in Claude Code only).
    public func shownWindow() -> UsageWindow? {
        let shown = UsageWindow.shown(chosen: window, plan: app.planName)
        if shown == .fiveHour, app.percent(for: .fiveHour) == nil,
           let r = statusLine.reading(), r.fiveHour == nil, r.weekly != nil { return .weekly }
        return shown
    }

    public func currentPercent() -> Int? {
        let shown = shownWindow() ?? window
        return app.percent(for: shown) ?? statusLine.percent(for: shown)
    }
}
