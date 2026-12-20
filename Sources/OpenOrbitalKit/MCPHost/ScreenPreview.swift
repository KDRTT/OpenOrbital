import AppKit
import OpenOrbitalBridge
import OpenOrbitalDrawing

/// Draws a screen for `preview_screen` (docs/history/DESIGN-mcp.md 3.12) with the device's own drawing code, from a state made
/// here: the layout or block that was sent, and fixed sample data. It is given no controller, no chats, no player and no
/// usage, so a picture cannot show them, and the device's real screen is never touched.
enum ScreenPreview {
    /// The largest picture sent (design 3.12).
    static let maxBytes = 300 * 1024

    /// The made-up data every live block shows.
    static func sample() -> ScreenState {
        var state = ScreenState()
        state.claudeInFront = true
        state.showSessions = true
        state.sessions = (1...6).map { (number: Int) -> SessionTile in
            let title = tr("preview.sample.chat", "Sample chat {number}", ["number": String(number)])
            return SessionTile(title: title, working: number == 2, needsYou: number == 3, current: number == 1)
        }
        state.usagePercent = 42
        state.media.availability = .playing
        state.media.title = tr("preview.sample.song", "Sample song")
        state.media.artist = tr("preview.sample.artist", "Sample artist")
        state.media.album = tr("preview.sample.album", "Sample album")
        state.media.duration = 240
        state.media.position = 80
        state.media.volume = 50
        return state
    }

    /// The sample state with a layout on it and the looks of the recipes in `registry`.
    @MainActor
    static func state(_ layout: Layout, pressed: Set<Int>, registry: RecipeRegistry) -> ScreenState {
        var state = sample()
        state.layout = layout
        state.frontApp = layout.app
        state.pressed = pressed
        state.unavailable = registry.unavailableModules
        let recipes = RecipeModule.snapshot(of: registry, modules: [])
        // Claude's and Music's own commands are drawn by the renderer itself, as on the device.
        let ownLook: Set<String> = [BuiltInProvider.claude.rawValue, BuiltInProvider.music.rawValue]
        var drawnByProvider = Set<String>()
        for app in registry.apps where ownLook.contains(app.provider ?? "") {
            for command in app.commands { if case .provider = command.run { drawnByProvider.insert(command.id) } }
        }
        state.recipeKeys = recipes.keys.filter { !drawnByProvider.contains($0.key) }
        state.recipeBlocks = recipes.blocks.mapValues(\.keys)
        state.liveBlocks = recipes.live                     // their app's values are never in a preview
        return state
    }

    /// The picture as PNG; at scale 1 when it would be too large at 2. Nil when it is too large at any.
    static func png(_ state: ScreenState, scale: Int) -> (data: Data, scale: Int)? {
        for size in scale == 2 ? [2, 1] : [1] {
            if let data = ScreenRenderer.image(state, scale: size)?.representation(using: .png, properties: [:]), data.count <= maxBytes { return (data, size) }
        }
        return nil
    }

    /// The display keys a block of this size covers when it starts at a key: neighbours in one row, or a whole group.
    static func keys(size: Int, at first: Int) -> [Int]? {
        let keys = size == 6 ? ([1, 2, 3, 7, 8, 9].contains(first) ? [1, 2, 3, 7, 8, 9] : [4, 5, 6, 10, 11, 12]) : Array(first..<(first + size))
        guard keys.allSatisfy({ (1...12).contains($0) }), keys.contains(first), Block(kind: "x", keys: keys).hasValidShape else { return nil }
        return keys
    }
}

extension HostServices {
    func renderPreview(_ args: JSONObject) async -> Answer {
        let key = args["device"]?.stringValue ?? Self.layoutDevice
        if case .failure(let error) = screenDevice(key) { return .failure(error) }
        guard let scale = args["scale"] == nil ? 2 : args["scale"]?.intValue, [1, 2].contains(scale) else { return Self.bad("scale") }
        let numbers = args["pressed"]?.arrayValue ?? []
        let pressed = numbers.compactMap(\.intValue)
        guard pressed.count == numbers.count, pressed.count <= 64 else { return Self.bad("pressed") }

        var registry = self.registry, problems: [JSONValue] = []
        let layout: Layout
        switch (args["layout"], args["recipe"]) {
        case (let file?, nil):
            let checked: ValidatedLayout
            switch RecipeRegistry.$override.withValue(registry, operation: { readLayout(file, device: key) }) {
            case .failure(let error): return .failure(error)
            case .success(.one(let one)):
                guard args["screen"] == nil || args["screen"]?.intValue == 0 else { return Self.bad("screen") }
                checked = one
            case .success(.set(let set)):
                // Version 2: one of its screens, by its place in the file.
                guard let index = args["screen"] == nil ? 0 : args["screen"]?.intValue, set.screens.indices.contains(index) else { return Self.bad("screen") }
                checked = set.screens[index]
            }
            let shown = links.pictured(checked.file)
            layout = Layout(id: "preview", name: "", device: key, app: shown.app, blocks: shown.blocks, keys: shown.keys)
            problems = checked.unavailable.prefix(64).map { Self.unavailable($0) }
        case (nil, let recipe?):
            let checked: ValidatedRecipe
            switch readRecipe(recipe) {
            case .failure(let error): return .failure(error)
            case .success(let (found, _)): checked = found
            }
            guard let kind = args["block"]?["kind"]?.stringValue, let app = checked.app, let block = app.blocks.first(where: { $0.kind == kind }) else {
                return .failure(BridgeError("unknownBlock"))
            }
            guard let size = args["block"]?["size"]?.intValue, block.sizes.contains(size),
                  let keys = ScreenPreview.keys(size: size, at: args["block"]?["at"]?.intValue ?? 1) else { return Self.bad("block") }
            // The recipe drawn as if it were added: beside the loaded ones it does not clash with, and their icon sets.
            let trial = RecipeRegistry()
            try? trial.add(checked)
            for other in registry.recipes where other.id != checked.id { try? trial.add(other) }
            registry = trial
            layout = Layout(id: "preview", name: "", device: key, app: app.app, blocks: [Block(kind: kind, keys: keys)])
            if block.keys == nil { problems.append(["where": Self.name("block"), "reason": "drawnByProvider", "name": Self.name(kind)]) }
            problems += app.commands.compactMap { command in
                command.icon.flatMap { icon in
                    IconLibrary(sets: registry.iconSets).icon(named: icon) == nil ? ["where": Self.name(command.id), "reason": "unknownIcon", "name": Self.name(icon)] : nil
                }
            }
        default: return Self.bad("layout")
        }
        let used = registry
        problems += layout.blocks.enumerated().compactMap { index, block in
            guard case .line(let icon)? = block.built?.icon, IconLibrary(sets: used.iconSets).icon(named: icon) == nil else { return nil }
            return ["where": Self.name("blocks[\(index)]"), "reason": "unknownIcon", "name": Self.name(icon)]
        }
        let list = problems
        // On the main thread, as the device's screen is drawn: a few milliseconds, at most once a second.
        return await MainActor.run {
            RecipeRegistry.$override.withValue(used) {
                let state = ScreenPreview.state(layout, pressed: Set(pressed), registry: used)
                guard let picture = ScreenPreview.png(state, scale: scale) else { return .failure(BridgeError("tooBig")) }
                return .success(["device": .string(key), "width": .int(ScreenLayout.width * picture.scale), "height": .int(ScreenLayout.height * picture.scale),
                                 "scale": .int(picture.scale), "problems": .array(list), "sampleData": true, "png": .string(picture.data.base64EncodedString())])
            }
        }
    }
}
