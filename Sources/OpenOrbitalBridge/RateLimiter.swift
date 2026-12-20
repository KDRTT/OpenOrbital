import Foundation

/// Limits on calls (docs/history/DESIGN-mcp.md, 3.0): at most `calls` in any `seconds`, for all calls together and for each name.
/// A call over a limit does no work. Pure state: the caller passes the time, in seconds of a monotonic clock.
public struct RateLimiter: Sendable {
    public struct Window: Sendable {
        public let seconds: Double
        public let calls: Int
        public init(seconds: Double, calls: Int) { self.seconds = seconds; self.calls = calls }
    }

    private let every: [Window]
    private let each: [String: [Window]]
    private let longest: Double
    private var all: [Double] = []
    private var byName: [String: [Double]] = [:]

    /// `every`: for all calls together; `each`: for one name (a name without windows only counts toward `every`).
    public init(every: [Window], each: [String: [Window]]) {
        self.every = every; self.each = each
        longest = (every + each.values.flatMap { $0 }).map(\.seconds).max() ?? 0
    }

    /// Nil and the call is counted, or the whole seconds to wait.
    public mutating func admit(_ name: String, now: Double) -> Int? {
        let windows = each[name] ?? []
        all.removeAll { now - $0 >= longest }
        var times = byName[name] ?? []
        times.removeAll { now - $0 >= longest }
        var wait = 0.0
        for window in every { wait = max(wait, Self.waitTime(all, window, now)) }
        for window in windows { wait = max(wait, Self.waitTime(times, window, now)) }
        if !windows.isEmpty { byName[name] = times }
        guard wait <= 0 else { return max(1, Int(wait.rounded(.up))) }
        if !every.isEmpty { all.append(now) }
        if !windows.isEmpty { byName[name] = times + [now] }
        return nil
    }

    private static func waitTime(_ times: [Double], _ window: Window, _ now: Double) -> Double {
        let recent = times.filter { now - $0 < window.seconds }
        guard recent.count >= window.calls else { return 0 }
        // The call becomes possible when the oldest call that still counts leaves the window.
        let oldest = recent[recent.count - window.calls]
        return oldest + window.seconds - now
    }
}
