import SwiftUI
import OpenOrbitalCore

// One settings page for every device (stage D): the tabs and rows come from the device's recipe (`DevicePage`). The tabs
// Apps, Screen, Keys and Special are in their own files.

extension DeviceSettingsView {
    @ViewBuilder func deviceContent(_ page: DevicePage) -> some View {
        let tab = page.tabs.contains(self.tab) ? self.tab : .device
        if page.hasScreen, store.mode == .official, [.apps, .screen, .keys, .special].contains(tab) {
            Section {
                Banner(.info, tr("settings.device.enterprise.officialBanner", "3DxWare runs the keys right now. These settings are saved and work in Own Screen mode."),
                       action: (tr("settings.device.enterprise.useOwn", "Use Own Screen"), { store.setMode(.own) }))
            }
        }
        switch tab {
        case .device: devicePage(page)
        case .apps: appsContent(page)
        // Screen, Keys, Special and Cap of a device with an app bar are under Apps; these tabs remain for a device with one
        // part per app (the SpaceMouse Wireless's Cap).
        case .screen: screenContent
        case .keys: keysContent(page)
        case .special: specialContent(page, app: nil)
        case .scrolling: scrollingContent
        case .cap: wirelessCapContent(page)
        case .buttons: if page.keyStore == .layouts { keysContent(page) } else { buttonsContent(page) }
        case .tools: toolsContent(page)
        }
    }

    // MARK: Device

    @ViewBuilder private func devicePage(_ page: DevicePage) -> some View {
        let rows = page.deviceRows
        if rows.contains(.mode) { modeSection }
        Section {
            ForEach(rows, id: \.rawValue) { aboutRow($0, page) }
        } header: {
            VStack(alignment: .leading, spacing: 0) {
                // The cap drives SolidCraft through the bridge (the Enterprise, the SpaceMouse Wireless): say when SolidCraft
                // is open but its own switch keeps it away. In this header, so the form keeps its header style.
                if !page.isAdded, page.hasScreen || page.keyStore == .wireless, SolidCraftWarningCard.shows(store.solidCraftLink) {
                    SolidCraftWarningCard().padding(.bottom, 20)
                }
                Text(tr("settings.device.enterprise.about", "About"))
            }
        } footer: {
            if page.keyStore == .wireless {
                Text(tr("settings.device.wireless.aboutNote", "Works in own screen mode, with the SolidCraft navigation switched on. The Universal Receiver shows as connected even when the SpaceMouse is switched off."))
                    .sectionNote()
            }
        }
        if rows.contains(.recipeSwitch) { deviceRecipeSwitch(page) }
    }

    @ViewBuilder private var modeSection: some View {
        Section {
            Picker(tr("settings.device.enterprise.mode", "Mode"), selection: Binding(get: { store.mode }, set: { store.setMode($0) })) {
                Text(tr("settings.device.enterprise.modeOfficial", "3DxWare")).tag(AppMode.official)
                Text(tr("settings.device.enterprise.modeOwn", "Own Screen")).tag(AppMode.own)
            }
            if let error = store.lastError { Text(error).foregroundStyle(.orange) }
        } header: {
            Text(tr("settings.device.enterprise.display", "Display"))
        } footer: {
            Text(store.mode == .official ? tr("settings.device.enterprise.displayNoteOfficial", "Adds Claude commands and the Lock key to 3DxWare's screens.")
                                         : tr("settings.device.enterprise.displayNoteOwn", "Stops the 3DxWare helper until Open Orbital quits."))
        }
    }

    @ViewBuilder private func aboutRow(_ row: DevicePage.Row, _ page: DevicePage) -> some View {
        switch row {
        case .connection:
            let name = store.connection(page.kind).map {
                page.keyStore == .wireless ? tr("settings.device.wireless.viaReceiver", "{transport} · Universal Receiver", ["transport": $0]) : $0
            }
            LabeledContent(tr("settings.device.enterprise.connection", "Connection"), value: name ?? tr("settings.device.enterprise.notConnected", "Not connected"))
        case .battery:
            let battery = store.battery(of: page.kind).map { Self.batteryText($0.percent, date: $0.date) }
            LabeledContent(tr("settings.device.cadMouse.battery", "Battery"),
                           value: battery ?? (page.isAdded ? tr("settings.device.cadMouse.firmwareUnknown", "Unknown")
                                                           : tr("settings.device.cadMouse.batteryHint", "Shown in own screen mode")))
        case .firmware:
            LabeledContent(tr("settings.device.cadMouse.firmware", "Firmware"), value: store.firmware ?? tr("settings.device.cadMouse.firmwareUnknown", "Unknown"))
        case .productID:
            LabeledContent(tr("settings.device.cadMouse.productId", "Product ID"),
                           value: String(format: "%04X:%04X", page.recipe.match.vendorID, page.recipe.match.productID))
        case .threeDxWare:
            LabeledContent(tr("settings.device.enterprise.driver", "3DxWare"),
                           value: store.driverInstalled ? tr("settings.device.enterprise.driverInstalled", "Installed")
                                                        : tr("settings.device.enterprise.driverMissing", "Not installed"))
        case .problem:
            if let text = DeviceReason.text(store.addedDevices[page.recipe.settingsKey]) {
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        case .mode, .recipeSwitch: EmptyView()
        }
    }

    /// The Device tab's switch for the device's recipe, as the Apps tab has one for each built-in app.
    @ViewBuilder private func deviceRecipeSwitch(_ page: DevicePage) -> some View {
        if let recipe = store.deviceRecipe(page.kind) {
            Section {
                Toggle(tr("settings.device.shared.recipeSwitch", "Use the {name} recipe", ["name": recipe.name]), isOn: Binding(get: { recipe.on }, set: { store.setRecipe(recipe.id, on: $0) }))
            } header: {
                if !page.isAdded { Text(tr("settings.device.shared.builtInDevice", "Built-in device")) }
            } footer: {
                FormNote(tr("settings.device.shared.recipeOffNote", "Off: Open Orbital leaves this device alone. Its settings stay and work again when you turn it on."))
            }
        }
    }

    // MARK: Scrolling (the CadMouse's wheel)

    private func cad<T>(_ path: WritableKeyPath<CadMouseSettings, T>) -> Binding<T> {
        Binding(get: { store.cadMouse[keyPath: path] },
                set: { var value = store.cadMouse; value[keyPath: path] = $0; store.setCadMouse(value) })
    }

    @ViewBuilder private var scrollingContent: some View {
        if store.smartScrollingOn == true && store.cadMouse.smoothScrolling {
            Section {
                Banner(.warning, tr("settings.device.cadMouse.smartBanner", "Smart Scrolling is on in 3Dconnexion settings. Turn it off to use smooth scrolling."),
                       action: (tr("settings.device.cadMouse.smartOpen", "Open 3Dconnexion…"), { openThreeDxSettings() }))
            }
        }
        Section {
            Toggle(tr("settings.device.cadMouse.smooth", "Smooth scrolling"), isOn: cad(\.smoothScrolling))
            Picker(tr("settings.device.cadMouse.style", "Style"), selection: cad(\.style)) { ForEach(ScrollStyle.allCases, id: \.self) { Text($0.label).tag($0) } }
            SliderRow(tr("settings.device.cadMouse.smoothness", "Smoothness"), cad(\.smoothness), 0...1,
                      tr("settings.device.cadMouse.smoothnessLow", "Crisp"), tr("settings.device.cadMouse.smoothnessHigh", "Soft")).disabled(store.cadMouse.style == .native)
            SliderRow(tr("settings.device.cadMouse.speed", "Speed"), cad(\.speed), 0.4...3,
                      tr("settings.device.cadMouse.speedLow", "Slow"), tr("settings.device.cadMouse.speedHigh", "Fast"))
            SliderRow(tr("settings.device.cadMouse.acceleration", "Acceleration"), cad(\.acceleration), 0...1,
                      tr("settings.device.cadMouse.accelerationLow", "None"), tr("settings.device.cadMouse.accelerationHigh", "Strong"))
            Toggle(tr("settings.device.cadMouse.momentum", "Momentum"), isOn: cad(\.glide)).disabled(store.cadMouse.style == .native)
            SliderRow(tr("settings.device.cadMouse.momentumLength", "Momentum length"), cad(\.momentumLength), 0...1,
                      tr("settings.device.cadMouse.momentumLow", "Short"), tr("settings.device.cadMouse.momentumHigh", "Long"))
                .disabled(store.cadMouse.style == .native || !store.cadMouse.glide)
            Toggle(tr("settings.device.cadMouse.reverse", "Reverse direction"), isOn: cad(\.reverse))
        } header: {
            Text(tr("settings.device.cadMouse.scrolling", "Scrolling"))
        } footer: {
            if store.cadMouse.glide && store.cadMouse.style == .smooth {
                Text(tr("settings.device.cadMouse.momentumNote", "A fast roll keeps scrolling, like a free-spinning wheel. Turn the wheel one notch the other way to stop it."))
            }
        }
        Section {
            ForEach(store.cadMouse.excludedApps, id: \.self) { id in
                HStack {
                    AppIcon(bundleID: id).frame(width: 20, height: 20)
                    Text(Self.appName(id))
                    Spacer()
                    Button { store.removeExcludedApp(id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(tr("common.remove", "Remove"))
                }
            }
            Button(tr("settings.device.cadMouse.excludedAdd", "Add Application…")) { store.addExcludedApp() }.buttonStyle(.borderless)
        } header: {
            Text(tr("settings.device.cadMouse.excluded", "Excluded applications"))
        } footer: {
            Text(tr("settings.device.cadMouse.excludedNote", "These applications receive standard wheel steps."))
                .sectionNote()
        }
    }

    // MARK: Buttons whose actions the device's own driver keeps (CadMouse, SpaceMouse Wireless)

    @ViewBuilder private func buttonsContent(_ page: DevicePage) -> some View {
        let drawings = page.recipe.drawings.map { LineArtDrawing($0, of: page.recipe) }
        let mouse = page.keyStore == .cadMouse
        let held = mouse && !store.cadMouseExtraButtonsFree                       // 3DxWare has the thumb and radial buttons
        let changed = mouse ? Set(CadMouseButton.allCases.filter { store.cadMouse.action(for: $0) != $0.defaultAction }.map(\.rawValue))
            : Set(WirelessButton.allCases.filter { store.wireless.action(for: $0) != SpaceMouseWirelessSettings.defaultAction(for: $0) }.map(\.rawValue))
        let fixed = Set(page.recipe.keys.filter { !$0.assignable }.map(\.id) + (held ? ["thumbBack", "thumbForward", "radial"] : []))
        Section {
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 14) {
                    ForEach(drawings.indices, id: \.self) { index in
                        LineArtView(drawing: drawings[index], selection: pickedKey, assigned: changed, fixed: fixed,
                                    onSelect: { pickedKey = $0 }, onHover: { hoveredKey = $0 })
                            .frame(width: page.width(of: drawings[index]))
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    let names = drawings.flatMap(\.keys)
                    if let id = pickedKey, let name = names.first(where: { $0.id == id })?.name {
                        if mouse { cadMouseEditor(id, name: name, held: held) } else { wirelessEditor(id, changed: changed.contains(id)) }
                    } else {
                        keyHint(hoveredKey.flatMap { id in names.first { $0.id == id }?.name }, kind: .button)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.vertical, 4)
        } header: {
            Text(tr("settings.device.cadMouse.buttons", "Buttons"))
        } footer: {
            if !mouse { Text(tr("settings.device.wireless.buttonsNote", "SolidCraft views need SolidCraft connected. Keystrokes go to the app in front.")).sectionNote() }
        }
        if held {
            Section {
                Banner(.warning, tr("settings.device.cadMouse.reservedBanner", "Thumb and radial buttons are reserved by 3DxWare while it runs. Own screen mode releases them."))
            }
        }
    }

    @ViewBuilder private func cadMouseEditor(_ id: String, name: String, held: Bool) -> some View {
        if let button = CadMouseButton(rawValue: id) {
            KeyEditor(name: name, detail: tr("settings.device.cadMouse.default", "Default: {action}", ["action": ButtonAction.label(forText: button.defaultAction.text)]),
                      lockedReason: !held || button == .middle ? nil : tr("settings.device.cadMouse.reservedReason", "Reserved by 3DxWare while it runs."),
                      actionText: Binding(get: { store.cadMouse.action(for: button).text },
                                          set: { var value = store.cadMouse; value.buttons[button] = ButtonAction(text: $0); store.setCadMouse(value) }))
                .id(id)
            if store.cadMouse.action(for: button) != button.defaultAction {
                Button(tr("settings.device.cadMouse.reset", "Reset to Default")) { var value = store.cadMouse; value.buttons[button] = nil; store.setCadMouse(value) }
                    .buttonStyle(.link)
            }
        } else {
            KeyEditor(name: name, detail: id == "left" ? tr("settings.device.cadMouse.primaryClick", "Primary click.") : tr("settings.device.cadMouse.secondaryClick", "Secondary click."),
                      lockedReason: tr("settings.device.cadMouse.alwaysClick", "The left and right buttons always click."), actionText: .constant("default"))
        }
    }

    @ViewBuilder private func wirelessEditor(_ id: String, changed: Bool) -> some View {
        if let button = WirelessButton(rawValue: id) {
            let standard = SpaceMouseWirelessSettings.defaultAction(for: button)
            VStack(alignment: .leading, spacing: 2) {
                Text(button.label).font(.title3.weight(.semibold))
                Text(tr("settings.device.cadMouse.default", "Default: {action}",
                        ["action": WirelessButtonAction.presets.first { $0.text == standard.text }?.label ?? ""]))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker(tr("settings.device.wireless.command", "Command"), selection: Binding(get: { store.wireless.action(for: button).text }, set: { text in
                var value = store.wireless
                let action = WirelessButtonAction(text: text)
                value.buttons[button] = action == standard ? nil : action
                store.setWireless(value)
            })) {
                ForEach(WirelessButtonAction.presets, id: \.text) { Text($0.label).tag($0.text) }
            }
            .id(id)
            if changed {
                Button(tr("settings.device.cadMouse.reset", "Reset to Default")) { var value = store.wireless; value.buttons[button] = nil; store.setWireless(value) }
                    .buttonStyle(.link)
            }
        }
    }

    // MARK: Tools

    @ViewBuilder private func toolsContent(_ page: DevicePage) -> some View {
        Section(tr("settings.device.enterprise.status", "Status")) {
            ForEach(page.checks, id: \.rawValue) { checkRow($0) }
            if page.hasScreen { solidCraftCheckRow }
        }
        if page.keyStore == .cadMouse {
            Section {
                HStack {
                    Button(tr("settings.device.cadMouse.export", "Export…")) { store.exportCadMouse() }
                    Button(tr("settings.device.cadMouse.import", "Import…")) { store.importCadMouse() }
                    Spacer()
                    Button(tr("settings.device.cadMouse.restore", "Restore Defaults")) { store.resetCadMouse() }
                }
            }
        }
    }

    @ViewBuilder private func checkRow(_ check: DevicePage.Check) -> some View {
        switch check {
        case .accessibility:
            CheckRow(ok: store.accessibilityGranted, title: tr("settings.device.enterprise.accessibility", "Accessibility access"),
                     detail: store.accessibilityGranted ? tr("settings.device.enterprise.accessibilityGranted", "Granted")
                                                        : tr("settings.device.enterprise.accessibilityRequired", "Required"), action: accessibilityAction)
        case .threeDxWare:
            CheckRow(ok: store.driverInstalled, title: tr("settings.device.enterprise.statusDriver", "3DxWare"),
                     detail: store.driverInstalled ? tr("settings.device.enterprise.statusDriverInstalled", "Installed")
                                                   : tr("settings.device.enterprise.statusDriverMissing", "Not installed"))
        case .profile:
            CheckRow(ok: store.profileAdded || store.mode == .own, title: tr("settings.device.enterprise.profile", "Application profile in 3DxWare"),
                     detail: store.profileAdded ? tr("settings.device.enterprise.profileAdded", "Added")
                                                : (store.mode == .own ? tr("settings.device.enterprise.profileNotRequired", "Not required")
                                                                      // not translated: another product's own label (3DxWare's Configure menu and Add Application…)
                                                                      : "Configure → Add Application…"),
                     warning: store.mode == .official)
        case .smartScrolling:
            CheckRow(ok: store.smartScrollingOn != true, title: tr("settings.device.cadMouse.smartScrolling", "3Dconnexion Smart Scrolling"),
                     detail: store.smartScrollingOn == nil ? tr("settings.device.cadMouse.smartUnknown", "Unknown")
                                                           : (store.smartScrollingOn == true ? tr("common.on", "On") : tr("common.off", "Off")),
                     action: smartScrollingAction)
        case .extraButtons:
            CheckRow(ok: store.cadMouseExtraButtonsFree, title: tr("settings.device.cadMouse.extraButtons", "Buttons 4–6"),
                     detail: store.cadMouseExtraButtonsFree ? tr("settings.device.cadMouse.extraAvailable", "Available")
                                                            : tr("settings.device.cadMouse.extraReserved", "Reserved by 3DxWare"), warning: false)
        }
    }
}
