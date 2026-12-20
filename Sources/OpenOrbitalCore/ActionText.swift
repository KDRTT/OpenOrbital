import CoreGraphics
import Foundation

// What the settings call keys, actions and special actions (stage 4). Pure text; app names come from the caller (the
// settings look them up with AppKit).

public extension EnterpriseKeyID {
    /// The SpaceMouse Enterprise's recipe (switched on or off; nil when it is not loaded).
    internal static var recipe: DeviceRecipe? { DeviceKind.spaceMouseEnterprise.recipe }

    /// The key's name as printed on it, for the settings ("Esc", "Fit", "Key 11"), from the device recipe; the raw id when
    /// the recipe is missing.
    var label: String { Self.recipe?.shownLabel(ofKey: rawValue) ?? rawValue }

    /// What the key does when nothing is assigned: the recipe's `does` for a key the user can assign, else the core's
    /// sentence (the screen keys, V1–V3 and Lock).
    var does: String { Self.recipe?.shownDoes(ofKey: rawValue) ?? builtIn }

    /// Keys that do nothing by themselves: a pair starting with one slows no key.
    var doesNothingAlone: Bool { [.shift, .ctrl, .alt, .menu].contains(self) }

    /// The keys in the order the recipe lists them (`allCases` when it is missing).
    static var recipeOrder: [EnterpriseKeyID] {
        let ordered = recipe?.keys.compactMap { EnterpriseKeyID(rawValue: $0.id) } ?? []
        return ordered.isEmpty ? allCases : ordered + allCases.filter { !ordered.contains($0) }
    }

    /// The side keys in the order the settings list them.
    static var sideKeys: [EnterpriseKeyID] { recipeOrder.filter { !$0.isDisplayKey } }
}

public extension CadMouseButton {
    /// The button's name for the settings, from the CadMouse's recipe; the raw id when the recipe is missing.
    var label: String { DeviceKind.cadMouseProWireless.recipe?.shownLabel(ofKey: rawValue) ?? rawValue }
}

public extension WirelessButton {
    /// The button's name for the settings, from the SpaceMouse Wireless's recipe; the raw id when the recipe is missing.
    var label: String { DeviceKind.spaceMouseWireless.recipe?.shownLabel(ofKey: rawValue) ?? rawValue }
}

public extension MediaKey {
    var label: String {
        switch self {
        case .playPause: tr("action.media.playPause", "Play / Pause")
        case .next: tr("action.media.next", "Next track")
        case .previous: tr("action.media.previous", "Previous track")
        case .volumeUp: tr("action.media.volumeUp", "Volume up")
        case .volumeDown: tr("action.media.volumeDown", "Volume down")
        case .mute: tr("action.media.mute", "Mute")
        }
    }
}

public extension KeyShortcut {
    /// The stored text for a key pressed with modifiers (a recorded keystroke): "cmd+shift+k". Nil for a key this
    /// version can't send.
    static func text(keyCode: CGKeyCode, modifiers: Modifiers) -> String? {
        let names = keyCodes.filter { $0.value == keyCode && !["enter", "esc", "+"].contains($0.key) }.map(\.key)
        guard let name = names.min() else { return nil }
        var parts: [String] = []
        if modifiers.contains(.command) { parts.append("cmd") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.option) { parts.append("opt") }
        if modifiers.contains(.control) { parts.append("ctrl") }
        return (parts + [name]).joined(separator: "+")
    }

    /// "cmd+shift+k" as the Mac writes it: "⇧⌘K".
    static func symbols(_ text: String) -> String {
        guard let shortcut = KeyShortcut(text) else { return text }
        var out = ""
        if shortcut.modifiers.contains(.control) { out += "⌃" }
        if shortcut.modifiers.contains(.option) { out += "⌥" }
        if shortcut.modifiers.contains(.shift) { out += "⇧" }
        if shortcut.modifiers.contains(.command) { out += "⌘" }
        let key = text.hasSuffix("++") ? "+" : String(text.lowercased().split(separator: "+").last ?? "")
        let names = ["return": "↩", "enter": "↩", "escape": "⎋", "esc": "⎋", "tab": "⇥", "space": tr("action.key.space", "Space"), "delete": "⌫",
                     "left": "←", "right": "→", "up": "↑", "down": "↓"]
        return out + (names[key] ?? key.uppercased())
    }
}

public enum ActionText {
    /// What an action is called in the settings: "Claude › New chat", "Keystroke ⌘B", "Media key: Mute".
    /// `builtIn` is what the key's own job is called there ("Default").
    public static func describe(_ action: Action, builtIn: String = tr("action.describe.default", "Default"), appName: (String) -> String = DeviceLayouts.fallbackName) -> String {
        switch action {
        case .builtIn: return builtIn
        case .nothing: return tr("action.describe.nothing", "Nothing")
        case .command(let id):
            if let (module, command) = ModuleCatalog.command(id) { return tr("action.describe.command", "{app} › {command}", ["app": module.shownName, "command": module.shownLabel(command)]) }
            if let off = ModuleCatalog.switchedOffCommand(id) {
                return tr("action.describe.commandNeedsRecipe", "{app} › {command} (needs the {app} recipe)", ["app": off.recipe, "command": off.label])
            }
            return id
        case .keystroke(let keys, let target):
            let symbols = KeyShortcut.symbols(keys)
            if case .app(let app) = target {
                return tr("action.describe.keystrokeToApp", "Keystroke {keys} to {app}", ["keys": symbols, "app": appName(app)])
            }
            return tr("action.describe.keystroke", "Keystroke {keys}", ["keys": symbols])
        case .media(let key): return tr("action.describe.media", "Media key: {key}", ["key": key.label])
        case .open(let thing): return tr("action.describe.open", "Open {thing}", ["thing": thing.contains(":") ? thing : appName(thing)])
        case .showLayer(let id):
            if let module = ModuleCatalog.module(withLayer: id), let key = module.layerKey { return tr("action.describe.showModuleScreen", "Show the {module} screen ({key})", ["module": module.shownName, "key": key]) }
            return tr("action.describe.showScreen", "Show screen {id}", ["id": id])
        case .system(let action): return action.label
        }
    }

    /// The short text a key shows when it has no label of its own (the settings' screen drawing).
    public static func short(_ action: Action, appName: (String) -> String = DeviceLayouts.fallbackName) -> String {
        switch action {
        case .command(let id): return ModuleCatalog.command(id).map { $0.module.shownLabel($0.command) } ?? ModuleCatalog.switchedOffCommand(id)?.label ?? id
        case .keystroke(let keys, _): return KeyShortcut.symbols(keys)
        case .media(let key): return key.label
        case .open(let thing): return thing.contains(":") ? tr("action.short.link", "Link") : appName(thing)
        case .showLayer(let id): return ModuleCatalog.module(withLayer: id)?.shownName ?? id
        case .system(let action): return action.label
        case .builtIn, .nothing: return ""
        }
    }

    /// The app an action belongs to (its module's app; a keystroke's named target), nil for any app.
    public static func app(of action: Action) -> String? {
        switch action {
        case .command(let id): ModuleCatalog.command(id)?.module.app
        case .keystroke(_, .app(let app)): app
        default: nil
        }
    }
}
