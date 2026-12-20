import SwiftUI
import OpenOrbitalCore

// The Cap segment of an app's bar (frames A05–A07, A11, A18, A19) and the SpaceMouse Wireless's Cap tab with its app pop-up
// (W01, W02). What the cap does in an app comes from its recipe (`CapRole`); speed and direction are the app's own
// (`AppCap`) or the device's, which is Any Application's level.

extension DeviceSettingsView {
    /// The Cap of an app's bar; `app` nil: Any Application.
    @ViewBuilder func appCapContent(_ page: DevicePage, app: String?) -> some View {
        if let app { appCapBody(page, app) } else { anyCapBody(page) }
    }

    // MARK: The SpaceMouse Wireless: Cap with "Configure:" (no Apps tab, its cap is its only part per app)

    @ViewBuilder func wirelessCapContent(_ page: DevicePage) -> some View {
        Section {
            HStack(spacing: 8) {
                Text(verbatim: st("settings.configure.label")).foregroundStyle(.secondary)
                Menu {
                    Button { capApp = nil } label: { Label(st("settings.configure.anyApp"), systemImage: "square.grid.2x2") }
                    Divider()
                    ForEach(capUsers(page), id: \.self) { app in Button(Apps.name(app)) { capApp = app } }
                } label: {
                    HStack(spacing: 6) {
                        AppBadge(bundleID: capApp, size: 16)
                        Text(capApp.map(Apps.name) ?? st("settings.configure.anyApp")).lineLimit(1)
                    }
                }
                .fixedSize()
                Spacer()
            }
        }
        .listRowBackground(Color.clear)
        if let app = capApp { appCapBody(page, app) } else { anyCapBody(page) }
    }

    // MARK: Any Application's Cap (A11, W01)

    /// The apps of the recipes that are on whose cap does something on this device, in the recipes' order.
    func capUsers(_ page: DevicePage) -> [String] {
        store.registry.apps.filter { CapRole.of($0, roles: page.capRoles) != .none }.map(\.app)
    }

    private func roleShort(_ role: CapRole) -> String {
        switch role {
        case .bridge: tr("settings.apps.cap.short.bridge", "Moves the 3D view")
        case .stream: tr("settings.apps.cap.short.stream", "Receives the cap's movement")
        case .scroll: tr("settings.apps.cap.short.scroll", "Tilting scrolls")
        case .none: ""
        }
    }

    /// Opens an app's Cap: under Apps, or the Wireless's pop-up.
    private func openCap(_ app: String, _ page: DevicePage) {
        if page.hasAppBar { openPage(app); appTab = .cap } else { capApp = app }
    }

    @ViewBuilder private func anyCapBody(_ page: DevicePage) -> some View {
        let cap = store.cap(of: page.kind)
        let set: ((inout CapSettings) -> Void) -> Void = { change in var value = store.cap(of: page.kind); change(&value); store.setCap(value, of: page.kind) }
        Section {
            SourceLine(symbol: "dot.circle.and.hand.point.up.left.fill",
                       title: tr("settings.apps.cap.role.anyApp", "Every app that uses the cap starts from these settings"))
        }
        Section {
            speedRow(cap.speed) { speed in set { $0.speed = speed } }
            if page.capScrolls {
                Toggle(tr("settings.device.enterprise.reverseScroll", "Reverse scroll direction"), isOn: Binding(get: { cap.reverseScroll }, set: { on in set { $0.reverseScroll = on } }))
            }
        } header: {
            Text(tr("settings.apps.cap.speed.header", "Speed and direction"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("settings.apps.cap.speedNote", "Scales the cap's movement in every app that uses it. 1× is each app's own reading of the cap.")).sectionNote()
                if !page.isAdded { Text(tr("settings.device.enterprise.capNote", "Applies in own screen mode.")).sectionNote() }
            }
        }
        Section {
            ForEach(capUsers(page), id: \.self) { app in
                let own = store.appCap(app, of: page.kind).isOwn
                Button { openCap(app, page) } label: {
                    AppRow(bundleID: app, name: Apps.name(app), detail: roleShort(capRole(app, page)),
                           badges: [own ? .init(text: tr("settings.apps.cap.badge.own", "Own settings"), tint: .accentColor)
                                        : .init(text: tr("settings.apps.cap.badge.inherits", "Uses these"), tint: .secondary)])
                }
                .buttonStyle(.plain)
            }
            // Programs the user let receive the cap without a recipe: they take these settings, and have no page of their own.
            if page.capRoles.contains(.stream) {
                ForEach(store.streamApproved) { program in
                    HStack(spacing: 10) {
                        AppBadge(bundleID: nil, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            ReviewInk.file(.value(StreamApproval.name(ofPath: program.path))).lineLimit(1)
                            Text(roleShort(.stream)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        BadgeView(badge: .init(text: tr("settings.apps.cap.badge.inherits", "Uses these"), tint: .secondary))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text(tr("settings.apps.cap.users.header", "Apps that use the cap"))
        } footer: {
            FormNote(tr("settings.apps.cap.users.footer", "In every other app the cap does nothing."))
        }
    }

    // MARK: An app's Cap (A05–A07, A18, A19, W02)

    @ViewBuilder private func appCapBody(_ page: DevicePage, _ app: String) -> some View {
        let name = Apps.name(app)
        let role = capRole(app, page)
        switch role {
        case .bridge:
            Section {
                SourceLine(symbol: "rotate.3d", title: tr("settings.apps.cap.role.bridge", "In SolidCraft the cap moves the 3D view"),
                           detail: tr("settings.apps.cap.role.bridgeDetail", "Through SolidCraft's navigation bridge: pan, orbit and zoom, with the axes below."))
            }
            bridgeNavigationSection(needsOwnMode: !page.isAdded)
            if store.navBridge {
                appSpeedSection(page, app, role: role)
                let cap = store.cap(of: page.kind)
                bridgeAxesSection(axes: cap.axes) { axes in var value = store.cap(of: page.kind); value.axes = axes; store.setCap(value, of: page.kind) }
            }
        case .stream:
            Section {
                SourceLine(symbol: "dot.radiowaves.left.and.right", title: tr("settings.apps.cap.role.stream", "{app} receives the cap's movement", ["app": name]),
                           detail: tr("settings.apps.cap.role.streamDetail", "The axes {app} asked for, as you set them below.", ["app": name]))
            }
            if let background = store.streamBackground(app: app) {
                Section {
                    ToggleRow(title: tr("settings.apps.stream.background.title", "Also in the background"),
                              detail: tr("settings.apps.stream.background.detail", "If on, {name} receives the cap's movement while another app is in front, unless that app uses the cap itself.", ["name": name]),
                              isOn: Binding(get: { background }, set: { store.setStreamBackground($0, app: app) }))
                } header: {
                    Text(tr("settings.apps.stream.header", "Cap movement"))
                }
            }
            appSpeedSection(page, app, role: role)
            streamAxesSection(app: app, kind: page.kind)
        case .scroll:
            Section {
                SourceLine(symbol: "arrow.up.and.down", title: tr("settings.apps.cap.role.scroll", "In {app}, tilting the cap scrolls", ["app": name]))
            }
            appSpeedSection(page, app, role: role)
        case .none:
            Section {
                SourceLine(symbol: "circle.slash", title: tr("settings.apps.cap.role.none", "The cap does nothing in {app}", ["app": name]),
                           detail: tr("settings.apps.cap.role.noneDetail", "Only apps that use the cap have cap settings: SolidCraft, Claude, and apps whose recipe asks for the cap's movement."))
            }
        }
    }

    /// "Speed and direction": whose they are, with Customise / Use Any Application's, then the speed (SolidCraft and an app
    /// that receives the movement) or the scroll direction (an app where tilting scrolls). Inherited values show dimmed.
    @ViewBuilder private func appSpeedSection(_ page: DevicePage, _ app: String, role: CapRole) -> some View {
        let name = Apps.name(app)
        let own = store.appCap(app, of: page.kind)
        let shown = store.settings.cap(of: page.kind, app: app)
        let device = store.cap(of: page.kind)
        let isOwn = role == .scroll ? own.reverseScroll != nil : own.speed != nil
        Section {
            if isOwn {
                SourceLine(symbol: "checkmark.circle", title: tr("settings.apps.source.cap.own", "{app} has its own speed and direction", ["app": name]),
                           button: (tr("settings.apps.reset.capButton", "Use Any Application's"), {
                               var value = own
                               if role == .scroll { value.reverseScroll = nil } else { value.speed = nil }
                               store.setAppCap(value, app: app, of: page.kind)
                           }))
            } else {
                SourceLine(symbol: "arrow.turn.down.right", title: tr("settings.apps.source.cap.inherited", "Uses Any Application's speed and direction"),
                           button: (tr("settings.apps.source.cap.customise", "Customise for {app}", ["app": name]), {
                               var value = own
                               // Starts from the speed in use, which for SolidCraft can be its built-in 1.5× (`appCapInEffect`).
                               if role == .scroll { value.reverseScroll = device.reverseScroll } else { value.speed = shown.speed }
                               store.setAppCap(value, app: app, of: page.kind)
                           }), prominent: true)
            }
            if role == .scroll {
                Toggle(tr("settings.device.enterprise.reverseScroll", "Reverse scroll direction"),
                       isOn: Binding(get: { shown.reverseScroll }, set: { on in var value = own; value.reverseScroll = on; store.setAppCap(value, app: app, of: page.kind) }))
                    .disabled(!isOwn)
            } else {
                speedRow(shown.speed) { speed in var value = own; value.speed = speed; store.setAppCap(value, app: app, of: page.kind) }
                    .disabled(!isOwn)
            }
        } header: {
            Text(tr("settings.apps.cap.speed.header", "Speed and direction"))
        } footer: {
            switch role {
            case .bridge:
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("settings.device.bridge.speedNote", "Scales pan, orbit and zoom together. 1× matches SolidCraft's own reading of the cap.")).sectionNote()
                    if own.speed == nil, !store.settings.hasOwnCapSpeed(of: page.kind) {
                        Text(tr("settings.apps.cap.speedNoteSolidCraftDefault", "Until you set a speed here or under Any Application, SolidCraft uses 1.5×.")).sectionNote()
                    }
                }
            case .stream: Text(tr("settings.apps.cap.speedNoteStream", "Scales every axis {app} receives together.", ["app": name])).sectionNote()
            case .scroll, .none: EmptyView()
            }
        }
    }
}
