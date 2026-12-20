import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

// The windows where the user answers an AI assistant's request (docs/history/DESIGN-mcp.md 3.10 and 3.6, stage E6 and E7). They
// open only from their line in the menu. Every text is the app's (`assistant.` is guarded); what the assistant wrote (its
// name, its reason) and what a device or an app calls itself are shown quoted. No button is the default one, and Allow
// works only a short moment after the window came to the front (`ConsentArming`), as on the review sheet.

/// "Your assistant asks to learn a device's keys": the device list, Allow and Don't Allow; then the session's bar.
@MainActor
final class WatchWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    let model: AssistantWatchModel

    init(model: AssistantWatchModel) { self.model = model }

    func show() {
        model.load()
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("assistant.watch.window.title", "Your AI Assistant Asks")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: WatchView(model: model, close: { [weak self] in self?.window?.close() }).guardedLanguageRoot())
        window.center()
        self.window = window
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.tick() } }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) { model.becameKey() }
    func windowDidResignKey(_ notification: Notification) { model.resignedKey() }

    /// Closing ends a session; a request that waits stays in the menu.
    func windowWillClose(_ notification: Notification) {
        model.close()
        timer?.invalidate(); timer = nil
        window = nil
    }
}

private struct WatchView: View {
    @ObservedObject var model: AssistantWatchModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack { Spacer(); buttons }.padding(16)
        }
        .frame(width: 520, height: 560)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .watching: watching
        case .ended(let reason):
            Label(tr("assistant.watch.ended.title", "Watching has ended"), systemImage: "eye.slash").font(.title3.bold())
            Text(verbatim: ended(reason))
            Text(verbatim: tr("assistant.watch.ended.detail", "Your assistant sees nothing of this device any more. It has to ask again, and you allow it again, to watch once more."))
                .foregroundStyle(.secondary)
        default: asking
        }
    }

    @ViewBuilder private var asking: some View {
        if let request = model.request {
            Label(tr("assistant.watch.ask.title", "Your AI assistant asks to watch the keys of one device"), systemImage: "eye").font(.title3.bold())
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: tr("assistant.watch.ask.who", "The assistant calls itself:")).foregroundStyle(.secondary)
                Text(verbatim: "“" + request.client + "”").textSelection(.enabled)
                Text(verbatim: tr("assistant.watch.ask.why", "Its reason, in its own words:")).foregroundStyle(.secondary).padding(.top, 4)
                Text(verbatim: "“" + request.reason + "”").textSelection(.enabled)
            }
            Text(verbatim: tr("assistant.watch.ask.promise", "Pick the device and click Allow. For 10 minutes, the assistant sees which bytes change when you press a key or move the cap of that device. It never sees a keyboard, a mouse or what you type, and it cannot change anything. The device’s keys do nothing else meanwhile."))
            Text(verbatim: tr("assistant.watch.ask.stop", "You can stop it at any time: click Stop here, or close this window."))
                .foregroundStyle(.secondary)
            deviceList
            problem
        } else {
            Label(tr("assistant.watch.none.title", "No assistant asks now"), systemImage: "eye.slash").font(.title3.bold())
            Text(verbatim: tr("assistant.watch.none.detail", "The request was withdrawn or is more than 10 minutes old."))
        }
    }

    @ViewBuilder private var deviceList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.available.isEmpty {
                Text(verbatim: tr("assistant.watch.ask.noDevice", "No device that can be watched is connected. Connect it, then click Look Again."))
            }
            ForEach(model.available) { device in
                Button { model.chosenID = device.id } label: {
                    HStack {
                        Image(systemName: model.chosenID == device.id ? "largecircle.fill.circle" : "circle")
                        Text(verbatim: quoted(device.name, fallback: String(format: "%04X:%04X", device.vendorID, device.productID)))
                        Spacer()
                        Text(verbatim: String(format: "%04X:%04X", device.vendorID, device.productID)).monospaced().foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            ForEach(model.unavailable) { device in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "circle.slash")
                    VStack(alignment: .leading) {
                        Text(verbatim: String(format: "%04X:%04X", device.vendorID, device.productID)).monospaced()
                        Text(verbatim: reason(device.refusal)).font(.caption)
                    }
                }.foregroundStyle(.secondary)
            }
            Button(tr("assistant.watch.ask.lookAgain", "Look Again")) { model.refreshDevices() }
        }
    }

    @ViewBuilder private var problem: some View {
        switch model.phase {
        case .refused(let code): Label(reason(code), systemImage: "xmark.octagon").foregroundStyle(.red)
        case .permission:
            Label(tr("assistant.watch.permission", "macOS needs Input Monitoring for Open Orbital: System Settings › Privacy & Security › Input Monitoring. Then click Allow again."),
                  systemImage: "hand.raised")
        case .cannotOpen:
            Label(tr("assistant.watch.cannotOpen", "Open Orbital can’t listen to this device. Other software may be using it."), systemImage: "exclamationmark.triangle")
        default: EmptyView()
        }
    }

    @ViewBuilder private var watching: some View {
        let name = quoted(model.watched?.name ?? "", fallback: "")
        HStack {
            Image(systemName: "eye.fill")
            Text(verbatim: tr("assistant.watch.bar", "Your assistant is watching {name} · {time} left",
                              ["name": name, "time": String(format: "%d:%02d", model.secondsLeft / 60, model.secondsLeft % 60)])).bold()
        }
        if let request = model.request ?? model.desk.watching?.request {
            Text(verbatim: tr("assistant.watch.bar.who", "Asked by {client}", ["client": "“" + request.client + "”"])).foregroundStyle(.secondary)
        }
        Text(verbatim: tr("assistant.watch.bar.paused", "The device’s keys do nothing else while it is watched. What the assistant receives:"))
        VStack(alignment: .leading, spacing: 2) {
            if model.changes.isEmpty { Text(verbatim: tr("assistant.watch.bar.nothingYet", "Nothing has changed yet.")).foregroundStyle(.secondary) }
            ForEach(Array(model.changes.enumerated()), id: \.offset) { Text(verbatim: $0.element).monospaced().font(.caption) }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.phase {
        case .watching:
            if model.offersMoreTime { Button(tr("assistant.watch.button.more", "10 More Minutes")) { model.moreTime() } }
            Button(tr("assistant.watch.button.stop", "Stop")) { model.stop() }
        case .ended:
            Button(tr("assistant.watch.button.close", "Close")) { close() }
        default:
            if model.request != nil {
                Button(tr("assistant.watch.button.decline", "Don’t Allow")) { model.decline() }
                Button(tr("assistant.watch.button.allow", "Allow for 10 Minutes")) { model.allow() }.disabled(!model.canAllow)
            } else {
                Button(tr("assistant.watch.button.close", "Close")) { close() }
            }
        }
    }

    private func quoted(_ text: String, fallback: String) -> String {
        let shown = UntrustedTextShown.cut(text)
        return shown.isEmpty ? fallback : "“" + shown + "”"
    }

    private func reason(_ code: String?) -> String {
        switch code {
        case "supported": tr("settings.addDevice.reason.supported", "Already works with Open Orbital.")
        case "added": tr("settings.addDevice.reason.added", "You have already added it.")
        case "busy": tr("assistant.watch.reason.busy", "“Add a Device” is listening to a device now. Finish there first.")
        default: DeviceReason.text(code: code ?? "")
        }
    }

    private func ended(_ reason: WatchDesk.EndReason) -> String {
        switch reason {
        case .stopped: tr("assistant.watch.end.stopped", "It was stopped.")
        case .timeUp: tr("assistant.watch.end.timeUp", "The 10 minutes are over.")
        case .unplugged: tr("assistant.watch.end.unplugged", "The device was unplugged or switched off.")
        case .assistantsOff: tr("assistant.watch.end.assistantsOff", "AI assistants were switched off.")
        case .appQuit, .sleep, .macLocked: tr("assistant.watch.end.mac", "The Mac went to sleep or was locked.")
        case .declined: tr("assistant.watch.end.declined", "You did not allow it. For 10 minutes, new requests to watch a device are refused.")
        case .refused: tr("assistant.watch.end.refused", "Open Orbital checked the device again and is not allowed to listen to it any more.")
        case .assistantGone: tr("assistant.watch.end.gone", "Nothing was heard from your assistant for a minute.")
        case .expired: tr("assistant.watch.end.expired", "The request was more than 10 minutes old.")
        }
    }
}

/// A device's or assistant's own words, cut for a line: never more than `LearningCheck.shownLength` characters.
enum UntrustedTextShown {
    static func cut(_ text: String) -> String {
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.filter { !$0.properties.isBidiControl && $0.properties.generalCategory != .control }))
        return clean.count > LearningCheck.shownLength ? String(clean.prefix(LearningCheck.shownLength - 1)) + "…" : clean
    }
}

/// "Your assistant asks to read Keynote's menus": who asks, for which app, what would be sent, then the exact list.
@MainActor
final class MenusWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    let model: AssistantMenusModel

    init(model: AssistantMenusModel) { self.model = model }

    func show() {
        Task { await model.load() }
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = tr("assistant.menus.window.title", "Your AI Assistant Asks")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: MenusView(model: model, close: { [weak self] in self?.window?.close() }).guardedLanguageRoot())
        window.center()
        self.window = window
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.refresh() } }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) { model.becameKey() }
    func windowDidResignKey(_ notification: Notification) { model.resignedKey() }

    /// Closing decides nothing: the request stays in the menu until its 10 minutes are over.
    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil
        window = nil
    }
}

private struct MenusView: View {
    @ObservedObject var model: AssistantMenusModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack { Spacer(); buttons }.padding(16)
        }
        .frame(width: 560, height: 600)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .sent:
            Label(tr("assistant.menus.sent", "Sent. Your assistant got exactly the list you saw."), systemImage: "checkmark.circle")
        case .declined:
            Label(tr("assistant.menus.declined", "Not sent. For 10 minutes, new requests about this app are refused."), systemImage: "xmark.circle")
        default:
            if let request = model.request {
                Label(tr("assistant.menus.ask.title", "Your AI assistant asks to read the menu commands of {app}", ["app": model.name]),
                      systemImage: "menubar.rectangle").font(.title3.bold())
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: tr("assistant.watch.ask.who", "The assistant calls itself:")).foregroundStyle(.secondary)
                    Text(verbatim: "“" + request.client + "”").textSelection(.enabled)
                }
                Text(verbatim: tr("assistant.menus.ask.what", "It would get only the menu items that have a keyboard shortcut: their name, the menus above them, and the shortcut. Never your documents, recent files, window titles, the Window menu or Services. It cannot click anything."))
                Text(verbatim: tr("assistant.menus.ask.once", "This answers this one request. The next request asks you again."))
                    .foregroundStyle(.secondary)
                list
            } else {
                Label(tr("assistant.menus.none", "No assistant asks now. The request was answered, withdrawn or is more than 10 minutes old."), systemImage: "menubar.rectangle")
            }
        }
    }

    @ViewBuilder private var list: some View {
        switch model.phase {
        case .reading: ProgressView(tr("assistant.menus.reading", "Reading the menus…"))
        case .notTrusted:
            Label(tr("assistant.menus.notTrusted", "Open Orbital needs Accessibility to read another app’s menus: System Settings › Privacy & Security › Accessibility. Nothing is sent until you allow it here."),
                  systemImage: "hand.raised")
        case .notRunning: Label(tr("assistant.menus.notRunning", "{app} is not running. Open it, then open this window again.", ["app": model.name]), systemImage: "exclamationmark.triangle")
        case .failed: Label(tr("assistant.menus.failed", "{app} did not show its menus in time.", ["app": model.name]), systemImage: "exclamationmark.triangle")
        case .ready(let found):
            Text(verbatim: trPlural("assistant.menus.list.title", count: found.count, one: "Exactly this would be sent ({count} item):",
                                    other: "Exactly this would be sent ({count} items):")).bold()
            if found.count == 0 { Text(verbatim: tr("assistant.menus.list.empty", "No menu item with a shortcut is left. Nothing can be sent.")) }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(found.menus.flatMap(\.items).enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text(verbatim: (item.path + [item.title]).joined(separator: " › "))
                        Spacer()
                        Text(verbatim: item.shortcut ?? item.raw ?? "").monospaced().foregroundStyle(.secondary)
                    }.font(.callout)
                }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var buttons: some View {
        if model.request != nil, model.phase != .sent, model.phase != .declined {
            Button(tr("assistant.menus.button.decline", "Don’t Send")) { model.decline() }
            Button(tr("assistant.menus.button.send", "Send to Assistant")) { model.send() }.disabled(!model.canSend)
        } else {
            Button(tr("assistant.watch.button.close", "Close")) { close() }
        }
    }
}
