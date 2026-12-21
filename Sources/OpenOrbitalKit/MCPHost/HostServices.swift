import AppKit
import OpenOrbitalBridge
import OpenOrbitalProviders

/// What the app answers to the MCP helper (docs/history/DESIGN-mcp.md, sections 2 and 3). It reads: the IORegistry, the loaded
/// recipes, the stored layouts. It has no reference to the device routes, the chats, the player, the usage or a window,
/// so nothing live can be in an answer; and it changes nothing: a proposal only waits in `ProposalQueue` for the user.
/// Text from outside (recipes, devices, apps, imported layouts) is wrapped here, as `{"untrusted": …}`.
public struct HostServices: MCPHostServices {
    let build: BridgeBuild
    let settings: AppSettings
    let registry: RecipeRegistry
    /// Nil when the app has no folder for recipes: nothing can be added then.
    let approvals: RecipeApprovals?
    let interfaces: @Sendable () -> [HIDInterfaceRecord]
    let finder: AppFinder
    let isAppRunning: @Sendable (String) -> Bool
    let proposals: ProposalQueue
    /// `watch_device`: what an assistant asked, and the session the user started.
    let watch: WatchDesk
    /// `read_app_menus`: what an assistant asked, and the list the user sent.
    let menus: MenuDesk
    /// `get_diagnostics`: the app's report with this many log lines, as `DiagnosticReport.mcpAnswer` makes it; nil when
    /// the app gives none (tests).
    let diagnostics: @Sendable (Int) async -> JSONValue?
    let refs = DeviceRefs()
    let links = KeptLinks()
    /// Reading files and folders: one call at a time, off the main thread and off the tasks' own threads.
    private let work = DispatchQueue(label: "com.kdrtt.openorbital.assistants", qos: .userInitiated)

    public init(build: BridgeBuild, settings: AppSettings, registry: RecipeRegistry = .shared, approvals: RecipeApprovals?, proposals: ProposalQueue = ProposalQueue(),
                watch: WatchDesk = WatchDesk(), menus: MenuDesk = MenuDesk(), interfaces: @escaping @Sendable () -> [HIDInterfaceRecord] = { DeviceCatalog.interfaces() }, finder: AppFinder = AppFinder(),
                isAppRunning: @escaping @Sendable (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
                diagnostics: @escaping @Sendable (Int) async -> JSONValue? = { _ in nil }) {
        self.diagnostics = diagnostics
        self.build = build; self.settings = settings; self.registry = registry; self.approvals = approvals; self.proposals = proposals
        self.watch = watch; self.menus = menus; self.interfaces = interfaces; self.finder = finder; self.isAppRunning = isAppRunning
    }

    public typealias Answer = Result<JSONValue, BridgeError>

    public func answer(_ call: MCPCall) async -> Answer {
        switch call.op {
        case .status: return .success(status())
        case .diagnostics:
            let lines = min(max(call.args["logLines"]?.intValue ?? 200, 0), DiagnosticReport.logLines)
            guard let answer = await diagnostics(lines) else { return .failure(BridgeError("failed")) }
            return .success(answer)
        case .devicesList: return await offMain { listDevices(call.args) }
        case .devicesDescribe: return await offMain { describeDevice(call.args) }
        case .appsList: return await offMain { listApps(call.args) }
        case .layoutGet: return await offMain { getLayout(call.args) }
        case .recipeCheck: return await offMain { checkFile(call.args) }
        case .previewRender: return await renderPreview(call.args)
        case .proposeRecipe: return await offMain { proposeRecipe(call) }
        case .proposeLayout: return await offMain { proposeLayout(call) }
        case .proposalStatus: return await proposalStatus(call)
        case .watchPoll: return await watchPoll(call)
        case .watchStop:
            guard let id = call.args["watchId"]?.stringValue else { return Self.bad("watchId") }
            return watch.stop(id)
        case .appsMenus:
            guard let app = call.args["app"]?.stringValue, LayoutValidator.isAllowedBundleID(app) else { return Self.bad("app") }
            let running = await offMain { .success(.bool(isAppRunning(app))) }
            return await menus.poll(call.args, client: call.client.name, running: (try? running.get()) == true, waitMs: call.waitMs)
        }
    }

    func offMain(_ body: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { done in
            // The registry of the task (tests give their own) goes along.
            let registry = self.registry
            work.async { done.resume(returning: RecipeRegistry.$override.withValue(registry, operation: body)) }
        }
    }

    static func bad(_ argument: String) -> Answer { .failure(BridgeError("badArguments", ["argument": .string(argument)])) }

    // MARK: status

    func status() -> JSONValue {
        ["app": ["version": .string(build.version), "build": .string(build.build)], "learning": ["state": .string(watch.state)],
         "waitingForUser": ["proposals": .int(proposals.waiting.count), "watchRequest": .bool(watch.waiting != nil),
                            "menuRequests": .int(menus.waitingCount)]]
    }

    // MARK: Watching

    /// `watch_device`. The `deviceRef` of a first call only says which device the window picks first; the user still picks.
    func watchPoll(_ call: MCPCall) async -> Answer {
        var hint: (ref: String, ids: DeviceIDs)?
        if call.args["watchId"] == nil, let ref = call.args["deviceRef"]?.stringValue, let key = refs.key(for: ref),
           let identity = DeviceEligibility.devices(interfaces()).first(where: { $0.key == key })?.interfaces.first?.identity {
            hint = (ref, DeviceIDs(vendorID: identity.vendorID, productID: identity.productID))
        }
        return await watch.poll(call.args, client: call.client.name, hint: hint, waitMs: call.waitMs)
    }

    // MARK: Devices

    static func hex4(_ value: Int) -> JSONValue { .string(String(format: "0x%04X", value & 0xFFFF)) }
    static func name(_ text: String, limit: Int = UntrustedText.labelLimit) -> JSONValue { UntrustedText.wrap(text, limit: limit) }

    /// The most devices and recipes in one answer.
    static let maxDevices = 64

    func listDevices(_ args: JSONObject) -> Answer {
        let all = args["includeIneligible"]?.boolValue ?? false
        var connected: [JSONValue] = [], hidden = 0
        let found = DeviceEligibility.devices(interfaces())
        for (key, parts) in found {
            let refusal = DeviceEligibility.refusal(of: parts)
            if refusal == .virtual { continue }
            guard refusal == nil || all, connected.count < Self.maxDevices else { hidden += 1; continue }
            connected.append(.object(entry(key, parts, refusal)))
        }
        let recipes: [JSONValue] = registry.allDevices.prefix(Self.maxDevices).map { device in
            [
                "id": .string(device.id), "settingsKey": .string(device.settingsKey), "name": Self.name(device.name), "brand": Self.name(device.brand),
                "builtIn": .bool(registry.recipe(id: device.id)?.source == .builtIn), "switchedOff": .bool(registry.isSwitchedOff(device.id)),
                "connected": .bool(found.contains { $0.interfaces.contains { recipe(for: $0)?.id == device.id } }),
            ]
        }
        return .success(["connected": .array(connected), "hiddenCount": .int(hidden), "recipes": .array(recipes)])
    }

    private func recipe(for part: HIDInterfaceRecord) -> DeviceRecipe? {
        registry.device(vendorID: part.identity.vendorID, productID: part.identity.productID, usagePage: part.usagePage, usage: part.usage)
    }

    private func entry(_ key: String, _ parts: [HIDInterfaceRecord], _ refusal: DeviceEligibility.Refusal?) -> JSONObject {
        let identity = parts[0].identity
        var object: JSONObject = ["deviceRef": .string(refs.ref(for: key)), "vendorId": Self.hex4(identity.vendorID), "productId": Self.hex4(identity.productID)]
        if let refusal {
            // Never its name: a keyboard or a mouse is the user's business.
            object["watchable"] = false
            object["reason"] = .string(refusal.code)
            return object
        }
        object["name"] = Self.name(identity.name, limit: UntrustedText.deviceNameLimit)
        object["transport"] = Self.name(identity.transport, limit: 40)
        object["recipe"] = parts.lazy.compactMap { recipe(for: $0) }.first.map { .string($0.id) } ?? .null
        object["watchable"] = true
        object["interfaces"] = .array(parts.map { ["usagePage": Self.hex4($0.usagePage), "usage": Self.hex4($0.usage)] })
        return object
    }

    static let describeParts = ["keys", "input", "screen", "drawings", "descriptor"]
    /// The longest report descriptor given (design 3.3).
    static let maxDescriptor = 4096

    func describeDevice(_ args: JSONObject) -> Answer {
        var include = Set(["keys", "input", "screen", "descriptor"])
        if let list = args["include"]?.arrayValue {
            let names = list.compactMap(\.stringValue)
            guard names.count == list.count, names.allSatisfy(Self.describeParts.contains) else { return Self.bad("include") }
            include = Set(names)
        }
        switch (args["deviceRef"]?.stringValue, args["settingsKey"]?.stringValue) {
        case (let ref?, nil):
            guard let key = refs.key(for: ref), let parts = DeviceEligibility.devices(interfaces()).first(where: { $0.key == key })?.interfaces else {
                return .failure(BridgeError("unknownDevice"))
            }
            if let refusal = DeviceEligibility.refusal(of: parts) { return .failure(BridgeError("notEligible", ["reason": .string(refusal.code)])) }
            var object = entry(key, parts, nil)
            let device = parts.lazy.compactMap { recipe(for: $0) }.first
            object["recipe"] = device.map { Self.describe($0, include) } ?? .null
            object["interfaces"] = .array(parts.map { Self.describe($0, descriptor: include.contains("descriptor")) })
            return .success(.object(object))
        case (nil, let key?):
            guard let device = registry.device(settingsKey: key) else { return .failure(BridgeError("unknownRecipe")) }
            return .success(["recipe": Self.describe(device, include)])
        default: return Self.bad("deviceRef")
        }
    }

    static func describe(_ part: HIDInterfaceRecord, descriptor: Bool) -> JSONValue {
        var object: JSONObject = ["usagePage": hex4(part.usagePage), "usage": hex4(part.usage)]
        if let size = part.maxInputReportBytes { object["maxInputReportBytes"] = .int(size) }
        if descriptor {
            object["reportDescriptor"] = .string(part.descriptor.prefix(maxDescriptor).map { String(format: "%02X", $0) }.joined(separator: " "))
            if part.descriptor.count > maxDescriptor { object["reportDescriptorCut"] = true }
        }
        // Lengths count the report id as byte 0, as a recipe's `byte` does.
        let reports = (try? HIDDescriptor.parse(part.descriptor))?.reports.filter { $0.kind == .input } ?? []
        object["reports"] = .array(reports.prefix(256).map { ["id": .int($0.id), "inputBytes": .int($0.length)] })
        return .object(object)
    }

    /// A device recipe as data: ids plain (their patterns hold no spaces), every text wrapped.
    static func describe(_ device: DeviceRecipe, _ include: Set<String>) -> JSONValue {
        var object: JSONObject = ["id": .string(device.id), "settingsKey": .string(device.settingsKey), "name": name(device.name), "brand": name(device.brand)]
        object["driver"] = device.driver.map { .string($0) } ?? .null
        var has: JSONObject = ["keys": .int(device.keys.count), "wheel": .bool(device.has.wheel), "pointer": .bool(device.has.pointer),
                               "battery": .bool(device.has.battery), "lights": .int(device.has.lights.count)]
        has["cap"] = .array((device.has.cap ?? []).map { .string($0.rawValue) })
        object["has"] = .object(has)
        if include.contains("screen") {
            object["screen"] = device.has.screen.map { ["width": .int($0.width), "height": .int($0.height), "cells": .int($0.cellCount)] } ?? .null
        }
        if include.contains("keys") {
            object["keys"] = .array(device.keys.map { key in
                var item: JSONObject = ["id": .string(key.id), "label": name(key.label), "job": .string(key.job.rawValue)]
                if let cell = key.cell { item["cell"] = .int(cell) }
                if let shows = key.shows { item["shows"] = .string(shows) }
                if key.assignable { item["assignable"] = true }
                if key.canHold { item["canHold"] = true }
                if key.defaultAction != .builtIn { item["default"] = action(key.defaultAction.text) }
                if let does = key.does { item["does"] = name(does, limit: 200) }
                return .object(item)
            })
        }
        if include.contains("input") {
            object["input"] = device.input.map { input in
                .array(input.reports.map { report in
                    var item: JSONObject = ["id": .int(report.id)]
                    if let length = report.minLength { item["minLength"] = .int(length) }
                    if !report.axes.isEmpty {
                        item["axes"] = .array(report.axes.map { ["axis": .string($0.axis.rawValue), "byte": .int($0.byte), "size": .int($0.size), "signed": .bool($0.signed),
                                                                "order": .string($0.order.rawValue), "full": .int($0.full), "invert": .bool($0.invert)] })
                    }
                    if !report.bits.isEmpty { item["bits"] = .array(report.bits.map { ["key": .string($0.key), "byte": .int($0.byte), "bit": .int($0.bit)] }) }
                    if let code = report.code {
                        item["code"] = ["byte": .int(code.byte), "release": .int(code.release),
                                        "codes": .array(code.codes.map { ["key": .string($0.key), "code": .int($0.code)] })]
                    }
                    if let battery = report.battery { item["battery"] = ["byte": .int(battery.byte), "max": .int(battery.max)] }
                    return .object(item)
                })
            } ?? .null
        }
        if include.contains("drawings") {
            object["drawings"] = .array(device.drawings.map { drawing in
                ["id": .string(drawing.id), "width": .int(drawing.width), "height": .int(drawing.height),
                 "keys": .array(drawing.keys.map { key in
                     var item: JSONObject = ["key": .string(key.key)]
                     if let shown = key.name { item["name"] = name(shown) }
                     if let text = key.text { item["text"] = name(text) }
                     return .object(item)
                 })]
            })
        }
        return .object(object)
    }

    // MARK: Apps

    static let maxApps = 200

    func listApps(_ args: JSONObject) -> Answer {
        let recipes: [JSONValue] = registry.allRecipes.filter { $0.app != nil }.prefix(Self.maxApps).map { recipe in
            let app = recipe.app!
            return ["id": .string(app.id), "app": .string(app.app), "module": .string(app.module), "name": Self.name(app.name),
                    "builtIn": .bool(recipe.source == .builtIn), "switchedOff": .bool(registry.isSwitchedOff(app.id)),
                    // A built-in recipe an added one replaces (`replaces`): not in use, though not switched off.
                    "replacedBy": registry.replacement(of: app.id).map { .string($0.id) } ?? .null,
                    "provider": app.provider.map { .string($0) } ?? .null, "commands": .int(app.commands.count), "blocks": .int(app.blocks.count)]
        }
        let device = Self.layoutDevice, layouts = layouts()
        let configured: [JSONValue] = layouts.addedApps.filter(LayoutValidator.isAllowedBundleID).prefix(Self.maxApps).map { app in
            ["app": .string(app), "name": Self.name(layouts.storedName(app) ?? app), "devices": [.string(device)]]
        }
        var answer: JSONObject = ["recipes": .array(recipes), "configured": .array(configured)]
        if let query = args["query"] {
            guard let text = query.stringValue, (2...40).contains(text.unicodeScalars.count) else { return Self.bad("query") }
            answer["found"] = .array(finder.search(text).map { app in
                ["app": .string(app.bundleID), "name": Self.name(app.name), "running": .bool(isAppRunning(app.bundleID)),
                 "hasRecipe": .bool(registry.allRecipes.contains { $0.app?.app == app.bundleID })]
            })
        }
        return .success(.object(answer))
    }

    // MARK: Layouts

    /// The one device with a screen this version can show (`SettingsStore.layoutDevice`).
    static let layoutDevice = DeviceKind.spaceMouseEnterprise.settingsKey

    /// The stored layouts, with the recipes' own screens for what the user has not changed.
    func layouts() -> DeviceLayouts {
        DeviceLayouts.load(from: settings.defaults, device: Self.layoutDevice,
                           defaultScreens: ProviderScreens.all(device: Self.layoutDevice, showSessions: settings.showSessions))
    }

    /// The device's recipe when it has a screen that a driver of this version shows.
    func screenDevice(_ key: String) -> Result<DeviceRecipe, BridgeError> {
        guard let device = registry.device(settingsKey: key) else { return .failure(BridgeError("unknownDevice")) }
        guard device.has.screen != nil, device.knownDriver?.screen != nil, key == Self.layoutDevice else { return .failure(BridgeError("noScreen")) }
        return .success(device)
    }

    /// `any`, or an app's bundle id.
    static func scope(_ text: String?) -> LayoutScope? {
        guard let text else { return nil }
        if text == "any" { return .anyApp }
        return LayoutValidator.isAllowedBundleID(text) ? .app(text) : nil
    }

    func getLayout(_ args: JSONObject) -> Answer {
        guard let key = args["device"]?.stringValue else { return Self.bad("device") }
        guard let scope = Self.scope(args["app"]?.stringValue) else { return Self.bad("app") }
        let device: DeviceRecipe
        switch screenDevice(key) {
        case .failure(let error): return .failure(error)
        case .success(let found): device = found
        }
        let layouts = layouts()
        let exists = scope.app.map { app in layouts.layouts.contains { $0.app == app && !$0.isLayer } } ?? layouts.layouts.contains { $0.id == LayoutStore.anyID }
        let name = scope.app.map { layouts.storedName($0) ?? ModuleCatalog.module(forApp: $0)?.name ?? $0 } ?? "Any Application"
        guard let data = try? layouts.exportFile(scope, name: name).encoded(), let file = try? JSONParser.parse(data) else {
            return .failure(BridgeError("failed"))
        }
        let screen = device.has.screen!
        return .success(["device": .string(key), "app": .string(scope.text), "exists": .bool(exists), "layout": wrapLayout(file),
                         "screen": ["width": .int(screen.width), "height": .int(screen.height), "cells": .int(screen.cellCount)]])
    }

    /// An action in its stored form: plain when its form can hold no sentence, else wrapped (a link, an address).
    static func action(_ text: String) -> JSONValue {
        let plain = ["none", "builtin"].contains(text) || ["command:", "key:", "media:", "layer:", "system:"].contains { text.hasPrefix($0) }
        guard plain, text.utf8.count <= 200, text.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return UntrustedText.wrap(text, limit: UntrustedText.linkLimit) }
        return .string(text)
    }

    /// A layout file's JSON with every text a person wrote wrapped: names and labels always, actions as `action`, and any
    /// other value that is not one plain word. Links are the user's: only their site is given (`KeptLinks`).
    func wrapLayout(_ value: JSONValue, key: String = "") -> JSONValue {
        switch value {
        case .object(let object):
            var out = JSONObject()
            for (name, item) in object.pairs {
                // In `labels`, `actions` and `keys` the names are key numbers and key ids.
                out[name] = wrapLayout(item, key: ["labels", "actions", "keys"].contains(key) ? key : name)
            }
            return .object(out)
        case .array(let items): return .array(items.map { wrapLayout($0, key: key) })
        case .string(let text):
            switch key {
            case "name", "label", "labels": return Self.name(text)
            case "action", "actions", "keys": return links.shown(text)
            default:
                // Ids, kinds, icon names, colours: plain only in their own narrow form. Letters on a block are the user's text.
                let plain = text.utf8.count <= 155 && !text.hasPrefix("letters:")
                    && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || "#.:_-".utf8.contains($0) }
                return plain ? value : Self.name(text)
            }
        default: return value
        }
    }

    // MARK: recipe.check

    /// The rules only the app can check: what is installed here. The helper has run the same validator; here it runs
    /// again, because nothing that comes over the socket is taken on trust.
    func checkFile(_ args: JSONObject) -> Answer {
        if let layout = args["layout"] {
            guard let device = args["device"]?.stringValue else { return Self.bad("device") }
            switch readLayout(layout, device: device) {
            case .failure(let error): return .failure(error)
            case .success(let checked):
                return .success(["unavailable": .array(checked.unavailable.prefix(64).map { Self.unavailable($0) })])
            }
        }
        guard let recipe = args["recipe"] else { return Self.bad("recipe") }
        switch readRecipe(recipe) {
        case .failure(let error): return .failure(error)
        case .success(let (checked, _)):
            var answer: JSONObject = ["isUpdate": .bool(approvals?.approvedRecipe(checked.id) != nil)]
            if let clash = clash(checked) { answer["clash"] = clash }
            if let prefix = takenPrefix(checked) { answer["takesIconPrefix"] = .string(prefix) }
            return .success(.object(answer))
        }
    }

    static func unavailable(_ item: UnavailableAction) -> JSONValue {
        let (reason, what): (String, String) = switch item.reason {
        case .unknownCommand(let id): ("unknownCommand", id)
        case .unknownLayer(let id): ("unknownScreen", id)
        case .unknownBlock(let kind): ("unknownBlock", kind)
        case .refused(let code): ("refused", code)
        }
        return ["where": name(item.path, limit: 200), "reason": .string(reason), "name": name(what, limit: 80)]
    }

    /// A recipe sent as an object or as text: its exact bytes (what would be approved) and what the validator made of it.
    func readRecipe(_ value: JSONValue) -> Result<(ValidatedRecipe, Data), BridgeError> {
        let bytes = value.stringValue.map { Data($0.utf8) } ?? value.serializedData()
        do {
            let recipe = try RecipeValidator.read(bytes, source: .user)
            // A language file whose texts do not fit the English is never used once added (`languageTables`): said here.
            if let language = recipe.language, let english = english(for: language) { _ = try RecipeValidator.checkLanguage(language, english: english) }
            return .success((recipe, bytes))
        }
        catch let error as RecipeError { return .failure(Self.refusal("invalidRecipe", code: error.code, path: error.path, sentence: error.description)) }
        catch { return .failure(BridgeError("invalidRecipe")) }
    }

    /// The English a language file translates: the app's own texts, or the loaded recipe's; nil when it is not loaded.
    private func english(for language: LanguageRecipe) -> [String: LanguageRecipe.Entry]? {
        if language.isCore { return registry.appTexts.isEmpty ? nil : registry.appTexts }
        return registry.allRecipes.first { $0.id == language.translates && $0.language == nil }.map { LanguageRecipe.english(of: $0.recipe) }
    }

    /// A layout of either version (`LayoutValidator.readFile`).
    func readLayout(_ value: JSONValue, device: String) -> Result<ValidatedScreenFile, BridgeError> {
        let bytes = value.stringValue.map { Data($0.utf8) } ?? value.serializedData()
        do { return .success(try LayoutValidator.readFile(bytes, device: device)) }
        catch let error as LayoutFile.ReadError { return .failure(Self.refusal("invalidLayout", code: error.code, path: error.path, sentence: error.description)) }
        catch { return .failure(BridgeError("invalidLayout")) }
    }

    /// A validator's no, as the helper's `validate_recipe` writes it.
    static func refusal(_ code: String, code inner: String, path: String?, sentence: String) -> BridgeError {
        BridgeError(code, ["code": .string(inner), "path": path.map { name($0, limit: 200) } ?? .null,
                           "message": UntrustedText.wrap(sentence, limit: UntrustedText.errorSentenceLimit)])
    }

    /// What another loaded recipe has already (its module, app, a command id…): approving this one would set it aside.
    func clash(_ recipe: ValidatedRecipe) -> JSONValue? {
        let others = RecipeRegistry()
        for other in registry.allRecipes where other.id != recipe.id || other.source == .builtIn { try? others.add(other) }
        do { try others.add(recipe); return nil }
        catch let error as RecipeError {
            return ["code": .string(error.code), "path": error.path.map { Self.name($0, limit: 200) } ?? .null,
                    "message": UntrustedText.wrap(error.description, limit: UntrustedText.errorSentenceLimit)]
        } catch { return nil }
    }

    /// The icon set's prefix when stored blocks or recipes use it already (the review sheet's extra point).
    func takenPrefix(_ recipe: ValidatedRecipe) -> String? {
        guard let set = recipe.iconSet else { return nil }
        let stored = BuiltBlockLibrary.load(from: settings.defaults).compactMap { block -> String? in if case .line(let name) = block.icon { name } else { nil } }
        return IconSetRecipe.prefixIsInUse(set.prefix, id: set.id, removed: settings.recipesRemoved, storedIconNames: stored, recipes: registry.allRecipes) ? set.prefix : nil
    }
}
