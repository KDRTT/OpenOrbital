import Foundation

/// Layouts in the settings: one JSON value per layout under `layout.<device>.<id>`, the pinned blocks under
/// `layout.<device>._pinned`, which screen V1–V3 show under `layout.<device>._screenKeys` (`ScreenKeys`), and `layout.migrated` once the settings of 0.1.0 were turned into layouts.
/// These names are stored on users' Macs: never change one (`storedSettingsKeysNeverChange`).
public enum LayoutStore {
    public static let prefix = "layout."
    public static let migratedKey = "layout.migrated"
    /// The id of a device's Any Application layout.
    public static let anyID = "any"
    /// Not a layout id: a layout's id never starts with "_".
    static let pinnedID = "_pinned"

    static func key(device: String, id: String) -> String { prefix + device + "." + id }

    /// A device's stored layouts (a value that doesn't decode is skipped, so one broken layout costs only itself). Context
    /// layouts (`<app layout id>@<context>`) are not among them: see `contextLayouts`. A `context` field in one of these
    /// is ignored, as it always was.
    public static func layouts(in defaults: UserDefaults, device: String) -> [Layout] {
        stored(in: defaults, device: device).map { var layout = $0; layout.context = nil; return layout }
    }

    /// A device's context layouts: stored under `layout.<device>.<app layout id>@<context>`, without an `id` field (the
    /// stored name gives it), each an app's layout with its `context`. A value under such a name that isn't one is an
    /// orphan: skipped, reported once in the log (`orphanContextNames`), and never deleted.
    public static func contextLayouts(in defaults: UserDefaults, device: String) -> [Layout] {
        let read = readContexts(in: defaults, device: device)
        for name in read.orphans { reportOrphan(name) }
        return read.layouts
    }

    /// The stored names under which a context layout should be but isn't readable as one.
    public static func orphanContextNames(in defaults: UserDefaults, device: String) -> [String] {
        readContexts(in: defaults, device: device).orphans
    }

    private static func readContexts(in defaults: UserDefaults, device: String) -> (layouts: [Layout], orphans: [String]) {
        let start = prefix + device + "."
        var layouts: [Layout] = [], orphans: [String] = []
        let entries = defaults.dictionaryRepresentation()
            .filter { $0.key.hasPrefix(start) && LayoutContext.isContextLayoutID($0.key.dropFirst(start.count)) }
            .sorted { $0.key < $1.key }
        for (name, value) in entries {
            let id = String(name.dropFirst(start.count))
            let decoder = JSONDecoder()
            decoder.userInfo[Layout.storedIDKey] = id
            // An `id` in the value (none is written) must be the stored name's.
            if let layout = (value as? Data).flatMap({ try? decoder.decode(Layout.self, from: $0) }), layout.id == id,
               layout.device == device, LayoutContext.isContextLayout(layout) {
                layouts.append(layout)
            } else {
                orphans.append(name)
            }
        }
        return (layouts, orphans)
    }

    /// Where an orphan is reported (the log; a test can catch it). Each stored name once per run.
    nonisolated(unsafe) public static var report: (String) -> Void = { NSLog("[OpenOrbital] %@", $0) }
    private static let reportedLock = NSLock()
    nonisolated(unsafe) private static var reported = Set<String>()

    static func reportOrphan(_ name: String) {
        reportedLock.lock()
        let first = reported.insert(name).inserted
        reportedLock.unlock()
        if first { report("\(name) is not a context layout this version can read; it is left as it is") }
    }

    private static func stored(in defaults: UserDefaults, device: String) -> [Layout] {
        let start = prefix + device + "."
        return defaults.dictionaryRepresentation()
            .filter { $0.key.hasPrefix(start) && !$0.key.dropFirst(start.count).hasPrefix("_") }      // `_pinned`, `_screenKeys`
            .filter { !LayoutContext.isContextLayoutID($0.key.dropFirst(start.count)) }
            .sorted { $0.key < $1.key }
            .compactMap { ($0.value as? Data).flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } }
            .filter { $0.device == device }
    }

    public static func save(_ layout: Layout, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: key(device: layout.device, id: layout.id)) }
    }

    public static func remove(id: String, device: String, from defaults: UserDefaults) {
        defaults.removeObject(forKey: key(device: device, id: id))
    }

    /// Blocks that stay over every layout of the device.
    public static func pinned(in defaults: UserDefaults, device: String) -> [Block] {
        defaults.data(forKey: key(device: device, id: pinnedID)).flatMap { try? JSONDecoder().decode([Block].self, from: $0) } ?? []
    }

    public static func savePinned(_ blocks: [Block], device: String, to defaults: UserDefaults) {
        if blocks.isEmpty { defaults.removeObject(forKey: key(device: device, id: pinnedID)); return }
        if let data = try? JSONEncoder().encode(blocks) { defaults.set(data, forKey: key(device: device, id: pinnedID)) }
    }

    // MARK: The SpaceMouse Enterprise's side keys (Settings › Keys edits them as `EnterpriseKeyActions` until stage 4)

    static let enterprise = DeviceKind.spaceMouseEnterprise.settingsKey

    /// A side-key setting as a layout action.
    static func action(_ button: ButtonAction) -> Action {
        switch button {
        case .passThrough: .builtIn
        case .nothing: .nothing
        case .shortcut(let shortcut): .keystroke(shortcut.description, .frontApp)
        }
    }

    /// Writes the side keys into the Enterprise's Any Application layout (made when there is something to keep).
    public static func setEnterpriseKeys(_ actions: EnterpriseKeyActions, in defaults: UserDefaults) {
        var any = layouts(in: defaults, device: enterprise).first { $0.id == anyID }
        let keys = Dictionary(uniqueKeysWithValues: EnterpriseKeyID.allCases.filter(\.isAssignable)
            .map { ($0.rawValue, action(actions.action(for: $0))) })
        if any == nil {
            guard keys.values.contains(where: { $0 != .builtIn }) else { return }
            any = Layout(id: anyID, name: "Any Application", device: enterprise)
        }
        for (name, value) in keys { any!.keys[name] = value == .builtIn ? nil : value }
        save(any!, to: defaults)
    }

    /// Once: the settings of 0.1.0 become layouts. The side keys go into the Enterprise's Any Application layout. The old
    /// keys stay and are still written, so an older version keeps working. The Claude screen's chats on or off still
    /// come from `showSessions`: the built-in Claude screen reads it while no Claude layout is stored. True when it ran.
    @discardableResult
    public static func migrateIfNeeded(_ defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: migratedKey) == nil else { return false }
        setEnterpriseKeys(EnterpriseKeyActions.load(from: defaults), in: defaults)
        defaults.set(1, forKey: migratedKey)
        return true
    }
}
