import Foundation

// Special actions: hold one key, press another (docs/history/PLAN-app-layouts.md, stage 3b). Pure data and the stored settings:
// no device, no AppKit. The stored names never change (`storedSettingsKeysNeverChange`).

/// The Mac's and Open Orbital's own actions. The raw values are stored (`system:<name>`): never rename one.
public enum SystemAction: String, CaseIterable, Sendable {
    /// Locks the Mac (posts ⌃⌘Q, as the keyboard shortcut does).
    case lockMac
    /// Puts the displays to sleep.
    case sleepDisplay
    /// Hands the device back to 3DxWare.
    case handBack

    public var label: String {
        switch self {
        case .lockMac: tr("action.special.lockMac", "Lock the Mac")
        case .sleepDisplay: tr("action.special.sleepDisplay", "Sleep the display")
        case .handBack: tr("action.special.handBack", "Hand back to 3DxWare")
        }
    }
}

public extension EnterpriseKeyID {
    /// True when the key may be the first key of a pair (the one held): the device must report its release while another
    /// key is down (a bit in report 3; keys 11 and 12, Enter, Delete, Tab, Space and V1–V3 have none), and it must not
    /// act while held (T/B, F/BK and R/L have a long press).
    var canStartPair: Bool {
        switch self {
        case .display11, .display12, .enter, .delete, .tab, .space, .v1, .v2, .v3: false
        case .topBottom, .frontBack, .rightLeft: false
        default: true
        }
    }
}

/// Hold `first`, then press `second`.
public struct SpecialPair: Hashable, Sendable {
    public var first: EnterpriseKeyID
    public var second: EnterpriseKeyID
    public init(_ first: EnterpriseKeyID, _ second: EnterpriseKeyID) { self.first = first; self.second = second }

    /// A pair the device can detect.
    public var isValid: Bool { first != second && first.canStartPair }
    /// "shift.lock", as in the settings key.
    public var text: String { first.rawValue + "." + second.rawValue }

    public init?(text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let first = EnterpriseKeyID(rawValue: String(parts[0])),
              let second = EnterpriseKeyID(rawValue: String(parts[1])) else { return nil }
        self.init(first, second)
    }
}

/// The special actions of one device: which pair runs which action.
public struct SpecialActions: Equatable, Sendable {
    /// Only valid pairs, and never `.builtIn` or `.nothing` (a pair that is off is not in here).
    public private(set) var pairs: [SpecialPair: Action]

    /// Hold Shift + Lock, or hold Fit + Lock: lock the Mac.
    public static let defaultPairs: [SpecialPair: Action] = [
        SpecialPair(.shift, .lock): .system(.lockMac),
        SpecialPair(.fit, .lock): .system(.lockMac),
    ]

    public init(pairs: [SpecialPair: Action] = SpecialActions.defaultPairs) {
        self.pairs = pairs.filter { $0.key.isValid && $0.value != .builtIn && $0.value != .nothing }
    }

    public func action(for pair: SpecialPair) -> Action? { pairs[pair] }

    /// Sets a pair's action; nil, `.nothing` or `.builtIn` turns the pair off. Invalid pairs are ignored.
    public mutating func set(_ action: Action?, for pair: SpecialPair) {
        guard pair.isValid else { return }
        if let action, action != .builtIn, action != .nothing { pairs[pair] = action } else { pairs[pair] = nil }
    }

    /// The keys that are the first key of some pair (they act on release).
    public var firstKeys: Set<EnterpriseKeyID> { Set(pairs.keys.map(\.first)) }

    public static let prefix = "special."
    static func pairPrefix(device: String) -> String { prefix + device + ".pair." }

    /// The defaults, changed by what is stored: `special.<device>.pair.<first>.<second>` = an action's text, `none` for a
    /// default pair that is off. Unknown text (a newer version wrote it) and invalid pairs are skipped.
    public static func load(from defaults: UserDefaults, device: String) -> SpecialActions {
        var value = SpecialActions()
        let pairPrefix = pairPrefix(device: device)
        for (key, stored) in defaults.dictionaryRepresentation() where key.hasPrefix(pairPrefix) {
            guard let text = stored as? String, let pair = SpecialPair(text: String(key.dropFirst(pairPrefix.count))),
                  let action = Action(text: text) else { continue }
            value.set(action, for: pair)
        }
        return value
    }

    /// Stores only what differs from the defaults.
    public func save(to defaults: UserDefaults, device: String) {
        let pairPrefix = Self.pairPrefix(device: device)
        let stored = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(pairPrefix) }
            .compactMap { SpecialPair(text: String($0.dropFirst(pairPrefix.count))) }
        for pair in Set(stored).union(Self.defaultPairs.keys).union(pairs.keys) {
            let key = pairPrefix + pair.text
            let mine = pairs[pair], standard = Self.defaultPairs[pair]
            if mine == standard { defaults.removeObject(forKey: key) }
            else if let mine { defaults.set(mine.text, forKey: key) }
            else { defaults.set(Action.nothing.text, forKey: key) }
        }
    }
}
