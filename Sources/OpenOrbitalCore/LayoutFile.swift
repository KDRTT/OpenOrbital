import Foundation

// A screen saved to a file and opened again (docs/history/PLAN-app-layouts.md, stage 4b task 6): the display keys' blocks, the
// side keys, and the built blocks they use, so the file is complete on another Mac. Plain JSON, `.openorbital-layout`.
// The field names are in users' files: never rename one.

public struct LayoutFile: Codable, Equatable, Sendable {
    public static let formatName = "openorbital.layout"
    /// The version a file of one screen is written in.
    public static let currentVersion = 1
    /// The newest version this app reads: 2 holds several screens of one app (`ScreenSetFile`).
    public static let newestVersion = ScreenSetFile.version
    public static let fileExtension = "openorbital-layout"

    public var format: String
    public var version: Int
    /// What it was made for, as the settings named it ("Xcode", "Any Application").
    public var name: String
    /// The app it was made for; nil for Any Application.
    public var app: String?
    /// The app's mode it was made for (`LayoutContext`); nil for the app's own screen. Only with `app`. Written only when
    /// present, so a file without one is as before.
    public var context: String?
    /// The device's `DeviceKind.settingsKey`.
    public var device: String
    /// The display keys' blocks (pinned blocks are the Mac's own and stay out).
    public var blocks: [Block]
    /// Side keys by their stored name.
    public var keys: [String: Action]
    /// The built blocks the screen uses (each block on the screen also carries its own copy).
    public var builtBlocks: [BuiltBlock]

    public init(name: String, app: String?, context: String? = nil, device: String, blocks: [Block], keys: [String: Action],
                builtBlocks: [BuiltBlock]) {
        format = Self.formatName; version = Self.currentVersion
        self.name = name; self.app = app; self.context = app == nil ? nil : context; self.device = device; self.blocks = blocks
        self.keys = keys.filter { $0.value != .builtIn }; self.builtBlocks = builtBlocks
    }

    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case notALayout
        case newerVersion(Int)
        /// The file's device (cut and cleaned).
        case otherDevice(String)
        /// The layout validator refused a value (docs/history/DESIGN-stage-B.md 11.2), with the recipe validator's code and path.
        case refused(RecipeError)

        /// Stable, as `RecipeError.code`: callers key on it.
        public var code: String {
            switch self {
            case .notALayout: "not-a-layout"
            case .newerVersion: "newer-version"
            case .otherDevice: "other-device"
            case .refused(let error): error.code
            }
        }

        /// The field it is about; nil for the whole file.
        public var path: String? {
            switch self {
            case .notALayout: nil
            case .newerVersion: "version"
            case .otherDevice: "device"
            case .refused(let error): error.path
            }
        }

        public var description: String {
            switch self {
            case .notALayout: tr("error.layout.file.notALayout", "This file is not an Open Orbital layout.")
            case .newerVersion(let version):
                tr("error.layout.file.newerVersion", "This layout was saved by a newer Open Orbital (format {version}). Update Open Orbital to open it.",
                   ["version": String(version)])
            case .otherDevice(let device):
                tr("error.layout.file.otherDevice", "This layout is for another device ({device}).", ["device": RecipeText.quote(device)])
            case .refused(let error): error.description(for: .layout)
            }
        }
    }

    /// Pretty JSON with sorted keys (readable, and stable for a version control system).
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Reads a file from outside through the layout validator (`.incoming`): refuses what is not a layout, is from a newer
    /// format, is for another device, or breaks a rule of docs/history/DESIGN-stage-B.md 11.2. `LayoutValidator.read` also gives
    /// the sensitive points and the actions that are unavailable here.
    public static func read(_ data: Data, device: String) throws -> LayoutFile {
        try LayoutValidator.read(data, device: device).file
    }

    enum CodingKeys: String, CodingKey { case format, version, name, app, context, device, blocks, keys, builtBlocks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        app = try c.decodeIfPresent(String.self, forKey: .app)
        context = try? c.decodeIfPresent(String.self, forKey: .context)
        device = try c.decode(String.self, forKey: .device)
        blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) ?? []
        keys = (try c.decodeIfPresent([String: Action].self, forKey: .keys) ?? [:]).filter { $0.value != .builtIn }
        builtBlocks = try c.decodeIfPresent([BuiltBlock].self, forKey: .builtBlocks) ?? []
    }
}

public extension LayoutFile {
    /// Every built block the file brings: its list, then the ones only a block on the screen carries (a file written by hand).
    var allBuiltBlocks: [BuiltBlock] {
        var out = builtBlocks
        for built in blocks.compactMap(\.built) where !out.contains(where: { $0.id == built.id }) { out.append(built) }
        return out
    }

    /// What opening the file does to the user's library. The one place that decides it: `importFile` stores `library`, and
    /// the review sheet lists `added`, so the sheet names exactly the blocks that join.
    func joining(_ library: [BuiltBlock]) -> (library: [BuiltBlock], added: [BuiltBlock], renamed: [String: String]) {
        let merged = BuiltBlockLibrary.merge(builtBlocks, into: library)
        var out = merged.library
        for built in blocks.compactMap(\.built) where merged.renamed[built.id] == nil && !out.contains(where: { $0.id == built.id }) { out.append(built) }
        return (out, Array(out.dropFirst(library.count)), merged.renamed)
    }
}

public extension DeviceLayouts {
    /// The scope's screen and side keys as a file.
    func exportFile(_ scope: LayoutScope, name: String) -> LayoutFile {
        // The name follows the layout validator's rule, and only the tiles the device animates keep their pulse (at most
        // `LayoutValidator.maxPulsing`), so the file always opens again and shows what the device shows.
        let blocks = LayoutValidator.limitingPulses(screen(scope).blocks)
        return LayoutFile(name: RecipeText.fitted(name, limit: LayoutValidator.nameLimit), app: scope.app, context: scope.context, device: device,
                          blocks: blocks, keys: layout(keysLayoutID(scope))?.keys ?? [:], builtBlocks: Self.uniqueBuilt(blocks))
    }

    /// The built blocks a screen's blocks carry, each id once, in their order.
    static func uniqueBuilt(_ blocks: [Block]) -> [BuiltBlock] {
        var seen = Set<String>()
        return blocks.compactMap(\.built).filter { seen.insert($0.id).inserted }
    }

    /// Puts a file's screen and side keys on the scope, replacing what it had there (pinned blocks stay). Blocks that
    /// don't fit (a shape no block has, a key that is already taken) are left out. The file's built blocks join
    /// `library` (`LayoutFile.joining`); a block whose id was taken by a different one gets the new id on the
    /// screen too. How many blocks were left out.
    @discardableResult
    mutating func importFile(_ file: LayoutFile, into scope: LayoutScope, library: inout [BuiltBlock]) -> Int {
        let merged = file.joining(library)
        library = merged.library
        return place(file, into: scope, renamed: merged.renamed)
    }

    /// One file's screen and side keys on the scope, its built blocks already in the library (`renamed`: the ids that
    /// changed there). How many blocks were left out.
    internal mutating func place(_ file: LayoutFile, into scope: LayoutScope, renamed: [String: String]) -> Int {
        var taken = Set<Int>()
        var kept: [Block] = []
        for var block in file.blocks {
            guard block.hasValidShape, block.keys.allSatisfy({ (1...12).contains($0) }), taken.isDisjoint(with: block.keys) else { continue }
            if block.kind == Block.builtKind {
                guard var built = block.built else { continue }
                if let renamed = renamed[built.id] { built.id = renamed }
                built.size = block.keys.count <= 3 ? block.keys.count : built.size
                block.built = built
            }
            taken.formUnion(block.keys)
            kept.append(block)
        }
        let id = screenLayoutID(scope)
        update(id, made: screen(scope)) { $0.blocks = kept }
        // Side keys: the file's replace the scope's own.
        let keysID = keysLayoutID(scope)
        let names = Set((layout(keysID)?.keys.keys).map(Array.init) ?? []).union(file.keys.keys)
        for name in names { setSideKey(name, to: file.keys[name] ?? .builtIn, in: scope) }
        return file.blocks.count - kept.count
    }
}

// MARK: - Version 2: every screen of one app in one file

/// A screen file of format version 2 (docs/recipes/screen.md, "Version 2"): the screens of one app for one device, its own
/// screen and one for each of its modes, in one file and on one review sheet. The field names are in users' files: never
/// rename one. A version 1 file stays a `LayoutFile`.
public struct ScreenSetFile: Equatable, Sendable {
    public static let version = 2
    /// At most this many screens: one for each of the 32 modes a recipe may list, and the app's own.
    public static let maxScreens = RecipeValidator.maxContexts + 1

    /// What the file was made for, as the settings named it.
    public var name: String
    /// The app all its screens are for (required: modes are an app's).
    public var app: String
    /// The device's `DeviceKind.settingsKey`.
    public var device: String
    /// The screens in the file's order, each as a version 1 file holds one: `context` nil for the app's own screen. Their
    /// own `builtBlocks` are empty: the file carries its built blocks once, in `builtBlocks`.
    public var screens: [LayoutFile]
    /// The built blocks the screens use, listed once for the whole file.
    public var builtBlocks: [BuiltBlock]

    public init(name: String, app: String, device: String, screens: [LayoutFile], builtBlocks: [BuiltBlock]) {
        self.name = name; self.app = app; self.device = device; self.builtBlocks = builtBlocks
        self.screens = screens.map { screen in
            var screen = screen
            screen.name = name; screen.app = app; screen.device = device; screen.builtBlocks = []
            return screen
        }
    }

    /// Where a key of a screen sits, as the file's sensitive points name it: "own screen: key 6", "screen teach: key esc".
    /// Neither form can be a library block's name ("block <id>") or clash: a context has no space.
    public static func siteName(_ name: String, context: String?) -> String {
        context.map { "screen \($0): " + name } ?? "own screen: " + name
    }

    /// Which screen a point's key sits on.
    public enum SitePlace: Equatable, Sendable {
        /// The app's own screen (nil) or a mode's.
        case screen(String?)
    }

    /// The screen of a name made by `siteName`, and the key's own name; nil for any other name (a library block).
    public static func place(ofSite name: String) -> SitePlace? { split(site: name)?.place }

    /// The screen and the key's own name ("key 6").
    public static func split(site name: String) -> (place: SitePlace, name: String)? {
        if name.hasPrefix("own screen: ") { return (.screen(nil), String(name.dropFirst("own screen: ".count))) }
        guard name.hasPrefix("screen "), let colon = name.range(of: ": ") else { return nil }
        let context = String(name[name.index(name.startIndex, offsetBy: 7)..<colon.lowerBound])
        guard LayoutContext.isValid(context) else { return nil }
        return (.screen(context), String(name[colon.upperBound...]))
    }

    /// The screen a screen of the file replaces: the app's own, or the app's screen for its mode.
    public static func scope(of screen: LayoutFile) -> LayoutScope {
        screen.app.map { app in screen.context.map { .appContext(app, context: $0) } ?? .app(app) } ?? .anyApp
    }

    /// Every built block the file brings: its list, then the ones only a block on a screen carries.
    public var allBuiltBlocks: [BuiltBlock] {
        var out = builtBlocks
        for built in screens.flatMap(\.blocks).compactMap(\.built) where !out.contains(where: { $0.id == built.id }) { out.append(built) }
        return out
    }

    /// What opening the file does to the user's library, once for all its screens (`LayoutFile.joining`).
    public func joining(_ library: [BuiltBlock]) -> (library: [BuiltBlock], added: [BuiltBlock], renamed: [String: String]) {
        LayoutFile(name: name, app: app, device: device, blocks: screens.flatMap(\.blocks), keys: [:], builtBlocks: builtBlocks).joining(library)
    }

    /// Pretty JSON with sorted keys, as `LayoutFile.encoded`.
    public func encoded() throws -> Data {
        struct Screen: Encodable { var context: String?; var blocks: [Block]; var keys: [String: Action] }
        struct File: Encodable {
            var format = LayoutFile.formatName, version = ScreenSetFile.version
            var name: String, app: String, device: String, screens: [Screen], builtBlocks: [BuiltBlock]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(name: name, app: app, device: device,
                                       screens: screens.map { Screen(context: $0.context, blocks: $0.blocks, keys: $0.keys) },
                                       builtBlocks: builtBlocks))
    }
}

public extension DeviceLayouts {
    /// Every screen of an app as one version 2 file: its own screen first, then one for each mode it has a screen for, in
    /// the order of their ids. The built blocks they use are listed once.
    /// The file always opens again: each screen keeps `pulse` only on the tiles the device animates, and at most
    /// `ScreenSetFile.maxScreens` screens go in (the app's own and the first 32 modes by id). Settings can hold more modes
    /// than a recipe lists (a mode set by hand, a recipe that listed others before), so `leftOut` names the modes whose
    /// screens did not fit.
    func exportScreenSet(app: String, name: String) -> (file: ScreenSetFile, leftOut: [String]) {
        let modes = contextLayouts(forApp: app).compactMap(\.context)
        let kept = Array(modes.prefix(ScreenSetFile.maxScreens - 1))
        let scopes = [LayoutScope.app(app)] + kept.map { LayoutScope.appContext(app, context: $0) }
        var library: [BuiltBlock] = []
        let screens = scopes.map { scope -> LayoutFile in
            let blocks = LayoutValidator.limitingPulses(screen(scope).blocks)
            for built in Self.uniqueBuilt(blocks) where !library.contains(where: { $0.id == built.id }) { library.append(built) }
            return LayoutFile(name: name, app: app, context: scope.context, device: device, blocks: blocks,
                              keys: layout(keysLayoutID(scope))?.keys ?? [:], builtBlocks: [])
        }
        let file = ScreenSetFile(name: RecipeText.fitted(name, limit: LayoutValidator.nameLimit), app: app, device: device, screens: screens,
                                 builtBlocks: library)
        return (file, Array(modes.dropFirst(kept.count)))
    }

    /// Puts every screen of a version 2 file on its scope, as `importFile` does for one, in one change: the built blocks
    /// join the library once, then each screen replaces its scope's screen and side keys. How many blocks were left out.
    @discardableResult
    mutating func importScreenSet(_ set: ScreenSetFile, library: inout [BuiltBlock]) -> Int {
        let merged = set.joining(library)
        library = merged.library
        return set.screens.reduce(0) { $0 + place($1, into: ScreenSetFile.scope(of: $1), renamed: merged.renamed) }
    }
}
