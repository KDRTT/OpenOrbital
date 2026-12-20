import Foundation
import OpenOrbitalCore

// The generic driver (docs/history/DESIGN-device-recipe.md, "Stage D, part 1"): reads a device the app has no code for, as its
// recipe's `input` describes it. It only listens: it never takes a device for itself and never sends it anything. It runs
// in every mode and gives keys and cap to the modules of its host (`AddedDevicesController`).

/// A vendor and product id.
public struct DeviceIDs: Hashable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public init(vendorID: Int, productID: Int) { self.vendorID = vendorID; self.productID = productID }
}

/// An interface being listened to, until `close`.
@MainActor
public protocol HIDListener: AnyObject {
    func close()
}

/// What the driver needs from macOS (`LiveHIDInputs`; a fake in tests).
@MainActor
public protocol HIDInputs: AnyObject {
    /// The HID interfaces with these ids now, from the IORegistry. Opens nothing.
    func interfaces(_ ids: DeviceIDs) -> [HIDInterface]
    /// Tells when interfaces with these ids come or go: `changed` at once, `settled` when nothing changed for a moment (a
    /// device's interfaces arrive one by one). `settled` also comes once, a moment after the watch began: the device may be
    /// arriving just then. Replaces what was watched before; an empty set stops.
    func watch(_ ids: Set<DeviceIDs>, changed: @escaping () -> Void, settled: @escaping () -> Void)
    /// Listens to one interface, shared with every other program. Nil when macOS refuses.
    func listen(to interface: HIDInterface, onReport: @escaping ([UInt8]) -> Void) -> HIDListener?
}

/// Listens to the devices of the recipes in use that have `input` and no core driver.
@MainActor
public final class AddedDeviceDriver {
    private let registry: RecipeRegistry
    private let inputs: HIDInputs
    private let settings: UserDefaults
    /// Who runs the keys and gets the cap; nil: nothing runs. Another host starts with nothing half done.
    weak var host: StandaloneController? { didSet { if host !== oldValue { open.values.forEach { $0.session.dropHalfDone() } } } }
    private var running = false
    private var open: [UInt64: (session: AddedDeviceSession, listener: HIDListener, product: String)] = [:]
    private var watched: Set<DeviceIDs> = []
    /// Interfaces are still arriving: nothing new is opened until they all are there.
    private var settling = false

    /// By the recipe's settings key, for every recipe the driver serves while it runs.
    public private(set) var states: [String: AddedDeviceState] = [:] { didSet { if states != oldValue { onStatesChanged?() } } }
    public var onStatesChanged: (() -> Void)?
    /// A device reported its battery level (settings key, percent).
    public var onBattery: ((String, Int) -> Void)?
    public var log: ((String) -> Void)?

    /// A device with these ids is being taught in "Add a Device…": it is not opened until that ends.
    /// The app gives `LearningSession.isTeaching`; tests give their own.
    var teaching: (DeviceIDs) -> Bool = { _ in false }
    /// 3DconnexionHelper runs: an added recipe for a 3Dconnexion device is left alone (3DxWare reads it). The driver never
    /// stops or starts the helper for it.
    var helperRunning: () -> Bool = { false }

    public init(host: StandaloneController? = nil, registry: RecipeRegistry, inputs: HIDInputs, settings: UserDefaults) {
        self.host = host; self.registry = registry; self.inputs = inputs; self.settings = settings
    }

    /// The refusal codes of the two rules above, as the device's page says them (`DeviceReason`).
    public static let beingTaught = "being-taught", threeDxWareRuns = "3dxware-running"

    /// The recipes this driver serves: switched on, with `input`, without a pointer or a wheel, and neither naming a core
    /// driver nor describing a device one reads.
    public static func served(by registry: RecipeRegistry) -> [DeviceRecipe] {
        registry.devices.filter { recipe in
            recipe.input != nil && recipe.knownDriver == nil && !recipe.has.pointer && !recipe.has.wheel && recipe.match.usagePage != nil
                && !DeviceDrivers.all.contains { $0.accepts.contains { $0.vendorID == recipe.match.vendorID && $0.productID == recipe.match.productID } }
        }
    }

    public func start() { running = true; sync() }

    public func stop() {
        running = false
        sync()
    }

    /// The recipes whose devices are listened to now.
    var listening: [DeviceRecipe] { open.sorted { $0.key < $1.key }.map(\.value.session.recipe) }
    /// The name of a device that is listened to, as the device gives it.
    var listeningProducts: [String] { open.sorted { $0.key < $1.key }.map(\.value.product) }

    /// The recipes, the settings or the devices changed: brings what is listened to in line.
    public func sync() {
        let recipes = running ? Self.served(by: registry) : []
        let ids = Set(recipes.map { DeviceIDs(vendorID: $0.match.vendorID, productID: $0.match.productID) })
        if ids != watched {
            watched = ids
            // A device of the new set may be half there: the wait starts again (what is open stays open).
            settling = !ids.isEmpty
            inputs.watch(ids, changed: { [weak self] in self?.settling = true; self?.closeStale() },
                         settled: { [weak self] in self?.settling = false; self?.sync() })
        }
        let (wanted, found) = plan(recipes)
        close(unless: wanted)
        var states = found
        for (id, item) in wanted where open[id] == nil {
            if settling { states[item.recipe.settingsKey] = .notConnected; continue }
            guard let session = AddedDeviceSession(recipe: item.recipe, host: { [weak self] in self?.host }, settings: settings) else { continue }
            session.onBattery = { [weak self] in self?.onBattery?(item.recipe.settingsKey, $0) }
            if let listener = inputs.listen(to: item.interface, onReport: { [weak session] in session?.received($0) }) {
                open[id] = (session, listener, item.interface.product)
            } else {
                states[item.recipe.settingsKey] = .cannotOpen
                log?("added device \(item.recipe.id): macOS refused to open it")
            }
        }
        for item in open.values { item.session.reloadSettings() }
        self.states = states
    }

    /// An interface came or went: what may no longer be read is let go at once; new devices wait until all their interfaces
    /// are there (`sync`).
    private func closeStale() {
        let (wanted, _) = plan(running ? Self.served(by: registry) : [])
        close(unless: wanted)
    }

    private func close(unless wanted: [UInt64: (recipe: DeviceRecipe, interface: HIDInterface)]) {
        for (id, item) in open where wanted[id]?.recipe != item.session.recipe {
            item.listener.close()
            open[id] = nil
        }
    }

    /// Which interfaces to listen to, and each recipe's state if all of them open. The whole physical device is checked
    /// (ruling 4) on what the IORegistry says now, before anything is opened.
    private func plan(_ recipes: [DeviceRecipe]) -> (wanted: [UInt64: (recipe: DeviceRecipe, interface: HIDInterface)], states: [String: AddedDeviceState]) {
        var wanted: [UInt64: (recipe: DeviceRecipe, interface: HIDInterface)] = [:]
        var states: [String: AddedDeviceState] = [:]
        // A recipe that names the usage is asked first: an interface has one reader.
        for recipe in recipes.filter({ $0.match.usage != nil }) + recipes.filter({ $0.match.usage == nil }) {
            var state = AddedDeviceState.notConnected
            let ids = DeviceIDs(vendorID: recipe.match.vendorID, productID: recipe.match.productID)
            let leftAlone = teaching(ids) ? Self.beingTaught
                : DeviceDrivers.is3DxWareDevice(vendorID: ids.vendorID, productID: ids.productID) && helperRunning() ? Self.threeDxWareRuns : nil
            if let leftAlone {
                states[recipe.settingsKey] = inputs.interfaces(ids).isEmpty ? .notConnected : .refused(leftAlone)
                continue
            }
            for device in DeviceInterfaceCheck.physicalDevices(inputs.interfaces(DeviceIDs(vendorID: recipe.match.vendorID, productID: recipe.match.productID))) {
                let verdict = DeviceInterfaceCheck.checkDevice(device, recipe: recipe)
                switch verdict {
                case .open(let interfaces, _):
                    for interface in interfaces where wanted[interface.registryID] == nil {
                        wanted[interface.registryID] = (recipe, interface)
                        state = .listening
                    }
                case .refused(let refusal, _): if state != .listening { state = .refused(refusal) }
                case .noInterface: break
                }
            }
            states[recipe.settingsKey] = state
        }
        return (wanted, states)
    }

    /// The Mac was locked or unlocked: what is half done is dropped.
    public func macLockChanged() { open.values.forEach { $0.session.dropHalfDone() } }
}

/// One added device while it is listened to: its reports in, actions and cap movement out to the controller.
@MainActor
final class AddedDeviceSession {
    let recipe: DeviceRecipe
    private let host: () -> StandaloneController?
    private let settings: UserDefaults
    private var reader: InputReportReader
    private var pairs: PairDetector
    /// The device's pairs: Any Application's and each app's (the detector gets those of the app in front).
    private var devicePairs: DevicePairs
    private var cap = CapMotion()
    private var layouts: [Layout] = [], contextLayouts: [Layout] = []
    private var capSource: CapSource
    var onBattery: ((Int) -> Void)?

    init?(recipe: DeviceRecipe, host: @escaping () -> StandaloneController?, settings: UserDefaults) {
        guard let reader = try? InputReportReader(recipe) else { return nil }
        self.recipe = recipe; self.host = host; self.settings = settings; self.reader = reader
        pairs = PairDetector(actions: [:])
        devicePairs = DevicePairs(recipe: recipe)
        capSource = CapSource(device: recipe.settingsKey, settings: CapSettings())
        reloadSettings()
    }

    /// What the user gave the device's keys, per app (`layout.<settingsKey>.…`, as for the Enterprise's side keys), its
    /// pairs and its cap.
    func reloadSettings() {
        devicePairs = DevicePairs.load(from: settings, recipe: recipe)
        let actions = devicePairs.effective(for: host()?.activeApp)
        if actions != pairs.actions, !pairs.isHoldingBack { pairs.actions = actions }
        let kind = DeviceKind(settingsKey: recipe.settingsKey), app = AppSettings(defaults: settings)
        capSource = CapSource(device: recipe.settingsKey, settings: app.cap(of: kind), apps: app.appCapsInEffect(of: kind))
        layouts = LayoutStore.layouts(in: settings, device: recipe.settingsKey)
        contextLayouts = LayoutStore.contextLayouts(in: settings, device: recipe.settingsKey)
    }

    /// What was half done is dropped: a held first key, and the push of an axis whose other half comes in another report.
    func dropHalfDone() { pairs.reset(); cap = CapMotion() }

    /// One report as macOS gives it: with its id first, or without one for a device that sends none.
    func received(_ report: [UInt8]) {
        // The key state follows the device also while the Mac is locked, so no key is left "held" afterwards.
        let events = reader.read(reader.noReportIDs ? [0] + report : report)
        for event in events {
            if case .battery(let percent) = event { onBattery?(percent) }
            guard let host = host(), !host.macLocked else { continue }
            switch event {
            case .keyDown(let key): moved(KeyChange(key: key, down: true), host)
            case .keyUp(let key): moved(KeyChange(key: key, down: false), host)
            case .axes(let values): cap.apply(values); host.capMoved(cap, from: DeviceKind(settingsKey: recipe.settingsKey), source: capSource)
            case .battery: break
            }
        }
    }

    private func moved(_ change: KeyChange, _ host: StandaloneController) {
        // The pairs of the app in front (as the keys follow it), taken when a key goes down and no first key waits.
        if change.down, !pairs.isHoldingBack {
            let actions = devicePairs.effective(for: host.activeApp)
            if actions != pairs.actions { pairs.actions = actions }
        }
        for decision in pairs.handle(change, at: host.hooks.now()) {
            switch decision {
            case .pass(let change, _):
                let holder = recipe.settingsKey + " " + change.key
                if change.down { host.pressing(holder) { pressed(change.key, host) } } else { host.stream?.release(holder) }
            case .fire(_, let action): host.perform(action)
            case .wait, .swallow: break
            }
        }
    }

    private func pressed(_ id: String, _ host: StandaloneController) {
        guard let key = recipe.key(id) else { return }
        switch key.job {
        case .lock: host.toggleLock()
        case .showScreen: if let name = key.shows { host.pressScreenKey(name) }
        case .screenKey: break                              // needs a screen, and so a core driver
        case .key:
            var action = Action.builtIn
            if key.assignable {
                let app = host.activeApp
                action = LayoutResolver.resolve(layouts: layouts, device: recipe.settingsKey, frontApp: app,
                                                contexts: app.map(host.context(ofApp:)) ?? [], contextLayouts: contextLayouts).action(forKey: id)
            }
            host.perform(action == .builtIn ? key.defaultAction : action)
        }
    }
}
