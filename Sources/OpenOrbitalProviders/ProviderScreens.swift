import OpenOrbitalCore

// The default screens the core providers supply (docs/history/PLAN-open-platform.md, stage A3). A recipe names its screen's
// layer id and key; the blocks of a provider's default screen are code here, because the recipe format has no field for
// a screen yet. Pure data, so the settings (also in the System Settings pane, which can't link the Kit) and own mode
// show the same screen. A recipe with a screen but no provider starts with an empty layer.

public enum ProviderScreens {
    /// The default screen of a recipe's layer, from its provider; nil for a recipe without a provider screen.
    public static func screen(for recipe: ModuleInfo, device: String = DeviceKind.spaceMouseEnterprise.settingsKey,
                              showSessions: Bool) -> Layout? {
        guard let layer = recipe.layerID else { return nil }
        switch recipe.provider {
        case "claude": return claude(layer: layer, name: recipe.name, showSessions: showSessions, device: device)
        case "music": return music(layer: layer, name: recipe.name, device: device)
        default: return nil
        }
    }

    /// Every loaded recipe's default screen by layer id (what `DeviceLayouts` shows before the user changes a screen).
    public static func all(device: String = DeviceKind.spaceMouseEnterprise.settingsKey, showSessions: Bool) -> [String: Layout] {
        var out: [String: Layout] = [:]
        for module in ModuleCatalog.all {
            if let layer = module.layerID, let screen = screen(for: module, device: device, showSessions: showSessions) { out[layer] = screen }
        }
        return out
    }

    /// The Claude provider's screen. With chats on, keys 1–3 and 7–9 are the chats and the usage moves next to the status
    /// on keys 10–11; with chats off, those keys are Claude commands and a wide usage gauge.
    public static func claude(layer: String = "claude", name: String = "Claude", showSessions: Bool,
                              device: String = DeviceKind.spaceMouseEnterprise.settingsKey) -> Layout {
        let shared: [Block] = [.action(.command("claude.newchat"), key: 4), .action(.command("claude.accept"), key: 5),
                               Block(kind: "claude.voice", keys: [6]), .action(.command("claude.send"), key: 12)]
        let blocks: [Block] = showSessions
            ? [Block(kind: "claude.chats", keys: [1, 2, 3, 7, 8, 9]), Block(kind: "claude.usageAndStatus", keys: [10, 11])] + shared
            : [.action(.command("claude.sidebar"), key: 1), .action(.command("claude.search"), key: 2),
               .action(.command("claude.stop"), key: 3), Block(kind: "claude.usage", keys: [7, 8, 9]),
               Block(kind: "claude.status", keys: [10, 11])] + shared
        return Layout(id: layer, name: name, device: device, isLayer: true, blocks: blocks)
    }

    /// The Music provider's screen: now playing on keys 1–3 and 7–9, the transport and volume keys on the right.
    public static let musicCommands: [(key: Int, id: String)] = [(4, "music.previous"), (5, "music.playpause"), (6, "music.next"),
                                                                 (10, "music.volumedown"), (11, "music.volumeup"), (12, "music.open")]

    public static func music(layer: String = "music", name: String = "Music", device: String = DeviceKind.spaceMouseEnterprise.settingsKey) -> Layout {
        Layout(id: layer, name: name, device: device, isLayer: true,
               blocks: [Block(kind: "music.nowPlaying", keys: [1, 2, 3, 7, 8, 9])] + musicCommands.map { .action(.command($0.id), key: $0.key) })
    }
}
