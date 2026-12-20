import SwiftUI
import OpenOrbitalCore

// The scope the Screen and Keys editors work on (`configure`): an app's page and its mode, and the source line on top.

extension DeviceSettingsView {
    /// The layouts of the device shown.
    var pageLayouts: DeviceLayouts { store.layouts(of: device.kind) }
    func editPageLayouts(_ change: (inout DeviceLayouts) -> Void) { store.editLayouts(of: device.kind, change) }

    /// The top of an app's Screen and Keys segments: `Mode: [All modes ▾]` for an app with modes (what the Configure pop-up's
    /// second level was), then the source line. Not shown on a device without an app bar.
    @ViewBuilder func scopeRows(_ part: AppPart) -> some View {
        if let app = configure.app, !pageLayouts.offeredModes(forApp: app).isEmpty { Section { modeRow(app) } }
        // A mode without a screen of its own has its own notice (`modeWithoutScreen`) instead of a source line.
        if page?.hasAppBar == true, !(part == .screen && { if case .appContext(let app, let mode) = configure { !pageLayouts.modeHasScreen(mode, forApp: app) } else { false } }()) {
            Section { sourceLine(part) }
        }
    }

    /// "Mode: [Model ▾] own screen".
    private func modeRow(_ app: String) -> some View {
        let modes = pageLayouts.offeredModes(forApp: app)
        let mode = configure.context
        return HStack(spacing: 8) {
            Text(verbatim: tr("settings.apps.mode.label", "Mode:")).foregroundStyle(.secondary)
            Menu { modeMenu(app, modes) } label: {
                Text(verbatim: mode.map { AppModes.shownLabel($0, forApp: app) } ?? st("settings.configure.allModes")).lineLimit(1)
            }
            .fixedSize()
            if let mode {
                Text(verbatim: pageLayouts.modeHasScreen(mode, forApp: app) ? st("settings.configure.mode.own")
                                                                            : StageBText.text("settings.configure.mode.usesApp", ["app": Apps.name(app)]))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .listRowBackground(Color.clear)
        .sheet(item: Binding(get: { addingModeTo.map(ModeSheetApp.init) }, set: { addingModeTo = $0?.app })) { item in
            AddModeSheet(app: item.app) { text in
                var value = pageLayouts
                guard let scope = value.addMode(text, forApp: item.app) else { return false }
                editPageLayouts { _ = $0.addMode(text, forApp: item.app) }
                configure = scope
                return true
            }
        }
    }

    /// Whose screen or keys these are, in a whole sentence, with the one button that changes it.
    @ViewBuilder private func sourceLine(_ part: AppPart) -> some View {
        let layouts = pageLayouts
        switch (part, configure) {
        case (.screen, .anyApp):
            SourceLine(symbol: "square.grid.2x2", title: tr("settings.apps.source.anyApp.screen", "Shown until an app with its own screen comes to the front"))
        case (.screen, .appContext(let app, let mode)):
            let names = ["app": Apps.name(app), "mode": AppModes.shownLabel(mode, forApp: app)]
            SourceLine(symbol: "checkmark.circle", title: tr("settings.apps.source.screen.modeOwn", "{mode} has its own screen", ["mode": names["mode"]!]),
                       detail: tr("settings.apps.source.screen.modeOwnDetail", "Modes without their own screen use {app}'s screen.", ["app": names["app"]!]),
                       button: (st("settings.configure.removeMode.button"), { removingModeScreen = true }))
            .modifier(RemoveModeAlert(view: self, app: app, mode: mode))
        case (.screen, .app(let app)):
            if layouts.hasScreen(.app(app)) {
                SourceLine(symbol: "checkmark.circle", title: tr("settings.apps.source.screen.own", "{app} has its own screen", ["app": Apps.name(app)]))
            } else {
                SourceLine(symbol: "rectangle.dashed", title: tr("settings.apps.source.screen.none", "{app} has no screen of its own", ["app": Apps.name(app)]),
                           detail: tr("settings.apps.source.screen.noneDetail", "When {app} comes to the front, the device keeps the screen it showed.", ["app": Apps.name(app)]))
            }
        case (_, .anyApp):
            SourceLine(symbol: "square.grid.2x2", title: tr("settings.apps.source.anyApp.keys", "Every app uses these keys unless it sets its own"),
                       detail: page.flatMap { page in usedBy(layouts.apps.filter { ownKeyCount(.app($0), page) == 0 }) })
        case (_, let scope):
            let name = scopeName(scope)
            let count = page.map { ownKeyCount(scope, $0) } ?? 0
            if count == 0 {
                SourceLine(symbol: "arrow.turn.down.right", title: tr("settings.apps.source.keys.inherited", "{app} uses Any Application's keys", ["app": name]),
                           detail: tr("settings.apps.source.keys.inheritedDetail", "Pick a key to give it its own action in {app}.", ["app": name]))
            } else {
                SourceLine(symbol: "keyboard", title: trPlural("settings.apps.source.keys.some", count: count, one: "{count} key set for {app}", other: "{count} keys set for {app}", ["app": name]),
                           button: (tr("settings.apps.reset.keysButton", "Reset All Keys…"), { resettingKeys = scope }))
                .modifier(ResetKeysAlert(view: self, scope: scope, name: name))
            }
        }
    }

    func scopeName(_ scope: LayoutScope) -> String {
        switch scope {
        case .anyApp: st("settings.configure.anyApp")
        case .app(let app): Apps.name(app)
        case .appContext(let app, let context):
            StageBText.text("settings.configure.appAndMode", ["app": Apps.name(app), "mode": AppModes.shownLabel(context, forApp: app)])
        }
    }

    /// Asks for an app, gives it an empty layout, and configures it (an app already listed is just selected).
    func addApplication() {
        guard let picked = store.chooseApp(prompt: tr("common.add", "Add")) else { return }
        if !pageLayouts.apps.contains(picked.id) { editPageLayouts { $0.addApp(picked.id, name: picked.name) } }
        configure = .app(picked.id)
        openedApp = picked.id
    }
}

// The confirmations of the source lines, apart, so they name only texts an added language file can't change (`GuardedTexts`).

/// "Remove This Mode's Screen…": asks first.
struct RemoveModeAlert: ViewModifier {
    let view: DeviceSettingsView
    let app: String
    let mode: String

    func body(content: Content) -> some View {
        let names = ["app": Apps.name(app), "mode": AppModes.shownLabel(mode, forApp: app)]
        content.alert(StageBText.text("settings.configure.removeMode.title", names), isPresented: view.$removingModeScreen) {
            Button(st("common.button.cancel"), role: .cancel) {}
            Button(st("settings.configure.removeMode.confirm"), role: .destructive) {
                view.store.editLayouts { _ = $0.removeContext(mode, forApp: app) }
                view.screenKey = nil
            }
        } message: {
            Text(verbatim: StageBText.text("settings.configure.removeMode.detail", names))
        }
    }
}

/// "Reset All Keys…": every key of the app (in the mode chosen) goes back to Any Application's.
struct ResetKeysAlert: ViewModifier {
    let view: DeviceSettingsView
    let scope: LayoutScope
    let name: String

    func body(content: Content) -> some View {
        content.alert(tr("settings.apps.reset.keysTitle", "Reset all of {app}'s keys?", ["app": name]),
                      isPresented: Binding(get: { view.resettingKeys == scope }, set: { if !$0 { view.resettingKeys = nil } })) {
            Button(tr("common.cancel", "Cancel"), role: .cancel) { view.resettingKeys = nil }
            Button(tr("settings.apps.reset.confirm", "Reset"), role: .destructive) {
                let ids = view.page?.recipe.keys.map(\.id) ?? []
                view.editPageLayouts { layouts in for id in ids where layouts.sideKey(id, in: scope) != .builtIn { layouts.setSideKey(id, to: .builtIn, in: scope) } }
                view.resettingKeys = nil
            }
        } message: {
            Text(tr("settings.apps.reset.keysMessage", "Every key then does what it does in Any Application."))
        }
    }
}
