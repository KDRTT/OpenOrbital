import SwiftUI
import OpenOrbitalCore

extension DeviceSettingsView {
    /// SolidCraft's navigation: the switch, whether SolidCraft is connected, and the older port (SolidCraft's Cap segment).
    @ViewBuilder func bridgeNavigationSection(needsOwnMode: Bool) -> some View {
        Section {
            Toggle(tr("settings.device.bridge.move", "Move SolidCraft's view"), isOn: Binding(get: { store.navBridge }, set: { store.setNavBridge($0) }))
            LabeledContent(tr("settings.device.bridge.app", "SolidCraft")) {
                HStack(spacing: 6) {
                    Circle().fill(store.navBridge && (!needsOwnMode || store.runningMode == .own) && store.bridgeState == "connected" ? Color.green : .secondary).frame(width: 8, height: 8)
                    Text(bridgeText(needsOwnMode: needsOwnMode))
                }
            }
            if store.navBridge {
                ToggleRow(title: tr("settings.device.bridge.port", "Also for older versions of SolidCraft"),
                          detail: tr("settings.device.bridge.portNote", "Keeps port 8765 open on this Mac. Turn it off when your SolidCraft connects without it."),
                          isOn: Binding(get: { store.navBridgePort }, set: { store.setNavBridgePort($0) }))
            }
        } header: {
            VStack(alignment: .leading, spacing: 0) {
                // SolidCraft open but not on the bridge: the same card as on SolidCraft's page, above its navigation settings.
                if needsOwnMode, SolidCraftWarningCard.shows(store.solidCraftLink) { SolidCraftWarningCard().padding(.bottom, 20) }
                Text(tr("settings.device.bridge.title", "SolidCraft navigation"))
            }
        } footer: {
            if needsOwnMode { Text(tr("settings.device.bridge.note", "The cap pans, orbits and zooms SolidCraft's view in own screen mode. Switching this on or off applies the next time own mode starts.")).sectionNote() }
        }
    }

    /// "Overall speed" with its slider, 0.25 to 4.
    func speedRow(_ speed: Double, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 12) {
            Text(tr("settings.device.bridge.overallSpeed", "Overall speed")).frame(width: 100, alignment: .leading)
            Slider(value: Binding(get: { speed }, set: { set($0) }), in: 0.25...4)
                .accessibilityLabel(tr("settings.device.bridge.overallSpeed", "Overall speed"))
            Text(String(format: "%.2g×", speed)).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }

    /// SolidCraft's axis table: which cap movement drives each view movement.
    @ViewBuilder func bridgeAxesSection(axes: BridgeAxes, setAxes: @escaping (BridgeAxes) -> Void) -> some View {
        Section {
            ForEach(BridgeMovement.allCases, id: \.self) { movement in bridgeRow(movement, axes: axes, setAxes: setAxes) }
            HStack {
                Spacer()
                Button(tr("settings.device.bridge.restore", "Restore Defaults")) { setAxes(.defaults) }
                    .disabled(axes == .defaults)
            }
        } header: {
            Text(tr("settings.device.bridge.axes", "Axes"))
        } footer: {
            Text(tr("settings.device.bridge.axesNote", "Which cap movement drives each view movement, which way, and how fast. Applies at once."))
                .sectionNote()
        }
    }

    private func bridgeText(needsOwnMode: Bool) -> String {
        guard store.navBridge else { return tr("common.off", "Off") }
        guard !needsOwnMode || store.runningMode == .own else { return tr("settings.device.bridge.needsOwn", "Needs own screen mode") }
        switch store.bridgeState {
        case "connected": return SettingsStore.bridgeConnected(claim: store.bridgeClaim)
        case "waiting": return store.solidCraftRunning ? tr("settings.device.bridge.openNotConnected", "Open, not connected")
                                                       : tr("settings.device.bridge.waiting", "Waiting for SolidCraft")
        default: return tr("settings.device.bridge.notRunning", "Not running")
        }
    }

    /// The SolidCraft row of the Tools tab's status: shown while own screen mode runs with "Move SolidCraft's view" on.
    @ViewBuilder var solidCraftCheckRow: some View {
        switch store.solidCraftLink {
        case .notNeeded: EmptyView()
        case .connected:
            CheckRow(ok: true, title: tr("settings.device.bridge.app", "SolidCraft"), detail: tr("settings.device.bridge.connected", "Connected"))
        case .notConnected:
            CheckRow(ok: false, title: tr("settings.device.bridge.app", "SolidCraft"), detail: tr("settings.device.bridge.openNotConnected", "Open, not connected"))
        case .notRunning:
            CheckRow(ok: false, title: tr("settings.device.bridge.app", "SolidCraft"), detail: tr("settings.device.bridge.notOpen", "Not open"), warning: false)
        }
    }

    private func bridgeRow(_ movement: BridgeMovement, axes current: BridgeAxes, setAxes: @escaping (BridgeAxes) -> Void) -> some View {
        let setting = current.setting(for: movement)
        func update(_ change: (inout BridgeAxisSetting) -> Void) {
            var axes = current
            var value = axes.setting(for: movement)
            change(&value)
            axes.settings[movement] = value
            setAxes(axes)
        }
        return HStack(spacing: 12) {
            Text(movement.label).frame(width: 64, alignment: .leading)
            Picker("", selection: Binding(get: { setting.source }, set: { new in update { $0.source = new } })) {
                ForEach(CapAxis.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 140)
            Toggle(tr("settings.device.bridge.reverse", "Reverse"), isOn: Binding(get: { setting.invert }, set: { new in update { $0.invert = new } }))
                .toggleStyle(.checkbox)
            Slider(value: Binding(get: { setting.speed }, set: { new in update { $0.speed = new } }), in: 0.25...4)
            Text(String(format: "%.2g×", setting.speed)).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}
