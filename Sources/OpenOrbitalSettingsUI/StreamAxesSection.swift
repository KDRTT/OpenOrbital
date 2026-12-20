import SwiftUI
import OpenOrbitalCore

/// The axis table of each app that receives the cap's movement (docs/DESIGN-motion-stream.md, section 7), in the cap part of a
/// device's page: the same rows as SolidCraft's cap settings (`bridgeSection`), one section per app, only the axes the app's recipe asks for.
extension DeviceSettingsView {
    /// The axis table of one app that receives the cap's movement (its Cap segment).
    @ViewBuilder func streamAxesSection(app: String, kind: DeviceKind) -> some View {
        ForEach(store.streamAxisApps.filter { $0.app == app }, id: \.app) { entry in
            let table = store.streamAxes(app: entry.app, of: kind)
            Section {
                ForEach(entry.axes, id: \.self) { axis in streamAxisRow(axis, table: table, app: entry.app, kind: kind) }
                HStack {
                    Spacer()
                    Button(tr("settings.device.stream.restore", "Restore Defaults")) { store.setStreamAxes(.defaults, app: entry.app, of: kind) }
                        .disabled(table == .defaults || store.isReadOnly)
                }
            } header: {
                Text(tr("settings.device.stream.header", "{name}: cap axes", ["name": entry.name]))
            } footer: {
                Text(tr("settings.device.stream.note", "Which cap movement drives each axis {name} receives, which way, and how fast. Applies at once.", ["name": entry.name]))
                    .sectionNote()
            }
        }
    }

    private func streamAxisRow(_ axis: StreamAxis, table: StreamAxes, app: String, kind: DeviceKind) -> some View {
        let setting = table.setting(for: axis)
        func update(_ change: (inout StreamAxisSetting) -> Void) {
            var value = table
            var one = value.setting(for: axis)
            change(&one)
            value.settings[axis] = one
            store.setStreamAxes(value, app: app, of: kind)
        }
        return HStack(spacing: 12) {
            Text(axis.label).frame(width: 110, alignment: .leading)
            Picker("", selection: Binding(get: { setting.source }, set: { new in update { $0.source = new } })) {
                ForEach(StreamAxis.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 140)
            Toggle(tr("settings.device.bridge.reverse", "Reverse"), isOn: Binding(get: { setting.invert }, set: { new in update { $0.invert = new } }))
                .toggleStyle(.checkbox)
            Slider(value: Binding(get: { setting.speed }, set: { new in update { $0.speed = new } }), in: StreamAxisSetting.speeds)
            Text(String(format: "%.2g×", setting.speed)).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}
