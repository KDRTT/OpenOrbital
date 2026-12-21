import AppKit
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalKit
import OpenOrbitalSettingsUI

/// The motion stream in the app (docs/DESIGN-motion-stream.md): the service own mode serves, and the question about a program
/// that no recipe vouches for.
@MainActor
final class StreamHost {
    let service: StreamService
    private var waiting: [StreamOffer] = []
    private var window: NSWindow?

    init(settings: AppSettings) {
        let hub = StreamHub(settings: settings)
        service = StreamService(hub: hub, place: StreamService.userPlace())
        service.log = { NSLog("[OpenOrbital] %@", $0); AppLog.log(.app, $0) }
        hub.log = { NSLog("[OpenOrbital] motion stream: %@", $0); AppLog.log(.app, "motion stream: " + $0) }
        hub.ask = { [weak self] offer in self?.waiting.append(offer); self?.showNext() }
        hub.withdrawQuestion = { [weak self] program in self?.drop(program) }
    }

    private func drop(_ program: StreamProgram) {
        let first = waiting.first?.program == program
        waiting.removeAll { $0.program == program }
        if first { closeWindow(); showNext() }
    }

    private func closeWindow() { window?.close(); window = nil }

    /// One question at a time, in a window that does not take the keyboard: a program chooses the moment, so a key the user
    /// is typing must not answer it. Nothing waits on it.
    private func showNext() {
        guard window == nil, let next = waiting.first else { return }
        let question = StreamQuestion(next, shownAt: ProcessInfo.processInfo.systemUptime)
        let panel = NSPanel(contentViewController: NSHostingController(rootView: StreamQuestionView(question: question) { [weak self] allow in
            self?.answer(next.program, allow)
        }.languageRoot()))
        panel.styleMask = [.titled, .nonactivatingPanel]
        panel.title = tr("menu.window.stream", "Open Orbital")
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.orderFrontRegardless()
        window = panel
    }

    private func answer(_ program: StreamProgram, _ allow: Bool) {
        waiting.removeAll { $0.program == program }
        closeWindow()
        service.hub.decide(program, allow: allow)
        showNext()
    }
}

struct StreamQuestionView: View {
    let question: StreamQuestion
    let answer: (Bool) -> Void
    @State private var allowWorks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: question.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                if let claim = question.claim { Text(verbatim: claim) }
                if let team = question.team { Text(verbatim: team) }
                Text(verbatim: question.name)
                Text(verbatim: question.path).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                let gets = question.gets
                ForEach(Array(gets.enumerated()), id: \.offset) { index, line in
                    // The parts of what it gets are listed between the first and the last sentence.
                    Text(verbatim: index == 0 || index == gets.count - 1 ? line : "• " + line)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: question.scripts).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                // No default button: Return must not let a program in. Allow works only after a moment.
                Button(tr("menu.stream.deny", "Don't Allow")) { press(false) }
                Button(tr("menu.stream.allow", "Allow")) { press(true) }.disabled(!allowWorks)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task {
            var wait = StreamQuestion.allowDelay + 0.05
            while !Task.isCancelled, !allowWorks {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                allowWorks = question.allowWorks(at: ProcessInfo.processInfo.systemUptime)
                wait = 0.1
            }
        }
    }

    private func press(_ allow: Bool) {
        guard let answer = question.answer(allow: allow, at: ProcessInfo.processInfo.systemUptime) else { return }
        self.answer(answer)
    }
}
