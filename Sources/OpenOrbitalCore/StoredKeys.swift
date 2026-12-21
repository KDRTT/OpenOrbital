import Foundation

// The one list of the settings keys the app stores for the user (docs/history/DESIGN-stage-B.md, sections 6.2, 6.3 and 7).
// A backup takes only keys that match it; the upgrade fixtures are checked against it. Names in here are stored on
// users' Macs: add names on purpose, never rename one (`StoredKeysTests.storedSettingsKeysNeverChange`).

/// The type of a stored value, as UserDefaults keeps it.
public enum StoredValueType: String, Sendable, CaseIterable {
    case bool
    /// A whole number (never a fraction, never a bool).
    case integer
    /// A number; a whole number is accepted too, because the code reads these with `as? Double`.
    case double
    case string
    case stringList
    /// `Data` holding UTF-8 JSON (layouts, blocks, axes), decoded by the app's own `Codable` types.
    case json
    case date
    /// A property-list dictionary with text keys (the recipe approvals and tombstones).
    case dictionary

    /// True when `value` is of this type. A bool is never a number here and a number never a bool, although
    /// Foundation would cast one to the other.
    public func accepts(_ value: Any) -> Bool {
        let object = value as AnyObject
        let isBool = CFGetTypeID(object) == CFBooleanGetTypeID()
        switch self {
        case .bool: return isBool
        case .integer:
            guard !isBool, let number = object as? NSNumber else { return false }
            return !CFNumberIsFloatType(number as CFNumber)
        case .double: return !isBool && object is NSNumber
        case .string: return object is NSString
        case .stringList:
            guard let list = object as? NSArray else { return false }
            return list.allSatisfy { $0 is NSString }
        case .json:
            guard let data = object as? Data else { return false }
            return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil
        case .date: return object is NSDate
        case .dictionary:
            guard let dictionary = object as? NSDictionary else { return false }
            return dictionary.allKeys.allSatisfy { $0 is NSString }
        }
    }
}

/// Which part of a backup a stored key belongs to.
public enum BackupGroup: Hashable, Sendable {
    /// Settings of the app as a whole.
    case general
    /// The settings of one device, by its `settingsKey`: `device.<dk>.…`, `layout.<dk>.…`, `focus.<dk>.…`, `special.<dk>.…`.
    case device(String)
    /// The library of blocks the user built.
    case blocks
    /// The approvals of added recipes. Never copied as a key: a backup carries the approved recipes themselves (their
    /// text, hash and date), and the import's review approves them again (section 6.3).
    case recipes
}

/// One stored settings key, or one family of keys written as a pattern (`layout.<device>.<layout>`).
public struct StoredKey: Sendable, CustomStringConvertible {
    /// The key as written in the design: fixed text, and placeholders in angle brackets (see `StoredKeys.placeholders`).
    public let pattern: String
    public let type: StoredValueType
    /// What the value means, in a few words.
    public let meaning: String
    let groupKind: GroupKind
    let parts: [Part]
    /// The longest key of this form, in UTF-8 bytes: its fixed text and each placeholder's limit.
    let maxLength: Int

    enum GroupKind: Sendable { case general, device, blocks, recipes }
    enum Part: Sendable { case text(String), placeholder(String) }

    init(_ pattern: String, _ type: StoredValueType, _ group: GroupKind, _ meaning: String) {
        self.pattern = pattern; self.type = type; groupKind = group; self.meaning = meaning
        parts = Self.parse(pattern)
        maxLength = parts.reduce(0) { total, part in
            switch part {
            case .text(let text): total + text.utf8.count
            case .placeholder(let name): total + (StoredKeys.placeholderLimits[name] ?? 0)
            }
        }
    }

    public var description: String { "\(pattern) (\(type.rawValue))" }

    /// True when the key has this entry's form. Linear in the key's length: a key longer than the longest of this form is
    /// refused before anything else, the fixed text is compared once, and each placeholder is cut once (see `match`).
    public func matches(_ key: String) -> Bool {
        guard key.utf8.count <= maxLength else { return false }
        return Self.match(parts, Array(key.utf8))
    }

    /// The backup group of a key that matches this entry. For a device's keys the device is the key's second part
    /// (`layout.spaceMouseEnterprise.any` → `spaceMouseEnterprise`); a device's `settingsKey` never holds a dot.
    public func group(of key: String) -> BackupGroup {
        switch groupKind {
        case .general: return .general
        case .blocks: return .blocks
        case .recipes: return .recipes
        case .device:
            let parts = key.split(separator: ".", omittingEmptySubsequences: false)
            return .device(parts.count > 1 ? String(parts[1]) : "")
        }
    }

    /// Fixed text and placeholders, in order.
    static func parse(_ pattern: String) -> [Part] {
        var parts: [Part] = []
        var rest = Substring(pattern)
        while let open = rest.firstIndex(of: "<") {
            if open > rest.startIndex { parts.append(.text(String(rest[..<open]))) }
            let close = rest[open...].firstIndex(of: ">")!
            parts.append(.placeholder(String(rest[rest.index(after: open)..<close])))
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { parts.append(.text(String(rest))) }
        return parts
    }

    /// Walks the key once. A placeholder ends where the key ends, before the fixed text that ends the key, or at the first
    /// byte of the fixed text after it, which it can never hold (a device and a key name hold no ".", a layout id no "@":
    /// `everyPlaceholderStopsBeforeTheTextAfterIt`), so no other split could match. Each placeholder is checked against its
    /// limit (`StoredKeys.placeholderLimits`) before its own test.
    static func match(_ parts: [Part], _ key: [UInt8]) -> Bool {
        var position = 0
        for (index, part) in parts.enumerated() {
            switch part {
            case .text(let text):
                let fixed = Array(text.utf8)
                guard key.count - position >= fixed.count, key[position..<(position + fixed.count)].elementsEqual(fixed) else { return false }
                position += fixed.count
            case .placeholder(let name):
                guard let accepts = StoredKeys.placeholders[name], let limit = StoredKeys.placeholderLimits[name] else { return false }
                let end: Int
                if index + 1 == parts.count {
                    end = key.count
                } else if case .text(let next) = parts[index + 1], let first = next.utf8.first {
                    if index + 2 == parts.count {
                        let suffix = Array(next.utf8)
                        guard key.count - position >= suffix.count, key.suffix(suffix.count).elementsEqual(suffix) else { return false }
                        end = key.count - suffix.count
                    } else {
                        guard let stop = key[position...].firstIndex(of: first) else { return false }
                        end = stop
                    }
                } else {
                    return false                                                    // two placeholders in a row: not a form of the table
                }
                guard end > position, end - position <= limit, let value = String(bytes: key[position..<end], encoding: .utf8),
                      accepts(Substring(value)) else { return false }
                position = end
            }
        }
        return position == key.count
    }
}

/// A key the app writes to its defaults domain, or finds there, that is not a setting of the user's: never backed
/// up, never imported, never in an upgrade fixture.
public struct NotStoredKey: Sendable {
    /// The exact key, or a prefix ending in `*`.
    public let pattern: String
    /// Why it is left out.
    public let reason: String

    public func matches(_ key: String) -> Bool {
        pattern.hasSuffix("*") ? key.hasPrefix(pattern.dropLast()) : key == pattern
    }
}

public enum StoredKeys {
    /// What a placeholder in a pattern stands for.
    public static let placeholders: [String: @Sendable (Substring) -> Bool] = [
        // A device's `settingsKey`: the device recipe's pattern, and the reserved names of unknown 3Dconnexion devices
        // (`DeviceKind.unknown3Dconnexion`, `3dconnexion-c6ab`), which start with a digit.
        "device": { isDeviceKey($0) },
        // An app's bundle id: letters, digits, "-" and "_", in parts joined by dots; at most 155 characters (the layouts' bundle pattern).
        "bundle": { isDotted($0, maxLength: 155) },
        // A layout's id: "any", an app's bundle id or a recipe's layer id. Never starts with "_" (`_pinned`, `_screenKeys`).
        "layout": { !$0.hasPrefix("_") && isDotted($0, maxLength: 255) },
        // A context id (`LayoutContext.pattern`). The "@" before it can't be in a layout id, so a context layout's name is
        // never another key's.
        "context": { LayoutContext.isValid($0) },
        "part": { FocusPart(rawValue: String($0)) != nil },
        "cadButton": { CadMouseButton(rawValue: String($0)) != nil },
        "wirelessButton": { WirelessButton(rawValue: String($0)) != nil },
        "sideKey": { EnterpriseKeyID(rawValue: String($0))?.isAssignable == true },
        // A device that is not one of the app's own: the settings key of an added recipe.
        "addedDevice": { isAddedDeviceKey($0) },
        // A key id of an added device's recipe (`RecipeValidator.keyPattern`).
        "heldKey": { RecipeValidator.matches(String($0), RecipeValidator.keyPattern) },
        "pressedKey": { RecipeValidator.matches(String($0), RecipeValidator.keyPattern) },
        "first": { EnterpriseKeyID(rawValue: String($0)) != nil },
        "second": { EnterpriseKeyID(rawValue: String($0)) != nil },
    ]

    /// The longest text each placeholder stands for, in UTF-8 bytes (every placeholder takes ASCII only).
    public static let placeholderLimits: [String: Int] = [
        "device": 40, "bundle": 155, "layout": 255, "context": 40, "part": 16, "cadButton": 16, "wirelessButton": 16,
        "sideKey": 16, "first": 16, "second": 16,
        "addedDevice": 40, "heldKey": 32, "pressedKey": 32,
    ]

    /// The longest stored key of any form, in UTF-8 bytes: a longer key is no stored key, whatever it holds.
    public static let maxKeyLength = all.map(\.maxLength).max() ?? 0

    /// Every stored settings key. Released names never change; a new one is added here on purpose and in the
    /// test's written-out list.
    public static let all: [StoredKey] = [
        // General
        StoredKey("mode", .string, .general, "How the device is driven: official (3DxWare) or own (own screen mode)"),
        StoredKey("scrollInverted", .bool, .general, "Tilting forward scrolls up instead of down"),
        StoredKey("usageWindow", .string, .general, "Which Claude usage limit the usage tile shows: fiveHour or weekly"),
        StoredKey("ledAttention", .bool, .general, "The ring pulses when Claude needs attention"),
        StoredKey("showSessions", .bool, .general, "The built-in Claude screen shows the newest chats on six keys"),
        StoredKey("navBridge", .bool, .general, "Own mode serves SolidCraft's navigation bridge and holds the SpaceMouse"),
        StoredKey("bridgeSpeed", .double, .general, "The Enterprise cap's overall speed in SolidCraft, 0.25 to 4"),
        StoredKey("general.language", .string, .general,
                  "The language of Open Orbital's own text, a language tag such as nl or pt-BR; absent follows macOS"),
        StoredKey("recipes.off", .stringList, .general, "Ids of the recipes the user switched off"),
        StoredKey("recipes.removed", .dictionary, .general,
                  "Tombstones of removed recipes: id → { name, kind, module or prefix, date }, so keys can say which recipe they need"),
        StoredKey("layout.migrated", .integer, .general, "Set to 1 once the settings of 0.1.0 were turned into layouts"),
        StoredKey("settings.formatVersion", .integer, .general,
                  "The format the stored settings are in; absent means 1. An app that knows a lower one writes nothing"),
        StoredKey("backups.own", .dictionary, .general,
                  "The app's own automatic backups: file name → { sha256, reason, sequence, written, undo }. Never in a backup"),
        // Stage E, the MCP helper: added on purpose (2026-12-16).
        StoredKey("assistants.enabled", .bool, .general,
                  "AI assistants may reach the app through the MCP helper; absent is off. Never in a backup"),
        // Stage F, the motion stream: added on purpose (2026-12-16).
        StoredKey("navBridgePort", .bool, .general, "The navigation bridge also listens on port 8765, for older SolidCrafts; absent is on"),
        StoredKey("stream.approved", .dictionary, .general,
                  "Programs without a recipe that may receive the cap: code hash → { path, date }. Never in a backup"),
        StoredKey("stream.app.<bundle>.background", .bool, .general,
                  "The app receives the cap also while another app is in front; absent: its recipe's default. Never in a backup"),
        // Recipes
        StoredKey("recipes.approved", .dictionary, .recipes,
                  "Approvals of added recipes: id → { sha256, date, from }"),
        // Blocks
        StoredKey("blocks.built", .json, .blocks, "The blocks the user built ([BuiltBlock])"),
        // CadMouse Pro Wireless
        StoredKey("device.cadMouseProWireless.smoothScrolling", .bool, .device, "The wheel scrolls smoothly"),
        StoredKey("device.cadMouseProWireless.style", .string, .device, "The smooth scrolling's style"),
        StoredKey("device.cadMouseProWireless.smoothness", .double, .device, "Smoothness, 0 crisp to 1 soft"),
        StoredKey("device.cadMouseProWireless.speed", .double, .device, "Scrolling speed, 0.25 to 4"),
        StoredKey("device.cadMouseProWireless.glide", .bool, .device, "A fast roll keeps coasting"),
        StoredKey("device.cadMouseProWireless.momentumLength", .double, .device, "How long a roll coasts, 0 to 1"),
        StoredKey("device.cadMouseProWireless.acceleration", .double, .device, "Scrolling acceleration, 0 to 1"),
        StoredKey("device.cadMouseProWireless.reverse", .bool, .device, "The wheel scrolls the other way"),
        StoredKey("device.cadMouseProWireless.excludedApps", .stringList, .device,
                  "Bundle ids of the apps that keep the wheel's plain steps"),
        StoredKey("device.cadMouseProWireless.button.<cadButton>", .string, .device, "What a CadMouse button does (ButtonAction text)"),
        // SpaceMouse Enterprise
        StoredKey("device.spaceMouseEnterprise.key.<sideKey>", .string, .device,
                  "A side key's action in the 0.1.0 form (ButtonAction text), kept for older versions"),
        // SpaceMouse Wireless
        StoredKey("device.spaceMouseWireless.button.<wirelessButton>", .string, .device,
                  "What a SpaceMouse Wireless button does (WirelessButtonAction text)"),
        StoredKey("device.spaceMouseWireless.bridgeSpeed", .double, .device,
                  "The SpaceMouse Wireless cap's overall speed in SolidCraft, 0.25 to 4"),
        // Any device
        StoredKey("device.<device>.bridgeAxes", .json, .device, "Which cap axis drives which movement (BridgeAxes), for the device"),
        StoredKey("device.<device>.app.<bundle>.bridgeAxes", .json, .device, "Which cap axis drives which movement (BridgeAxes), for one app"),
        StoredKey("device.<device>.app.<bundle>.streamAxes", .json, .device,
                  "Which cap axis drives which axis of the motion stream (StreamAxes), for one app"),
        StoredKey("layout.<device>.<layout>", .json, .device, "A layout: a screen and side keys for an app or a layer (Layout)"),
        StoredKey("layout.<device>._pinned", .json, .device, "Blocks pinned over every layout of the device ([Block])"),
        StoredKey("layout.<device>._screenKeys", .json, .device, "Which screen V1–V3 show (ScreenKeys: key → layer id, \"\" for none)"),
        StoredKey("focus.<device>.app.<bundle>.behaviour", .string, .device, "How the device follows the app: request (magnetic is not stored)"),
        StoredKey("focus.<device>.app.<bundle>.snap", .bool, .device, "The device snaps to the app when it needs attention"),
        StoredKey("focus.<device>.part.<part>", .string, .device, "The bundle id a part of the device stays on"),
        StoredKey("focus.<device>.lock", .stringList, .device, "The parts the Lock key pins (absent: every part)"),
        StoredKey("special.<device>.pair.<first>.<second>", .string, .device,
                  "What holding the first key and pressing the second does (Action text; none = a default pair off)"),
        // Stage B, contexts: added on purpose.
        StoredKey("layout.<device>.<layout>@<context>", .json, .device,
                  "An app's layout for one of its modes: a screen and side keys over the app's own (Layout with context)"),
        // Stage D, added devices: added on purpose. No built-in device stores anything under these.
        StoredKey("device.<addedDevice>.bridgeSpeed", .double, .device, "An added device's cap: overall speed in SolidCraft, 0.25 to 4"),
        StoredKey("device.<addedDevice>.scrollInverted", .bool, .device,
                  "Tilting an added device's cap forward scrolls up instead of down; absent follows scrollInverted"),
        StoredKey("device.<addedDevice>.pair.<heldKey>.<pressedKey>", .string, .device,
                  "What holding one key of an added device and pressing another does (Action text; none = a pair of its recipe off)"),
        // An app's own bar (2026-12-20), added on purpose: an app's own cap and special actions on top of the device's
        // (Any Application). Absent: the app follows the device. The app's id ends the key (it holds dots).
        StoredKey("device.<device>.app.<bundle>.capSpeed", .double, .device,
                  "One app's overall speed of the cap, 0.25 to 4; absent follows the device's"),
        StoredKey("device.<device>.app.<bundle>.scrollInverted", .bool, .device,
                  "Tilting the cap forward scrolls up instead of down in one app; absent follows the device's"),
        StoredKey("special.<device>.pair.<first>.<second>.app.<bundle>", .string, .device,
                  "What a special action does in one app (Action text; none = Any Application's pair off there)"),
        StoredKey("device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>", .string, .device,
                  "What a pair of an added device does in one app (Action text; none = Any Application's pair off there)"),
    ]

    /// Keys in the app's defaults domain that are not settings of the user's, with the reason (section 6.3).
    public static let notStored: [NotStoredKey] = [
        NotStoredKey(pattern: "status.*", reason: "State of this Mac and its devices (connected devices, transports, battery, "
                     + "firmware, Accessibility, driver, bridge, last error, running mode), rewritten by the app every few seconds"),
        NotStoredKey(pattern: "ui.*", reason: "Window state of the settings screens (open device page, tabs, Configure, recent icons)"),
        NotStoredKey(pattern: "setupShown", reason: "Per Mac: the setup guide should open by itself on a new Mac"),
        NotStoredKey(pattern: "debugKeys", reason: "The key log (Settings › General › Troubleshooting): a switch for one Mac's troubleshooting, never restored"),
        NotStoredKey(pattern: "NS*", reason: "AppKit's own state: window frames, the menu-bar icon's position, the last folder of a file panel"),
    ]

    /// What a key in the app's defaults domain is.
    public enum Kind: Sendable {
        case setting(StoredKey, BackupGroup)
        case notStored(NotStoredKey)
        /// Neither: a newer version's key, or someone else's. Never backed up.
        case unknown
    }

    /// What checking a key and its value found.
    public enum Check: Sendable {
        case ok(StoredKey, BackupGroup)
        /// A stored setting whose value has another type: reported, never accepted.
        case wrongType(StoredKey, found: String)
        case notStored(NotStoredKey)
        case unknown
    }

    /// Stored settings that are never exported and never imported, whatever their group: what the app recorded about its
    /// own files on this Mac (step B11), and what lets a program in (AI assistants, stage E; the motion stream, stage F): only
    /// the user, on this Mac. Patterns of `all`.
    public static let neverInBackup: Set<String> = ["backups.own", "assistants.enabled", "stream.approved", "stream.app.<bundle>.background"]

    /// True for a key that never goes in or out of a backup.
    public static func isNeverInBackup(_ key: String) -> Bool { setting(for: key).map { neverInBackup.contains($0.pattern) } ?? false }

    /// The stored setting a key is, if any.
    public static func setting(for key: String) -> StoredKey? { all.first { $0.matches(key) } }

    public static func kind(of key: String) -> Kind {
        if let entry = setting(for: key) { return .setting(entry, entry.group(of: key)) }
        if let entry = notStored.first(where: { $0.matches(key) }) { return .notStored(entry) }
        return .unknown
    }

    /// Checks a key and its value against the table.
    public static func check(_ key: String, _ value: Any) -> Check {
        switch kind(of: key) {
        case .setting(let entry, let group):
            return entry.type.accepts(value) ? .ok(entry, group) : .wrongType(entry, found: typeName(value))
        case .notStored(let entry): return .notStored(entry)
        case .unknown: return .unknown
        }
    }

    /// A short name of a value's type, for a report.
    static func typeName(_ value: Any) -> String {
        if let type = StoredValueType.allCases.first(where: { $0.accepts(value) }) { return type.rawValue }
        if value is Data { return "data (not JSON)" }
        if value is NSArray { return "list" }
        return String(describing: type(of: value))
    }

    static func isAddedDeviceKey(_ text: Substring) -> Bool {
        isDeviceKey(text) && !text.hasPrefix("3dconnexion-") && !RecipeValidator.builtInSettingsKeys.contains(String(text)) && text != "other"
    }

    static func isDeviceKey(_ text: Substring) -> Bool {
        if text.hasPrefix("3dconnexion-") {
            let hex = text.dropFirst("3dconnexion-".count)
            return hex.count == 4 && hex.allSatisfy { $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) }
        }
        guard let first = text.first, (1...40).contains(text.count), first.isASCII, first.isLowercase else { return false }
        return text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    static func isDotted(_ text: Substring, maxLength: Int) -> Bool {
        guard (1...maxLength).contains(text.count) else { return false }
        return text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }
}
