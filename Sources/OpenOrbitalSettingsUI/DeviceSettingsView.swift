import SwiftUI
import OpenOrbitalCore

/// The device settings, laid out like the mockup (`mockups/Open Orbital Settings Pane.fig`): a device card, tabs per
/// kind of device, grouped rows. Wording follows Apple's and 3Dconnexion's settings: short labels, sentence case for
/// labels and headers, Title Case for buttons and menu items, "3DxWare" for the vendor driver.
/// Shown in the System Settings pane and in the app's own settings window. Only options that work are shown.
public struct DeviceSettingsView: View {
    @ObservedObject var store: SettingsStore
    /// The General page's model (recipes, backup, startup), shared by every page of this view.
    let general: GeneralStore
    /// What the app's window adds at the end of the General page (the setup guide, Claude Code's hooks); nil in the pane.
    let generalExtras: AnyView?
    /// Whether General and Devices are a segmented control at the top: in the pane, which has no toolbar. The app's
    /// window shows them as toolbar tabs instead.
    let sectionPicker: Bool
    @State var device: DeviceChoice
    /// The tab chosen per device (its settings key), as far as this view has shown the device.
    @State private var tabs: [String: DeviceTab] = [:]
    /// The key picked on the drawing or in the list, per device.
    @State private var picked: [String: String] = [:]
    /// The segment of the app bar chosen per device, as far as this view has shown the device.
    @State private var appTabs: [String: AppPart] = [:]
    /// The SpaceMouse Wireless's Cap: the app whose cap settings are shown (nil: Any Application).
    @State var capApp: String?

    /// The page opens where you left it (stored next to the settings, so the app's window and the pane agree).
    public static let deviceKey = "ui.device"
    static let configureKey = "ui.configure"
    /// Where a device's tab is kept; the first three devices have names from before recipes.
    static func tabKey(_ device: String) -> String {
        ["cadMouseProWireless": "ui.cadMouseTab", "spaceMouseEnterprise": "ui.enterpriseTab", "spaceMouseWireless": "ui.wirelessTab"][device]
            ?? "ui.tab." + device
    }

    /// The page of the device shown; nil when no device recipe is loaded.
    var page: DevicePage? { device.kind.recipe.map(DevicePage.init) }

    /// The tab of the device shown: the one chosen here, else the stored one, else what the device is for.
    var tab: DeviceTab {
        get {
            tabs[device.rawValue] ?? store.settings.defaults.string(forKey: Self.tabKey(device.rawValue)).flatMap(DeviceTab.init(rawValue:))
                ?? page?.firstTab ?? .device
        }
        nonmutating set {
            tabs[device.rawValue] = newValue
            store.settings.defaults.set(newValue.rawValue, forKey: Self.tabKey(device.rawValue))
        }
    }

    /// Any Application's page under Apps (`openedApp`): the id no app has (Any Application's layout id).
    static let anyAppPage = LayoutStore.anyID

    /// The segment of the app bar: the one chosen here, else the stored one, else Overview (Screen for Any Application);
    /// always one the open page has.
    var appTab: AppPart {
        get {
            let bar = page?.appBar(anyApp: openedApp == Self.anyAppPage) ?? []
            let chosen = appTabs[device.rawValue]
                ?? store.settings.defaults.string(forKey: RememberedPlace.appTabKey(device.rawValue)).flatMap(AppPart.init(rawValue:))
            return chosen.flatMap { bar.contains($0) ? $0 : nil } ?? bar.first ?? .screen
        }
        nonmutating set {
            appTabs[device.rawValue] = newValue
            store.settings.defaults.set(newValue.rawValue, forKey: RememberedPlace.appTabKey(device.rawValue))
        }
    }

    /// Opens an app's page (nil: the list; `anyAppPage`: Any Application), keeping the segment, and points the Screen and
    /// Keys editors at it (an app keeps the mode chosen while it stays the same app).
    func openPage(_ app: String?) {
        openedApp = app
        guard let app else { return }
        if app == Self.anyAppPage { configure = .anyApp } else if configure.app != app { configure = .app(app) }
    }

    var pickedKey: String? {
        get { picked[device.rawValue] }
        nonmutating set { picked[device.rawValue] = newValue }
    }

    /// `selectedKey`: a key picked from the start (for screenshots of the screens).
    /// `openedApp`, `screenKey`: an app's page (`anyAppPage` for Any Application) or a display key open from the start
    /// (screenshots too); `capApp`: the app the SpaceMouse Wireless's Cap shows.
    /// `general`: the General page's model; nil makes the pane's (it lists and switches recipes, and opens the app for
    /// everything else).
    public init(store: SettingsStore, general: GeneralStore? = nil, generalExtras: AnyView? = nil, sectionPicker: Bool = true, selectedKey: String? = nil,
                openedApp: String? = nil, capApp: String? = nil, screenKey: Int? = nil,
                editingBlock: BuiltBlock? = nil, pickingIcon: Bool = false, iconSearch: String? = nil) {
        self.store = store
        self.general = general ?? GeneralStore(settings: store, manager: nil, startAtLogin: nil, approvals: (try? AppFolders.standard()).map { RecipeApprovals(folders: $0, settings: store.settings) })
        self.generalExtras = generalExtras
        self.sectionPicker = sectionPicker
        _draft = State(initialValue: editingBlock)
        _draftIsNew = State(initialValue: editingBlock.map { block in !store.builtBlocks.contains { $0.id == block.id } } ?? false)
        _pickingIcon = State(initialValue: pickingIcon)
        _iconSearch = State(initialValue: iconSearch ?? "")
        _screenKey = State(initialValue: screenKey)
        _capApp = State(initialValue: capApp)
        let defaults = store.settings.defaults
        let device = defaults.string(forKey: Self.deviceKey).flatMap(DeviceChoice.init(stored:)) ?? DeviceChoice.available.first ?? .none
        device.kind.recipe.map(DevicePage.init)?.migrateRememberedTab(defaults)
        _device = State(initialValue: device)
        _picked = State(initialValue: selectedKey.map { [device.rawValue: $0] } ?? [:])
        var scope = LayoutScope(text: defaults.string(forKey: Self.configureKey) ?? "")
        // The Apps tab reopens where it was: an app's page (the scope in `ui.configure`) or the list.
        var page = openedApp ?? (defaults.bool(forKey: RememberedPlace.appsPageKey) ? scope.app ?? Self.anyAppPage : nil)
        if let app = page, app != Self.anyAppPage, scope.app != app { scope = .app(app) }
        if page == Self.anyAppPage { scope = .anyApp }
        if page == "" { page = nil }
        _openedApp = State(initialValue: page)
        _configure = State(initialValue: scope)
    }

    /// A device in the Devices part. The raw value is stored under `ui.device`: the device recipe's `settingsKey`.
    struct DeviceChoice: RawRepresentable, Hashable, Identifiable {
        let rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        /// No device: no device recipe is loaded.
        static let none = DeviceChoice(rawValue: "")
        var id: String { rawValue }
        var kind: DeviceKind { DeviceKind(settingsKey: rawValue) }

        /// A stored `ui.device`: a loaded device's settings key, or a name stored before stage A2 (`cadMouse`,
        /// `enterprise`, `wireless`). `general`, stored before the toolbar tabs, is no device.
        init?(stored: String) {
            let old = ["cadMouse": "cadMouseProWireless", "enterprise": "spaceMouseEnterprise", "wireless": "spaceMouseWireless"]
            self.init(rawValue: old[stored] ?? stored)
            guard !rawValue.isEmpty, kind.recipe != nil else { return nil }
        }

        /// The devices whose recipe is loaded (switched on or off), by name.
        static var available: [DeviceChoice] {
            RecipeRegistry.current.allRecipes.compactMap(\.device).sorted { $0.shownName < $1.shownName }.map { DeviceChoice(rawValue: $0.settingsKey) }
        }

        /// The name in the picker.
        var title: String { kind.displayName }
    }
    @State var hoveredKey: String?
    /// Stage 4: the layout the Screen and Keys tabs edit (the one app switcher), the app whose page is open on the Apps
    /// tab, the display key picked on the Screen tab, and what is being confirmed or added.
    @State var configure: LayoutScope
    @State var openedApp: String?
    @State var screenKey: Int?
    @State var removing: String?
    /// Modes: the app whose "Add a Mode…" sheet is open, and whether removing the chosen mode's screen is being confirmed.
    @State var addingModeTo: String?
    @State var removingModeScreen = false
    /// The app whose special actions or keys are being reset (their confirmation is open).
    @State var resettingSpecial: String?
    @State var resettingKeys: LayoutScope?
    @State var newPair: PairDraft?
    /// Stage 4b: the block being built or changed (the editor, screen 11), whether it is new, the key it goes on when
    /// saved, whether the icon picker (12) is open, the library's filter, and a message after an export or import.
    @State var draft: BuiltBlock?
    @State var draftIsNew = false
    @State var draftPlaceKey: Int?
    @State var pickingIcon = false
    @State var libraryFilter = "all"
    @State var fileMessage: String?
    /// What went wrong saving the shortcuts file (an app's Overview).
    @State var readyMessage: String?
    /// What the icon picker starts with in its search field (screenshots).
    @State var iconSearch = ""

    /// The settings root, in the app's window and in the pane: redraws in the new language and follows its direction.
    @StateObject private var language = StringsRevision()

    public var body: some View {
        form
            .id(language.revision)
            .environment(\.layoutDirection, languageLayoutDirection(store.strings))
    }

    private var form: some View {
        Form {
            if sectionPicker { Section { sectionTabs.frame(maxWidth: .infinity).listRowBackground(Color.clear) } }
            if store.section == .devices {
                Section { deviceHeader }
                if let page { Section { tabPicker(page).frame(maxWidth: .infinity).listRowBackground(Color.clear) } }
            }
            if !store.appRunning {
                Section {
                    Banner(.warning, tr("settings.device.shared.notRunning", "Open Orbital is not running. Changes take effect when it starts."),
                           action: (tr("settings.device.shared.launch", "Launch"), { store.openApp() }))
                }
            }
            if store.isReadOnly {
                // Settings saved by a newer Open Orbital: one line, and every control below is disabled (nothing is written).
                Section { Banner(.warning, StageBText.text(SettingsFormat.readOnlySentence.key.rawValue)) }
            }
            if store.section == .general {
                GeneralContent(general: general, extras: generalExtras).disabled(store.isReadOnly)
            } else if let page {
                Group { deviceContent(page) }.disabled(store.isReadOnly)
            } else {
                Section { FormNote(tr("settings.device.shared.noRecipe", "No device recipe is loaded, so there is no device to set up.")) }
            }
        }
        .formStyle(.grouped)
        .onAppear { store.reload(); general.refreshWaiting() }
        .onChange(of: store.showPage) { page in
            guard let page else { return }
            if page == "general" { store.section = .general }
            else if let choice = DeviceChoice(stored: page) { device = choice; store.section = .devices }
            store.showPage = nil
        }
        .onChange(of: device) { new in
            store.settings.defaults.set(new.rawValue, forKey: Self.deviceKey); newPair = nil; hoveredKey = nil
            if let page = new.kind.recipe.map(DevicePage.init) {
                page.migrateRememberedTab(store.settings.defaults)
                // An added device's Apps list has its own apps: an app it doesn't list opens the list.
                if let app = openedApp, app != Self.anyAppPage, page.hasAppBar, !listedApps(page).contains(app) { openedApp = nil }
            }
            capApp = nil
        }
        .onChange(of: openedApp) { store.settings.defaults.set($0 != nil, forKey: RememberedPlace.appsPageKey); newPair = nil; screenKey = nil }
        .onChange(of: configure) { store.settings.defaults.set($0.text, forKey: Self.configureKey); screenKey = nil; fileMessage = nil }
    }

    // MARK: General and Devices

    /// The pane's General and Devices (the app's window has them as toolbar tabs).
    private var sectionTabs: some View {
        Picker(StageBText.text("settings.window.tab.general"), selection: $store.section) {
            ForEach(SettingsSection.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    // MARK: Device card

    /// The device list (devices only), and "Add a Device…" right by it.
    private var devicePicker: some View {
        HStack(spacing: 10) {
            Picker(tr("settings.device.shared.devicePicker", "Device"), selection: $device) {
                ForEach(DeviceChoice.available) { Text(verbatim: $0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
            Button(st("settings.addDevice.open.button")) { general.addDevice() }
                .buttonStyle(.link).disabled(store.isReadOnly)
        }
    }

    private var deviceHeader: some View {
        HStack(spacing: 16) {
            DeviceImage(kind: device.kind, zoom: 1.6).frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                devicePicker
                HStack(spacing: 14) {
                    HStack(spacing: 5) {
                        Circle().fill(store.isConnected(device.kind) ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                        Text(connectionText(device.kind))
                    }
                    if let battery = store.battery(of: device.kind) {
                        Label(Self.batteryPercent(battery.percent), systemImage: Self.batterySymbol(battery.percent))
                    }
                    if page?.hasScreen == true, let running = store.runningMode {
                        Text(running == .own ? tr("settings.device.shared.modeOwn", "Own Screen") : tr("settings.device.shared.modeOfficial", "3DxWare"))
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func tabPicker(_ page: DevicePage) -> some View {
        Picker(tr("settings.device.enterprise.tabPicker", "Tab"), selection: Binding(get: { page.tabs.contains(tab) ? tab : .device }, set: { tab = $0 })) {
            ForEach(page.tabs) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    /// What a drawing's parts are called: a key (Enterprise) or a button (mice). Whole sentences per kind, no noun passed in.
    enum HintKind { case key, button }

    /// What the panel says before a key is picked (and which key the pointer is over).
    func keyHint(_ hovered: String?, kind: HintKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hovered ?? (kind == .key ? tr("settings.device.shared.pickKey", "Pick a key")
                                          : tr("settings.device.shared.pickButton", "Pick a button"))).font(.title3.weight(.semibold))
            Text(kind == .key ? tr("settings.device.shared.clickKey", "Click a key on the drawing to see what it does and to assign a command.")
                              : tr("settings.device.shared.clickButton", "Click a button on the drawing to see what it does and to assign a command."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Connected · USB", "Connected" or "Not connected".
    func connectionText(_ kind: DeviceKind) -> String {
        if let transport = store.connection(kind) { return tr("settings.device.shared.connectedVia", "Connected · {transport}", ["transport": transport]) }
        return store.isConnected(kind) ? tr("settings.device.shared.connected", "Connected") : tr("settings.device.shared.notConnected", "Not connected")
    }

    /// "50 %".
    static func batteryPercent(_ percent: Int) -> String {
        tr("settings.device.shared.batteryPercent", "{percent} %", ["percent": String(percent)])
    }

    /// "50 %" or "50 % · 2 hr. ago" when the time of the reading is known.
    static func batteryText(_ percent: Int, date: Date?) -> String {
        guard let date else { return batteryPercent(percent) }
        return tr("settings.device.shared.batteryAge", "{percent} % · {age}", ["percent": String(percent), "age": ago(date)])
    }

    // MARK: Helpers

    var accessibilityAction: (String, () -> Void)? {
        store.accessibilityGranted ? nil : (tr("settings.device.shared.grantAccess", "Grant Access…"), { openAccessibility() })
    }
    var smartScrollingAction: (String, () -> Void)? {
        store.smartScrollingOn == true ? (tr("settings.device.shared.turnOff", "Turn Off…"), { openThreeDxSettings() }) : nil
    }

    func openThreeDxSettings() { NSWorkspace.shared.open(URL(fileURLWithPath: "/Library/PreferencePanes/3Dconnexion.prefPane")) }
    private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    static func batterySymbol(_ percent: Int) -> String {
        switch percent { case ..<13: "battery.0percent"; case ..<38: "battery.25percent"; case ..<63: "battery.50percent"; case ..<88: "battery.75percent"; default: "battery.100percent" }
    }

    static func ago(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter(); formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// An installed app's name from macOS; nil when it is not installed.
    static func installedName(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    static func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
