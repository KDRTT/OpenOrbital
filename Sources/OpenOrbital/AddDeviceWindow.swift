import AppKit
import SwiftUI
import Combine
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

// "Add a Device…" (docs/history/DESIGN-device-recipe.md, "Stage D, part 2"; frames AD01–AD20). The logic is `AddDeviceModel`; this
// file draws it with the system's own controls and keeps the window: 600 × 680 on every step, the body scrolls, the footer
// stays. Every text is the app's (`settings.addDevice.` is guarded): an added language file can't reword it.

@MainActor
final class AddDeviceWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: AddDeviceModel?
    private var keyMonitor: Any?
    private var closingConfirmed = false
    /// "Stop adding this device?" while it is shown: Escape there means Keep Going.
    private var closeAlert: NSAlert?
    let review: @MainActor (Data, String) async -> Bool
    let opened: @MainActor (String) -> Void
    /// Shared with the assistant's watching: one session at a time.
    let access: LearningAccess

    init(access: LearningAccess, review: @escaping @MainActor (Data, String) async -> Bool, opened: @escaping @MainActor (String) -> Void) {
        self.access = access; self.review = review; self.opened = opened
    }

    func show() {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let start = Date()
        let model = AddDeviceModel(access: access, known: Self.known, taken: Self.taken,
                                   now: { Date().timeIntervalSince(start) }, review: review)
        model.defaultName = { tr("settings.addDevice.keys.defaultName", "Key {n}", ["n": "\($0)"]) }
        model.onAdded = { [weak self] key in self?.finish(); self?.opened(key) }
        model.refreshDevices()
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 680), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("settings.addDevice.window.title", "Add a Device")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: AddDeviceView(model: model, cancel: { [weak self] in self?.askToClose() }).guardedLanguageRoot())
        window.center()
        self.window = window
        closingConfirmed = false
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.escapeKeepsGoing(event) == true || self?.arrowKey(event) == true ? nil : event
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Who already reads a device: a recipe or driver of the app, or a recipe the user added.
    static func known(_ vendor: Int, _ product: Int) -> LearningCheck.Known? {
        if DeviceDrivers.all.contains(where: { $0.accepts.contains { $0.vendorID == vendor && $0.productID == product } }) { return .supported }
        let recipes = RecipeRegistry.shared.allRecipes.filter { $0.device.map { $0.match.vendorID == vendor && $0.match.productID == product } ?? false }
        if recipes.contains(where: { $0.source == .builtIn }) { return .supported }
        return recipes.isEmpty ? nil : .added
    }

    static func taken() -> Set<String> {
        let registry = RecipeRegistry.shared
        return Set(registry.allRecipes.map(\.id) + registry.allDevices.map(\.settingsKey))
    }

    /// Escape on "Stop adding this device?" is Keep Going, as Cancel would be: nothing taught is thrown away by Escape.
    private func escapeKeepsGoing(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, let alert = closeAlert, let window, event.window === alert.window else { return false }
        window.endSheet(alert.window, returnCode: .alertFirstButtonReturn)
        return true
    }

    /// Arrow keys move the selected key on the drawing: 1 step, with Shift 8.
    private func arrowKey(_ event: NSEvent) -> Bool {
        guard let model, event.window === window, model.step == .drawing, let id = model.selected, !(window?.firstResponder is NSText) else { return false }
        let step = event.modifierFlags.contains(.shift) ? DeviceSketch.bigStep : DeviceSketch.step
        switch event.keyCode {
        case 123: model.move(id, x: -step, y: 0)
        case 124: model.move(id, x: step, y: 0)
        case 125: model.move(id, x: 0, y: step)
        case 126: model.move(id, x: 0, y: -step)
        default: return false
        }
        return true
    }

    /// Cancel, Escape and the close button: at once when nothing was found yet, else after asking (AD20).
    func askToClose() {
        guard let window else { return }
        if closingConfirmed || model?.asksBeforeClosing != true { finish(); return }
        let alert = NSAlert()
        alert.messageText = tr("settings.addDevice.close.title", "Stop adding this device?")
        alert.informativeText = tr("settings.addDevice.close.detail", "The keys and movements you taught are not saved.")
        alert.addButton(withTitle: tr("settings.addDevice.close.button.keep", "Keep Going"))
        let discard = alert.addButton(withTitle: tr("settings.addDevice.close.button.discard", "Discard"))
        discard.hasDestructiveAction = true
        closeAlert = alert
        alert.beginSheetModal(for: window) { [weak self] answer in
            MainActor.assumeIsolated { self?.closeAlert = nil; if answer == .alertSecondButtonReturn { self?.finish() } }
        }
    }

    private func finish() {
        closingConfirmed = true
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if closingConfirmed || model?.asksBeforeClosing != true { return true }
        askToClose()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        model?.close()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model = nil
        window = nil
    }

    func windowDidBecomeKey(_ notification: Notification) { model?.windowBecameKey() }
}

// MARK: The view

struct AddDeviceView: View {
    @ObservedObject var model: AddDeviceModel
    let cancel: () -> Void
    @SwiftUI.FocusState private var nameFocused: Bool
    private let ticker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    private let lister = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    content
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 600, height: 680)
        .onReceive(ticker) { _ in model.tick() }
        .onReceive(lister) { _ in if model.step == .choose || model.listening == .unplugged { model.refreshDevices() } }
        // The model keeps the name typed so far (`draft`) before it handles the next key, Undo or a click.
        .onChange(of: model.naming) { if $0 != nil { nameFocused = true } }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "cpu").font(.system(size: 30)).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.title2.weight(.semibold))
                if let intro { Text(verbatim: intro).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            Text(verbatim: tr("settings.addDevice.step", "Step {n} of {total}", ["n": "\(model.step.rawValue)", "total": "\(AddDeviceModel.Step.allCases.count)"]))
                .foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch model.step {
        case .choose: tr("settings.addDevice.choose.title", "Choose a device")
        case .before: tr("settings.addDevice.before.title", "Before Open Orbital listens")
        case .keys: tr("settings.addDevice.keys.title", "Teach the keys")
        case .cap: tr("settings.addDevice.cap.title", "Teach the cap")
        case .drawing: tr("settings.addDevice.drawing.title", "Draw the device")
        case .summary: tr("settings.addDevice.summary.title", "Check and review")
        }
    }

    private var intro: String? {
        switch model.step {
        case .choose: tr("settings.addDevice.choose.intro", "Pick the device you want to teach Open Orbital. The list follows what you connect.")
        case .before: model.before == .ready ? tr("settings.addDevice.before.intro", "Next you press the keys of {name}, so Open Orbital can learn them.", ["name": deviceName]) : nil
        case .keys: tr("settings.addDevice.keys.intro", "Press one key at a time on the device and give it a name.")
        case .cap: tr("settings.addDevice.cap.intro", "Does the device have a cap you can push and turn? Make each movement once. If not, skip this step.")
        case .drawing: tr("settings.addDevice.drawing.intro", "Drag each key to its place. You click this drawing later to choose what a key does.")
        case .summary: tr("settings.addDevice.summary.intro", "Open Orbital makes a recipe of this. Nothing is added until you approve it.")
        }
    }

    private var deviceName: String { Self.quoted(model.chosen?.name ?? "") }
    static func quoted(_ name: String) -> String {
        name.isEmpty ? tr("settings.addDevice.choose.unnamed", "Device without a name") : RecipeText.quote(name, limit: LearningCheck.shownLength)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(tr("common.button.cancel", "Cancel"), action: cancel)
                .keyboardShortcut(model.naming == nil ? .cancelAction : nil)
            Spacer()
            if model.step != .choose { Button(tr("settings.addDevice.button.back", "Go Back")) { model.goBack() } }
            switch model.step {
            case .choose:
                Button(tr("settings.addDevice.button.continue", "Continue")) { model.goOn() }
                    .keyboardShortcut(.defaultAction).disabled(!model.canContinue)
            case .before:
                if model.before == .ready {
                    Button(tr("settings.addDevice.before.button.start", "Start")) { model.start() }.keyboardShortcut(.defaultAction)
                }
            case .keys:
                Button(model.keys.isEmpty ? tr("settings.addDevice.keys.button.continueWithout", "Continue Without Keys")
                                          : tr("settings.addDevice.button.continue", "Continue")) { model.goOn() }
                    .keyboardShortcut(model.continueIsDefault ? .defaultAction : nil)
            case .cap:
                if model.capComplete {
                    Button(tr("settings.addDevice.button.continue", "Continue")) { model.goOn() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(tr("settings.addDevice.cap.button.skip", "Skip the Cap")) { model.skipCap() }.disabled(!model.canSkipCap)
                }
            case .drawing:
                Button(tr("settings.addDevice.drawing.button.skip", "Skip the Drawing")) { model.skipDrawing() }
                Button(tr("settings.addDevice.button.continue", "Continue")) { model.goOn() }.keyboardShortcut(.defaultAction)
            case .summary:
                Button(tr("settings.addDevice.summary.button.review", "Review…")) { Task { await model.startReview() } }
                    .keyboardShortcut(.defaultAction).disabled(!model.canReview)
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .choose: chooseStep
        case .before: beforeStep
        case .keys: listeningBar; keysStep
        case .cap: listeningBar; capStep
        case .drawing: drawingStep
        case .summary: summaryStep
        }
    }

    // MARK: Step 1

    @ViewBuilder private var chooseStep: some View {
        if model.devices.isEmpty {
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: tr("settings.addDevice.none.title", "No device found")).font(.headline)
                    Text(verbatim: tr("settings.addDevice.none.detail", "Connect it with a cable or its receiver, or pair it in Bluetooth settings. It then appears here."))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(tr("settings.addDevice.none.button.bluetooth", "Open Bluetooth Settings")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                    }
                }
            }
        } else {
            if model.available.isEmpty {
                card {
                    Text(verbatim: tr("settings.addDevice.none.title", "No device found")).font(.headline)
                }
            } else {
                sectionHeader(tr("settings.addDevice.choose.available.header", "Can be added ({count})", ["count": "\(model.available.count)"]))
                card {
                    Picker("", selection: $model.chosenID) {
                        ForEach(model.available) { device in
                            HStack {
                                Text(verbatim: Self.quoted(device.name))
                                Spacer()
                                Text(verbatim: connection(device)).foregroundStyle(.secondary)
                            }
                            .frame(width: 504)           // beside the radio button, as far as the list below goes
                            .tag(Optional(device.id))
                        }
                    }
                    .pickerStyle(.radioGroup).labelsHidden()
                }
            }
            if !model.unavailable.isEmpty {
                sectionHeader(tr("settings.addDevice.choose.unavailable.header", "Can't be added ({count})", ["count": "\(model.unavailable.count)"]))
                card {
                    ForEach(Array(model.unavailable.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { Divider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: Self.quoted(device.name))
                                Text(verbatim: reason(device.refusal)).font(.callout)
                            }
                            Spacer()
                            Text(verbatim: connection(device))
                        }
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func connection(_ device: LearnableDevice) -> String {
        device.connection == .usb ? tr("settings.addDevice.choose.connection.usb", "USB") : tr("settings.addDevice.choose.connection.bluetooth", "Bluetooth")
    }

    private func reason(_ code: String?) -> String {
        switch code {
        case "supported": tr("settings.addDevice.reason.supported", "Already works with Open Orbital.")
        case "added": tr("settings.addDevice.reason.added", "You have already added it.")
        case "busy": tr("settings.addDevice.reason.busy", "Open Orbital is already listening to a device, for your AI assistant. Stop that first.")
        default: DeviceReason.text(code: code ?? "")
        }
    }

    // MARK: Step 2

    @ViewBuilder private var beforeStep: some View {
        switch model.before {
        case .ready:
            card {
                VStack(alignment: .leading, spacing: 14) {
                    promise("ear", tr("settings.addDevice.before.listens.title", "It only listens"),
                            tr("settings.addDevice.before.listens.detail", "Open Orbital hears the keys and the cap of this one device. It sends nothing to it."))
                    Divider()
                    promise("pause.circle", tr("settings.addDevice.before.pauses.title", "The device's actions pause"),
                            tr("settings.addDevice.before.pauses.detail", "Its keys do nothing in Open Orbital while it listens. Other software for the device can still react."))
                    Divider()
                    promise("timer", tr("settings.addDevice.before.stops.title", "It stops after 10 minutes"),
                            tr("settings.addDevice.before.stops.detail", "It stops sooner if you click Stop, close this window or unplug the device."))
                }
            }
            if model.rules.askInputMonitoringFirst {
                note(tr("settings.addDevice.before.permissionNote", "macOS may first ask to allow Input Monitoring."))
            }
            if model.isThreeDxWareDevice {
                note(tr("settings.addDevice.before.threeDxWareNote", "A 3Dconnexion device: once it is added, Open Orbital leaves it to 3DxWare while 3DxWare runs. Open Orbital never quits or starts 3DxWare for it."))
            }
        case .permission:
            message("hand.raised", tr("settings.addDevice.permission.title", "Allow Input Monitoring"),
                    tr("settings.addDevice.permission.detail", "macOS asks this for every app that reads an input device. It covers keyboards too, but Open Orbital listens only to {name}.", ["name": deviceName])) {
                Text(verbatim: tr("settings.addDevice.permission.where", "System Settings › Privacy & Security › Input Monitoring › Open Orbital"))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(tr("settings.addDevice.permission.button.open", "Open System Settings")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                    }
                    Button(tr("settings.addDevice.permission.button.again", "Try Again")) { model.start() }
                }
            }
        case .refused(let code):
            message("xmark.octagon", tr("settings.addDevice.refused.title", "This device can't be added"), reason(code)) {
                Text(verbatim: tr("settings.addDevice.refused.detail", "Open Orbital checks every part of a device before it listens. It has not listened to this one."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(tr("settings.addDevice.keys.nothing.button.choose", "Choose Another Device")) { model.chooseAnother() }
            }
        case .cannotOpen:
            message("exclamationmark.triangle", tr("settings.addDevice.cannotOpen.title", "Open Orbital can't listen to this device"),
                    tr("settings.addDevice.cannotOpen.detail", "Other software may be using it. Quit that software, or unplug the device and connect it again.")) {
                HStack {
                    Button(tr("settings.addDevice.permission.button.again", "Try Again")) { model.start() }
                    Button(tr("settings.addDevice.keys.nothing.button.choose", "Choose Another Device")) { model.chooseAnother() }
                }
            }
        }
    }

    private func promise(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(Color.accentColor).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.headline)
                Text(verbatim: detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The listening bar (steps 3 and 4)

    private var listeningBar: some View {
        card {
            HStack(spacing: 10) {
                Circle().fill(model.listening == .on ? Color.green : Color.secondary).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(verbatim: model.listening == .on ? tr("settings.addDevice.bar.listening", "Listening to {name}", ["name": deviceName])
                                                      : tr("settings.addDevice.bar.notListening", "Not listening"))
                Spacer()
                if model.listening == .on {
                    Text(verbatim: tr("settings.addDevice.bar.timeLeft", "{time} left", ["time": String(format: "%d:%02d", model.secondsLeft / 60, model.secondsLeft % 60)]))
                        .monospacedDigit().foregroundStyle(model.offersMoreTime ? Color.orange : Color.primary)
                }
                if model.offersMoreTime { Button(tr("settings.addDevice.bar.button.more", "10 More Minutes")) { model.moreTime() } }
                if model.listening == .on { Button(tr("settings.addDevice.bar.button.stop", "Stop")) { model.stop() } }
            }
        }
    }

    /// AD14–AD16: why listening ended, above the step's own content.
    @ViewBuilder private var endedCard: some View {
        switch model.listening {
        case .unplugged:
            message("cable.connector.slash", tr("settings.addDevice.unplugged.title", "The device is disconnected"),
                    tr("settings.addDevice.unplugged.detail", "What you have so far is kept. Connect the device, then click Listen Again.")) {
                Button(tr("settings.addDevice.button.listenAgain", "Listen Again")) { model.listenAgain() }.disabled(!model.deviceIsThere)
            }
        case .timeUp:
            message("clock", tr("settings.addDevice.timeUp.title", "The 10 minutes are over"),
                    tr("settings.addDevice.timeUp.detail", "Open Orbital has stopped listening. What you have so far is kept.")) { EmptyView() }
        case .stopped:
            message("stop.circle", tr("settings.addDevice.stopped.title", "Listening has stopped"),
                    tr("settings.addDevice.stopped.detail", "What you have so far is kept. Listen again to find more keys, or continue.")) {
                Button(tr("settings.addDevice.button.listenAgain", "Listen Again")) { model.listenAgain() }.disabled(!model.deviceIsThere)
            }
        case .refused:
            message("xmark.octagon", tr("settings.addDevice.refusedNow.title", "Open Orbital stopped listening"), reason(model.refusedNow)) {
                Text(verbatim: tr("settings.addDevice.refusedNow.detail", "It checked the device again and may no longer listen to it. What you have so far is kept."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(tr("settings.addDevice.keys.nothing.button.choose", "Choose Another Device")) { model.chooseAnother() }
            }
        case .on, .off: EmptyView()
        }
    }

    // MARK: Step 3

    @ViewBuilder private var keysStep: some View {
        endedCard
        if model.listening == .on {
            if model.nothingHeard {
                message("ear.trianglebadge.exclamationmark", tr("settings.addDevice.keys.nothing.title", "Nothing heard yet"),
                        tr("settings.addDevice.keys.nothing.detail", "Check that the device is switched on. Quit other software for this device, then press a key again.")) {
                    Button(tr("settings.addDevice.keys.nothing.button.choose", "Choose Another Device")) { model.chooseAnother() }
                }
            } else {
                keyPrompt
            }
        }
        HStack {
            sectionHeader(tr("settings.addDevice.keys.found.header", "Keys found ({count})", ["count": "\(model.keys.count)"]))
            Spacer()
            Button(tr("settings.addDevice.keys.button.undo", "Undo")) { model.undo() }
                .keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
        }
        card {
            if model.keys.isEmpty {
                Text(verbatim: tr("settings.addDevice.keys.found.empty", "No keys yet")).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 40)
            }
            ForEach(Array(model.keys.enumerated()), id: \.element.id) { index, key in
                if index > 0 { Divider() }
                keyRow(index, key)
            }
        }
    }

    @ViewBuilder private var keyPrompt: some View {
        switch model.keyPrompt {
        case .waiting:
            message("hand.point.up.left", tr("settings.addDevice.keys.waiting.title", "Press a key on the device"),
                    tr("settings.addDevice.keys.waiting.detail", "It lights up here as soon as Open Orbital hears it.")) { EmptyView() }
        case .heard(let id):
            card(highlighted: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: tr("settings.addDevice.keys.heard.title", "New key heard")).font(.headline)
                    HStack {
                        Text(verbatim: tr("settings.addDevice.keys.heard.name.label", "Name")).foregroundStyle(.secondary)
                        nameField
                        Button(tr("settings.addDevice.keys.button.skip", "Skip This Key")) { model.skipKey() }
                    }
                    Text(verbatim: tr("settings.addDevice.keys.heard.detail", "Use the name printed on the key. Then press the next one.")).foregroundStyle(.secondary)
                }
                .id(id)
            }
        case .known(let id):
            message("checkmark.circle", tr("settings.addDevice.keys.known.title", "You already have {name}", ["name": RecipeText.quote(model.keys.first { $0.id == id }?.name ?? "", limit: AddDeviceModel.keyNameLength)]),
                    tr("settings.addDevice.keys.known.detail", "Press another key, or click the name in the list to change it.")) { EmptyView() }
        case .two:
            message("exclamationmark.triangle", tr("settings.addDevice.keys.two.title", "Two keys at once"),
                    tr("settings.addDevice.keys.two.detail", "Let go of both, then press one key."), warning: true) { EmptyView() }
        case .full:
            message("exclamationmark.triangle", tr("settings.addDevice.keys.full.title", "No more keys fit"),
                    tr("settings.addDevice.keys.full.detail", "A device can have up to {count} keys. Remove a key to add another, or continue.", ["count": "\(model.rules.maxKeys)"]),
                    warning: true) { EmptyView() }
        }
    }

    /// The name of the key being named: in the "New key heard" card, or in its row after a click on its name.
    private var nameField: some View {
        TextField("", text: $model.draft)
            .textFieldStyle(.roundedBorder).focused($nameFocused)
            .onSubmit { model.commitNaming() }
            .onExitCommand { model.commitNaming() }
            .onChange(of: model.draft) { if $0.count > AddDeviceModel.keyNameLength { model.draft = String($0.prefix(AddDeviceModel.keyNameLength)) } }
            .accessibilityLabel(Text(verbatim: tr("settings.addDevice.keys.heard.name.label", "Name")))
    }

    private func keyRow(_ index: Int, _ key: TaughtDevice.Key) -> some View {
        HStack {
            Text(verbatim: "\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
            if model.naming == key.id, model.keyPrompt != .heard(key.id) {
                nameField.frame(maxWidth: 260)
            } else {
                Button { model.beginNaming(key.id) } label: {
                    Text(verbatim: key.name).foregroundStyle(model.lit.contains(key.id) || model.naming == key.id ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button { model.remove(key.id) } label: { Image(systemName: "minus") }
                .buttonStyle(.borderless)
                .help(tr("settings.addDevice.keys.remove.label", "Remove {name}", ["name": key.name]))
                .accessibilityLabel(Text(verbatim: tr("settings.addDevice.keys.remove.label", "Remove {name}", ["name": key.name])))
        }
        .padding(.vertical, 3)
        .background(model.lit.contains(key.id) ? Color.accentColor.opacity(0.12) : Color.clear)
    }

    // MARK: Step 4

    @ViewBuilder private var capStep: some View {
        endedCard
        if model.listening == .on || model.capPrompt == .done { capPrompt }
        card {
            ForEach(Array(CapMovement.allCases.enumerated()), id: \.element) { index, movement in
                if index > 0 { Divider() }
                Button { model.teach(movement) } label: {
                    HStack {
                        let state = model.state(of: movement)
                        let tint: Color = state == .now ? .accentColor : state == .learned ? .primary : .secondary
                        Text(verbatim: movementName(movement)).foregroundStyle(tint)
                        Spacer()
                        bar(barLength(movement)).frame(width: 200)
                        Text(verbatim: stateName(state)).foregroundStyle(tint).frame(width: 110, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var capPrompt: some View {
        switch model.capPrompt {
        case .done:
            message("checkmark.circle", tr("settings.addDevice.cap.done.title", "The cap is done"),
                    tr("settings.addDevice.cap.done.detail", "Move the cap to check the bars. Click a movement to teach it again.")) { EmptyView() }
        case .asking, .unclear, .same:
            card(highlighted: true) {
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: Self.symbol(model.movement)).font(.system(size: 40)).foregroundStyle(Color.accentColor).frame(width: 70).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: prompt(model.movement)).font(.headline)
                        switch model.capPrompt {
                        case .unclear:
                            Label { Text(verbatim: tr("settings.addDevice.cap.unclear.title", "That was two movements in one")) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                            Text(verbatim: tr("settings.addDevice.cap.unclear.detail", "Let go, then try again slowly.")).foregroundStyle(.secondary)
                        case .same(let other):
                            Label { Text(verbatim: tr("settings.addDevice.cap.same.title", "Open Orbital heard “{movement}” again", ["movement": movementName(other)])) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                            Text(verbatim: tr("settings.addDevice.cap.unclear.detail", "Let go, then try again slowly.")).foregroundStyle(.secondary)
                        default:
                            Text(verbatim: tr("settings.addDevice.cap.detail", "Go as far as it goes, then let go.")).foregroundStyle(.secondary)
                        }
                        Button(tr("settings.addDevice.cap.button.skipMovement", "Skip This Movement")) { model.skipMovement() }
                    }
                }
            }
        }
    }

    static func symbol(_ movement: CapMovement) -> String {
        switch movement {
        case .right: "arrow.right.circle"
        case .away: "arrow.up.circle"
        case .up: "arrow.up.to.line.circle"
        case .tiltAway: "arrow.turn.right.up"
        case .tiltRight: "arrow.turn.down.right"
        case .turn: "arrow.clockwise.circle"
        }
    }

    private func prompt(_ movement: CapMovement) -> String {
        switch movement {
        case .right: tr("settings.addDevice.cap.prompt.right", "Push the cap to the right")
        case .away: tr("settings.addDevice.cap.prompt.away", "Push the cap away from you")
        case .up: tr("settings.addDevice.cap.prompt.up", "Pull the cap up")
        case .tiltAway: tr("settings.addDevice.cap.prompt.tiltAway", "Tilt the cap away from you")
        case .tiltRight: tr("settings.addDevice.cap.prompt.tiltRight", "Tilt the cap to the right")
        case .turn: tr("settings.addDevice.cap.prompt.turn", "Turn the cap clockwise")
        }
    }

    private func movementName(_ movement: CapMovement) -> String {
        switch movement {
        case .right: tr("settings.addDevice.cap.movement.right", "Right")
        case .away: tr("settings.addDevice.cap.movement.away", "Away")
        case .up: tr("settings.addDevice.cap.movement.up", "Up")
        case .tiltAway: tr("settings.addDevice.cap.movement.tiltAway", "Tilt away")
        case .tiltRight: tr("settings.addDevice.cap.movement.tiltRight", "Tilt right")
        case .turn: tr("settings.addDevice.cap.movement.turn", "Turn")
        }
    }

    private func stateName(_ state: AddDeviceModel.CapState) -> String {
        switch state {
        case .learned: tr("settings.addDevice.cap.state.learned", "Learned")
        case .now: tr("settings.addDevice.cap.state.now", "Now")
        case .next: tr("settings.addDevice.cap.state.next", "To do")
        case .skipped: tr("settings.addDevice.cap.state.skipped", "Skipped")
        }
    }

    /// While the cap is taught a learned movement keeps a full bar, so the list shows what is done; once all are, every bar
    /// follows the cap ("Move the cap to check the bars").
    private func barLength(_ movement: CapMovement) -> Double {
        let live = model.bars[movement] ?? 0
        return model.state(of: movement) == .learned && model.capPrompt != .done ? 1 : live
    }

    /// From the middle to the right as far as the movement is made.
    private func bar(_ value: Double) -> some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(Color.green).frame(width: half * min(1, max(0, value))).offset(x: half)
                Rectangle().fill(Color.secondary).frame(width: 2).offset(x: half - 1)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    // MARK: Step 5

    private var drawingStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: tr("settings.addDevice.drawing.shape.label", "Shape")).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { model.sketch.outline }, set: { model.setOutline($0) })) {
                    Text(verbatim: tr("settings.addDevice.drawing.shape.wide", "Wide")).tag(DeviceSketch.Outline.wide)
                    Text(verbatim: tr("settings.addDevice.drawing.shape.tall", "Tall")).tag(DeviceSketch.Outline.tall)
                    Text(verbatim: tr("settings.addDevice.drawing.shape.round", "Round")).tag(DeviceSketch.Outline.round)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Spacer()
                Button(tr("settings.addDevice.drawing.button.arrange", "Arrange in Rows")) { model.arrange() }
                Button(tr("settings.addDevice.keys.button.undo", "Undo")) { model.undo() }.keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
            }
            SketchCanvas(model: model)
            sectionHeader(tr("settings.addDevice.drawing.unplaced.header", "Not placed yet ({count})", ["count": "\(model.unplaced.count)"]))
            HStack(spacing: 8) {
                ForEach(model.unplaced) { key in
                    Button(TaughtDevice.drawnText(key.name)) { model.place(key.id, at: firstFreePlace()) }
                        .accessibilityLabel(Text(verbatim: key.name))
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 36)
            note(tr("settings.addDevice.drawing.hint", "Move the selected key with the arrow keys. Drag a key off the drawing to take it away."))
        }
    }

    /// A key from the tray goes to the first place where it lies inside the outline and over no other key.
    private func firstFreePlace() -> DeviceSketch.Place {
        let sketch = model.sketch
        for y in stride(from: 0, to: sketch.height, by: DeviceSketch.keyHeight / 2) {
            for x in stride(from: 0, to: sketch.width, by: DeviceSketch.keyWidth / 2) {
                let place = DeviceSketch.Place(x, y)
                guard sketch.contains(place, width: DeviceSketch.keyWidth, height: DeviceSketch.keyHeight) else { continue }
                let free = sketch.keys.values.allSatisfy { abs($0.x - x) >= DeviceSketch.keyWidth || abs($0.y - y) >= DeviceSketch.keyHeight }
                let capFree = sketch.cap.map { abs($0.x + DeviceSketch.capSize / 2 - x - DeviceSketch.keyWidth / 2) >= (DeviceSketch.capSize + DeviceSketch.keyWidth) / 2
                    || abs($0.y + DeviceSketch.capSize / 2 - y - DeviceSketch.keyHeight / 2) >= (DeviceSketch.capSize + DeviceSketch.keyHeight) / 2 } ?? true
                if free && capFree { return place }
            }
        }
        return DeviceSketch.Place(-1000, -1000)
    }

    // MARK: Step 6

    private var summaryStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text(verbatim: tr("settings.addDevice.summary.name.label", "Name")).foregroundStyle(.secondary)
                        TextField("", text: $model.name).textFieldStyle(.roundedBorder)
                            .accessibilityLabel(Text(verbatim: tr("settings.addDevice.summary.name.label", "Name")))
                    }
                    GridRow {
                        Text(verbatim: tr("settings.addDevice.summary.brand.label", "Brand")).foregroundStyle(.secondary)
                        TextField("", text: $model.brand).textFieldStyle(.roundedBorder)
                            .accessibilityLabel(Text(verbatim: tr("settings.addDevice.summary.brand.label", "Brand")))
                    }
                    Divider().gridCellColumns(2)
                    GridRow {
                        Text(verbatim: tr("settings.addDevice.summary.keys.label", "Keys")).foregroundStyle(.secondary)
                        Text(verbatim: "\(model.keys.count) · " + model.keys.map(\.name).joined(separator: ", ")).lineLimit(2)
                    }
                    GridRow {
                        Text(verbatim: tr("settings.addDevice.summary.cap.label", "Cap")).foregroundStyle(.secondary)
                        Text(verbatim: model.capCount == 0 ? tr("settings.addDevice.summary.cap.none", "No cap")
                             : model.capCount == 1 ? tr("settings.addDevice.summary.cap.valueOne", "1 movement")
                             : tr("settings.addDevice.summary.cap.value", "{count} movements", ["count": "\(model.capCount)"]))
                    }
                    GridRow {
                        Text(verbatim: tr("settings.addDevice.summary.drawing.label", "Drawing")).foregroundStyle(.secondary)
                        Text(verbatim: model.drawingSkipped ? tr("settings.addDevice.summary.drawing.none", "No drawing")
                             : tr("settings.addDevice.summary.drawing.value", "{placed} of {count} keys placed", ["placed": "\(model.placedCount)", "count": "\(model.keys.count)"]))
                    }
                }
            }
            note(tr("settings.addDevice.summary.actionsNote", "The keys do nothing yet. After you add the device, you choose their actions on its page."))
        }
    }

    // MARK: Pieces

    private func sectionHeader(_ text: String) -> some View { Text(verbatim: text).font(.headline) }

    private func card<Content: View>(highlighted: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(highlighted ? Color.accentColor : Color.secondary.opacity(0.25)))
    }

    private func message<Extra: View>(_ symbol: String, _ title: String, _ detail: String, warning: Bool = false, @ViewBuilder extra: () -> Extra) -> some View {
        card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(warning ? Color.orange : Color.accentColor).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(.headline)
                    Text(verbatim: detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    extra()
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").accessibilityHidden(true)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout).foregroundStyle(.secondary)
    }
}

/// The drawing of step 5: the outline, the cap and the keys, dragged or moved with the arrow keys. Places are whole
/// numbers in the drawing's own units.
private struct SketchCanvas: View {
    @ObservedObject var model: AddDeviceModel
    @State private var dragging: (id: String, offset: CGSize)?
    private let room: CGFloat = 540

    var body: some View {
        let sketch = model.sketch
        let scale = min(1.4, room / CGFloat(sketch.width), 380 / CGFloat(sketch.height))
        let size = CGSize(width: CGFloat(sketch.width) * scale, height: CGFloat(sketch.height) * scale)
        let m = CGFloat(DeviceSketch.margin) * scale
        ZStack(alignment: .topLeading) {
            Group {
                if sketch.outline == .round {
                    Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
                } else {
                    RoundedRectangle(cornerRadius: CGFloat(DeviceSketch.radius) * scale).strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
                }
            }
            .frame(width: size.width - 2 * m, height: size.height - 2 * m)
            .offset(x: m, y: m)
            if let cap = sketch.cap {
                let d = CGFloat(DeviceSketch.capSize) * scale
                Circle().fill(Color.secondary.opacity(0.25)).overlay(Circle().inset(by: 20 * scale).strokeBorder(Color.secondary.opacity(0.5)))
                    .frame(width: d, height: d)
                    .offset(x: CGFloat(cap.x) * scale, y: CGFloat(cap.y) * scale)
                    .gesture(DragGesture().onEnded { value in
                        model.placeCap(at: .init(cap.x + Int((value.translation.width / scale).rounded()), cap.y + Int((value.translation.height / scale).rounded())))
                    })
                    .accessibilityHidden(true)
            }
            ForEach(model.keys.filter { sketch.keys[$0.id] != nil }) { key in
                let place = sketch.keys[key.id]!
                let moved = dragging?.id == key.id ? dragging!.offset : .zero
                Text(verbatim: TaughtDevice.drawnText(key.name))
                    .font(.system(size: CGFloat(TaughtDevice.textSize(TaughtDevice.drawnText(key.name))) * scale))
                    .frame(width: CGFloat(DeviceSketch.keyWidth) * scale, height: CGFloat(DeviceSketch.keyHeight) * scale)
                    .background(RoundedRectangle(cornerRadius: 5 * scale).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 5 * scale).strokeBorder(model.selected == key.id ? Color.accentColor : Color.secondary.opacity(0.6),
                                                                                   lineWidth: model.selected == key.id ? 2 : 1))
                    .offset(x: CGFloat(place.x) * scale + moved.width, y: CGFloat(place.y) * scale + moved.height)
                    .onTapGesture { model.selected = key.id }
                    .gesture(DragGesture()
                        .onChanged { value in dragging = (key.id, value.translation); model.selected = key.id }
                        .onEnded { value in
                            dragging = nil
                            // Off the outline: back to "Not placed yet".
                            model.place(key.id, at: .init(place.x + Int((value.translation.width / scale).rounded()), place.y + Int((value.translation.height / scale).rounded())))
                        })
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: key.name))
                    .accessibilityAddTraits(model.selected == key.id ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { model.selected = key.id }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))
    }
}
