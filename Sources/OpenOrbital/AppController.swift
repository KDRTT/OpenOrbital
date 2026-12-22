import AppKit
import SwiftUI
import ServiceManagement
import OpenOrbitalKit
import OpenOrbitalSettingsUI
import OpenOrbitalCore

/// The menu-bar app: owns the settings, the two routes and the mode controller, and the two windows.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = AppSettings()
    let official: OfficialRoute
    let own: OwnRoute
    /// The motion stream (stage F): its socket exists while own mode runs; this also asks about unknown programs.
    private let motionStream: StreamHost
    let modes: ModeController
    var signalSources: [DispatchSourceSignal] = []

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    /// The settings window's General and Devices tabs (made with the window).
    private var settingsToolbar: SettingsToolbar?
    private var setupWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private let probe = LiveProbe()
    private let led = LEDController.live()
    /// The devices of added recipes: listened to in every mode.
    private let added: AddedDevicesController
    /// 3Dconnexion devices coming and going (never opens them).
    let devices = DeviceMonitor()
    /// SolidCraft opened or quit (from macOS's notices; never asks SolidCraft anything).
    let solidCraft = SolidCraftWatch()
    private var reportWindow: NSWindow?
    /// Smooth scrolling and button actions for the CadMouse Pro Wireless.
    private(set) lazy var cadMouse = CadMouseController(settings: settings.cadMouse)
    /// The LED controller runs while the SpaceMouse Enterprise's recipe is on, the CadMouse controller while the CadMouse's
    /// recipe is on and a CadMouse is connected (docs/history/DESIGN-device-recipe.md, step 8).
    private lazy var ledSwitch = DriverSwitch(DeviceDrivers.enterprise, start: { [led] in led.start() }, stop: { [led] in led.stop() })
    /// The CadMouse's start fails without Accessibility permission: the switch tries again every 2 seconds (as often as the
    /// setup guide looks at the permission) and on every device change, so scrolling starts once the permission is given.
    private lazy var cadMouseSwitch: DriverSwitch = {
        let switcher = DriverSwitch(DeviceDrivers.cadMouse, start: { [weak self] in self?.cadMouse.start() ?? false },
                                    stop: { [weak self] in self?.cadMouse.stop() })
        switcher.retryInterval = 2
        return switcher
    }()
    /// While the Mac is locked the devices show it and let nothing through.
    private let macLock = MacLockMonitor()
    private var settingsObserver: NSObjectProtocol?
    private var statusRequestObserver: NSObjectProtocol?
    private var contextObserver: NSObjectProtocol?
    private var registryObserver: NSObjectProtocol?
    private var showRecipesObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var languageObservers: [NSObjectProtocol] = []

    // MARK: Stage B: recipes from files (docs/history/DESIGN-stage-B.md 1–4)

    /// The settings as the app's window shows them (one for the app; the pane has its own).
    private(set) lazy var settingsStore: SettingsStore = {
        let store = SettingsStore(defaults: settings.defaults)
        // "Open a Screen File…" goes to the same reader and review sheet as a dropped file.
        store.screenFileReceiver = { [weak self] url, scope in
            guard let arrivals = self?.arrivals else { return }
            Task { await arrivals.receiveScreenFile(url, into: scope) }
        }
        // The screens Open Orbital brings for an app's modes: the same review sheet.
        store.readyScreensReceiver = { [weak self] app in
            guard let arrivals = self?.arrivals else { return }
            Task { await arrivals.receiveReadyScreens(forApp: app) }
        }
        return store
    }()
    /// The app's folders; nil when Application Support can't be used (then no added recipe loads and none can be added).
    private let folders = try? AppFolders.standard()
    /// The backup builder's controller (step B11): export, import, automatic backups, undo.
    private(set) lazy var backupController: BackupController? = folders.map { folders in
        let defaults = settings.defaults, info = Bundle.main.infoDictionary
        let handOff = recipeHandOff
        return BackupController(.init(defaults: defaults, domain: SettingsLink.domain, folders: folders,
                                      appVersion: info?["CFBundleShortVersionString"] as? String ?? "0",
                                      appBuild: info?["CFBundleVersion"] as? String ?? "0",
                                      context: { [weak self] in
                                          guard let approvals = self?.approvalsForContext else { return ReviewContext() }
                                          return LiveReviewContext.make(approvals: approvals, defaults: approvals.settings.defaults, connectedDevice: HIDInterfaceReader.connectedName)
                                      },
                                      handOffRecipes: handOff.handOff))
    }
    /// The approvals for the controller's names (set once `approvals` exists; read from the controller's queue).
    nonisolated(unsafe) private var approvalsForContext: RecipeApprovals?
    /// An import's recipes, each on the review sheet in turn; approving stores it `"from": "backup"`.
    private lazy var recipeHandOff: RecipeHandOff = {
        let windows = reviewWindows
        return RecipeHandOff(closeOpen: { windows.closeAll(tag: $0) },
                             review: { [weak self] recipe, source, tag in
                                 guard let inbox = self?.inbox else { return nil }
                                 windows.tagNext(tag)
                                 return try? await inbox.review(.recipe(recipe), source: source)
                             },
                             approve: { [weak self] bytes in
                                 let approvals = self?.approvalsForContext
                                 _ = try? approvals?.approve(bytes, from: .backup)
                                 DispatchQueue.main.async { MainActor.assumeIsolated { self?.loader?.requestLoad() } }
                             })
    }()
    /// A recipe update and a removal make their automatic backup first (the controller's hook; a failed backup stops them).
    private(set) lazy var approvals: RecipeApprovals? = folders.map { folders in
        let made = RecipeApprovals(folders: folders, settings: settings, registry: .shared, backup: backupController?.approvalsBackupHook)
        approvalsForContext = made
        return made
    }
    private let reviewWindows = ReviewWindows()
    /// Files waiting in the Recipes folder (the menu's line and the icon's dot); the app never opens a sheet for them.
    private var waitingRecipes = 0
    private(set) lazy var loader: RecipeLoader? = approvals.map { approvals in
        RecipeLoader(approvals: approvals) { [weak self] scan, _ in
            guard let self else { return }
            self.waitingRecipes = scan.waiting.count
            self.general.setWaiting(scan.waiting)
            self.refreshMenuBarIcon()
        }
    }
    private(set) lazy var inbox: RecipeInbox? = approvals.map { approvals in
        let windows = reviewWindows
        return RecipeInbox(context: LiveReviewContext.make(approvals: approvals, defaults: settings.defaults, connectedDevice: HIDInterfaceReader.connectedName)) { pending in
            DispatchQueue.main.async { MainActor.assumeIsolated { windows.present(pending) } }
        }
    }
    /// The backup builder's actions (step B11); until then the stand-in says "Not available yet.".
    lazy var backupActions: BackupActions = backupController.map { controller in
        let defaults = settings.defaults
        return BackupScreens(controller: controller, context: { [weak self] in
            guard let approvals = self?.approvalsForContext else { return ReviewContext() }
            return LiveReviewContext.make(approvals: approvals, defaults: approvals.settings.defaults, connectedDevice: HIDInterfaceReader.connectedName)
        }) as BackupActions
    } ?? BackupActionsStandIn()
    private(set) lazy var arrivals: FileArrivals? = {
        guard let approvals, let inbox else { return nil }
        let windows = reviewWindows, store = settingsStore
        return FileArrivals(inbox: inbox, approvals: approvals, settings: settingsStore, backup: { [weak self] in self?.backupActions ?? BackupActionsStandIn() },
                            tell: { tellUser($0, $1) }, prepare: { windows.prepare($0) },
                            pictures: { layout, device, scope in
                                let current = store.layouts.screen(scope)
                                let made = ScreenPicture.pictures(proposed: layout.file, current: current)
                                return ReviewPictures(now: made.now, proposed: made.proposed)
                            },
                            changed: { [weak self] in self?.loader?.requestLoad() })
    }()
    private(set) lazy var recipeManager: AppRecipeManager? = {
        guard let arrivals, let approvals else { return nil }
        let windows = reviewWindows
        let manager = AppRecipeManager(arrivals: arrivals, approvals: approvals,
                                context: LiveReviewContext.make(approvals: approvals, defaults: settings.defaults, connectedDevice: HIDInterfaceReader.connectedName),
                                show: { windows.show($0) }, changed: { [weak self] in self?.loader?.requestLoad() })
        manager.openAddDevice = { [weak self] in self?.addDeviceWindow.show() }
        return manager
    }()
    /// "Add a Device…": its recipe goes to the same validator, sheet and approval as a file; after Add Recipe the device's
    /// page opens.
    private(set) lazy var addDeviceWindow = AddDeviceWindow(access: learningAccess,
        review: { [weak self] data, id in await self?.arrivals?.reviewMade(data, id: id) ?? false },
        opened: { [weak self] key in self?.showSettings(device: key) })
    private(set) lazy var general = GeneralStore(
        settings: settingsStore, manager: recipeManager, backup: backupActions,
        startAtLogin: StartAtLogin(isOn: { SMAppService.mainApp.status == .enabled }, set: { [weak self] in self?.setStartAtLogin($0) ?? false }),
        approvals: approvals, assistants: assistants.model,
        assistantHelper: Bundle.main.bundleURL.pathExtension == "app" ? AssistantsModel.helper(in: Bundle.main.bundleURL) : nil)
    /// The one way into macOS for "Add a Device…" and an assistant's watching: one session at a time.
    private let learningAccess = LiveLearningAccess()
    /// "Let AI assistants help" (stage E): serves the MCP helper while the switch is on.
    private(set) lazy var assistants = AssistantHost(settings: settings, approvals: approvals, learning: learningAccess, changed: { [weak self] in self?.refreshMenuBarIcon() },
                                                     diagnostics: { [weak self] lines in
        await MainActor.run { self.map { DiagnosticReport.mcpAnswer($0.diagnosticFacts(logLines: lines)) } }
    },
                                                     review: { [weak self] proposal in
        guard let arrivals = self?.arrivals, let backups = self?.backupController else { return .undecided }
        var bytes: Data?
        if case .recipe(_, let exact) = proposal.content { bytes = exact }
        return await arrivals.review(proposal: proposal.subject, bytes: bytes, source: proposal.source, backUp: { _ = try backups.backupNow(.beforeImport) })
    })

    /// Files that arrived (double-click, Open With, a drop): each goes to its review.
    func receive(_ urls: [URL], arrival: ReviewSource.Arrival) {
        guard let arrivals else { return }
        Task { await arrivals.receive(urls, arrival: arrival) }
    }

    func application(_ application: NSApplication, open urls: [URL]) { receive(urls, arrival: .finder) }

    /// The Claude recipe is on: its parts (the ring's attention, 3DxWare mode) are there.
    private var claudeOn: Bool { BuiltInProvider.claude.isOn() }

    /// A recipe was switched on or off: the routes follow by themselves; the ring and the settings screens follow here.
    private func recipesChanged() {
        led.setAttentionSource(claudeOn)
        devices.follow(DeviceMonitor.others(in: .shared))
        syncStreamDevices()                 // an added device's recipe may have lost or gained its cap
        publishStatus()
        SettingsLink.postRecipesChanged()   // the pane reads the added recipes again
    }

    override init() {
        // The small log in ~/Library/Logs/OpenOrbital (no key presses, nothing of Claude); with CSM_DEBUG=1 also on stderr.
        AppLog.shared.start(echo: ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1")
        AppLog.log(.app, "Open Orbital \(DiagnosticFacts.appVersion) started on macOS \(DiagnosticFacts.macOSVersion), \(DiagnosticFacts.chip)")
        LayoutStore.migrateIfNeeded(settings.defaults)               // once: the settings of 0.1.0 become layouts
        RecipeRegistry.shared.setSwitchedOff(settings.recipesOff)   // before anything reads a module
        official = OfficialRoute(settings: settings)
        motionStream = StreamHost(settings: settings)
        own = OwnRoute(settings: settings, stream: motionStream.service)
        added = AddedDevicesController(settings: settings)
        // The hand-back guard's flag lives next to the recipes (Application Support/OpenOrbital); without that folder there
        // is no guard, and the hand-back on quit works as before.
        let handBack = (try? AppFolders.standard()).map { LiveHandBackGuard(folder: $0.root) }
        modes = ModeController(official: official, own: own, helper: LiveDriverHelper(), handBack: handBack)
        super.init()
        modes.onChange = { [weak self] in
            self?.refreshMenuBarIcon()
            self?.led.setLocked(self?.currentLock ?? false)
            // Own mode quits 3DxWare's helper, which frees the CadMouse's radial button (and the hand-back takes it again).
            self?.publishStatus()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated { self?.cadMouse.retryRadialButton(); self?.publishStatus() }
            }
        }
        // The Enterprise's recipe was switched off while own mode ran (or own mode was chosen with it off): 3DxWare mode is
        // the chosen mode from now on, so the next settings change doesn't try own mode again (A2 review, F2).
        modes.onOwnModeUnavailable = { [weak self] in self?.settings.mode = .official }
        official.onLockChanged = { [weak self] locked in self?.led.setLocked(locked) }
        own.onLockChanged = { [weak self] locked in self?.led.setLocked(locked) }
        own.onBridgeChange = { [weak self] in self?.bridgeChanged(); self?.publishStatus() }
        own.onNotice = { [weak self] in self?.publishStatus() }
        own.onController = { [weak self] in self?.added.ownModeChanged($0) }
        added.onBridgeChange = { [weak self] in self?.bridgeChanged(); self?.publishStatus() }
        added.onStatesChanged = { [weak self] in self?.publishStatus(); self?.syncStreamDevices() }
        added.onBattery = { [weak self] in self?.addedBattery($0, $1) }
        own.onLEDOutput = { [weak self] output in self?.led.borrow(output) }
        own.onWirelessBattery = { [weak self] percent in
            guard let defaults = self?.settings.defaults else { return }
            if defaults.object(forKey: SettingsLink.wirelessBatteryKey) as? Int == percent,
               let date = defaults.object(forKey: SettingsLink.wirelessBatteryDateKey) as? Date, Date().timeIntervalSince(date) < 600 { return }
            defaults.set(percent, forKey: SettingsLink.wirelessBatteryKey)
            defaults.set(Date(), forKey: SettingsLink.wirelessBatteryDateKey)
            SettingsLink.postStatusChanged()
        }
        led.onLockKey = { [weak self] in self?.toggleDeviceLock() }
        own.onLockKey = { [weak self] in self?.toggleDeviceLock() }
        macLock.onChange = { [weak self] locked in self?.applyMacLock(locked) }
        applyMacLock(macLock.isLocked)
        led.setAttentionEnabled(settings.ledAttention)
        led.setAttentionSource(claudeOn)
        registryObserver = NotificationCenter.default.addObserver(forName: RecipeRegistry.didChange, object: RecipeRegistry.shared,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recipesChanged() }
        }
        if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" {
            led.debug = { FileHandle.standardError.write(Data(("[OpenOrbital] " + $0 + "\n").utf8)) }
            cadMouse.log = { FileHandle.standardError.write(Data(("[OpenOrbital] " + $0 + "\n").utf8)) }
        } else {
            // The CadMouse's start, stop and refusals (not its scroll lines) in the app's log.
            cadMouse.log = { line in if line.hasPrefix("CadMouse:") { AppLog.log(.device, line) } }
        }
    }

    /// An added device said its battery level: kept for the settings and the menu, at most every ten minutes when unchanged.
    private func addedBattery(_ device: String, _ percent: Int) {
        let defaults = settings.defaults
        var levels = defaults.dictionary(forKey: SettingsLink.addedBatteriesKey) as? [String: Int] ?? [:]
        var dates = defaults.dictionary(forKey: SettingsLink.addedBatteryDatesKey) as? [String: Date] ?? [:]
        if levels[device] == percent, let date = dates[device], Date().timeIntervalSince(date) < 600 { return }
        levels[device] = percent; dates[device] = Date()
        defaults.set(levels, forKey: SettingsLink.addedBatteriesKey)
        defaults.set(dates, forKey: SettingsLink.addedBatteryDatesKey)
        SettingsLink.postStatusChanged()
    }

    // MARK: The log

    /// The connected devices by model and connection, as last logged.
    private var loggedDevices: [String] = []
    /// A device came or went: the log says which models are connected now (never a serial number or a USB place).
    private func devicesChanged() {
        let now = DiagnosticFacts.deviceLines(ConnectedDevices.transports(devices.devices, added: added.states, registry: .shared))
        guard now != loggedDevices else { return }
        let gone = loggedDevices.filter { !now.contains($0) }, came = now.filter { !loggedDevices.contains($0) }
        for line in came { AppLog.log(.device, "connected: " + line) }
        for line in gone { AppLog.log(.device, "disconnected: " + line) }
        loggedDevices = now
    }

    /// The navigation bridge's state, as last logged. It starts "off", so the start does not log "off" before the bridge
    /// comes up; "off" is logged only when a running bridge goes off (its setting, or own mode stopping).
    private var loggedBridge = DiagnosticFacts.bridgeLine(state: "off", clients: [])
    private func bridgeChanged() {
        let own = modes.state == .running(.own)
        let state = own ? self.own.navBridgeState : added.bridgeState
        let names = own ? self.own.navBridgeClientNames : []
        let line = DiagnosticFacts.bridgeLine(state: state, clients: names)
        guard line != loggedBridge else { return }
        loggedBridge = line
        // A client that connects is logged once, with its name, by the bridge itself ("navigation bridge: client
        // connected, calls itself …") or by the motion stream; here only the bridge waiting again or going off.
        guard state != "connected" else { return }
        AppLog.log(.bridge, line)
    }

    // MARK: SolidCraft and the diagnostic report

    /// Whether SolidCraft gets the cap through the bridge: own screen mode chosen, "Move SolidCraft's view" on and the
    /// SolidCraft recipe in use.
    var solidCraftLink: SolidCraftLink {
        let own = modes.state == .running(.own) || settings.mode == .own
        return SolidCraftLink.state(ownMode: own, bridgeOn: settings.navBridge && BuiltInProvider.solidcraft.isOn(),
                                    installed: solidCraft.isInstalled, running: solidCraft.isRunning,
                                    connected: modes.state == .running(.own) && self.own.navBridgeConnected)
    }

    /// What the diagnostic report says, read now. Nothing here opens a device or asks another app.
    func diagnosticFacts(logLines: Int = DiagnosticReport.logLines) -> DiagnosticFacts {
        AppLog.shared.flush()
        let transports = ConnectedDevices.transports(devices.devices, added: added.states, registry: .shared)
        let mode = settings.mode
        let running: String = { if case .running(let mode) = modes.state { return mode.rawValue }; return "stopped" }()
        let ownRuns = modes.state == .running(.own)
        let checks = SetupChecks.items(for: probe, mode: ownRuns ? .own : mode, claude: claudeOn, solidCraft: solidCraftLink)
            .map { DiagnosticFacts.Check(status: "\($0.status)", title: $0.title, detail: $0.detail) }
        return DiagnosticFacts(
            created: Date(), appVersion: DiagnosticFacts.appVersion, macOS: DiagnosticFacts.macOSVersion, chip: DiagnosticFacts.chip,
            chosenMode: mode.rawValue, runningMode: running, lastError: modes.lastError,
            devices: DiagnosticFacts.deviceLines(transports),
            driverInstalled: probe.driverInstalled,
            driverVersion: DiagnosticFacts.bundleVersion(at: "/Library/Frameworks/3DconnexionNavlib.framework"),
            helperInstalled: FileManager.default.fileExists(atPath: LiveDriverHelper.path),
            helperRunning: LiveDriverHelper.isRunning, helperVersion: DiagnosticFacts.bundleVersion(at: LiveDriverHelper.path),
            bridgeSetting: settings.navBridge, oldPort: settings.navBridgePort, port: Int(NavBridgeServer.defaultPort),
            bridgeState: ownRuns ? own.navBridgeState : added.bridgeState, bridgeClients: ownRuns ? own.navBridgeClientNames : [],
            solidCraftInstalled: solidCraft.isInstalled, solidCraftRunning: solidCraft.isRunning, solidCraftVersion: solidCraft.version,
            solidCraftLink: solidCraftLink, recipesOff: settings.recipesOff.sorted(),
            appsWithScreens: settingsStore.layouts.apps, keyLogOn: settings.keyLog, checks: checks,
            log: logLines > 0 ? AppLog.shared.tail(logLines) : [])
    }

    /// Help › Save Diagnostic Report…: the report is shown first, whole; Save asks where it goes. Never sent anywhere.
    func showDiagnosticReport() {
        reportWindow?.close(); reportWindow = nil
        let facts = diagnosticFacts()
        let text = DiagnosticReport.text(facts)
        show(&reportWindow, title: tr("report.window.title", "Diagnostic Report"), size: NSSize(width: 640, height: 600), resizable: false) {
            DiagnosticReportView(text: text, save: { [weak self] in Diagnostics.save(text, date: facts.created, from: self?.reportWindow) },
                                 close: { [weak self] in self?.reportWindow?.close() })
        }
    }

    // MARK: CadMouse

    var cadMouseConnected: Bool { devices.devices.contains { $0.kind == .cadMouseProWireless } }

    /// Runs the CadMouse handling while a CadMouse is connected (and its recipe is on).
    private func refreshCadMouse() {
        cadMouseSwitch.condition = cadMouseConnected
        publishStatus()
    }

    func setCadMouse(_ value: CadMouseSettings) {
        settings.cadMouse = value
        cadMouse.update(value)
        publishStatus()
    }

    /// The CadMouse's firmware version as macOS's Bluetooth report lists it (slow, so in the background, once).
    private func readCadMouseFirmware() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPBluetoothDataType"]
            let pipe = Pipe(); task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            task.waitUntilExit()
            let product = String(format: "Product ID: 0x%04X", DeviceDrivers.cadMouse.device.productID)
            guard let block = text.range(of: product).map({ text[$0.upperBound...] }),
                  let line = block.split(separator: "\n").first(where: { $0.contains("Firmware Version:") }) else { return }
            let version = line.components(separatedBy: "Firmware Version:").last?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !version.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.settings.defaults.set(version, forKey: SettingsLink.firmwareKey)
                    SettingsLink.postStatusChanged()
                }
            }
        }
    }

    // MARK: Link with the settings screens (own window and the System Settings pane)

    /// Writes what the settings screens show (connected devices, mode, errors) and tells them to refresh.
    /// The added devices with a cap that are listening: while own mode runs their cap reaches the motion stream too.
    private func syncStreamDevices() {
        motionStream.service.hub.addedDevices = StreamHub.addedDevicesWithCap(added.states, registry: .shared)
    }

    /// The one warning line of the menu and the settings: the mode's last problem, else what own mode says about the devices
    /// it runs (the Enterprise could not be held; the SpaceMouse Wireless's receiver is not ready or was left alone).
    private var statusProblem: String? {
        modes.lastError ?? (modes.state == .running(.own) ? own.notice : nil)
    }

    func publishStatus() {
        let defaults = settings.defaults
        let transports = ConnectedDevices.transports(devices.devices, added: added.states, registry: .shared)
        defaults.set(transports.keys.sorted(), forKey: SettingsLink.connectedDevicesKey)
        defaults.set(added.states.mapValues(\.text), forKey: SettingsLink.addedDevicesKey)
        defaults.set(cadMouse.radialAvailable, forKey: SettingsLink.radialAvailableKey)
        switch modes.state {
        case .running(let mode): defaults.set(mode.rawValue, forKey: SettingsLink.runningModeKey)
        case .stopped: defaults.removeObject(forKey: SettingsLink.runningModeKey)
        }
        defaults.set(statusProblem, forKey: SettingsLink.lastErrorKey)
        defaults.set(modes.state == .running(.own) ? own.navBridgeState : added.bridgeState, forKey: SettingsLink.bridgeStateKey)
        defaults.set(modes.state == .running(.own) ? own.navBridgeClaim : nil, forKey: SettingsLink.bridgeClaimKey)
        defaults.set(transports, forKey: SettingsLink.transportsKey)
        defaults.set(probe.accessibilityGranted, forKey: SettingsLink.accessibilityKey)
        if let smart = ThreeDxCadMouseSettings.smartScrollingOn() { defaults.set(smart, forKey: SettingsLink.smartScrollingKey) }
        else { defaults.removeObject(forKey: SettingsLink.smartScrollingKey) }
        defaults.set(probe.driverInstalled, forKey: SettingsLink.driverInstalledKey)
        defaults.set(probe.profileAdded, forKey: SettingsLink.profileAddedKey)
        defaults.set(solidCraft.isRunning, forKey: SettingsLink.solidCraftRunningKey)
        defaults.set(solidCraft.isInstalled, forKey: SettingsLink.solidCraftInstalledKey)
        defaults.synchronize()
        SettingsLink.postStatusChanged()
    }

    /// A settings screen changed something: read it back and apply it.
    private func applyChangedSettings() {
        settings.defaults.synchronize()
        LanguageSetting.apply(settings)   // the pane may have changed the language
        RecipeRegistry.shared.setSwitchedOff(settings.recipesOff)
        cadMouse.update(settings.cadMouse)
        own.applySettings(); official.applySettings(); added.applySettings()
        led.setAttentionEnabled(settings.ledAttention)
        assistants.follow()
        followChosenMode()
        publishStatus()
    }

    /// Runs the mode the settings hold. A switch in progress is waited for, and the settings are read again after it: until
    /// then `modes.state` is the mode before it.
    private func followChosenMode() {
        let wanted = settings.mode
        if wanted == .official { modes.stopWaitingForDevice() }
        if modes.isSwitching {
            Task { @MainActor in if await modes.settled() { followChosenMode() } }
            return
        }
        // Own mode waiting for an unplugged SpaceMouse stays the chosen mode: a try now would fail and save 3DxWare mode.
        let waits = wanted == .own && modes.waitsForDevice && !own.isDevicePresent
        if modes.state != .running(wanted), !waits {
            Task { @MainActor in
                let previous: AppMode? = { if case .running(let mode) = modes.state { return mode }; return nil }()
                if !(await modes.switchTo(wanted)), let previous { settings.mode = previous }
                refreshMenuBarIcon()
                publishStatus()
            }
        }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        startFollowingLanguage()
        if claudeOn { HookInstaller.refreshScriptIfInstalled() }   // a new app version may bring a newer hook script
        buildStatusItem()
        ledSwitch.begin()
        if ProcessInfo.processInfo.environment["CSM_SHOW_SETTINGS"] == "1" { showSettings() }   // developer: look at the screens
        settingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: SettingsLink.settingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyChangedSettings() }
        }
        statusRequestObserver = DistributedNotificationCenter.default().addObserver(
            forName: SettingsLink.statusRequest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishStatus() }
        }
        // Developer runs only: `OpenOrbital --set-context` sets an app's mode by hand (runtime only, nothing stored).
        if ContextCommand.listens(environment: ProcessInfo.processInfo.environment) {
            contextObserver = DistributedNotificationCenter.default().addObserver(
                forName: ContextCommand.notification, object: nil, queue: .main) { [weak self] note in
                let request = ContextCommand.read(note.userInfo)
                MainActor.assumeIsolated {
                    guard let self, let request else { NSLog("[OpenOrbital] --set-context: not a valid request"); return }
                    let taken = self.own.setContext(request.ids, forApp: request.app)
                    NSLog("[OpenOrbital] --set-context %@ [%@]: %@", request.app, request.ids.joined(separator: ","),
                          taken ? "set" : "not set (own mode not running, an app the device doesn't know, or bad ids)")
                }
            }
        }
        cadMouse.onBattery = { [weak self] percent in
            guard let defaults = self?.settings.defaults else { return }
            defaults.set(percent, forKey: SettingsLink.batteryKey)
            defaults.set(Date(), forKey: SettingsLink.batteryDateKey)
            SettingsLink.postStatusChanged()
        }
        readCadMouseFirmware()
        devices.onChange = { [weak self] change in
            self?.devicesChanged(); self?.refreshCadMouse()
            // Plugged in again: own mode that ended with the device comes back.
            if change.kind == .connected, ConnectedDevices.transports([change.identity], added: [:], registry: .shared)[DeviceKind.spaceMouseEnterprise.settingsKey] != nil {
                Task { @MainActor in await self?.modes.deviceConnected() }
            }
        }
        devices.follow(DeviceMonitor.others(in: .shared))
        devices.start()
        solidCraft.onChange = { [weak self] in self?.publishStatus() }
        solidCraft.start()
        cadMouseSwitch.condition = cadMouseConnected
        cadMouseSwitch.begin()
        refreshCadMouse()
        showRecipesObserver = DistributedNotificationCenter.default().addObserver(
            forName: SettingsLink.showRecipes, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showRecipesRequested() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.added.wake(); self?.loader?.requestLoad() }
        }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { LearningSession.endAll(.sleep); self?.added.sleep() }
        }
        if let approvals { RecipeRegistry.shared.setUserLoader { approvals.read() } }
        Task { @MainActor in
            // The approved recipes load before own mode starts, so keys never flash "unavailable" (design 4.3).
            await AppStartup.run(loadRecipes: { await loader?.loadNow() }, startController: { await modes.start(settings.mode) })
            added.start()                                    // after own mode, so its controller is there from the first key
            loader?.startWatching()
            assistants.follow()      // after the recipes loaded: an assistant sees them all
            refreshMenuBarIcon()
            publishStatus()
            if !settings.setupShown { settings.setupShown = true; showSetup() }
        }
    }

    /// Quitting while in own mode must first give the device back to 3DxWare.
    /// Everything that quits (menu, Ctrl-C, `kill`, the installer) goes through `quitGracefully()`: hand back first, then terminate.
    /// (`terminate:` called from inside a main-queue block cannot wait for async work: the first version deadlocked on SIGTERM.)
    func quitGracefully() {
        LearningSession.endAll(.appQuit)                 // "Add a Device…" lets its device go first
        added.end()
        assistants.stop()
        Task { @MainActor in
            await handBackBeforeQuit()
            NSApp.terminate(nil)        // the hand-back is done (or given up on), so this ends the app at once
        }
    }

    /// The hand-back ran (or ran out of time): the app may end now.
    private var handedBack = false
    /// How long a quit waits for the hand-back at most; past it the app ends anyway and the hand-back guard's flag stays,
    /// so the watchdog and the next launch start 3DconnexionHelper.
    static let quitDeadline: TimeInterval = 20

    private func handBackBeforeQuit() async {
        _ = await modes.shutdown(within: Self.quitDeadline)
        handedBack = true
        ledSwitch.end(); led.stop()
        cadMouseSwitch.end(); cadMouse.stop()
    }

    /// System shutdown and logout arrive here directly (not from a main-queue block). Only wait when there is something to hand back.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        LearningSession.endAll(.appQuit)
        added.end()
        assistants.stop()
        // Nothing to hand back (or `quitGracefully` already did): end now. Otherwise wait, also for a mode switch in progress.
        if handedBack || !modes.mustShutDownBeforeQuit { return .terminateNow }
        Task { @MainActor in
            await handBackBeforeQuit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Lock key and LEDs

    private var currentLock: Bool {
        switch modes.state {
        case .running(.official): return official.isLocked
        case .running(.own): return own.isLocked
        case .stopped: return false
        }
    }

    /// The lock key on the device: lock into the app in front (own mode) or hold the Claude keys (3DxWare mode).
    private func applyMacLock(_ locked: Bool) {
        if locked { LearningSession.endAll(.macLocked) }
        own.macLocked = locked
        added.macLocked = locked
        official.macLocked = locked
        cadMouse.macLocked = locked
        if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenOrbital] Mac \(locked ? "locked: devices blocked" : "unlocked")\n".utf8))
        }
    }

    func toggleDeviceLock() {
        guard !macLock.isLocked else { return }
        if ProcessInfo.processInfo.environment["CSM_DEBUG"] == "1" {
            FileHandle.standardError.write(Data("[OpenOrbital] LOCK key pressed (mode \(modes.state))\n".utf8))
        }
        switch modes.state {
        case .running(.official): official.toggleLock()
        case .running(.own): own.toggleLock()
        case .stopped: break
        }
        led.setLocked(currentLock)
    }

    func setLEDAttention(_ value: Bool) { settings.ledAttention = value; led.setAttentionEnabled(value); publishStatus() }

    // MARK: Menu bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "OpenOrbital")
        if let button = item.button {
            // Files dropped on the icon go where a double-click goes (design 1.2).
            let drop = StatusDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] urls in MainActor.assumeIsolated { self?.receive(urls, arrival: .finder) } }
            button.addSubview(drop)
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        menuNeedsUpdate(menu)
    }

    private func refreshMenuBarIcon() {
        let name: String
        switch modes.state {
        case .running(.own): name = "computermouse.fill"
        default: name = "computermouse"
        }
        // An eye while an assistant watches a device (stage E6).
        let symbol = NSImage(systemSymbolName: assistants.watch.watching != nil ? "eye" : name, accessibilityDescription: "OpenOrbital")
        statusItem?.button?.image = waitingRecipes > 0 || assistants.asksUser ? symbol.map(Self.withDot) : symbol
    }

    /// The icon with a small dot at its top right: a recipe file or an assistant's proposal waits for review.
    private static func withDot(_ image: NSImage) -> NSImage {
        let size = image.size
        let dotted = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: size.width - 6, y: size.height - 6, width: 6, height: 6)).fill()
            return true
        }
        dotted.isTemplate = true
        return dotted
    }

    /// The menu is rebuilt every time it opens, so it always shows the current state. Its content is `StatusMenu`'s
    /// model; here it only becomes menu items, and each item's action goes to the call the device or the settings use.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let sections = StatusMenu.build(menuInput())
        for (index, section) in sections.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            fill(menu, with: section)
        }
    }

    /// What the menu shows, read now. Opening a status-item menu does not change the app in front, so the Lock line names
    /// the app own mode tracks.
    private func menuInput() -> StatusMenu.Input {
        let defaults = settings.defaults
        let connected = ConnectedDevices.transports(devices.devices, added: added.states, registry: .shared)
        var batteries = defaults.dictionary(forKey: SettingsLink.addedBatteriesKey) as? [String: Int] ?? [:]
        batteries[DeviceKind.cadMouseProWireless.settingsKey] = defaults.object(forKey: SettingsLink.batteryKey) as? Int
        batteries[DeviceKind.spaceMouseWireless.settingsKey] = defaults.object(forKey: SettingsLink.wirelessBatteryKey) as? Int
        let own = modes.state == .running(.own)
        var input = StatusMenu.Input(mode: modes.state, lastError: statusProblem, connected: connected, batteries: batteries,
                                screens: own ? self.own.screenChoices : [], shownLayer: own ? self.own.shownLayer : nil,
                                lock: own ? self.own.lockChoice : nil, plan: self.own.planName,
                                startAtLogin: SMAppService.mainApp.status == .enabled, settings: settings)
        input.waitingRecipes = waitingRecipes
        input.proposals = assistants.lines
        input.requests = assistants.requestLines
        return input
    }

    /// Adds the model's items to a menu (submenus too).
    private func fill(_ menu: NSMenu, with items: [MenuItem]) {
        let font = NSFont.menuFont(ofSize: 0)
        // Text at the right: a right-aligned tab stop past the longest title of this menu.
        let widest = items.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let widestTrailing = items.compactMap { $0.trailing.map { ($0 as NSString).size(withAttributes: [.font: font]).width } }.max() ?? 0
        let tabStop = widest + 32 + widestTrailing
        for model in items {
            if model.isSeparator { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: model.title, action: nil, keyEquivalent: model.key)
            if let trailing = model.trailing {
                let style = NSMutableParagraphStyle()
                style.tabStops = [NSTextTab(textAlignment: .right, location: tabStop)]
                let text = NSMutableAttributedString(string: model.title + "\t", attributes: [.font: font, .paragraphStyle: style])
                text.append(NSAttributedString(string: trailing, attributes: [.font: font, .paragraphStyle: style,
                                                                               .foregroundColor: NSColor.secondaryLabelColor]))
                item.attributedTitle = text
            }
            item.state = model.checked ? .on : .off
            if !model.children.isEmpty {
                let submenu = NSMenu(title: model.title)
                submenu.autoenablesItems = false
                fill(submenu, with: model.children)
                item.submenu = submenu
            } else if let action = model.action, model.enabled {
                item.target = self
                item.action = #selector(performMenuAction(_:))
                item.representedObject = MenuActionBox(action)
            }
            item.isEnabled = model.enabled && (item.submenu != nil || item.action != nil)
            menu.addItem(item)
        }
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        guard let action = (sender.representedObject as? MenuActionBox)?.action else { return }
        perform(action)
    }

    /// Each menu action goes to the call the device keys or the settings screens use.
    func perform(_ action: MenuAction) {
        switch action {
        case .chooseMode(let mode): switchMode(mode)
        case .showScreen(let key): own.chooseScreen(key: key)
        case .followApps: own.followApps()
        case .toggleLock: toggleDeviceLock()
        case .setShowSessions(let value): setShowSessions(value)
        case .setUsageWindow(let window): setUsageWindow(window)
        case .setLEDAttention(let value): setLEDAttention(value)
        case .setScrollInverted(let value): setScrollInverted(value)
        case .setCadMouseSmoothScrolling(let value): var cad = settings.cadMouse; cad.smoothScrolling = value; setCadMouse(cad)
        case .openDeviceSettings(let key): showSettings(device: key)
        case .openSettings: showSettings()
        case .openSetup: showSetup()
        case .toggleStartAtLogin: setStartAtLogin(SMAppService.mainApp.status != .enabled)
        case .openAbout: showAbout()
        case .saveDiagnosticReport: showDiagnosticReport()
        case .showLog: Diagnostics.showLogInFinder()
        case .quit: quitGracefully()
        case .addRecipe: recipeManager?.addRecipe()
        case .showWaitingRecipes: showGeneral()
        case .reviewProposal(let id): assistants.open(id)
        case .answerAssistant(let id): assistants.answer(id)
        }
    }

    // MARK: Settings the menu and the settings screens change

    func switchMode(_ mode: AppMode) {
        Task { @MainActor in
            if await modes.choose(mode) { settings.mode = mode }
            refreshMenuBarIcon()
            publishStatus()
        }
    }

    func setScrollInverted(_ value: Bool) { settings.scrollInverted = value; own.applySettings(); publishStatus() }

    func setUsageWindow(_ window: UsageWindow) {
        settings.usageWindow = window
        own.applySettings(); official.applySettings()
        publishStatus()
    }

    func setShowSessions(_ value: Bool) { settings.showSessions = value; own.applySettings(); publishStatus() }

    @discardableResult
    func setStartAtLogin(_ on: Bool) -> Bool {
        let service = SMAppService.mainApp
        do { if on { try service.register() } else { try service.unregister() } }
        catch { NSLog("[OpenOrbital] start at login failed: %@", error.localizedDescription); AppLog.log(.error, "start at login: \(error.localizedDescription)") }
        return service.status == .enabled
    }

    // MARK: Language

    /// Hands macOS's languages and the stored choice to the lookup, and follows it: window titles and the device's screen
    /// are made again whenever the language changes (the menu is built each time it opens; the views redraw themselves).
    /// macOS's own language list is read now and when macOS reports a locale change; a language changed in System Settings
    /// is otherwise taken at the next launch.
    private func startFollowingLanguage() {
        LanguageSetting.apply(settings)
        languageObservers.append(NotificationCenter.default.addObserver(forName: Strings.didChange, object: Strings.shared, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.languageChanged() }
        })
        languageObservers.append(NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { LanguageSetting.apply(self.settings) } }
        })
    }

    private func languageChanged() {
        settingsToolbar?.languageChanged()
        setupWindow?.title = Self.setupTitle
        aboutWindow?.title = Self.aboutTitle
        own.languageChanged()
    }

    private static var aboutTitle: String { tr("menu.window.about", "About Open Orbital") }
    private static var setupTitle: String { tr("menu.window.setup", "Open Orbital — Setup") }

    // MARK: Windows

    /// Version, the "not affiliated" line and the licences of what ships inside (Lucide's LICENSE, whole).
    func showAbout() {
        show(&aboutWindow, title: Self.aboutTitle, size: NSSize(width: 560, height: 600)) { AboutView(isStubBuild: NavlibKind.isStub) }
    }

    func showSetup() {
        show(&setupWindow, title: Self.setupTitle, size: NSSize(width: 560, height: 520)) {
            SetupView(model: SetupModel(controller: self, probe: self.probe))
        }
    }

    /// Opens the settings window on a device's page (its recipe's settings key). The page is read when the window is
    /// made, so an open settings window is made again.
    func showSettings(device settingsKey: String) {
        settings.defaults.set(settingsKey, forKey: DeviceSettingsView.deviceKey)
        settingsStore.section = .devices
        settingsWindow?.close()
        settingsWindow = nil
        showSettings()
    }

    /// The pane's `showRecipes` notice: any local process can post it, so it is taken at most once a second and only
    /// brings the window forward (review): it never closes a window.
    private var lastShowRecipes = Date.distantPast
    private func showRecipesRequested() {
        guard Date().timeIntervalSince(lastShowRecipes) >= 1 else { return }
        lastShowRecipes = Date()
        showGeneral()
    }

    /// Shows General › Recipes. An open settings window is brought forward and switches page only when nothing is in
    /// progress there (no sheet, no remove confirmation, no field being edited); it is never closed.
    func showGeneral() {
        guard let window = settingsWindow, window.isVisible else {
            settingsStore.section = .general
            settingsWindow?.close(); settingsWindow = nil
            showSettings()
            return
        }
        Self.bringForward(window)
        let editing = window.firstResponder is NSText
        if window.attachedSheet == nil, general.removing == nil, !editing { settingsStore.showPage = "general" }
    }

    func showSettings() {
        let made = settingsWindow == nil
        show(&settingsWindow, title: settingsStore.section.title, size: NSSize(width: 720, height: 660), resizable: true, rebuilds: false) {
            SettingsView(model: SettingsModel(controller: self))
        }
        if made, let window = settingsWindow { settingsToolbar = SettingsToolbar(store: settingsStore, window: window) }
    }

    /// The app first, then the window: a menu-bar app's window made key while the app is not yet active draws its
    /// controls inactive (grey switches) until it is clicked.
    private static func bringForward(_ window: NSWindow) {
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
    }

    private func show<Content: View>(_ window: inout NSWindow?, title: String, size: NSSize, resizable: Bool = false, rebuilds: Bool = true, content: () -> Content) {
        if let existing = window {
            Self.bringForward(existing)
            return
        }
        let hosting = NSHostingController(rootView: rebuilds ? AnyView(content().languageRoot()) : AnyView(content()))
        let created = NSWindow(contentViewController: hosting)
        created.title = title
        created.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable, .miniaturizable]
        var size = size
        if resizable {
            // The window follows the room there is: tall enough to show a whole device drawing, and free to resize.
            hosting.sizingOptions = []
            let room = NSScreen.main?.visibleFrame.height ?? 900
            size.height = min(max(size.height, 1000), room - 60)
            created.contentMinSize = NSSize(width: 680, height: 560)
        }
        created.setContentSize(size)
        created.isReleasedWhenClosed = false
        created.center()
        window = created
        Self.bringForward(created)
    }
}

/// A menu action in a menu item's `representedObject`.
private final class MenuActionBox: NSObject {
    let action: MenuAction
    init(_ action: MenuAction) { self.action = action }
}
