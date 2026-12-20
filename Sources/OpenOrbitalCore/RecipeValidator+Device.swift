import Foundation

// The validator's branch for kind `device` (docs/history/DESIGN-device-recipe.md: the "Kind `device`" table, "How the validator
// enforces the device rules", and both "Rulings" sections). Every rule there has a refusal here and a test in
// `DeviceRecipeTests`.

extension RecipeValidator {
    static let settingsKeyPattern = "[a-z][A-Za-z0-9-]{0,39}"
    static let hexPattern = "0x[0-9A-F]{4}"
    static let driverPattern = "[a-z][a-z0-9-]{0,31}"
    static let lightPattern = "[a-z][A-Za-z0-9]{0,23}"
    static let keyPattern = "[a-z][A-Za-z0-9]{0,31}"
    static let drawingPattern = "[a-z][a-z0-9-]{0,23}"
    static let languagePattern = "[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2})?"
    /// The built-in devices' settings keys: only the app's own recipes may use them.
    public static let builtInSettingsKeys: Set<String> = ["spaceMouseEnterprise", "cadMouseProWireless", "spaceMouseWireless"]
    /// The most keys a device recipe may have ("Add a Device…" stops teaching there).
    public static let maxKeys = 128
    static let maxPairs = 16, maxReports = 16, maxDrawings = 4, maxDetails = 400
    static let maxPathCharacters = 8_000, maxPathNumbers = 2_000, maxDrawingNumbers = 40_000
    static let maxLanguages = 40, maxTranslations = 1_000

    static func readDevice(_ top: Fields, header: RecipeHeader) throws -> (DeviceRecipe, [SensitivePoint]) {
        let brand = try top.text("brand", min: 1, max: 40)

        let settingsKey = try top.string("settingsKey")
        guard matches(settingsKey, settingsKeyPattern) else { throw RecipeError.badValue("settingsKey", settingsKey) }
        if settingsKey == "other" || matches(settingsKey, "3dconnexion-[0-9A-Fa-f]{4}")
            || (builtInSettingsKeys.contains(settingsKey) && !header.id.hasPrefix(reservedPrefix)) {
            throw RecipeError.reservedSettingsKey(settingsKey)
        }

        let match = try readMatch(top)
        var points = SensitivePointCollector(ownApp: nil, homeApp: nil)

        let driverName = try top.optionalString("driver")
        if let driverName, !matches(driverName, driverPattern) { throw RecipeError.badValue("driver", driverName) }
        let driver = driverName.flatMap(DeviceDrivers.driver(named:))
        if let driver, !driver.accepts.contains(where: { $0.accepts(match) }) {
            throw RecipeError.wrongDevice(driver: driver.name, match: match.text)
        }
        if let driverName, driver == nil { points.add(.unknownDriver(driverName)) }
        /// A part that needs a driver: a known driver must provide it; with an unknown driver it counts as absent; with
        /// none it is refused.
        func needsDriver(_ what: String, at field: String, provided: (DeviceDrivers.Driver) -> Bool) throws {
            if let driver { guard provided(driver) else { throw RecipeError.needsDriver(what, at: field) } }
            else if driverName == nil { throw RecipeError.needsDriver(what, at: field) }
        }

        var has = DeviceRecipe.Has()
        if let fields = try top.optionalObject("has") {
            if let screen = try fields.optionalObject("screen") {
                let value = try readScreen(screen)
                try needsDriver("screen of \(value.width)×\(value.height)", at: fields.path("screen")) { $0.screen.map { $0 == (value.width, value.height) } ?? false }
                has.screen = value
            }
            if let cap = try fields.optionalObject("cap") {
                let list = try cap.array("axes")
                guard (1...6).contains(list.count) else { throw RecipeError.badDevice(cap.path("axes"), tr("error.recipe.device.capAxes", "a cap has 1 to 6 axes")) }
                var axes: [CapAxis] = []
                for (index, item) in list.enumerated() {
                    guard let name = item as? String else { throw RecipeError.wrongType(cap.path("axes[\(index)]")) }
                    guard let axis = CapAxis(rawValue: name) else { throw RecipeError.badValue(cap.path("axes[\(index)]"), name) }
                    guard !axes.contains(axis) else { throw RecipeError.duplicate(name, at: cap.path("axes[\(index)]")) }
                    axes.append(axis)
                }
                has.cap = axes
            }
            if let lights = try fields.optionalArray("lights") {
                guard (1...8).contains(lights.count) else { throw RecipeError.badDevice(fields.path("lights"), tr("error.recipe.device.lights", "a device has 1 to 8 lights")) }
                for (index, item) in lights.enumerated() {
                    guard let light = item as? String else { throw RecipeError.wrongType(fields.path("lights[\(index)]")) }
                    guard matches(light, lightPattern) else { throw RecipeError.badValue(fields.path("lights[\(index)]"), light) }
                    guard !has.lights.contains(light) else { throw RecipeError.duplicate(light, at: fields.path("lights[\(index)]")) }
                    try needsDriver("light \(light)", at: fields.path("lights[\(index)]")) { $0.lights.contains(light) }
                    has.lights.append(light)
                }
            }
            // A pointer or a wheel only through a driver this app has and that provides it: an unknown driver does not
            // count as one here (stage D ruling: the has.pointer rule applies to every recipe).
            has.pointer = try fields.optionalBool("pointer") ?? false
            if has.pointer, driver?.pointer != true { throw RecipeError.needsDriver("pointer", at: fields.path("pointer")) }
            has.wheel = try fields.optionalBool("wheel") ?? false
            if has.wheel, driver?.wheel != true { throw RecipeError.needsDriver("wheel", at: fields.path("wheel")) }
            has.battery = try fields.optionalBool("battery") ?? false
        }
        // `has` never claims less than a known driver provides for a pointer or a wheel (A2 review, V3): those are read by
        // the driver, and the input rule below depends on them.
        if let driver {
            if driver.pointer, !has.pointer { throw RecipeError.badDevice("has.pointer", tr("error.recipe.device.driverPointer", "the driver {driver} provides a pointer", ["driver": driver.name])) }
            if driver.wheel, !has.wheel { throw RecipeError.badDevice("has.wheel", tr("error.recipe.device.driverWheel", "the driver {driver} provides a wheel", ["driver": driver.name])) }
        }

        // Keys first without their input rules (`canHold` needs the input, the input needs the keys).
        let keyList = try top.optionalArray("keys") ?? []
        guard keyList.count <= maxKeys else { throw RecipeError.tooMany("keys", max: maxKeys) }
        var keys: [DeviceRecipe.Key] = []
        var cells = Set<Int>(), shows = Set<String>()
        for (index, item) in keyList.enumerated() {
            let fields = try top.object(item, "keys[\(index)]")
            let key = try readKey(fields, screen: has.screen, points: &points)
            guard !keys.contains(where: { $0.id == key.id }) else { throw RecipeError.duplicate(key.id, at: fields.path("id")) }
            if let cell = key.cell, !cells.insert(cell).inserted { throw RecipeError.badDevice(fields.path("cell"), tr("error.recipe.device.cellTaken", "another key is under cell {cell}", ["cell": String(cell)])) }
            if let screen = key.shows, !shows.insert(screen).inserted { throw RecipeError.badDevice(fields.path("shows"), tr("error.recipe.device.screenTaken", "another key shows {screen}", ["screen": RecipeText.quote(screen)])) }
            keys.append(key)
        }
        let keyIDs = Set(keys.map(\.id))
        func known(_ id: String, _ field: String) throws {
            guard keyIDs.contains(id) else { throw RecipeError.badDevice(field, tr("error.recipe.device.noKey", "the recipe has no key {id}", ["id": RecipeText.quote(id)])) }
        }

        var input: DeviceRecipe.Input?
        if let fields = try top.optionalObject("input") {
            // A pointer device is read by a core driver: a recipe can't read a mouse.
            guard !has.pointer && !has.wheel && !(driver?.pointer ?? false) && !(driver?.wheel ?? false) else { throw RecipeError.badDevice("input", tr("error.recipe.device.readByDriver", "a device with a pointer or a wheel is read by its driver, so the recipe can't say how to read it")) }
            // Without a usage page the match takes every interface of the device, a keyboard or mouse one included. Only
            // a known driver, which reads the device itself, may leave it out, as the first Enterprise recipe did
            // (DESIGN-device-recipe.md, ruling 1; A6 review, V2).
            guard match.usagePage != nil || driver != nil else {
                throw RecipeError.badDevice("match.usagePage", tr("error.recipe.device.inputNeedsInterface", "a recipe with input names the interface it reads"))
            }
            input = try readInput(fields, cap: has.cap, known: known)
            points.add(.readsDevice(match: match.text))
        }
        if has.battery, !(input?.reports.contains { $0.battery != nil } ?? false) {
            try needsDriver("battery", at: "has.battery") { $0.battery }
        }
        let bitKeys = Set(input?.reports.flatMap { $0.bits.map(\.key) } ?? [])
        for (index, key) in keys.enumerated() where key.canHold && !bitKeys.contains(key.id) {
            throw RecipeError.badDevice("keys[\(index)].canHold", tr("error.recipe.device.holdNeedsBits", "the key {id} can only be held when a bits list of input reads it", ["id": RecipeText.quote(key.id)]))
        }

        let pairList = try top.optionalArray("pairs") ?? []
        guard pairList.count <= maxPairs else { throw RecipeError.tooMany("pairs", max: maxPairs) }
        var pairs: [DeviceRecipe.Pair] = []
        for (index, item) in pairList.enumerated() {
            let fields = try top.object(item, "pairs[\(index)]")
            let first = try fields.string("first"), second = try fields.string("second")
            try known(first, fields.path("first")); try known(second, fields.path("second"))
            guard first != second else { throw RecipeError.badDevice(fields.path("second"), tr("error.recipe.device.pairTwoKeys", "a pair has two different keys")) }
            guard keys.first(where: { $0.id == first })?.canHold == true else {
                throw RecipeError.badDevice(fields.path("first"), tr("error.recipe.device.cannotHold", "the key {id} can't be held (it has no canHold)", ["id": RecipeText.quote(first)]))
            }
            guard !pairs.contains(where: { $0.first == first && $0.second == second }) else { throw RecipeError.duplicate("\(first)+\(second)", at: fields.prefix) }
            let name = "pair \(first)+\(second)"
            let run = try parseDeviceAction(try fields.string("run"), field: fields.path("run"), allowOwn: false)
            points.add(run, command: name)
            pairs.append(.init(first: first, second: second, run: run))
        }

        let drawings = try readDrawings(top, known: known)
        let recipe = DeviceRecipe(header: header, brand: brand, settingsKey: settingsKey, match: match, driver: driverName, has: has,
                                  keys: keys, pairs: pairs, input: input, drawings: drawings, translations: [:])
        var result = recipe
        result.translations = try readTranslations(top, recipe: .device(recipe)) {
            .badDevice($0, tr("error.recipe.device.noSuchText", "the recipe has no such text to translate"))
        }
        return (result, points.points())
    }

    // MARK: Match

    static func readMatch(_ top: Fields) throws -> DeviceRecipe.Match {
        guard let fields = try top.optionalObject("match") else { throw RecipeError.missing("match") }
        func hex(_ key: String, required: Bool) throws -> Int? {
            guard required || fields.dictionary[key] != nil else { return nil }
            let text = try fields.string(key)
            guard matches(text, hexPattern), let value = Int(text.dropFirst(2), radix: 16) else { throw RecipeError.badValue(fields.path(key), text) }
            return value
        }
        let vendor = try hex("vendorId", required: true)!, product = try hex("productId", required: true)!
        for (key, value) in [("vendorId", vendor), ("productId", product)] where value == 0 || value == 0xFFFF {
            throw RecipeError.badValue(fields.path(key), String(format: "0x%04X", value))
        }
        // Never an Apple device, by its USB or its Bluetooth vendor id (stage D review).
        if DeviceInterfaceCheck.appleVendorIDs.contains(vendor) { throw RecipeError.appleDevice(String(format: "0x%04X", vendor)) }
        let match = DeviceRecipe.Match(vendorID: vendor, productID: product, usagePage: try hex("usagePage", required: false),
                                       usage: try hex("usage", required: false))
        // A usage means nothing without its page (A2 review, V2).
        if match.usage != nil, match.usagePage == nil { throw RecipeError.badDevice(fields.path("usage"), tr("error.recipe.device.usageNeedsPage", "a usage needs its usagePage")) }
        // Never a keyboard, keypad or mouse: generic desktop pointer (1), mouse (2), keyboard (6), keypad (7); the keyboard page;
        // and the generic desktop page without a usage, which would take every interface on it, keyboard and mouse included.
        // The digitizer page (0x000D: pens and touch surfaces) is refused like the keyboard page (A6 review, V2).
        let shown = match.text + (match.usage.map { String(format: " usage 0x%04X", $0) } ?? "")
        if match.usagePage == 0x0007 || match.usagePage == 0x000D || (match.usagePage == 0x0001 && match.usage == nil)
            || (match.usagePage == 0x0001 && [0x0001, 0x0002, 0x0006, 0x0007].contains(match.usage ?? -1)) {
            throw RecipeError.readsKeyboardOrMouse(shown)
        }
        // Never a security key, a phone keypad, a Unicode or Braille keyboard or a card reader, by the page alone (release
        // review, 2026-12-20: the reviewer's guide said the validator refused these; only the connected device's check did).
        if let page = match.usagePage, DeviceInterfaceCheck.protectedPages.contains(page) {
            throw RecipeError.readsProtectedDevice(shown)
        }
        return match
    }

    // MARK: Screen

    static func readScreen(_ fields: Fields) throws -> DeviceRecipe.Screen {
        let width = try fields.int("width", in: 1...2048), height = try fields.int("height", in: 1...2048)
        guard let cellFields = try fields.optionalObject("cell") else { throw RecipeError.missing(fields.path("cell")) }
        let cell = DeviceRecipe.Screen.Cell(width: try cellFields.int("width", in: 1...2048), height: try cellFields.int("height", in: 1...2048),
                                            gapX: try cellFields.int("gapX", in: 0...256), gapY: try cellFields.int("gapY", in: 0...256))
        let groupList = try fields.array("groups")
        guard (1...8).contains(groupList.count) else { throw RecipeError.badDevice(fields.path("groups"), tr("error.recipe.device.screenGroups", "a screen has 1 to 8 groups")) }
        var groups: [DeviceRecipe.Screen.Group] = []
        for (index, item) in groupList.enumerated() {
            let group = try fields.object(item, fields.path("groups[\(index)]"))
            let rowList = try group.array("rows")
            guard (1...4).contains(rowList.count) else { throw RecipeError.badDevice(group.path("rows"), tr("error.recipe.device.groupRows", "a group has 1 to 4 rows")) }
            let rows: [[Int]] = try rowList.enumerated().map { n, row in
                guard let list = row as? [Any] else { throw RecipeError.wrongType(group.path("rows[\(n)]")) }
                guard (1...6).contains(list.count) else { throw RecipeError.badDevice(group.path("rows[\(n)]"), tr("error.recipe.device.rowCells", "a row has 1 to 6 cells")) }
                return try list.enumerated().map { m, value in
                    guard let number = Fields.int(value) else { throw RecipeError.wrongType(group.path("rows[\(n)][\(m)]")) }
                    return number
                }
            }
            groups.append(.init(x: try group.int("x", in: 0...4096), y: try group.int("y", in: 0...4096), rows: rows))
        }
        let screen = DeviceRecipe.Screen(width: width, height: height, cell: cell, groups: groups)
        let numbers = groups.flatMap { $0.rows.flatMap { $0 } }
        guard numbers.count <= 64, numbers.sorted() == Array(1...numbers.count) else {
            throw RecipeError.badDevice(fields.path("groups"), tr("error.recipe.device.cellNumbers", "the cells must be numbered 1 to n (at most 64), each once"))
        }
        var rects: [(Int, Int, Int, Int)] = []
        for number in 1...numbers.count {
            let r = screen.rect(ofCell: number)!
            guard r.x + r.width <= width, r.y + r.height <= height else {
                throw RecipeError.badDevice(fields.path("groups"), tr("error.recipe.device.cellOutside", "cell {number} lies outside the screen", ["number": String(number)]))
            }
            if let other = rects.firstIndex(where: { r.x < $0.0 + $0.2 && $0.0 < r.x + r.width && r.y < $0.1 + $0.3 && $0.1 < r.y + r.height }) {
                throw RecipeError.badDevice(fields.path("groups"), tr("error.recipe.device.cellsOverlap", "cells {first} and {second} overlap", ["first": String(other + 1), "second": String(number)]))
            }
            rects.append((r.x, r.y, r.width, r.height))
        }
        return screen
    }

    // MARK: Keys

    static func readKey(_ fields: Fields, screen: DeviceRecipe.Screen?, points: inout SensitivePointCollector) throws -> DeviceRecipe.Key {
        let id = try fields.string("id")
        guard matches(id, keyPattern) else { throw RecipeError.badValue(fields.path("id"), id) }
        let label = try fields.text("label", min: 1, max: 24)
        let jobText = try fields.optionalString("job") ?? "key"
        guard let job = DeviceRecipe.Job(rawValue: jobText) else { throw RecipeError.badValue(fields.path("job"), jobText) }
        let isKey = job == .key
        func onlyForKeys(_ field: String) throws {
            if !isKey, fields.dictionary[field] != nil { throw RecipeError.badDevice(fields.path(field), tr("error.recipe.device.onlyKeyJobHasOne", "only a key with job “key” has one")) }
        }
        try onlyForKeys("default"); try onlyForKeys("does"); try onlyForKeys("modifier")

        var cell: Int?
        if job == .screenKey {
            let number = try fields.int("cell")
            guard let screen else { throw RecipeError.badDevice(fields.path("cell"), tr("error.recipe.device.noScreen", "the device has no screen")) }
            guard (1...screen.cellCount).contains(number) else { throw RecipeError.badDevice(fields.path("cell"), tr("error.recipe.device.noCell", "the screen has no cell {number}", ["number": String(number)])) }
            cell = number
        } else if fields.dictionary["cell"] != nil {
            throw RecipeError.badDevice(fields.path("cell"), tr("error.recipe.device.onlyScreenKeyHasOne", "only a key with job “screenKey” has one"))
        }
        var shows: String?
        if job == .showScreen {
            let key = try fields.string("shows")
            guard screenKeys.contains(key) else { throw RecipeError.badValue(fields.path("shows"), key) }
            shows = key
        } else if fields.dictionary["shows"] != nil {
            throw RecipeError.badDevice(fields.path("shows"), tr("error.recipe.device.onlyShowScreenHasOne", "only a key with job “showScreen” has one"))
        }
        let assignable = try fields.optionalBool("assignable") ?? isKey
        if assignable && !isKey { throw RecipeError.badDevice(fields.path("assignable"), tr("error.recipe.device.onlyKeyAssignable", "only a key with job “key” can be assigned")) }

        var defaultAction = Action.builtIn
        if let text = try fields.optionalString("default") {
            defaultAction = try parseDeviceAction(text, field: fields.path("default"), allowOwn: true)
            points.add(defaultAction, command: "key \(id)")
        }
        return DeviceRecipe.Key(id: id, label: label, job: job, cell: cell, shows: shows, assignable: assignable, defaultAction: defaultAction,
                                does: try fields.optionalText("does", min: 1, max: 120), canHold: try fields.optionalBool("canHold") ?? false,
                                modifier: try fields.optionalBool("modifier") ?? false)
    }

    /// A key's `default` (`allowOwn`: `builtin`, `none` and `command:<id>` too) or a pair's `run`: an action in the layouts'
    /// stored form with the app recipe's `run` rules. Never `layer:` and never a provider form.
    static func parseDeviceAction(_ text: String, field: String, allowOwn: Bool) throws -> Action {
        try checkActionText(text, field: field)
        let refused = RecipeError.badDevice(field, tr("error.recipe.device.notAllowed", "{text} is not allowed there", ["text": RecipeText.quote(text)]))
        if allowOwn {
            if text == "builtin" { return .builtIn }
            if text == "none" { return .nothing }
            if text.hasPrefix("command:") {
                let id = String(text.dropFirst("command:".count))
                guard matches(id, commandPattern) else { throw refused }
                return .command(id)
            }
        }
        guard text != "provider", !text.hasPrefix("provider:") else { throw refused }
        do {
            guard case .action(let action) = try parseRun(text, field: field, hasProvider: false) else { throw refused }
            return action
        } catch let error as RecipeError {
            if case .badOpen = error { throw RecipeError.badDevice(field, tr("error.recipe.device.onlyHttpsOrApp", "only an https link or an app's bundle id may be opened")) }
            throw refused
        }
    }

    /// "128 does not fit 1 byte with a sign": one whole sentence for each of the four cases (one or more bytes, signed or not).
    static func doesNotFit(_ full: Int, size: Int, signed: Bool) -> String {
        let values = ["full": String(full)]
        if signed {
            return trPlural("error.recipe.device.noFitSigned", count: size, one: "{full} does not fit {count} byte with a sign",
                            other: "{full} does not fit {count} bytes with a sign", values)
        }
        return trPlural("error.recipe.device.noFit", count: size, one: "{full} does not fit {count} byte",
                        other: "{full} does not fit {count} bytes", values)
    }

    // MARK: Input

    /// Bytes a report part may read: byte 0 is the report id (or the 0 a driver puts in front), never data.
    static let dataBytes = 1...63

    static func readInput(_ fields: Fields, cap: [CapAxis]?, known: (String, String) throws -> Void) throws -> DeviceRecipe.Input {
        let list = try fields.array("reports")
        guard (1...maxReports).contains(list.count) else { throw RecipeError.badDevice(fields.path("reports"), tr("error.recipe.device.inputReports", "input has 1 to {max} reports", ["max": String(maxReports)])) }
        var reports: [DeviceRecipe.Input.Report] = []
        var axesSeen: [CapAxis] = []
        for (index, item) in list.enumerated() {
            let report = try fields.object(item, fields.path("reports[\(index)]"))
            let id = try report.int("id", in: 0...255)
            guard !reports.contains(where: { $0.id == id }) else { throw RecipeError.duplicate(String(id), at: report.path("id")) }
            let minLength = try report.optionalInt("minLength", in: 1...64)

            var axes: [DeviceRecipe.Input.Axis] = []
            if let axisList = try report.optionalArray("axes") {
                guard (1...6).contains(axisList.count) else { throw RecipeError.badDevice(report.path("axes"), tr("error.recipe.device.reportAxes", "a report has 1 to 6 axes")) }
                for (n, value) in axisList.enumerated() {
                    let a = try report.object(value, report.path("axes[\(n)]"))
                    let name = try a.string("axis")
                    guard let axis = CapAxis(rawValue: name) else { throw RecipeError.badValue(a.path("axis"), name) }
                    guard cap?.contains(axis) == true else { throw RecipeError.badDevice(a.path("axis"), tr("error.recipe.device.noAxis", "the cap has no axis {name}", ["name": name])) }
                    guard !axesSeen.contains(axis) else { throw RecipeError.duplicate(name, at: a.path("axis")) }
                    axesSeen.append(axis)
                    let byte = try a.int("byte", in: dataBytes)
                    let size = try a.int("size")
                    guard [1, 2, 4].contains(size) else { throw RecipeError.badValue(a.path("size"), String(size)) }
                    guard byte + size <= 64 else { throw RecipeError.badDevice(a.path("byte"), tr("error.recipe.device.pastByte63", "the value runs past byte 63")) }
                    let signed = try a.bool("signed")
                    let orderText = try a.optionalString("order") ?? "little"
                    guard let order = DeviceRecipe.Input.ByteOrder(rawValue: orderText) else { throw RecipeError.badValue(a.path("order"), orderText) }
                    let full = try a.int("full", in: 1...999_999_999)
                    let largest = signed ? (1 << (8 * size - 1)) - 1 : (1 << (8 * size)) - 1
                    guard full <= largest else { throw RecipeError.badDevice(a.path("full"), doesNotFit(full, size: size, signed: signed)) }
                    axes.append(.init(axis: axis, byte: byte, size: size, signed: signed, order: order, full: full,
                                      invert: try a.optionalBool("invert") ?? false))
                }
            }

            var bits: [DeviceRecipe.Input.Bit] = []
            if let bitList = try report.optionalArray("bits") {
                guard (1...256).contains(bitList.count) else { throw RecipeError.badDevice(report.path("bits"), tr("error.recipe.device.reportBits", "a report has 1 to 256 bits")) }
                for (n, value) in bitList.enumerated() {
                    let b = try report.object(value, report.path("bits[\(n)]"))
                    let key = try b.string("key")
                    try known(key, b.path("key"))
                    let bit = DeviceRecipe.Input.Bit(key: key, byte: try b.int("byte", in: dataBytes), bit: try b.int("bit", in: 0...7))
                    guard !bits.contains(where: { $0.key == key }) else { throw RecipeError.duplicate(key, at: b.path("key")) }
                    guard !bits.contains(where: { $0.byte == bit.byte && $0.bit == bit.bit }) else { throw RecipeError.duplicate("byte \(bit.byte) bit \(bit.bit)", at: b.prefix) }
                    bits.append(bit)
                }
            }

            var code: DeviceRecipe.Input.Code?
            if let c = try report.optionalObject("code") {
                let byte = try c.int("byte", in: dataBytes), release = try c.optionalInt("release", in: 0...255) ?? 0
                let codeList = try c.array("codes")
                guard (1...256).contains(codeList.count) else { throw RecipeError.badDevice(c.path("codes"), tr("error.recipe.device.codeCodes", "a code part has 1 to 256 codes")) }
                var entries: [DeviceRecipe.Input.Code.Entry] = []
                for (n, value) in codeList.enumerated() {
                    let e = try c.object(value, c.path("codes[\(n)]"))
                    let key = try e.string("key")
                    try known(key, e.path("key"))
                    let number = try e.int("code", in: 0...255)
                    guard number != release else { throw RecipeError.badDevice(e.path("code"), tr("error.recipe.device.releaseCode", "{number} is the release code", ["number": String(number)])) }
                    guard !entries.contains(where: { $0.key == key }) else { throw RecipeError.duplicate(key, at: e.path("key")) }
                    guard !entries.contains(where: { $0.code == number }) else { throw RecipeError.duplicate(String(number), at: e.path("code")) }
                    entries.append(.init(key: key, code: number))
                }
                code = .init(byte: byte, release: release, codes: entries)
            }

            var battery: DeviceRecipe.Input.Battery?
            if let b = try report.optionalObject("battery") {
                battery = .init(byte: try b.int("byte", in: dataBytes), max: try b.optionalInt("max", in: 1...255) ?? 100)
            }
            guard !axes.isEmpty || !bits.isEmpty || code != nil || battery != nil else {
                throw RecipeError.badDevice(report.path("id"), tr("error.recipe.device.reportEmpty", "report {id} has no axes, bits, code or battery", ["id": String(id)]))
            }
            // A shorter report would carry no code or battery byte: minLength must hold them (stage D foundation, point 5).
            for (part, byte) in [("code", code?.byte), ("battery", battery?.byte)] {
                guard let byte, (minLength ?? 1) <= byte else { continue }
                throw RecipeError.badDevice(report.path("minLength"), tr("error.recipe.device.reportMinLength", "report {id} needs a minLength of at least {min} to hold its {part} byte", ["id": String(id), "min": String(byte + 1), "part": part]))
            }
            reports.append(.init(id: id, minLength: minLength, axes: axes, bits: bits, code: code, battery: battery))
        }
        // Report id 0 means the device sends no report id, so it can only be the recipe's single report.
        if reports.count > 1, let index = reports.firstIndex(where: { $0.id == 0 }) {
            throw RecipeError.badDevice(fields.path("reports[\(index)].id"), tr("error.recipe.device.reportIdZero", "report id 0 (a device without report ids) must be the only report"))
        }
        if let missing = cap?.first(where: { !axesSeen.contains($0) }) {
            throw RecipeError.badDevice("input", tr("error.recipe.device.axisUnread", "no report reads the cap's axis {axis}", ["axis": missing.rawValue]))
        }
        return DeviceRecipe.Input(reports: reports)
    }

    // MARK: Drawings

    static func readDrawings(_ top: Fields, known: (String, String) throws -> Void) throws -> [DeviceRecipe.Drawing] {
        let list = try top.optionalArray("drawings") ?? []
        guard list.count <= maxDrawings else { throw RecipeError.tooMany("drawings", max: maxDrawings) }
        var numbers = 0
        var drawings: [DeviceRecipe.Drawing] = []
        func shape(_ fields: Fields) throws -> DeviceRecipe.Shape {
            let present = ["rect", "ellipse", "path"].filter { fields.dictionary[$0] != nil }
            guard present.count == 1 else { throw RecipeError.badDevice(fields.prefix, tr("error.recipe.device.shapeOneOf", "a shape is exactly one of rect, ellipse or path")) }
            if fields.dictionary["radius"] != nil, present[0] != "rect" { throw RecipeError.badDevice(fields.path("radius"), tr("error.recipe.device.onlyRectRadius", "only a rect has a radius")) }
            func box(_ key: String) throws -> [Int] {
                let values = try fields.array(key)
                guard values.count == 4 else { throw RecipeError.badDevice(fields.path(key), tr("error.recipe.device.rectFour", "it is [x, y, width, height]")) }
                return try values.enumerated().map { n, value in
                    guard let number = Fields.int(value) else { throw RecipeError.wrongType(fields.path("\(key)[\(n)]")) }
                    guard DrawingPath.numberRange.contains(number) else { throw RecipeError.badValue(fields.path("\(key)[\(n)]"), String(number)) }
                    return number
                }
            }
            switch present[0] {
            case "rect":
                let b = try box("rect"), radius = try fields.optionalInt("radius", in: 0...100)
                numbers += 4 + (radius == nil ? 0 : 1)
                return .rect(x: b[0], y: b[1], width: b[2], height: b[3], radius: radius ?? 0)
            case "ellipse":
                let b = try box("ellipse")
                numbers += 4
                return .ellipse(x: b[0], y: b[1], width: b[2], height: b[3])
            default:
                let text = try fields.string("path")
                guard text.unicodeScalars.count <= maxPathCharacters else { throw RecipeError.textLength(fields.path("path"), min: 1, max: maxPathCharacters) }
                let commands: [DrawingPath.Command]
                do { commands = try DrawingPath.parse(text) } catch { throw RecipeError.badDevice(fields.path("path"), "\(error)") }
                let count = DrawingPath.numberCount(commands)
                guard count <= maxPathNumbers else { throw RecipeError.badDevice(fields.path("path"), tr("error.recipe.device.pathNumbers", "a path has at most {max} numbers", ["max": String(maxPathNumbers)])) }
                numbers += count
                return .path(text)
            }
        }
        for (index, item) in list.enumerated() {
            let fields = try top.object(item, "drawings[\(index)]")
            let id = try fields.string("id")
            guard matches(id, drawingPattern) else { throw RecipeError.badValue(fields.path("id"), id) }
            guard !drawings.contains(where: { $0.id == id }) else { throw RecipeError.duplicate(id, at: fields.path("id")) }
            let width = try fields.int("width", in: 1...4096), height = try fields.int("height", in: 1...4096)
            guard let outlineFields = try fields.optionalObject("outline") else { throw RecipeError.missing(fields.path("outline")) }
            let outline = try shape(outlineFields)
            let detailList = try fields.optionalArray("details") ?? []
            guard detailList.count <= maxDetails else { throw RecipeError.tooMany(fields.path("details"), max: maxDetails) }
            let details: [DeviceRecipe.Drawing.Detail] = try detailList.enumerated().map { n, value in
                let detail = try fields.object(value, fields.path("details[\(n)]"))
                let styleText = try detail.string("style")
                guard let style = DeviceRecipe.Drawing.Style(rawValue: styleText) else { throw RecipeError.badValue(detail.path("style"), styleText) }
                return .init(shape: try shape(detail), style: style)
            }
            let keyList = try fields.optionalArray("keys") ?? []
            guard keyList.count <= maxKeys else { throw RecipeError.tooMany(fields.path("keys"), max: maxKeys) }
            var keys: [DeviceRecipe.Drawing.Key] = []
            for (n, value) in keyList.enumerated() {
                let k = try fields.object(value, fields.path("keys[\(n)]"))
                let key = try k.string("key")
                try known(key, k.path("key"))
                guard !keys.contains(where: { $0.key == key }) else { throw RecipeError.duplicate(key, at: k.path("key")) }
                keys.append(.init(key: key, shape: try shape(k), name: try k.optionalText("name", min: 1, max: 40),
                                  text: try k.optionalText("text", min: 1, max: 12), textSize: try k.optionalInt("textSize", in: 4...32) ?? 8,
                                  textRotation: try k.optionalInt("textRotation", in: -180...180) ?? 0, drawn: try k.optionalBool("drawn") ?? true))
            }
            guard numbers <= maxDrawingNumbers else { throw RecipeError.badDevice("drawings", tr("error.recipe.device.drawingNumbers", "the drawings hold more than {max} numbers", ["max": String(maxDrawingNumbers)])) }
            drawings.append(.init(id: id, width: width, height: height, outline: outline, details: details, keys: keys))
        }
        return drawings
    }
}

extension RecipeValidator.Fields {
    func int(_ key: String, in range: ClosedRange<Int>) throws -> Int {
        let value = try int(key)
        guard range.contains(value) else { throw RecipeError.badValue(path(key), String(value)) }
        return value
    }

    func optionalInt(_ key: String, in range: ClosedRange<Int>) throws -> Int? {
        dictionary[key] == nil || dictionary[key] is NSNull ? nil : try int(key, in: range)
    }

    func bool(_ key: String) throws -> Bool {
        guard let value = try optionalBool(key) else { throw RecipeError.missing(path(key)) }
        return value
    }
}
