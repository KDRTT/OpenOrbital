import Foundation

// The layout validator (docs/history/DESIGN-stage-B.md 11.2). A layout from outside (an `.openorbital-layout` file, a layout in a
// backup, a layout an assistant proposes) can put the same actions on keys as a recipe, so it passes the same checks:
// the recipe validator's size and depth limits, text rule, integers-only rule, action parser and sensitive points. Its
// refusals are `RecipeError`s, worded for a layout (`RecipeError.description(for: .layout)`).
//
// Two modes. `.incoming` is strict and refuses. `.stored` is for what is already in the user's settings: it never refuses
// a value, and reports an action that `.incoming` would refuse as unavailable, so the caller can show it so and do nothing
// when it is pressed.

/// An action a layout holds that this app will not run: a command or a layer no loaded recipe has, a block kind no recipe
/// draws, or (in a stored layout) an action that a layout from outside could not hold.
public struct UnavailableAction: Hashable, Sendable, CustomStringConvertible {
    public enum Reason: Hashable, Sendable {
        case unknownCommand(String)
        case unknownLayer(String)
        case unknownBlock(String)
        /// Stored only: `.incoming` would refuse it, with this `RecipeError` code.
        case refused(code: String)
    }

    /// Where it is (`blocks[2].actions.5`, `keys.esc`, `builtBlocks[0].behaviour.action`).
    public var path: String
    /// The action; nil for an unknown block kind.
    public var action: Action?
    public var reason: Reason

    /// For a log or a test. The path, the action and the names are cut and cleaned as file text: a stored layout's values
    /// were never checked.
    public var description: String {
        let x = { (text: String) in RecipeText.quote(text) }
        let why: String = switch reason {
        case .unknownCommand(let id): tr("error.layout.unavailable.command", "no loaded recipe has the command {id}", ["id": x(id)])
        case .unknownLayer(let id): tr("error.layout.unavailable.screen", "no loaded recipe has the screen {id}", ["id": x(id)])
        case .unknownBlock(let kind): tr("error.layout.unavailable.block", "no loaded recipe draws the block {kind}", ["kind": x(kind)])
        case .refused(let code): tr("error.layout.unavailable.refused", "a layout from outside could not hold it ({code})", ["code": code])
        }
        let values = ["path": RecipeText.excerpt(path), "why": why]
        guard let action else { return tr("error.layout.unavailable.line", "{path}: {why}.", values) }
        return tr("error.layout.unavailable.lineWithAction", "{path} {action}: {why}.", values.merging(["action": x(action.text)]) { $1 })
    }
}

/// A layout that passed the validator, with what the user should know about it.
public struct ValidatedLayout: Equatable, Sendable {
    public var file: LayoutFile
    /// What the review sheet shows on top, from the same function recipes use (a layout has no app of its own, so a
    /// keystroke to any named app counts).
    public var sensitivePoints: [SensitivePoint]
    /// Actions that load but do nothing here (an unknown command or layer, an unknown block kind).
    public var unavailable: [UnavailableAction]

    /// The risky rows (`RiskyTargets`): the sensitive points of severity `risky`, which come first in `sensitivePoints`.
    public var risky: [SensitivePoint] { sensitivePoints.filter { $0.severity == .risky } }
}

/// One sensitive point of a version 2 file and where it sits: the screens it touches (indexes into `file.screens`; a chain
/// can span several) and whether a library block that no screen uses is part of it.
public struct ScreenSetPoint: Equatable, Sendable {
    public var point: SensitivePoint
    public var screens: [Int]
    public var library: Bool
}

/// A version 2 file that passed the validator: each screen as a version 1 file would be checked, and what the user should
/// know about the whole file (docs/recipes/screen.md, "Version 2").
public struct ValidatedScreenSet: Equatable, Sendable {
    public var file: ScreenSetFile
    /// One for each screen, in the file's order: `file.screens[i]`, the points that touch it and what is unavailable in it.
    public var screens: [ValidatedLayout]
    /// Every point of the file, from ONE collector over all its screens and the library blocks no screen uses (a paste key
    /// on one screen and Return on another are one chain, as in a single file), each once, in the collector's order.
    public var points: [ScreenSetPoint]

    /// Every sensitive point of the file, each once.
    public var sensitivePoints: [SensitivePoint] { points.map(\.point) }
    /// The points that touch only library blocks no screen uses (they run once placed on a key).
    public var libraryPoints: [SensitivePoint] { points.filter { $0.screens.isEmpty }.map(\.point) }
    public var unavailable: [UnavailableAction] { screens.flatMap(\.unavailable) }
    public var risky: [SensitivePoint] { sensitivePoints.filter { $0.severity == .risky } }

    init(file: ScreenSetFile, unavailable: [[UnavailableAction]]) {
        self.file = file
        points = LayoutValidator.points(of: file)
        let points = self.points
        screens = file.screens.enumerated().map { index, screen in
            ValidatedLayout(file: screen, sensitivePoints: points.filter { $0.screens.contains(index) }.map(\.point),
                            unavailable: index < unavailable.count ? unavailable[index] : [])
        }
    }
}

public extension ValidatedScreenSet {
    /// The same set with its screens' files and its library changed (an assistant's kept links put back, `KeptLinks`):
    /// every sensitive point is worked out again from what will be stored.
    func with(screens files: [LayoutFile], builtBlocks: [BuiltBlock]) -> ValidatedScreenSet {
        ValidatedScreenSet(file: ScreenSetFile(name: file.name, app: file.app, device: file.device, screens: files, builtBlocks: builtBlocks),
                           unavailable: screens.map(\.unavailable))
    }
}

extension LayoutValidator {
    /// The points of a version 2 file: the sites of every screen, each named with its screen (`ScreenSetFile.siteName`), and
    /// the library blocks no screen runs, into one collector for the file's app.
    static func points(of set: ScreenSetFile) -> [ScreenSetPoint] {
        var all: [(name: String, action: Action)] = []
        for screen in set.screens {
            all += sites(blocks: screen.blocks, keys: screen.keys, library: []).map { (ScreenSetFile.siteName($0.name, context: screen.context), $0.action) }
        }
        let run = Set(all.map(\.action.text))
        all += sites(blocks: [], keys: [:], library: set.builtBlocks.filter { !run.contains($0.action.text) })
        return sensitivePoints(all, app: set.app).map { point in
            let places = point.commands.map(ScreenSetFile.place(ofSite:))
            let screens = places.compactMap { place -> Int? in
                guard case .screen(let context)? = place else { return nil }
                return set.screens.firstIndex { $0.context == context }
            }
            return ScreenSetPoint(point: point, screens: Array(Set(screens)).sorted(), library: places.contains { $0 == nil })
        }
    }
}

public extension SensitivePoint {
    /// The keys or commands a point names (`command`, or each step's).
    var commands: [String] {
        switch self {
        case .keystrokeToOtherApp(let command, _, _), .opens(let command, _), .opensLink(let command, _, _, _), .startsEmail(let command, _),
             .systemAction(let command, _), .typesIntoRiskyApp(let command, _, _): [command]
        case .canPasteAndRun(_, let steps), .pasteAndRunInFront(let steps): steps.map(\.command)
        case .readsDevice, .unknownDriver, .usesBuiltInPart, .replacesBuiltIn, .takesIconPrefix, .changesAppTexts, .changesBuiltInTexts, .receivesMotionInBackground: []
        }
    }
}

/// A screen file of either version, as the validator read it.
public enum ValidatedScreenFile: Equatable, Sendable {
    /// Version 1: one screen.
    case one(ValidatedLayout)
    /// Version 2: the screens of one app.
    case set(ValidatedScreenSet)

    /// The sensitive points of the whole file.
    public var sensitivePoints: [SensitivePoint] {
        switch self {
        case .one(let layout): layout.sensitivePoints
        case .set(let set): set.sensitivePoints
        }
    }

    public var unavailable: [UnavailableAction] {
        switch self {
        case .one(let layout): layout.unavailable
        case .set(let set): set.unavailable
        }
    }

    /// The file's own name.
    public var name: String {
        switch self {
        case .one(let layout): layout.file.name
        case .set(let set): set.file.name
        }
    }
}

public enum LayoutValidator {
    public enum Mode: Sendable {
        /// From outside: checked strictly, refused on the first problem.
        case incoming
        /// Already in the user's settings: read as before, never refused.
        case stored
    }

    public static let maxBytes = 256 * 1024
    static let maxBlocks = 64
    static let maxSideKeys = 128
    static let maxBuiltBlocks = 200
    /// Built blocks whose tile pulses (`tile.pulse`), at most, on one screen: more would make the screen restless.
    public static let maxPulsing = 2

    /// The blocks of a screen that pulse: the built blocks the device draws (a valid shape) whose tile pulses, the first
    /// `maxPulsing` of them in the screen's order. The renderer animates these and only these, the controller beats only
    /// while there is one, and a saved file keeps `pulse` on these only (`limitingPulses`), so a file shows what the device
    /// shows and always opens again.
    public static func pulsingBlocks(_ blocks: [Block]) -> [Block] {
        Array(blocks.filter { $0.kind == Block.builtKind && $0.hasValidShape && $0.built?.pulse == true }.prefix(maxPulsing))
    }

    /// The blocks with `pulse` taken off every block that does not pulse on the device (`pulsingBlocks`).
    public static func limitingPulses(_ blocks: [Block]) -> [Block] {
        let pulsing = pulsingBlocks(blocks)
        return blocks.map { block in
            guard block.built?.pulse == true, !pulsing.contains(block) else { return block }
            var block = block
            block.built?.pulse = false
            return block
        }
    }
    public static let nameLimit = 80
    public static let builtNameLimit = 40
    public static let lettersLimit = 3
    static let builtIDPattern = "b-[a-z0-9]{1,16}"
    /// The `icon` pattern of docs/history/DESIGN-stage-B.md 5.3: a Lucide name, or `<prefix>.<name>` for an added icon set.
    static let iconNamePattern = RecipeValidator.iconPattern
    static let colourPattern = "#[0-9A-Fa-f]{6}"
    static let keyNumberPattern = "[1-9][0-9]?"
    static let contextPattern = LayoutContext.pattern

    /// The names the loaded recipes give (switched-off ones too: the registry shows those as "needs the … recipe").
    public struct KnownNames: Sendable {
        public var commands: Set<String>
        public var layers: Set<String>
        public var blockKinds: Set<String>

        public init(commands: Set<String>, layers: Set<String>, blockKinds: Set<String>) {
            self.commands = commands; self.layers = layers; self.blockKinds = blockKinds
        }

        public static var current: KnownNames {
            let apps = RecipeRegistry.current.allRecipes.compactMap(\.app)
            return KnownNames(commands: Set(apps.flatMap { $0.commands.map(\.id) }), layers: Set(apps.compactMap { $0.screen?.layer }),
                              blockKinds: Set(apps.flatMap { $0.blocks.map(\.kind) }))
        }
    }

    /// True for a link the settings' link field and every layout may hold: `https`, `http` or `mailto`, printable ASCII.
    public static func isAllowedLink(_ text: String) -> Bool {
        RecipeValidator.isLink(text, schemes: RecipeValidator.ActionRules.layout.linkSchemes)
    }

    /// What the settings' link field stores for typed text: the scheme written in lower case, and nil when the result is
    /// not a link a layout may hold, or would make an action longer than an action may be.
    public static func linkForField(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = text.firstIndex(of: ":") { text = text[..<colon].lowercased() + text[colon...] }
        guard isAllowedLink(text), ("open:" + text).unicodeScalars.count <= RecipeValidator.maxRun else { return nil }
        return text
    }

    // MARK: Incoming

    /// Reads a layout file for `device`. `.incoming` refuses with `LayoutFile.ReadError` (`.refused` carries the
    /// `RecipeError` with its code and path); `.stored` reads as the app always has and only reports.
    public static func read(_ data: Data, device: String, mode: Mode = .incoming, known: KnownNames = .current) throws -> ValidatedLayout {
        switch mode {
        case .incoming: return try readIncoming(data, device: device, known: known)
        case .stored:
            guard let file = try? JSONDecoder().decode(LayoutFile.self, from: data), file.format == LayoutFile.formatName else {
                throw LayoutFile.ReadError.notALayout
            }
            return ValidatedLayout(file: file, sensitivePoints: sensitivePoints(of: file), unavailable: stored(file, known: known))
        }
    }

    static func readIncoming(_ data: Data, device: String, known: KnownNames) throws -> ValidatedLayout {
        switch try readIncomingFile(data, device: device, known: known) {
        case .one(let layout): return layout
        // This function reads one screen; every way in for a file from outside reads either version (`readFile`).
        case .set: throw LayoutFile.ReadError.newerVersion(ScreenSetFile.version)
        }
    }

    /// Reads a screen file of either version for `device`, strictly (`.incoming`): version 1, one screen; version 2, the
    /// screens of one app. Refuses with `LayoutFile.ReadError` (`.refused` carries the `RecipeError` with its code and path,
    /// such as `screens[2].blocks[0].keys`).
    public static func readFile(_ data: Data, device: String, known: KnownNames = .current) throws -> ValidatedScreenFile {
        try readIncomingFile(data, device: device, known: known)
    }

    static func readIncomingFile(_ data: Data, device: String, known: KnownNames) throws -> ValidatedScreenFile {
        do {
            guard data.count <= maxBytes else { throw RecipeError.tooBig(bytes: data.count) }
            guard RecipeValidator.isUTF8Text(data) else { throw RecipeError.notUTF8 }
            guard RecipeValidator.depth(of: data) <= RecipeValidator.maxDepth else { throw RecipeError.tooDeep }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RecipeError.notJSON }
            try RecipeValidator.checkKeys(data)
            let top = RecipeValidator.Fields(root, path: "")
            guard (root["format"] as? String) == LayoutFile.formatName else { throw LayoutFile.ReadError.notALayout }
            let version = try top.int("version")
            guard version >= 1 else { throw RecipeError.badValue("version", String(version)) }
            guard version <= LayoutFile.newestVersion else { throw LayoutFile.ReadError.newerVersion(version) }
            let fileDevice = try top.string("device")
            guard RecipeValidator.matches(fileDevice, RecipeValidator.settingsKeyPattern) else { throw RecipeError.badValue("device", fileDevice) }
            guard fileDevice == device else { throw LayoutFile.ReadError.otherDevice(RecipeText.excerpt(fileDevice)) }
            var reader = Reader(known: known)
            return version == ScreenSetFile.version ? .set(try reader.readSet(top)) : .one(try reader.read(top))
        } catch let error as RecipeError {
            throw LayoutFile.ReadError.refused(error)
        }
    }

    /// One incoming layout being read, and what is unavailable in it.
    struct Reader {
        let known: KnownNames
        var unavailable: [UnavailableAction] = []

        mutating func read(_ top: RecipeValidator.Fields) throws -> ValidatedLayout {
            let name = try top.optionalText("name", max: nameLimit) ?? ""
            let app = try top.optionalString("app")
            if let app, !RecipeValidator.matches(app, RecipeValidator.bundlePattern) { throw RecipeError.badValue("app", app) }
            // A context (a screen per mode of the app, `LayoutContext`): only together with `app`.
            let context = try top.optionalString("context")
            if let context {
                guard RecipeValidator.matches(context, contextPattern) else { throw RecipeError.badValue("context", context) }
                guard app != nil else { throw RecipeError.missing("app") }
            }

            // Built blocks first: the screen's copies are compared with them.
            let library = try readLibrary(top)
            let (blocks, keys) = try readScreen(top)
            let file = LayoutFile(name: name, app: app, context: context, device: try top.string("device"), blocks: blocks, keys: keys,
                                  builtBlocks: library)
            return ValidatedLayout(file: file, sensitivePoints: LayoutValidator.sensitivePoints(of: file), unavailable: unavailable)
        }

        /// Version 2: `app` (required), `name`, `builtBlocks` once for the file, and `screens`, each with its optional
        /// `context`, its `blocks` and its side `keys`, checked as a version 1 file's.
        mutating func readSet(_ top: RecipeValidator.Fields) throws -> ValidatedScreenSet {
            let name = try top.optionalText("name", max: nameLimit) ?? ""
            let app = try top.string("app")
            guard RecipeValidator.matches(app, RecipeValidator.bundlePattern) else { throw RecipeError.badValue("app", app) }
            let library = try readLibrary(top)
            let list = try top.array("screens")
            guard !list.isEmpty else { throw RecipeError.missing("screens[0]") }
            guard list.count <= ScreenSetFile.maxScreens else { throw RecipeError.tooMany("screens", max: ScreenSetFile.maxScreens) }
            let device = try top.string("device")
            var files: [LayoutFile] = []
            var unavailableByScreen: [[UnavailableAction]] = []
            var contexts = Set<String>()
            var hasOwn = false
            for (index, item) in list.enumerated() {
                let fields = try top.object(item, "screens[\(index)]")
                let context = try fields.optionalString("context")
                if let context {
                    guard RecipeValidator.matches(context, contextPattern) else { throw RecipeError.badValue(fields.path("context"), context) }
                    guard contexts.insert(context).inserted else { throw RecipeError.duplicate(context, at: fields.path("context")) }
                } else {
                    // One screen is the app's own; every other one names its mode.
                    guard !hasOwn else { throw RecipeError.missing(fields.path("context")) }
                    hasOwn = true
                }
                let before = unavailable.count
                let (blocks, keys) = try readScreen(fields)
                files.append(LayoutFile(name: name, app: app, context: context, device: device, blocks: blocks, keys: keys, builtBlocks: []))
                unavailableByScreen.append(Array(unavailable[before...]))
            }
            // The points: one collector over the whole file (`LayoutValidator.points(of:)`).
            return ValidatedScreenSet(file: ScreenSetFile(name: name, app: app, device: device, screens: files, builtBlocks: library),
                                      unavailable: unavailableByScreen)
        }

        /// `builtBlocks`: at most 200, each id once.
        mutating func readLibrary(_ top: RecipeValidator.Fields) throws -> [BuiltBlock] {
            let builtList = try top.optionalArray("builtBlocks") ?? []
            guard builtList.count <= maxBuiltBlocks else { throw RecipeError.tooMany(top.path("builtBlocks"), max: maxBuiltBlocks) }
            var library: [BuiltBlock] = []
            for (index, item) in builtList.enumerated() {
                let fields = try top.object(item, "builtBlocks[\(index)]")
                let block = try readBuilt(fields)
                guard !library.contains(where: { $0.id == block.id }) else { throw RecipeError.duplicate(block.id, at: fields.path("id")) }
                library.append(block)
            }
            return library
        }

        /// One screen's `blocks` (at most 64, no key twice, at most `maxPulsing` pulsing tiles) and side `keys`.
        mutating func readScreen(_ top: RecipeValidator.Fields) throws -> (blocks: [Block], keys: [String: Action]) {
            let blockList = try top.optionalArray("blocks") ?? []
            guard blockList.count <= maxBlocks else { throw RecipeError.tooMany(top.path("blocks"), max: maxBlocks) }
            var blocks: [Block] = []
            var taken = Set<Int>()
            var pulsing = 0
            for (index, item) in blockList.enumerated() {
                let block = try readBlock(try top.object(item, top.path("blocks[\(index)]")), taken: &taken)
                if block.built?.pulse == true {
                    pulsing += 1
                    guard pulsing <= maxPulsing else { throw RecipeError.tooMany(top.path("blocks[\(index)].built.tile.pulse"), max: maxPulsing) }
                }
                blocks.append(block)
            }

            var keys: [String: Action] = [:]
            if let fields = try top.optionalObject("keys") {
                guard fields.dictionary.count <= maxSideKeys else { throw RecipeError.tooMany(top.path("keys"), max: maxSideKeys) }
                for name in fields.dictionary.keys.sorted() {
                    guard RecipeValidator.matches(name, RecipeValidator.keyPattern) else { throw RecipeError.badValue(top.path("keys"), name) }
                    let action = try readAction(fields, name)
                    keys[name] = action
                }
            }
            return (blocks, keys)
        }

        mutating func readBlock(_ fields: RecipeValidator.Fields, taken: inout Set<Int>) throws -> Block {
            let kind = try fields.string("kind")
            guard RecipeValidator.matches(kind, RecipeValidator.commandPattern) else { throw RecipeError.badValue(fields.path("kind"), kind) }
            let list = try fields.array("keys")
            var keys: [Int] = []
            for (n, value) in list.enumerated() {
                guard let key = RecipeValidator.Fields.int(value) else { throw RecipeError.wrongType(fields.path("keys[\(n)]")) }
                guard (1...12).contains(key) else { throw RecipeError.badValue(fields.path("keys[\(n)]"), String(key)) }
                keys.append(key)
            }
            guard Block(kind: kind, keys: keys).hasValidShape else {
                throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.layout.block.notAShape", "keys {keys} are not a block's shape", ["keys": "\(keys)"]))
            }
            if let key = keys.first(where: taken.contains) {
                throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.layout.block.keyTaken", "key {key} is already another block's", ["key": String(key)]))
            }
            taken.formUnion(keys)

            func keyNumber(_ name: String, _ field: String) throws -> Int {
                guard RecipeValidator.matches(name, keyNumberPattern), let key = Int(name), keys.contains(key) else {
                    throw RecipeError.badBlockKeys(at: field, reason: tr("error.layout.block.notItsKey", "{name} is not one of the block's keys", ["name": RecipeText.quote(name)]))
                }
                return key
            }
            var actions: [Int: Action] = [:]
            if let object = try fields.optionalObject("actions") {
                for name in object.dictionary.keys.sorted() {
                    actions[try keyNumber(name, object.prefix)] = try readAction(object, name)
                }
            }
            var labels: [Int: String] = [:]
            if let object = try fields.optionalObject("labels") {
                for name in object.dictionary.keys.sorted() {
                    labels[try keyNumber(name, object.prefix)] = try object.text(name, min: 1, max: DeviceLayouts.labelLimit)
                }
            }

            var built: BuiltBlock?
            if kind == Block.builtKind {
                guard let object = try fields.optionalObject("built") else { throw RecipeError.missing(fields.path("built")) }
                guard keys.count <= 3 else { throw RecipeError.badBlockKeys(at: fields.path("keys"), reason: tr("error.layout.block.builtKeys", "a built block covers 1 to 3 keys")) }
                built = try readBuilt(object)
            } else if fields.dictionary["built"] != nil {
                throw RecipeError.badBlockKeys(at: fields.path("built"), reason: tr("error.layout.block.onlyBuilt", "only a block of kind “built” has one"))
            } else if kind != "action" && !known.blockKinds.contains(kind) {
                unavailable.append(.init(path: fields.path("kind"), action: nil, reason: .unknownBlock(kind)))
            }

            return Block(kind: kind, keys: keys, actions: actions, labels: labels, built: built)
        }

        mutating func readBuilt(_ fields: RecipeValidator.Fields) throws -> BuiltBlock {
            let id = try fields.string("id")
            guard RecipeValidator.matches(id, builtIDPattern) else { throw RecipeError.badValue(fields.path("id"), id) }
            var block = BuiltBlock(id: id)
            block.name = try fields.optionalText("name", min: 1, max: builtNameLimit) ?? block.name
            block.app = try fields.optionalString("app")
            if let app = block.app, !RecipeValidator.matches(app, RecipeValidator.bundlePattern) { throw RecipeError.badValue(fields.path("app"), app) }
            block.size = try fields.optionalInt("size", in: 1...3) ?? block.size

            if let icon = try fields.optionalObject("icon") {
                if let source = try icon.optionalString("source") { block.icon = try readIcon(source, field: icon.path("source")) }
                block.iconWeight = try choice(icon, "weight") ?? block.iconWeight
                block.iconSize = try number(icon, "size", in: BuiltBlock.iconSizes) ?? block.iconSize
                block.iconColour = try colour(icon, "colour") ?? block.iconColour
            }
            if let text = try fields.optionalObject("text") {
                block.label = try text.optionalText("label", max: BuiltBlock.labelLimit) ?? block.label
                block.textSize = try choice(text, "size") ?? block.textSize
                block.textBold = try text.optionalBool("bold") ?? block.textBold
                block.textPlace = try choice(text, "place") ?? block.textPlace
                block.textColour = try colour(text, "colour") ?? block.textColour
            }
            if let tile = try fields.optionalObject("tile") {
                block.background = try colour(tile, "background") ?? block.background
                block.outline = try tile.optionalInt("outline", in: 0...3) ?? block.outline
                block.outlineColour = try colour(tile, "outlineColour") ?? block.outlineColour
                block.corners = try number(tile, "corners", in: BuiltBlock.cornerRange) ?? block.corners
                block.pulse = try tile.optionalBool("pulse") ?? block.pulse
            }
            if let behaviour = try fields.optionalObject("behaviour") {
                if behaviour.dictionary["action"] != nil { block.action = try readAction(behaviour, "action") }
                block.pressedLook = try choice(behaviour, "pressed") ?? block.pressedLook
                block.activeWhen = try choice(behaviour, "active") ?? block.activeWhen
            }
            block.clamp()
            return block
        }

        /// `none`, `letters:<1 to 3 characters>` or `line:<icon name>`.
        func readIcon(_ source: String, field: String) throws -> BlockIcon {
            if source == "none" { return .none }
            if source.hasPrefix("letters:") {
                let letters = String(source.dropFirst("letters:".count))
                guard !RecipeValidator.hasBadCharacter(letters) else { throw RecipeError.badCharacter(field) }
                guard (1...lettersLimit).contains(letters.unicodeScalars.count) else {
                    throw RecipeError.textLength(field, min: 1, max: lettersLimit)
                }
                return .letters(letters)
            }
            if source.hasPrefix("line:") {
                let name = String(source.dropFirst("line:".count))
                guard RecipeValidator.matches(name, iconNamePattern) else { throw RecipeError.badValue(field, source) }
                return .line(name)
            }
            throw RecipeError.badValue(field, source)
        }

        func choice<E: RawRepresentable>(_ fields: RecipeValidator.Fields, _ key: String) throws -> E? where E.RawValue == String {
            guard let text = try fields.optionalString(key) else { return nil }
            guard let value = E(rawValue: text) else { throw RecipeError.badValue(fields.path(key), text) }
            return value
        }

        /// A JSON number (integer or not, never a boolean) in the range; refused, not clamped.
        func number(_ fields: RecipeValidator.Fields, _ key: String, in range: ClosedRange<Double>) throws -> Double? {
            guard let value = fields.dictionary[key], !(value is NSNull) else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
                throw RecipeError.wrongType(fields.path(key))
            }
            guard range.contains(number.doubleValue) else { throw RecipeError.badValue(fields.path(key), number.stringValue) }
            return number.doubleValue
        }

        func colour(_ fields: RecipeValidator.Fields, _ key: String) throws -> BlockColour? {
            guard let text = try fields.optionalString(key) else { return nil }
            guard RecipeValidator.matches(text, colourPattern), let colour = BlockColour(hex: text) else {
                throw RecipeError.badValue(fields.path(key), text)
            }
            return colour
        }

        /// An action under the layout rules; an unknown command or layer loads and is noted as unavailable.
        mutating func readAction(_ fields: RecipeValidator.Fields, _ key: String) throws -> Action {
            let text = try fields.string(key)
            let action = try RecipeValidator.readAction(text, field: fields.path(key), rules: .layout)
            if let reason = LayoutValidator.unknownReason(action, known: known) {
                unavailable.append(.init(path: fields.path(key), action: action, reason: reason))
            }
            return action
        }
    }

    // MARK: Stored

    /// The actions of a stored layout that do nothing here, by path. Never refuses and changes nothing.
    public static func stored(_ layout: Layout, known: KnownNames = .current) -> [UnavailableAction] {
        stored(blocks: layout.blocks, keys: layout.keys, library: [], known: known)
    }

    /// The same for a layout file read as before (`.stored`).
    public static func stored(_ file: LayoutFile, known: KnownNames = .current) -> [UnavailableAction] {
        stored(blocks: file.blocks, keys: file.keys, library: file.builtBlocks, known: known)
    }

    static func stored(blocks: [Block], keys: [String: Action], library: [BuiltBlock], known: KnownNames) -> [UnavailableAction] {
        var out: [UnavailableAction] = []
        func check(_ action: Action, _ path: String) {
            if let reason = unavailableReason(action, known: known) { out.append(.init(path: path, action: action, reason: reason)) }
        }
        for (index, block) in blocks.enumerated() {
            if block.kind != "action", block.kind != Block.builtKind, !known.blockKinds.contains(block.kind) {
                out.append(.init(path: "blocks[\(index)].kind", action: nil, reason: .unknownBlock(block.kind)))
            }
            for key in block.actions.keys.sorted() { check(block.actions[key]!, "blocks[\(index)].actions.\(key)") }
            if let built = block.built { check(built.action, "blocks[\(index)].built.behaviour.action") }
        }
        for name in keys.keys.sorted() { check(keys[name]!, "keys.\(RecipeText.excerpt(name))") }
        for (index, built) in library.enumerated() { check(built.action, "builtBlocks[\(index)].behaviour.action") }
        return out
    }

    /// Why an action does nothing here: `.incoming` would refuse it, or it names a command or layer no recipe has. Nil
    /// when it runs.
    public static func unavailableReason(_ action: Action, known: KnownNames = .current) -> UnavailableAction.Reason? {
        do { _ = try RecipeValidator.readAction(action.text, field: "action", rules: .layout) }
        catch let error as RecipeError { return .refused(code: error.code) }
        catch { return .refused(code: "bad-run") }
        return unknownReason(action, known: known)
    }

    static func unknownReason(_ action: Action, known: KnownNames) -> UnavailableAction.Reason? {
        switch action {
        case .command(let id) where !known.commands.contains(id): .unknownCommand(id)
        case .showLayer(let id) where !known.layers.contains(id): .unknownLayer(id)
        default: nil
        }
    }

    // MARK: Sensitive points

    /// The layout with its sensitive points worked out for the screen it goes to: a keystroke to the app in front goes to
    /// that app (a file for Keynote opened into Terminal's screen). What the file's own app adds stays too: a file made for
    /// Terminal and opened into Any Application still runs in Terminal, and its maker meant it to.
    public static func judged(_ layout: ValidatedLayout, for scope: LayoutScope) -> ValidatedLayout {
        var judged = layout
        let target = sensitivePoints(of: layout.file, app: scope.app)
        let own = layout.file.app == scope.app ? [] : sensitivePoints(of: layout.file, app: layout.file.app)
        let all = target + own.filter { !target.contains($0) }
        // Risky first, notes last, as the collector gives them.
        judged.sensitivePoints = all.filter { $0.severity == .risky } + all.filter { $0.severity == .ordinary } + all.filter { $0.severity == .note }
        return judged
    }

    /// The sensitive points of a layout file, incoming or stored.
    static func sensitivePoints(of file: LayoutFile) -> [SensitivePoint] { sensitivePoints(of: file, app: file.app) }

    private static func sensitivePoints(of file: LayoutFile, app: String?) -> [SensitivePoint] {
        sensitivePoints(sites(blocks: file.blocks, keys: file.keys, library: file.allBuiltBlocks), app: app)
    }

    /// Every action a layout runs, with the name the sheet gives its key. Display keys come from `Block.action(for:)`, the
    /// function the controller uses to decide what a pressed key runs, for every key of every block, so the review
    /// cannot miss an action that runs (a built block's action on a key without its own). One action counts once per
    /// block, at its first key. A built block of the list counts when no key on the screen runs its action. An action
    /// that `.incoming` would refuse never runs (`StandaloneController.perform`), so it is left out: a stored layout
    /// reports it as unavailable instead.
    static func sites(blocks: [Block], keys: [String: Action], library: [BuiltBlock]) -> [(name: String, action: Action)] {
        var out: [(name: String, action: Action)] = []
        func add(_ name: String, _ action: Action) {
            guard action != .builtIn, action != .nothing, isRunnable(action) else { return }
            out.append((name, action))
        }
        for block in blocks {
            var seen = Set<String>()
            for key in block.keys.sorted() {
                let action = block.action(for: key)
                if seen.insert(action.text).inserted { add("key \(key)", action) }
            }
        }
        for name in keys.keys.sorted() { add("key \(RecipeText.excerpt(name))", keys[name]!) }
        let counted = Set(out.map(\.action.text))
        for built in library where !counted.contains(built.action.text) { add("block \(built.id)", built.action) }
        return out
    }

    /// True when the action passes `.incoming`'s rules, whatever names are loaded: the controller runs only such actions.
    public static func isRunnable(_ action: Action) -> Bool {
        (try? RecipeValidator.readAction(action.text, field: "action", rules: .layout)) != nil
    }

    /// True for what `open:` may open: an allowed link or a bundle id (`Opener` checks it again before opening).
    public static func isAllowedOpen(_ thing: String) -> Bool {
        isAllowedLink(thing) || isAllowedBundleID(thing)
    }

    /// True for a bundle id a layout may hold (`^[A-Za-z0-9.-]{1,155}$`).
    public static func isAllowedBundleID(_ id: String) -> Bool { RecipeValidator.matches(id, RecipeValidator.bundlePattern) }

    /// The recipes' function: a layout has no app of its own, so a keystroke to any named app counts; `front` stands for
    /// the layout's app when that is a risky target (its keys are pressed while it is in front).
    static func sensitivePoints(_ sites: [(name: String, action: Action)], app: String?) -> [SensitivePoint] {
        var collector = SensitivePointCollector(ownApp: nil, homeApp: app)
        for site in sites { collector.add(site.action, command: site.name) }
        return collector.points()
    }
}
