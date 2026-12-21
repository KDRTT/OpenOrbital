import Foundation

/// Which plan window the usage tile shows.
public enum UsageWindow: String, Sendable, CaseIterable {
    case fiveHour, weekly

    /// Plans that have no 5-hour limit (Ultra since December 2026): their usage tile always shows the weekly limit.
    /// The names are the ones the Claude app shows after the account name.
    public static let plansWithoutFiveHourLimit: Set<String> = ["Ultra"]

    /// The window the tile shows: the chosen one, except that a plan without a 5-hour limit always shows the weekly one.
    public static func shown(chosen: UsageWindow, plan: String?) -> UsageWindow {
        if chosen == .fiveHour, let plan, plansWithoutFiveHourLimit.contains(plan) { return .weekly }
        return chosen
    }
}

/// Which way the device is driven.
public enum AppMode: String, Sendable, CaseIterable {
    /// 3DxWare keeps the screen; we add Claude commands, icons and live tiles through Navlib.
    case official
    /// We own the whole screen, keys and cap; 3DconnexionHelper is stopped while this runs.
    case own
}

/// The user's settings, kept in UserDefaults so they survive restarts. Key names are part of the app's promise: do not rename.
public final class AppSettings: @unchecked Sendable {
    public static let modeKey = "mode"
    public static let scrollInvertedKey = "scrollInverted"
    public static let usageWindowKey = "usageWindow"
    public static let setupShownKey = "setupShown"
    public static let ledAttentionKey = "ledAttention"
    public static let showSessionsKey = "showSessions"
    public static let navBridgeKey = "navBridge"
    public static let recipesOffKey = "recipes.off"
    public static let languageKey = Strings.preferenceKey

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The language the user chose (`general.language`), as stored: nil is "follow macOS". A tag that is malformed or not
    /// installed stays stored; `Strings` falls back to macOS's language for it.
    public var language: String? {
        get { defaults.string(forKey: Self.languageKey) }
        set { if let newValue, !newValue.isEmpty { defaults.set(newValue, forKey: Self.languageKey) } else { defaults.removeObject(forKey: Self.languageKey) } }
    }

    public var mode: AppMode {
        get { AppMode(rawValue: defaults.string(forKey: Self.modeKey) ?? "") ?? .official }
        set { defaults.set(newValue.rawValue, forKey: Self.modeKey) }
    }

    /// Tilt forward scrolls up instead of down.
    public var scrollInverted: Bool {
        get { defaults.bool(forKey: Self.scrollInvertedKey) }
        set { defaults.set(newValue, forKey: Self.scrollInvertedKey) }
    }

    public var usageWindow: UsageWindow {
        get { UsageWindow(rawValue: defaults.string(forKey: Self.usageWindowKey) ?? "") ?? .fiveHour }
        set { defaults.set(newValue.rawValue, forKey: Self.usageWindowKey) }
    }

    /// The setup guide has been shown once (it opens by itself on the first start).
    public var setupShown: Bool {
        get { defaults.bool(forKey: Self.setupShownKey) }
        set { defaults.set(newValue, forKey: Self.setupShownKey) }
    }

    /// The ring pulses when Claude needs attention (needs the Claude Code hooks). On by default.
    public var ledAttention: Bool {
        get { defaults.object(forKey: Self.ledAttentionKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.ledAttentionKey) }
    }

    /// The six chat keys (1–3 and 7–9) show the newest Claude Code sessions in the Claude app (own mode). On by default.
    /// Own screen mode holds the SpaceMouse exclusively (so the cap is no pointer) and serves SolidCraft's
    /// navigation bridge on 127.0.0.1:8765. On by default.
    public var navBridge: Bool {
        get { defaults.object(forKey: Self.navBridgeKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.navBridgeKey) }
    }

    /// Overall speed of the cap in SolidCraft's view, on top of each axis's own speed: 0.25 … 4, 1 as SolidCraft's own reading.
    public var bridgeSpeed: Double {
        get { min(max(defaults.object(forKey: "bridgeSpeed") as? Double ?? 1, 0.25), 4) }
        set { defaults.set(min(max(newValue, 0.25), 4), forKey: "bridgeSpeed") }
    }

    /// Ids of the recipes the user switched off (docs/history/PLAN-open-platform.md, stage A). Empty by default: all on.
    public var recipesOff: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.recipesOffKey) ?? []) }
        set { if newValue.isEmpty { defaults.removeObject(forKey: Self.recipesOffKey) } else { defaults.set(newValue.sorted(), forKey: Self.recipesOffKey) } }
    }

    /// The key log (`debugKeys`): own screen mode writes each key's timing to
    /// ~/Library/Application Support/OpenOrbital/keys.log from its next start. Off by default; a switch in Settings ›
    /// General › Troubleshooting, and never in a backup (`StoredKeys.notStored`).
    public static let keyLogKey = "debugKeys"
    public var keyLog: Bool {
        get { defaults.bool(forKey: Self.keyLogKey) }
        set { if newValue { defaults.set(true, forKey: Self.keyLogKey) } else { defaults.removeObject(forKey: Self.keyLogKey) } }
    }

    public var showSessions: Bool {
        get { defaults.object(forKey: Self.showSessionsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.showSessionsKey) }
    }
}
