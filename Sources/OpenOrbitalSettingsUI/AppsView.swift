import SwiftUI
import OpenOrbitalCore

// Apps (frame A01) and an app's own page with its bar (A02–A19): Overview, Screen, Keys, Special and Cap under each app,
// and Any Application as the level for every app (docs/history/PLAN-app-layouts.md, "An app's own bar"). Every control writes
// through the tested model (`DeviceLayouts`, `FocusSettings`, `DevicePairs`, `AppCap`); nothing here decides anything.

extension DeviceSettingsView {
    @ViewBuilder func appsContent(_ page: DevicePage) -> some View {
        if let app = openedApp, page.hasAppBar { appPage(page, app) } else { appsList(page) }
    }

    /// The apps of the Apps list: the built-in modules' and the added ones (`DeviceLayouts.apps`), then the apps of app
    /// recipes that are switched off (their settings stay, frame A14).
    func listedApps(_ page: DevicePage) -> [String] {
        let apps = pageLayouts.apps
        return apps + store.switchedOffRecipeApps.filter { !apps.contains($0) }
    }

    func isAnyPage(_ app: String) -> Bool { app == Self.anyAppPage }
    func pageName(_ app: String) -> String { isAnyPage(app) ? tr("settings.apps.anyApp.name", "Any Application") : Apps.name(app) }

    // MARK: A01 Apps

    @ViewBuilder private func appsList(_ page: DevicePage) -> some View {
        Section {
            Button { openPage(Self.anyAppPage) } label: {
                AppRow(bundleID: nil, name: tr("settings.apps.anyApp.name", "Any Application"),
                       detail: tr("settings.apps.anyApp.summary", "What the device does where an app has nothing of its own: screen, keys, special actions and cap."),
                       badges: [])
            }
            .buttonStyle(.plain)
        } header: {
            Text(tr("settings.apps.allApps.header", "For every app"))
        }
        Section {
            ForEach(listedApps(page), id: \.self) { app in
                Button { openPage(app) } label: {
                    AppRow(bundleID: app, name: Apps.name(app), detail: summary(app), badges: badges(app, page),
                           missing: !Apps.isInstalled(app))
                }
                .buttonStyle(.plain)
            }
            Button { addApplication() } label: { Label(tr("settings.apps.add", "Add Application…"), systemImage: "plus") }
                .buttonStyle(.link)
        } header: {
            Text(tr("settings.apps.withLayout.header", "Apps with a layout"))
        } footer: {
            FormNote(tr("settings.apps.withLayout.footer", "Other apps change nothing: the device keeps what it showed."))
        }
        if page.hasScreen { layersAndLock }
    }

    @ViewBuilder private var layersAndLock: some View {
        Section {
            ForEach(ScreenKeys.names, id: \.self) { key in
                let layer = store.screenKeys.layer(for: key)
                let module = layer.flatMap { ModuleCatalog.module(withLayer: $0) }
                HStack(spacing: 10) {
                    LayerRow(key: key, name: module?.shownName ?? tr("settings.apps.layers.nothingAssigned", "{key}: nothing assigned", ["key": key]),
                             detail: module.map { tr("settings.apps.layers.shows", "Shows the {name} screen whatever app is in front.", ["name": $0.shownName]) }
                                 ?? tr("settings.apps.layers.doesNothing", "Pressing {key} does nothing.", ["key": key]),
                             dimmed: module == nil)
                    Picker("", selection: Binding(get: { module?.layerID ?? "" }, set: { store.setScreenKey(key, to: $0) })) {
                        Text(tr("settings.apps.layers.nothing", "Nothing")).tag("")
                        ForEach(ModuleCatalog.all.filter { $0.layerID != nil }, id: \.id) { Text($0.shownName).tag($0.layerID!) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        } header: {
            Text(tr("settings.apps.layers.header", "Layers over all apps"))
        } footer: {
            FormNote(tr("settings.apps.layers.footer", "Press the key again to leave the layer: the screen then follows the apps."))
        }
        Section {
            // The built-in apps' switches live on the General page now (docs/history/DESIGN-stage-B.md 11.4).
            FormNote(StageBText.text("settings.apps.recipesMoved"))
        }
        Section {
            ForEach(Self.focusParts, id: \.part) { item in
                Toggle(item.name(), isOn: Binding(get: { store.focus.lockParts.contains(item.part) },
                                                set: { on in store.editFocus { if on { $0.lockParts.insert(item.part) } else { $0.lockParts.remove(item.part) } } }))
            }
        } header: {
            Text(tr("settings.apps.lock.header", "The Lock key holds"))
        } footer: {
            FormNote(tr("settings.apps.lock.footer", "If on, pressing Lock keeps that part on the app in front until you press Lock again."))
        }
    }

    /// The parts the focus settings can keep on one app. `name` is the part's title; `keepTitle` the whole sentence of
    /// its toggle on an app's page (whole sentences, so a translator can word each part's one properly).
    static let focusParts: [(part: FocusPart, name: () -> String, keepTitle: (String) -> String)] = [
        (.display, { tr("settings.apps.part.display", "Display keys and screen") },
         { tr("settings.apps.keep.display", "Keep the display keys and screen on {app}", ["app": $0]) }),
        (.keys, { tr("settings.apps.part.keys", "Side keys") },
         { tr("settings.apps.keep.keys", "Keep the side keys on {app}", ["app": $0]) }),
        (.cap, { tr("settings.apps.part.cap", "Cap") },
         { tr("settings.apps.keep.cap", "Keep the cap on {app}", ["app": $0]) }),
    ]

    /// What an app's layout gives the device, in a few words.
    func summary(_ app: String) -> String {
        if let module = ModuleCatalog.module(forApp: app) {
            return store.layouts.hasStoredLayout(app) ? tr("settings.apps.summary.changed", "{summary} · changed", ["summary": module.shownSummary]) : module.shownSummary
        }
        switch (hasScreen(app), hasSideKeys(app)) {
        case (true, true): return tr("settings.apps.summary.screenAndKeys", "Screen · side keys")
        case (true, false): return tr("settings.apps.summary.screen", "Screen")
        case (false, true): return tr("settings.apps.summary.keys", "side keys")
        case (false, false): return tr("settings.apps.summary.new", "New · nothing set yet")
        }
    }

    private func onRequestDetail(name: String, layerKey: String?) -> String {
        if let layerKey {
            return tr("settings.apps.behaviour.onRequest.detailKey", "The device stays where it is. Use Lock or the {key} key to go to {name}.", ["key": layerKey, "name": name])
        }
        return tr("settings.apps.behaviour.onRequest.detail", "The device stays where it is. Use Lock to go to {name}.", ["name": name])
    }

    private func hasScreen(_ app: String) -> Bool { store.layouts.hasScreen(.app(app)) }

    private func hasSideKeys(_ app: String) -> Bool {
        EnterpriseKeyID.sideKeys.contains(where: { store.layouts.sideKey($0.rawValue, in: .app(app)) != .builtIn })
    }

    /// An app's badges: how the device follows it (on a device with a screen), and "Recipe off" while its recipe is off.
    func badges(_ app: String, _ page: DevicePage) -> [AppRow.Badge] {
        var out: [AppRow.Badge] = []
        if page.hasScreen {
            let focus = store.focus.app(app)
            out.append(focus.behaviour == .magnetic ? .init(text: tr("settings.apps.badge.magnetic", "Magnetic"), tint: .accentColor)
                                                    : .init(text: tr("settings.apps.badge.onRequest", "On request"), tint: .secondary))
            if focus.attentionSnap { out.append(.init(text: tr("settings.apps.badge.jumps", "Jumps when it calls"), tint: .orange)) }
        }
        if store.anyAppRecipe(app)?.on == false { out.insert(.init(text: tr("settings.apps.badge.recipeOff", "Recipe off"), tint: .secondary), at: 0) }
        return out
    }

    // MARK: An app's page: the app card and its bar

    @ViewBuilder private func appPage(_ page: DevicePage, _ app: String) -> some View {
        Section { appCard(page, app) }
        if !isAnyPage(app), let recipe = store.anyAppRecipe(app), !recipe.on {
            Section {
                SourceLine(symbol: "power", title: tr("settings.apps.off.title", "The {name} recipe is off", ["name": recipe.name]),
                           detail: tr("settings.apps.off.detail", "Open Orbital leaves {name} alone. Its settings stay here and work again when you turn the recipe on.", ["name": recipe.name]),
                           button: (tr("settings.apps.off.button", "Show in General"), { store.section = .general }))
            }
        }
        switch appTab {
        case .overview: overviewContent(page, app)
        case .screen: screenContent
        case .keys: keysContent(page)
        case .special: specialContent(page, app: isAnyPage(app) ? nil : app)
        case .cap: appCapContent(page, app: isAnyPage(app) ? nil : app)
        }
    }

    /// `‹ Apps`, the app's tile and name (a pop-up that switches app and keeps the segment), what the app is, its badges,
    /// and the app's bar.
    @ViewBuilder private func appCard(_ page: DevicePage, _ app: String) -> some View {
        let any = isAnyPage(app)
        Button { openPage(nil) } label: { Label(tr("settings.apps.back", "Apps"), systemImage: "chevron.left") }.buttonStyle(.link)
        HStack(alignment: .top, spacing: 12) {
            AppBadge(bundleID: any ? nil : app, size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    Button { openPage(Self.anyAppPage) } label: { Label(tr("settings.apps.anyApp.name", "Any Application"), systemImage: "square.grid.2x2") }
                    Divider()
                    ForEach(listedApps(page), id: \.self) { other in Button(Apps.name(other)) { openPage(other) } }
                } label: {
                    Text(pageName(app)).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                }
                .fixedSize()
                .accessibilityLabel(tr("settings.apps.pagePicker", "App: {name}", ["name": pageName(app)]))
                Text(cardDetail(app)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !any {
                ForEach(badges(app, page), id: \.self) { badge in BadgeView(badge: badge) }
            }
        }
        Picker(tr("settings.apps.tabPicker", "Part"), selection: Binding(get: { appTab }, set: { appTab = $0 })) {
            ForEach(page.appBar(anyApp: any)) { Text($0.title(for: page)).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().frame(maxWidth: .infinity)
    }

    private func cardDetail(_ app: String) -> String {
        if isAnyPage(app) { return tr("settings.apps.anyApp.summary", "What the device does where an app has nothing of its own: screen, keys, special actions and cap.") }
        guard Apps.isInstalled(app) else { return tr("settings.apps.page.notInstalled", "Not installed") }
        return ModuleCatalog.module(forApp: app)?.shownDetail ?? tr("settings.apps.page.noModule", "No built-in module: keys send keystrokes, media keys and other apps' commands.")
    }

    // MARK: A12 / A13 Overview

    /// What the cap does in an app on the device shown (from its recipe that is on).
    func capRole(_ app: String?, _ page: DevicePage) -> CapRole {
        app.map { CapRole.of(store.appRecipe($0), roles: page.capRoles) } ?? .none
    }

    /// The number of keys an app (in the scope's mode) sets itself.
    func ownKeyCount(_ scope: LayoutScope, _ page: DevicePage) -> Int {
        page.recipe.keys.filter { $0.job != .screenKey && $0.assignable && pageLayouts.sideKey($0.id, in: scope) != .builtIn }.count
    }

    /// "Its own screen", "Its own screen · 2 modes with their own" or "None: the device keeps what it showed".
    func screenUse(_ app: String) -> String {
        guard pageLayouts.hasScreen(.app(app)) else { return tr("settings.apps.overview.screen.none", "None: the device keeps what it showed") }
        let modes = pageLayouts.offeredModes(forApp: app).filter { pageLayouts.modeHasScreen($0, forApp: app) }.count
        return modes == 0 ? tr("settings.apps.overview.screen.own", "Its own screen")
            : trPlural("settings.apps.overview.screen.ownModes", count: modes, one: "Its own screen · {count} mode with its own", other: "Its own screen · {count} modes with their own")
    }

    func partUse(_ part: AppPart, _ app: String, _ page: DevicePage) -> String {
        let any = tr("settings.apps.overview.any", "Any Application's")
        switch part {
        case .overview: return ""
        case .screen: return screenUse(app)
        case .keys:
            let count = ownKeyCount(.app(app), page)
            return count == 0 ? any : trPlural("settings.apps.overview.keys.some", count: count, one: "{count} own · the rest Any Application's", other: "{count} own · the rest Any Application's")
        case .special:
            let count = store.pairs(of: page.recipe).appActions(app).count
            return count == 0 ? any : trPlural("settings.apps.overview.special.some", count: count, one: "{count} changed · the rest Any Application's", other: "{count} changed · the rest Any Application's")
        case .cap:
            if capRole(app, page) == .none { return tr("settings.apps.overview.cap.none", "Does nothing") }
            return store.appCap(app, of: page.kind).isOwn ? tr("settings.apps.overview.cap.own", "Own speed and direction") : any
        }
    }

    static func partSymbol(_ part: AppPart) -> String {
        switch part {
        case .overview: "list.bullet"
        case .screen: "rectangle"
        case .keys: "keyboard"
        case .special: "command"
        case .cap: "dot.circle.and.hand.point.up.left.fill"
        }
    }

    @ViewBuilder private func overviewContent(_ page: DevicePage, _ app: String) -> some View {
        let name = Apps.name(app)
        Section {
            ForEach(page.appParts) { part in
                Button { appTab = part } label: {
                    HStack(spacing: 10) {
                        Image(systemName: Self.partSymbol(part)).foregroundStyle(.secondary).frame(width: 20)
                        Text(part.title(for: page)).frame(minWidth: 70, alignment: .leading)
                        Text(partUse(part, app, page)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(tr("settings.apps.overview.header", "What {app} uses", ["app": name]))
        }
        if page.hasScreen { readyScreensSection(app); followSections(app) }
    }

    /// The ready-made screens for the app's modes (while some are left to add) and the shortcuts their keys need.
    @ViewBuilder private func readyScreensSection(_ app: String) -> some View {
        let name = Apps.name(app), count = store.readyScreens(forApp: app)
        let hasShortcuts = store.readyScreensReceiver != nil && store.appRecipe(app) != nil && ReadyScreens.shortcutsFile(forApp: app) != nil
        if count > 0 || hasShortcuts {
            Section {
                if count > 0 {
                    readyRow(title: tr("settings.apps.ready.screens.title", "Ready-made screens"),
                             detail: trPlural("settings.apps.ready.screens.detail", count: count,
                                              one: "{count} screen for {name} and its modes, only where you have none yet. You see every key before it is added.",
                                              other: "{count} screens for {name} and its modes, only where you have none yet. You see every key before they are added.", ["name": name]),
                             button: tr("settings.apps.ready.screens.button", "Add Screens…")) { store.readyScreensReceiver?(app) }
                }
                if hasShortcuts {
                    readyRow(title: tr("settings.apps.ready.shortcuts.title", "Shortcuts for the keys"),
                             detail: tr("settings.apps.ready.shortcuts.detail", "Most of these keys do nothing until {name} has their shortcuts. Save the file, then in {name} choose File › Keyboard Shortcuts › Import. That replaces shortcuts you changed there yourself.", ["name": name]),
                             button: tr("settings.apps.ready.shortcuts.button", "Save Shortcuts File…")) { readyMessage = store.saveShortcutsFile(forApp: app) }
                }
                if let readyMessage { Text(readyMessage).font(.callout).foregroundStyle(.orange) }
            } header: {
                Text(tr("settings.apps.ready.header", "Screens for {name}'s modes", ["name": name]))
            } footer: {
                FormNote(tr("settings.apps.ready.footer", "The device follows the mode with a {name} that reports it. With an older one it stays on {name}'s own screen.", ["name": name]))
            }
        }
    }

    private func readyRow(title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(button, action: action).fixedSize()
        }
    }

    /// Today's app page under the Overview: how the device follows the app, a waiting chat, the parts kept on it, and the
    /// reset or remove link (Enterprise: the device with focus settings).
    @ViewBuilder private func followSections(_ app: String) -> some View {
        let name = Apps.name(app)
        let module = ModuleCatalog.module(forApp: app)
        let focus = store.focus.app(app)
        Section {
            Picker("", selection: Binding(get: { focus.behaviour }, set: { value in store.editFocus { $0.apps[app, default: AppFocus()].behaviour = value } })) {
                RadioLabel(title: tr("settings.apps.behaviour.magnetic.title", "Switch the device to {name}", ["name": name]),
                           detail: tr("settings.apps.behaviour.magnetic.detail", "Magnetic: the screen and keys change as soon as {name} is the app in front.", ["name": name])).tag(FocusBehaviour.magnetic)
                RadioLabel(title: tr("settings.apps.behaviour.onRequest.title", "Only when I choose it"),
                           detail: onRequestDetail(name: name, layerKey: store.screenKey(showing: module?.layerID))).tag(FocusBehaviour.onRequest)
            }
            .pickerStyle(.radioGroup).labelsHidden()
        } header: {
            VStack(alignment: .leading, spacing: 0) {
                // SolidCraft open but not on the bridge (design W11/W12): right under the app's header card. In this
                // section's header, so the form keeps its own header style below it.
                if SolidCraftWarningCard.shows(store.solidCraftLink, app: app) { SolidCraftWarningCard().padding(.bottom, 20) }
                Text(tr("settings.apps.behaviour.header", "When {name} comes to the front", ["name": name]))
            }
        } footer: {
            if module == nil, !store.layouts.hasScreen(.app(app)), !hasSideKeys(app) {
                FormNote(tr("settings.apps.behaviour.footer", "{name} has no screen or keys yet, so coming to the front changes nothing.", ["name": name]))
            }
        }
        if module?.callsForUser == true {
            Section(tr("settings.apps.chat.header", "When a chat waits for you")) {
                ToggleRow(title: tr("settings.apps.chat.jump.title", "Jump to {name}", ["name": name]),
                          detail: tr("settings.apps.chat.jump.detail", "If on, the device shows {name} until you opened the chat, then goes back (V1 or V2 sends it back at once).", ["name": name]),
                          isOn: Binding(get: { focus.attentionSnap }, set: { value in store.editFocus { $0.apps[app, default: AppFocus()].attentionSnap = value } }))
                ToggleRow(title: tr("settings.apps.chat.blink.title", "Blink the tile and pulse the ring"),
                          detail: tr("settings.apps.chat.blink.detail", "If on, a waiting chat blinks its tile and pulses the LED ring (needs the Claude Code hooks)."),
                          isOn: Binding(get: { store.ledAttention }, set: { store.setLEDAttention($0) }))
            }
        }
        Section {
            ForEach(Self.focusParts, id: \.part) { item in
                let keeper = store.focus.keeper(of: item.part)
                ToggleRow(title: item.keepTitle(name),
                          detail: keeper != nil && keeper != app ? tr("settings.apps.keep.detail.elsewhere", "Now kept on {other}. If on, it stays on {name} instead.", ["other": Apps.name(keeper!), "name": name])
                                                                 : tr("settings.apps.keep.detail.here", "If on, it stays on {name} whatever app is in front.", ["name": name]),
                          isOn: Binding(get: { keeper == app }, set: { on in store.editFocus { $0.keep(item.part, on: app, on) } }))
            }
        } header: {
            Text(tr("settings.apps.parts.header", "Parts of the device"))
        }
        // An app whose recipe is off keeps everything: no Remove (it would delete what comes back with the recipe).
        if store.anyAppRecipe(app)?.on != false, module == nil || store.layouts.hasStoredLayout(app) { resetOrRemove(app) }
    }

    @ViewBuilder private func resetOrRemove(_ app: String) -> some View {
        let name = Apps.name(app)
        let module = ModuleCatalog.module(forApp: app)
        Section {
            HStack {
                Spacer()
                Button(module == nil ? tr("settings.apps.remove.button", "Remove {name}'s Layout…", ["name": name]) : tr("settings.apps.reset.button", "Reset {name}'s Keys and Screen…", ["name": name]), role: .destructive) { removing = app }
                    .buttonStyle(.link).foregroundStyle(.red)
            }
            .alert(module == nil ? tr("settings.apps.remove.title", "Remove {name}'s layout?", ["name": name]) : tr("settings.apps.reset.title", "Reset {name}'s keys and screen?", ["name": name]),
                   isPresented: Binding(get: { removing == app }, set: { if !$0 { removing = nil } })) {
                Button(tr("common.cancel", "Cancel"), role: .cancel) { removing = nil }
                Button(module == nil ? tr("settings.apps.remove.confirm", "Remove Layout") : tr("settings.apps.reset.confirm", "Reset"), role: .destructive) {
                    store.removeApp(app)
                    removing = nil
                    if module == nil { openPage(nil); if configure.app == app { configure = .anyApp } }
                }
            } message: {
                Text((module == nil ? tr("settings.apps.remove.message", "{name} then changes nothing on the device. Its keys, screen and focus settings are deleted.", ["name": name])
                                    : tr("settings.apps.reset.message", "The built-in screen and keys come back; {name}'s focus settings go back to the defaults.", ["name": name]))
                     + store.layouts.contextRemovalNote(app))
            }
        }
        .listRowBackground(Color.clear)
    }

    /// Claude's screen options, on Claude's Screen segment (they were on its app page).
    @ViewBuilder func claudeScreenOptions(_ app: String) -> some View {
        let module = ModuleCatalog.module(forApp: app)
        if module?.provider == "claude" {
            Section {
                Toggle(tr("settings.apps.claude.showChats", "Show recent chats on keys"), isOn: Binding(get: { store.showSessions }, set: { store.setShowSessions($0) }))
                Picker(tr("settings.apps.claude.usageTile", "Usage tile"), selection: Binding(get: { store.usageWindow }, set: { store.setUsageWindow($0) })) {
                    Text(tr("settings.apps.claude.fiveHour", "5-Hour")).tag(UsageWindow.fiveHour)
                    Text(tr("settings.apps.claude.weekly", "Weekly")).tag(UsageWindow.weekly)
                }
                .pickerStyle(.segmented)
                Text(tr("settings.apps.claude.weeklyNote", "Plans without a 5-hour limit, such as Ultra, always show the weekly limit."))
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(tr("settings.apps.claude.header", "Claude screen"))
            } footer: {
                FormNote(store.layouts.layouts.contains { $0.isLayer && $0.id == module?.layerID }
                     ? tr("settings.apps.claude.ownScreen", "Your own Claude screen is used; reset it to use the chats setting again.")
                     : store.screenKey(showing: module?.layerID).map { tr("settings.apps.alsoShown", "Also shown with {key} over every app.", ["key": $0]) } ?? "")
            }
        } else if let key = store.screenKey(showing: module?.layerID) {
            Section { Text(tr("settings.apps.alsoShownPlain", "Also shown with {key} over every app.", ["key": key])).foregroundStyle(.secondary) }
        }
    }
}

// MARK: Pieces

struct AppRow: View {
    struct Badge: Hashable { var text: String; var tint: Color }
    let bundleID: String?
    let name: String
    let detail: String
    let badges: [Badge]
    var missing = false

    var body: some View {
        HStack(spacing: 10) {
            AppBadge(bundleID: bundleID, size: 26).opacity(missing ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).lineLimit(1).truncationMode(.tail)
                    if missing { Text(tr("settings.apps.row.notInstalled", "Not installed")).font(.caption).foregroundStyle(.secondary) }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            ForEach(badges, id: \.self) { badge in
                Text(badge.text).font(.caption.weight(.medium)).foregroundStyle(badge.tint).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().fill(badge.tint.opacity(0.15)))
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct LayerRow: View {
    let key: String
    let name: String
    let detail: String
    var dimmed = false
    var body: some View {
        HStack(spacing: 10) {
            Text(key).font(.caption.weight(.semibold)).frame(width: 30, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .opacity(dimmed ? 0.55 : 1)
    }
}

struct RadioLabel: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

struct ToggleRow: View {
    let title: String
    let detail: String
    let isOn: Binding<Bool>
    var body: some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A section's note: small, secondary, aligned with the rows.
struct FormNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A badge of an app's row and card ("Magnetic", "Recipe off", "Uses these").
struct BadgeView: View {
    let badge: AppRow.Badge
    var body: some View {
        Text(badge.text).font(.caption.weight(.medium)).foregroundStyle(badge.tint).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(badge.tint.opacity(0.15)))
    }
}

/// The first line of a segment (kit component "Source"): whose part this is, or what the cap does in the app, in a whole
/// sentence, with the one button that changes it.
struct SourceLine: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    /// The button's title and what it does; a link button.
    var button: (String, () -> Void)? = nil
    /// A push button instead of a link ("Customise for X").
    var prominent = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.accentColor).frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if let button {
                if prominent { Button(button.0, action: button.1) } else { Button(button.0, action: button.1).buttonStyle(.link) }
            }
        }
        .padding(.vertical, 4)
    }
}
