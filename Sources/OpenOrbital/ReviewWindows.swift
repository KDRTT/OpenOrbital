import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OpenOrbitalCore
import OpenOrbitalSettingsUI

/// The review sheet's windows (docs/history/DESIGN-stage-B.md 1.2: the app has no window of its own to hang a sheet on, so each
/// review gets a small window, in front). Only `FileArrivals` and the General page's "Show Details…" open one: never a
/// file that merely appeared in the Recipes folder.
@MainActor
final class ReviewWindows: NSObject, NSWindowDelegate {
    private var open: [NSWindow: ReviewSheetModel] = [:]
    private var nextPictures: ReviewPictures?
    /// The hand-off of an import the next review belongs to, and the open windows of each (Undo Import closes them).
    private var nextTag: Int?
    private var tags: [NSWindow: Int] = [:]

    /// The next review belongs to a backup's recipes (hand-off `tag`).
    func tagNext(_ tag: Int) { nextTag = tag }

    /// Closes every open review of a hand-off (each counts as cancelled).
    func closeAll(tag: Int) { for (window, found) in tags where found == tag { window.close() } }

    /// The pictures for the next review (a screen file).
    func prepare(_ pictures: ReviewPictures?) { nextPictures = pictures }

    /// A review the inbox waits on.
    func present(_ pending: PendingReview) {
        let model = ReviewSheetModel(pending: pending, pictures: nextPictures)
        nextPictures = nil
        let tag = nextTag
        nextTag = nil
        let window = show(model)
        if let tag { tags[window] = tag }
    }

    /// A review that needs no answer (a recipe's details).
    func show(_ review: RecipeReview) { show(ReviewSheetModel(pending: PendingReview(review: review))) }

    @discardableResult
    private func show(_ model: ReviewSheetModel) -> NSWindow {
        let width = ReviewSheetView.width(model.review)
        // The whole content's height, then at most what the screen has: taller content scrolls, the buttons stay.
        let measure = NSHostingView(rootView: ReviewSheetView(model: model, scrolls: false))
        let room = (NSScreen.main?.visibleFrame.height ?? 900) - 80
        let height = min(measure.fittingSize.height, room)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        // The click that makes the window key never also presses a button (review F3): the content refuses the first
        // mouse click (`acceptsFirstMouse` false), so AppKit only makes the window key with it.
        window.contentView = NoFirstClickHostingView(rootView: AnyView(ReviewSheetView(model: model).frame(height: height).guardedLanguageRoot()))
        model.onAnswered = { [weak window] in window?.close() }
        open[window] = model
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    /// The wait for the confirm button runs only while the window is key; it starts over every time it becomes key again.
    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let model = open[window] else { return }
        Task { await model.becameKey() }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let model = open[window] else { return }
        Task { await model.resignedKey() }
    }

    /// Closing the window is no decision: the review is cancelled.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let model = open.removeValue(forKey: window) else { return }
        tags.removeValue(forKey: window)
        if !model.answered { Task { await model.close() } }
    }
}

/// A hosting view that does not take the click that activates its window as an action.
final class NoFirstClickHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
}

/// The menu-bar icon takes file drops (docs/history/DESIGN-stage-B.md 1.2): it highlights only for files the app takes, and a
/// drop goes where a double-click goes.
final class StatusDropView: NSView {
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the button under it

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        let found = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return found.filter { FileArrivals.kind(of: $0.lastPathComponent) != nil }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = !urls(sender).isEmpty
        (superview as? NSButton)?.highlight(ok)
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { (superview as? NSButton)?.highlight(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        (superview as? NSButton)?.highlight(false)
        let found = urls(sender)
        guard !found.isEmpty else { return false }
        onDrop?(found)
        return true
    }
}

/// The app's `NSAlert` for a short message (callers pass keyed text only).
@MainActor
func tellUser(_ title: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.runModal()
}
