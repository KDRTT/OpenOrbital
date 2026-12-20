import Foundation

// The value checks of a backup's settings (docs/history/PLAN-open-platform.md, "Reading an import"; the B10 review's rulings).
// `StoredKeys` has already matched the key and the value has the table's type; here the value itself must be one the app
// writes: a choice the app knows, a number in its range, text under the text rule, and JSON its own decoders read, with
// every action through the layout rules. A layout is checked as an incoming layout (`LayoutValidator`'s reader), with its
// id following its stored name and its device the device in that name.
//
// What is kept is never the file's own text: each value is rebuilt from the fields this version knows (decoded by the
// app's own types and encoded again, keys sorted). A field the check never read is dropped and reported, so nothing
// reaches the settings unreviewed. Every value has a size limit. The rebuilt value is checked a second time and must come
// out the same: what an import writes is exactly what was checked. `Backup.make` uses the same function, so every backup
// the app writes is one it reads back whole.

enum BackupSettingCheck {
    /// A value the checks refuse. `sentence` quotes at most 40 cleaned characters of the file.
    struct Problem: Error {
        var code: String
        var sentence: String
    }

    /// Why a value is refused, as a whole sentence each (never a phrase joined into another sentence). The code is stable.
    enum Refusal {
        case value, wrongType, badCharacter, textLength(Int), tooMany(Int), duplicate, tooBig(Int), numberRange, notAnApp
        case notRecipeID, action, pairOfKeys, axes, speed, onePerMovement, entry

        var code: String {
            switch self {
            case .value, .numberRange, .notAnApp, .pairOfKeys, .speed, .entry: "bad-value"
            case .wrongType, .axes: "wrong-type"
            case .badCharacter: "bad-character"
            case .textLength: "text-length"
            case .tooMany, .onePerMovement: "too-many"
            case .duplicate: "duplicate"
            case .tooBig: "too-big"
            case .notRecipeID: "bad-id"
            case .action: "bad-run"
            }
        }

        /// `key`: the setting's key, quoted and cleaned.
        func sentence(key: String) -> String {
            let k = ["key": key]
            switch self {
            case .value: return tr("error.backup.setting.value", "The setting {key} has a value this version of Open Orbital does not accept.", k)
            case .wrongType:
                return tr("error.backup.setting.wrongType",
                          "The setting {key} has a value of the wrong type; this version of Open Orbital does not accept that.", k)
            case .badCharacter:
                return tr("error.backup.setting.badCharacter",
                          "The setting {key} has a control, format, line-break or direction character this version of Open Orbital does not accept.", k)
            case .textLength(let limit):
                return tr("error.backup.setting.textLength",
                          "The setting {key} has a text longer than {limit} characters; this version of Open Orbital does not accept that.",
                          k.merging(["limit": String(limit)]) { $1 })
            case .tooMany(let limit):
                return tr("error.backup.setting.tooMany",
                          "The setting {key} has more than {limit} entries; this version of Open Orbital does not accept that.",
                          k.merging(["limit": String(limit)]) { $1 })
            case .duplicate: return tr("error.backup.setting.duplicate", "The setting {key} has an entry twice; this version of Open Orbital does not accept that.", k)
            case .tooBig(let limit):
                return tr("error.backup.setting.tooBig",
                          "The setting {key} has a value larger than {limit} bytes; this version of Open Orbital does not accept that.",
                          k.merging(["limit": String(limit)]) { $1 })
            case .numberRange:
                return tr("error.backup.setting.numberRange", "The setting {key} has a number out of range; this version of Open Orbital does not accept that.", k)
            case .notAnApp:
                return tr("error.backup.setting.notAnApp",
                          "The setting {key} has an entry that is not an app; this version of Open Orbital does not accept that.", k)
            case .notRecipeID:
                return tr("error.backup.setting.notRecipeID",
                          "The setting {key} has an entry that is not a recipe id; this version of Open Orbital does not accept that.", k)
            case .action: return tr("error.backup.setting.action", "The setting {key} has an action this version of Open Orbital does not accept.", k)
            case .pairOfKeys:
                return tr("error.backup.setting.pairOfKeys", "The setting {key} has a pair of keys this version of Open Orbital does not accept.", k)
            case .axes:
                return tr("error.backup.setting.axes", "The setting {key} has axes this version of Open Orbital can't read.", k)
            case .speed:
                return tr("error.backup.setting.speed", "The setting {key} has a speed out of range; this version of Open Orbital does not accept that.", k)
            case .onePerMovement:
                return tr("error.backup.setting.onePerMovement",
                          "The setting {key} has more than one setting per movement; this version of Open Orbital does not accept that.", k)
            case .entry: return tr("error.backup.setting.entry", "The setting {key} has an entry this version of Open Orbital does not accept.", k)
            }
        }
    }

    /// One action a setting runs, for the device's collector. `name` is what the review shows; `isButton`: a side key or a
    /// device button whose keystroke goes to the app in front (an ordinary point of its own when nothing else reports it).
    struct Site {
        var name: String
        var action: Action
        var isButton = false

        /// A site's name is an identifier that `BackupOwner` reads back and puts into the app's words: never translated.
        static func name(_ parts: String...) -> String { parts.joined(separator: " ") }
    }

    /// A value that passed: what to keep, the actions it runs, and the fields it had that this version does not know.
    struct Normalized {
        var value: BackupValue
        var sites: [Site] = []
        /// Paths of fields left out, relative to the setting (`blocks[0].gestures`).
        var dropped: [String] = []
    }

    /// The longest text of a plain setting (an app's bundle id, a button's action), in Unicode scalars.
    static let textLimit = 255
    /// The most entries of a list setting.
    static let listLimit = 256
    /// The most keys of one pattern for one device that an import takes (layouts of a device, special pairs, apps' focus).
    static let perPatternLimit = 256
    /// The largest JSON value of each pattern, in bytes as compact JSON. A layout as the layout file's limit.
    static let sizeLimits: [String: Int] = [
        "layout.<device>.<layout>": LayoutValidator.maxBytes, "layout.<device>.<layout>@<context>": LayoutValidator.maxBytes,
        "layout.<device>._pinned": 64 * 1024, "layout.<device>._screenKeys": 1024, "blocks.built": 256 * 1024,
        "device.<device>.bridgeAxes": 4 * 1024, "device.<device>.app.<bundle>.bridgeAxes": 4 * 1024,
        "device.<device>.app.<bundle>.streamAxes": 4 * 1024, "recipes.removed": 64 * 1024,
    ]
    /// No names are known while a backup is read: an unknown command or layer only shows as unavailable later, it never
    /// refuses.
    static let noNames = LayoutValidator.KnownNames(commands: [], layers: [], blockKinds: [])

    /// The types a setting may have without a rule of its own.
    static let plainTypes: Set<StoredValueType> = [.bool, .integer, .double]

    /// The patterns of `StoredKeys` that have a rule in `pass` (a test keeps this list and the switch in step).
    static let patternsWithRules: Set<String> = [
        "mode", "general.language", "usageWindow", "bridgeSpeed", "device.spaceMouseWireless.bridgeSpeed", "device.cadMouseProWireless.speed",
        "device.cadMouseProWireless.smoothness", "device.cadMouseProWireless.momentumLength", "device.cadMouseProWireless.acceleration",
        "device.cadMouseProWireless.style", "device.cadMouseProWireless.excludedApps", "recipes.off", "recipes.removed",
        "layout.migrated", "settings.formatVersion", "device.cadMouseProWireless.button.<cadButton>",
        "device.spaceMouseEnterprise.key.<sideKey>", "device.spaceMouseWireless.button.<wirelessButton>",
        "device.<device>.bridgeAxes", "device.<device>.app.<bundle>.bridgeAxes",
        "device.<device>.app.<bundle>.streamAxes", "focus.<device>.app.<bundle>.behaviour",
        "focus.<device>.part.<part>", "focus.<device>.lock", "special.<device>.pair.<first>.<second>", "layout.<device>.<layout>",
        "layout.<device>.<layout>@<context>", "layout.<device>._pinned", "layout.<device>._screenKeys", "blocks.built",
        "device.<addedDevice>.bridgeSpeed", "device.<addedDevice>.pair.<heldKey>.<pressedKey>",
        "device.<device>.app.<bundle>.capSpeed", "special.<device>.pair.<first>.<second>.app.<bundle>",
        "device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>",
    ]

    /// The patterns whose value can hold an action, each with its path into the collector (`Site`). Every other pattern
    /// holds none (`everyActionReachesTheCollector` keeps the two lists whole).
    static let actionPatterns: Set<String> = [
        "device.cadMouseProWireless.button.<cadButton>", "device.spaceMouseEnterprise.key.<sideKey>",
        "device.spaceMouseWireless.button.<wirelessButton>", "special.<device>.pair.<first>.<second>", "layout.<device>.<layout>",
        "layout.<device>.<layout>@<context>", "layout.<device>._pinned", "blocks.built",
        "device.<addedDevice>.pair.<heldKey>.<pressedKey>",
        "special.<device>.pair.<first>.<second>.app.<bundle>", "device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>",
    ]

    // MARK: The check

    /// Checks a value and rebuilds it. The rebuilt value is checked again and must give itself back.
    /// `size`: the value's size in bytes as the file writes it, when known (the size limit then needs no other work).
    static func normalize(key: String, entry: StoredKey, group: BackupGroup, json: Any, size: Int? = nil) throws -> Normalized {
        let first = try pass(key: key, entry: entry, group: group, json: json, size: size)
        switch first.value {
        case .json(let data), .dictionary(let data):
            guard let tree = try? JSONSerialization.jsonObject(with: data),
                  let second = try? pass(key: key, entry: entry, group: group, json: tree),
                  second.value == first.value, second.dropped.isEmpty else {
                throw Problem(code: "not-stable", sentence: tr("error.backup.setting.notStable", "The setting {key} could not be read back as it was checked.",
                                                           ["key": RecipeText.quote(key)]))
            }
            return Normalized(value: first.value, sites: second.sites, dropped: first.dropped)
        default:
            return first
        }
    }

    /// One check of a value: its rule, then the value as this version keeps it.
    static func pass(key: String, entry: StoredKey, group: BackupGroup, json: Any, size: Int? = nil) throws -> Normalized {
        let quotedKey = RecipeText.quote(key)
        func bad(_ why: Refusal = .value) -> Problem { Problem(code: why.code, sentence: why.sentence(key: quotedKey)) }
        guard let plain = BackupValue(json: json, type: entry.type) else { throw bad(.wrongType) }
        // Every text, alone or in a list: the text rule and a length limit.
        func checkText(_ text: String) throws {
            guard !RecipeText.breaksRule(text) else { throw bad(.badCharacter) }
            guard text.unicodeScalars.count <= textLimit else { throw bad(.textLength(textLimit)) }
        }
        if case .string(let text) = plain { try checkText(text) }
        if case .stringList(let list) = plain {
            guard list.count <= listLimit else { throw bad(.tooMany(listLimit)) }
            guard Set(list).count == list.count else { throw bad(.duplicate) }
            for item in list { try checkText(item) }
        }
        // A JSON value: within its size, before anything reads it.
        if [.json, .dictionary].contains(entry.type) {
            let limit = sizeLimits[entry.pattern] ?? 0
            let tooBig = bad(.tooBig(limit))
            guard JSONSerialization.isValidJSONObject(json) else { throw tooBig }
            if let size { guard size <= limit else { throw tooBig } }
            else { guard let data = try? JSONSerialization.data(withJSONObject: json), data.count <= limit else { throw tooBig } }
        }
        let device: String
        if case .device(let name) = group { device = name } else { device = "" }

        func choice(_ allowed: [String]) throws {
            guard case .string(let text) = plain, allowed.contains(text) else { throw bad() }
        }
        func range(_ range: ClosedRange<Double>) throws {
            guard case .double(let number) = plain, range.contains(number) else { throw bad(.numberRange) }
        }
        func bundleID(_ text: String) -> Bool { StoredKeys.isDotted(Substring(text), maxLength: 155) }
        /// The last part of the key (`esc`, `middle`).
        let last = key.split(separator: ".").last.map(String.init) ?? ""

        switch entry.pattern {
        case "mode": try choice(AppMode.allCases.map(\.rawValue))
        case "general.language":
            guard case .string(let text) = plain, LanguageTag.normalized(text) == text else { throw bad() }
        case "usageWindow": try choice(UsageWindow.allCases.map(\.rawValue))
        case "bridgeSpeed", "device.spaceMouseWireless.bridgeSpeed", "device.<addedDevice>.bridgeSpeed", "device.cadMouseProWireless.speed",
             "device.<device>.app.<bundle>.capSpeed": try range(0.25...4)
        case "device.cadMouseProWireless.smoothness", "device.cadMouseProWireless.momentumLength",
             "device.cadMouseProWireless.acceleration":
            try range(0...1)
        case "device.cadMouseProWireless.style": try choice(ScrollStyle.allCases.map(\.rawValue))
        case "device.cadMouseProWireless.excludedApps":
            guard case .stringList(let list) = plain, list.allSatisfy(bundleID) else { throw bad(.notAnApp) }
        case "recipes.off":
            guard case .stringList(let list) = plain, list.allSatisfy({ RecipeValidator.isRecipeID($0) }) else {
                throw bad(.notRecipeID)
            }
        case "recipes.removed": return try removedRecipes(json, bad: bad)
        case "layout.migrated": guard case .integer(let value) = plain, value >= 0 else { throw bad() }
        case "settings.formatVersion": guard case .integer(let value) = plain, value >= 1 else { throw bad() }
        case "device.cadMouseProWireless.button.<cadButton>", "device.spaceMouseEnterprise.key.<sideKey>":
            // What the settings write: `default`, `none` or a shortcut in lower case.
            guard case .string(let text) = plain, ButtonAction(text: text).text == text else { throw bad(.action) }
            let name = entry.pattern.hasPrefix("device.spaceMouseEnterprise.key.")
                ? Site.name("side key", last) : Site.name("button", last)
            return Normalized(value: plain, sites: buttonSites(ButtonAction(text: text), name: name))
        case "device.spaceMouseWireless.button.<wirelessButton>":
            guard case .string(let text) = plain, WirelessButtonAction(text: text).text == text else { throw bad(.action) }
            guard case .action(let action) = WirelessButtonAction(text: text) else { return Normalized(value: plain) }
            return Normalized(value: plain, sites: buttonSites(action, name: Site.name("button", last)))
        case "device.<device>.bridgeAxes", "device.<device>.app.<bundle>.bridgeAxes": return try bridgeAxes(json, bad: bad)
        case "device.<device>.app.<bundle>.streamAxes": return try streamAxes(json, bad: bad)
        case "focus.<device>.app.<bundle>.behaviour": try choice(FocusBehaviour.allCases.map(\.rawValue))
        case "focus.<device>.part.<part>":
            guard case .string(let text) = plain, text == PartFocus.follow.text || bundleID(text) else { throw bad() }
        case "focus.<device>.lock":
            guard case .stringList(let list) = plain, list.allSatisfy({ FocusPart(rawValue: $0) != nil }) else { throw bad() }
        case "special.<device>.pair.<first>.<second>":
            let pairText = String(key.dropFirst(SpecialActions.pairPrefix(device: device).count))
            guard let pair = SpecialPair(text: pairText), pair.isValid else { throw bad(.pairOfKeys) }
            guard case .string(let text) = plain else { throw bad() }
            let action = try layoutRules { try RecipeValidator.readAction(text, field: "action", rules: .layout) }
            let sites = action == .nothing ? [] : [Site(name: Site.name("pair", pair.first.rawValue + "+" + pair.second.rawValue), action: action)]
            return Normalized(value: plain, sites: sites)
        case "special.<device>.pair.<first>.<second>.app.<bundle>", "device.<addedDevice>.pair.<heldKey>.<pressedKey>.app.<bundle>":
            // One app's pair: the pair as the device's own form checks it, and the app's id after it.
            let special = entry.pattern.hasPrefix(SpecialActions.prefix)
            let prefix = special ? SpecialActions.pairPrefix(device: device) : DevicePairs.prefix(device: device)
            guard let pair = DevicePairs.appPair(String(key.dropFirst(prefix.count)))?.0, pair.first != pair.second,
                  !special || SpecialPair(text: pair.text)?.isValid == true else { throw bad(.pairOfKeys) }
            guard case .string(let text) = plain else { throw bad() }
            let action = try layoutRules { try RecipeValidator.readAction(text, field: "action", rules: .layout) }
            let sites = action == .nothing ? [] : [Site(name: tr("backup.site.pair", "pair {first}+{second}", ["first": pair.first, "second": pair.second]), action: action)]
            return Normalized(value: plain, sites: sites)
        case "device.<addedDevice>.pair.<heldKey>.<pressedKey>":
            // Which keys the device has is its recipe's: a pair it doesn't allow is stored and does nothing (`DevicePairs`).
            let pairText = String(key.dropFirst(DevicePairs.prefix(device: device).count))
            guard let pair = KeyPair(text: pairText), pair.first != pair.second else { throw bad(.pairOfKeys) }
            guard case .string(let text) = plain else { throw bad() }
            let action = try layoutRules { try RecipeValidator.readAction(text, field: "action", rules: .layout) }
            let sites = action == .nothing ? [] : [Site(name: tr("backup.site.pair", "pair {first}+{second}", ["first": pair.first, "second": pair.second]), action: action)]
            return Normalized(value: plain, sites: sites)
        case "layout.<device>.<layout>", "layout.<device>.<layout>@<context>":
            let id = String(key.dropFirst(LayoutStore.prefix.count + device.count + 1))
            return try layoutRules { try storedLayout(json, device: device, id: id) }
        case "layout.<device>._pinned":
            return try layoutRules {
                guard let list = json as? [Any] else { throw RecipeError.wrongType("value") }
                guard list.count <= LayoutValidator.maxBlocks else { throw RecipeError.tooMany("value", max: LayoutValidator.maxBlocks) }
                var reader = LayoutValidator.Reader(known: noNames)
                var taken = Set<Int>()
                for (index, item) in list.enumerated() {
                    guard let object = item as? [String: Any] else { throw RecipeError.wrongType("[\(index)]") }
                    _ = try reader.readBlock(RecipeValidator.Fields(object, path: "[\(index)]"), taken: &taken)
                }
                let blocks = try decode([Block].self, json)
                let sites = LayoutValidator.sites(blocks: blocks, keys: [:], library: []).map { Site(name: Site.name("pinned", $0.name), action: $0.action) }
                return Normalized(value: .json(try encode(blocks)), sites: sites, dropped: unknownFields(json, .list(blockShape)))
            }
        case "layout.<device>._screenKeys":
            guard let object = json as? [String: Any] else { throw bad(.wrongType) }
            var chosen: [String: String] = [:]
            for (name, value) in object {
                guard ScreenKeys.names.contains(name), let layer = value as? String,
                      layer.isEmpty || RecipeValidator.matches(layer, RecipeValidator.layerPattern) else { throw bad() }
                chosen[name] = layer
            }
            return Normalized(value: .json(BackupJSON.canonical(chosen)))
        case "blocks.built":
            return try layoutRules {
                guard let list = json as? [Any] else { throw RecipeError.wrongType("value") }
                guard list.count <= LayoutValidator.maxBuiltBlocks else {
                    throw RecipeError.tooMany("value", max: LayoutValidator.maxBuiltBlocks)
                }
                var reader = LayoutValidator.Reader(known: noNames)
                var ids = Set<String>()
                for (index, item) in list.enumerated() {
                    guard let object = item as? [String: Any] else { throw RecipeError.wrongType("[\(index)]") }
                    let block = try reader.readBuilt(RecipeValidator.Fields(object, path: "[\(index)]"))
                    guard ids.insert(block.id).inserted else { throw RecipeError.duplicate(block.id, at: "[\(index)].id") }
                }
                let library = try decode([BuiltBlock].self, json)
                let sites = LayoutValidator.sites(blocks: [], keys: [:], library: library).map { Site(name: $0.name, action: $0.action) }
                return Normalized(value: .json(try encode(library)), sites: sites, dropped: unknownFields(json, .list(builtShape)))
            }
        default:
            // A setting with no rule of its own may only be a switch or a number (the type check has done both, and a
            // number is finite). Text or JSON without a rule is never imported: a new entry of `StoredKeys` needs a rule
            // here first (`everyTextOrJSONSettingHasARule`).
            guard plainTypes.contains(entry.type) else {
                throw Problem(code: "no-rule", sentence: tr("error.backup.setting.noRule", "This version of Open Orbital can't check the setting {key} yet.",
                                                           ["key": quotedKey]))
            }
        }
        return Normalized(value: plain)
    }

    /// A side key's or a button's keystroke: to the app in front.
    static func buttonSites(_ action: ButtonAction, name: String) -> [Site] {
        guard case .shortcut(let shortcut) = action else { return [] }
        return [Site(name: name, action: .keystroke(shortcut.description, .frontApp), isButton: true)]
    }

    /// Runs a check that throws `RecipeError` (the layout validator's), as a `Problem` worded for a layout.
    static func layoutRules<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let error as RecipeError {
            let at = error.path.map { " (at \(RecipeText.excerpt($0)))" } ?? ""
            throw Problem(code: error.code, sentence: RecipeText.cleaned(error.description(for: .layout) + at))
        }
    }

    /// The app's own decoder on the checked value.
    static func decode<T: Decodable>(_ type: T.Type, _ json: Any, storedID: String? = nil) throws -> T {
        let decoder = JSONDecoder()
        if let storedID { decoder.userInfo[Layout.storedIDKey] = storedID }
        guard let data = try? JSONSerialization.data(withJSONObject: json), let value = try? decoder.decode(type, from: data) else {
            throw RecipeError.wrongType("value")
        }
        return value
    }

    /// The app's own encoder, keys sorted (`BackupJSON.canonical`).
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        guard let data = try? JSONEncoder().encode(value), let tree = try? JSONSerialization.jsonObject(with: data) else {
            throw RecipeError.wrongType("value")
        }
        return BackupJSON.canonical(tree)
    }

    // MARK: Values with a shape

    /// A stored layout: the layout file's rules, plus its id is the one in its stored name (a context layout, `<app layout
    /// id>@<context>`, is stored without an id; one it has must be that), its device is the one in that name, `layer` is a
    /// boolean, a layer has no app, a context layout is one (`LayoutContext.isContextLayout`), and its `version` is one this
    /// app reads.
    static func storedLayout(_ json: Any, device: String, id: String) throws -> Normalized {
        guard let object = json as? [String: Any] else { throw RecipeError.wrongType("value") }
        let top = RecipeValidator.Fields(object, path: "")
        if let value = object["version"], !(value is NSNull) {
            guard let version = RecipeValidator.Fields.int(value), version >= 1 else { throw RecipeError.wrongType("version") }
            guard version <= Layout.currentVersion else { throw RecipeError.newerVersion(version) }
        }
        let isContext = LayoutContext.isContextLayoutID(id)
        if let storedID = try top.optionalString("id") {
            guard storedID == id else { throw RecipeError.badValue("id", storedID) }
        } else if !isContext {
            throw RecipeError.missing("id")
        }
        let storedDevice = try top.string("device")
        guard storedDevice == device else { throw RecipeError.badValue("device", storedDevice) }
        let isLayer = try top.optionalBool("layer") ?? false
        let context = try top.optionalString("context")
        if isContext {
            guard let context, id.hasSuffix(String(LayoutContext.separator) + context) else {
                throw RecipeError.badValue("context", context ?? "")
            }
        } else if context != nil {
            throw RecipeError.badValue("context", context ?? "")
        }
        if isLayer, object["app"] != nil, !(object["app"] is NSNull) { throw RecipeError.badValue("app", object["app"] as? String ?? "") }
        var reader = LayoutValidator.Reader(known: noNames)
        _ = try reader.read(top)
        let layout = try decode(Layout.self, json, storedID: id)
        guard layout.id == id, layout.device == device, !isContext || LayoutContext.isContextLayout(layout) else {
            throw RecipeError.badValue("id", layout.id)
        }
        // Keys of the layout of a risky app go to that app when they name the app in front: the layout is shown only while
        // it is in front.
        let home = layout.app.flatMap { RiskyTargets.app($0) != nil ? $0 : nil }
        let sites = LayoutValidator.sites(blocks: layout.blocks, keys: layout.keys, library: []).map { site -> Site in
            var action = site.action
            if let home, case .keystroke(let keys, .frontApp) = action { action = .keystroke(keys, .app(home)) }
            return Site(name: Site.name(id, site.name), action: action)
        }
        return Normalized(value: .json(try encode(layout)), sites: sites, dropped: unknownFields(json, layoutShape))
    }

    /// `BridgeAxes`, as its decoder reads it, with every speed in 0.25 … 4; kept with the movements in their own order.
    static func bridgeAxes(_ json: Any, bad: (Refusal) -> Problem) throws -> Normalized {
        guard let axes = try? decode(BridgeAxes.self, json) else { throw bad(.axes) }
        guard axes.settings.values.allSatisfy({ (0.25...4).contains($0.speed) }) else { throw bad(.speed) }
        if let list = (json as? [String: Any])?["settings"] as? [Any], list.count > 2 * BridgeMovement.allCases.count {
            throw bad(.onePerMovement)
        }
        var list: [Any] = []
        for movement in BridgeMovement.allCases {
            guard let setting = axes.settings[movement] else { continue }
            list += [movement.rawValue, ["source": setting.source.rawValue, "invert": setting.invert, "speed": setting.speed] as [String: Any]]
        }
        return Normalized(value: .json(BackupJSON.canonical(["settings": list])), dropped: unknownFields(json, axesShape))
    }

    /// `StreamAxes`, checked and kept as `bridgeAxes` is.
    static func streamAxes(_ json: Any, bad: (Refusal) -> Problem) throws -> Normalized {
        guard let axes = try? decode(StreamAxes.self, json) else { throw bad(.axes) }
        guard axes.settings.values.allSatisfy({ StreamAxisSetting.speeds.contains($0.speed) }) else { throw bad(.speed) }
        if let list = (json as? [String: Any])?["settings"] as? [Any], list.count > 2 * StreamAxis.allCases.count {
            throw bad(.onePerMovement)
        }
        var list: [Any] = []
        for axis in StreamAxis.allCases {
            guard let setting = axes.settings[axis] else { continue }
            list += [axis.rawValue, ["source": setting.source.rawValue, "invert": setting.invert, "speed": setting.speed] as [String: Any]]
        }
        return Normalized(value: .json(BackupJSON.canonical(["settings": list])), dropped: unknownFields(json, axesShape))
    }

    /// `recipes.removed` (ruling 9): at most 100 entries, recipe id → `{ name, kind, module (kind app) or prefix (kind
    /// icons), date }`, as `RemovedRecipeRecord` reads them. Other fields are dropped.
    static func removedRecipes(_ json: Any, bad: (Refusal) -> Problem) throws -> Normalized {
        guard let entries = json as? [String: Any] else { throw bad(.wrongType) }
        guard entries.count <= RemovedRecipeRecord.limit else { throw bad(.tooMany(RemovedRecipeRecord.limit)) }
        var out: [String: Any] = [:]
        for (id, value) in entries {
            guard RecipeValidator.isRecipeID(id), let fields = value as? [String: Any],
                  let name = fields["name"] as? String, !RecipeText.breaksRule(name), (1...80).contains(name.unicodeScalars.count),
                  let kind = (fields["kind"] as? String).flatMap(RemovedRecipeRecord.Kind.init(rawValue:)),
                  let date = fields["date"] as? String, Backup.date(fromText: date) != nil else { throw bad(.entry) }
            let part = kind == .app ? "module" : "prefix"
            guard let named = fields[part] as? String, RemovedRecipeRecord.isUsable(named) else { throw bad(.entry) }
            out[id] = ["name": name, "kind": kind.rawValue, part: named, "date": date]
        }
        return Normalized(value: .dictionary(BackupJSON.canonical(out)), dropped: unknownFields(json, removedShape))
    }

    /// `shortcuts.json`: at most 64 KB, a JSON object of command id → a shortcut `KeyShortcut` reads (what `ShortcutMap`
    /// takes), at most 200 entries. Nil when it is not one.
    static func shortcuts(_ text: String) -> [String: String]? {
        let data = Data(text.utf8)
        guard data.count <= Backup.maxShortcutsBytes, RecipeValidator.depth(of: data) <= 2, !data.starts(with: [0xEF, 0xBB, 0xBF]),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object.count <= 200 else { return nil }
        var out: [String: String] = [:]
        for (id, value) in object {
            guard let shortcut = value as? String, RecipeValidator.matches(id, RecipeValidator.commandPattern),
                  !RecipeText.breaksRule(shortcut), shortcut.count <= 40, KeyShortcut(shortcut) != nil else { return nil }
            out[id] = shortcut
        }
        return out
    }

    // MARK: Sensitive points

    /// The points of every action of the settings, through the one collector: per device, every action of its layouts,
    /// pinned blocks, special actions, side keys and buttons together (so a chain over several settings, and the note for
    /// paste and Return in front, are found); the built blocks' library on its own. A side key's or button's keystroke to
    /// the app in front that the collector reports nothing for is an ordinary point of its own.
    static func points(devices: [String: [Site]], library: [Site]) -> [Backup.Point] {
        var out: [Backup.Point] = []
        for device in devices.keys.sorted(by: Backup.utf8Less) {
            out += collect(devices[device]!).map { Backup.Point(subject: .device(device), point: $0) }
        }
        out += collect(library).map { Backup.Point(subject: .setting(BuiltBlockLibrary.key), point: $0) }
        return out
    }

    static func collect(_ sites: [Site]) -> [SensitivePoint] {
        guard !sites.isEmpty else { return [] }
        var collector = SensitivePointCollector(ownApp: nil, homeApp: nil)
        for site in sites { collector.add(site.action, command: site.name) }
        var points = collector.points()
        // Which keys the collector already names in a point.
        var named = Set<String>()
        for point in points {
            switch point {
            case .typesIntoRiskyApp(let command, _, _), .keystrokeToOtherApp(let command, _, _): named.insert(command)
            case .canPasteAndRun(_, let steps), .pasteAndRunInFront(let steps): named.formUnion(steps.map(\.command))
            default: break
            }
        }
        for site in sites where site.isButton && !named.contains(site.name) {
            guard case .keystroke(let keys, .frontApp) = site.action else { continue }
            points.append(.keystrokeToOtherApp(command: site.name, keys: keys, target: BackupOwner.frontApp))
        }
        // The collector's order: risky, then ordinary, then notes.
        return points.enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
    }

    // MARK: Fields this version knows

    indirect enum Shape: Sendable {
        case leaf
        case object([String: Shape])
        /// An object whose keys the file chooses, each value of one shape.
        case map(Shape)
        case list(Shape)
    }

    static let builtShape = Shape.object([
        "id": .leaf, "name": .leaf, "app": .leaf, "size": .leaf,
        "icon": .object(["source": .leaf, "weight": .leaf, "size": .leaf, "colour": .leaf]),
        "text": .object(["label": .leaf, "size": .leaf, "bold": .leaf, "place": .leaf, "colour": .leaf]),
        "tile": .object(["background": .leaf, "outline": .leaf, "outlineColour": .leaf, "corners": .leaf]),
        "behaviour": .object(["action": .leaf, "pressed": .leaf, "active": .leaf]),
    ])
    static let blockShape = Shape.object(["kind": .leaf, "keys": .list(.leaf), "actions": .map(.leaf), "labels": .map(.leaf),
                                          "built": builtShape])
    static let layoutShape = Shape.object(["version": .leaf, "id": .leaf, "name": .leaf, "device": .leaf, "app": .leaf,
                                           "context": .leaf, "layer": .leaf, "blocks": .list(blockShape), "keys": .map(.leaf)])
    static let axesShape = Shape.object(["settings": .list(.object(["source": .leaf, "invert": .leaf, "speed": .leaf]))])
    static let removedShape = Shape.map(.object(["name": .leaf, "kind": .leaf, "module": .leaf, "prefix": .leaf, "date": .leaf]))

    /// The paths of fields `value` has that `shape` does not know (a known field of the wrong type is the checks' to refuse).
    static func unknownFields(_ value: Any, _ shape: Shape, path: String = "") -> [String] {
        func join(_ name: String) -> String { path.isEmpty ? name : path + "." + name }
        switch shape {
        case .leaf: return []
        case .object(let fields):
            guard let object = value as? [String: Any] else { return [] }
            return object.keys.sorted(by: Backup.utf8Less).flatMap { name -> [String] in
                guard let inner = fields[name] else { return [join(RecipeText.excerpt(name))] }
                return unknownFields(object[name]!, inner, path: join(name))
            }
        case .map(let inner):
            guard let object = value as? [String: Any] else { return [] }
            return object.keys.sorted(by: Backup.utf8Less).flatMap { unknownFields(object[$0]!, inner, path: join(RecipeText.excerpt($0))) }
        case .list(let inner):
            guard let list = value as? [Any] else { return [] }
            return list.enumerated().flatMap { unknownFields($0.element, inner, path: path + "[\($0.offset)]") }
        }
    }
}
