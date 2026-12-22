import Foundation

/// The screens Open Orbital brings for an app and its modes (`Resources/Screens/`, screen files of format version 2). They
/// are an offer, never a default: nothing is stored until the user approves them on the review sheet, and only for the
/// app or a mode that has no screen and no keys of its own yet.
public enum ReadyScreens {
    public static let folderName = "Screens"

    /// Every set in the build, checked like a file from outside. A file that does not pass is left out (a test checks ours).
    static func all(in folder: URL? = RecipeFiles.folder(named: folderName),
                    device: String = DeviceKind.spaceMouseEnterprise.settingsKey) -> [ScreenSetFile] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == LayoutFile.fileExtension }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap {
            guard let data = try? Data(contentsOf: $0), case .set(let set)? = try? LayoutValidator.readFile(data, device: device) else { return nil }
            return set.file
        }
    }

    private static let built = all()

    /// The set's screens the user can still add: the app's own while it has nothing stored, and those of modes that have
    /// neither a screen nor keys. Nil when nothing is left (or there is no set for the app).
    public static func missing(forApp app: String, in layouts: DeviceLayouts, sets: [ScreenSetFile]? = nil) -> ScreenSetFile? {
        guard var set = (sets ?? built).first(where: { $0.app == app && $0.device == layouts.device }) else { return nil }
        set.screens = set.screens.filter { screen in
            let stored: Layout? = if let mode = screen.context { layouts.contextLayouts(forApp: app).first { $0.context == mode } }
                else { layouts.layouts.first { $0.app == app && !$0.isLayer } }
            return stored.map { $0.blocks.isEmpty && $0.keys.isEmpty } ?? true
        }
        return set.screens.isEmpty ? nil : set
    }

    /// The shortcuts SolidCraft imports so that the keys of its screens work (`docs/solidcraft-shortcuts.json`; the app
    /// carries a copy next to the screens). Nil for another app, or when the build has none (the System Settings pane).
    public static func shortcutsFile(forApp app: String) -> URL? {
        guard app == "io.tangencylabs.solidcraft" else { return nil }
        let name = "solidcraft-shortcuts.json"
        let places = [RecipeFiles.folder(named: folderName)?.appendingPathComponent(name), SourceTree.root?.appendingPathComponent("docs").appendingPathComponent(name)]
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
