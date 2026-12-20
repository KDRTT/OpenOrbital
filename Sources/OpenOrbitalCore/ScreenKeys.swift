import Foundation

// Which screen V1, V2 and V3 show over every app (docs/history/PLAN-open-platform.md, stage A3). Stored per device under
// `layout.<device>._screenKeys` as JSON {"V1": "claude", "V3": ""}: a key that is missing shows the default from the
// recipes' `screen.key`, an empty text means the user chose nothing. The name is stored on users' Macs: never change it.

public struct ScreenKeys: Equatable, Sendable {
    /// The keys, as the settings and the stored JSON name them.
    public static let names = ["V1", "V2", "V3"]
    static let storedID = "_screenKeys"

    /// What the user chose: a layer id, or "" for nothing. A key that is not here follows the recipes.
    public var chosen: [String: String]

    public init(chosen: [String: String] = [:]) { self.chosen = chosen.filter { Self.names.contains($0.key) } }

    /// The defaults: each loaded recipe's screen on the key it names; when two name the same key, the first one loaded
    /// gets it and the other starts unassigned.
    public static func defaults(_ modules: [ModuleInfo] = ModuleCatalog.all) -> [String: String] {
        var out: [String: String] = [:]
        for module in modules {
            guard let key = module.layerKey, let layer = module.layerID, names.contains(key), out[key] == nil else { continue }
            out[key] = layer
        }
        return out
    }

    /// The layer a key shows; nil when it shows nothing.
    public func layer(for key: String, modules: [ModuleInfo] = ModuleCatalog.all) -> String? {
        if let chosen = chosen[key] { return chosen.isEmpty ? nil : chosen }
        return Self.defaults(modules)[key]
    }

    /// The key that shows a layer, if any (the first of V1, V2, V3).
    public func key(showing layer: String, modules: [ModuleInfo] = ModuleCatalog.all) -> String? {
        Self.names.first { self.layer(for: $0, modules: modules) == layer }
    }

    /// Sets what a key shows: a layer id, "" for nothing, nil for the recipes' default again.
    public mutating func set(_ key: String, to layer: String?) {
        guard Self.names.contains(key) else { return }
        chosen[key] = layer
    }

    public static func load(from defaults: UserDefaults, device: String) -> ScreenKeys {
        let data = defaults.data(forKey: LayoutStore.key(device: device, id: storedID))
        return ScreenKeys(chosen: data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:])
    }

    public func save(to defaults: UserDefaults, device: String) {
        let key = LayoutStore.key(device: device, id: Self.storedID)
        if chosen.isEmpty { defaults.removeObject(forKey: key); return }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(chosen) { defaults.set(data, forKey: key) }
    }
}
