import AppKit
import OpenOrbitalCore

/// The two pictures of a proposed screen, drawn by the device's own renderer (the app supplies them; the settings
/// module has no renderer of its own).
public struct ReviewPictures {
    public var now: NSImage?
    public var proposed: NSImage?
    public init(now: NSImage?, proposed: NSImage?) { self.now = now; self.proposed = proposed }
}

/// What lies between a waiting `PendingReview` and the sheet's view: whether the confirm button works yet, the keys,
/// the reply. It decides nothing itself: the wait, the buttons and the default button are `PendingReview`'s and the
/// review's (`RecipeInbox`); this only asks and passes presses on.
@MainActor
public final class ReviewSheetModel: ObservableObject, Identifiable {
    public let review: RecipeReview
    public let pictures: ReviewPictures?
    private let pending: PendingReview
    /// Waits a number of seconds (tests: moves a test clock instead).
    private let sleep: @Sendable (Double) async -> Void

    /// True once `PendingReview` says the confirm button works (after the review's delay).
    @Published public private(set) var confirmEnabled = false
    /// The optional reply to an assistant, at most `ReviewReply.limit` characters while typed.
    @Published public var reply = "" {
        didSet { if reply.unicodeScalars.count > ReviewReply.limit { reply = String(String.UnicodeScalarView(reply.unicodeScalars.prefix(ReviewReply.limit))) } }
    }
    /// The reply field has the keyboard focus (the view keeps this in step with its focus state).
    @Published public var replyFocused = false
    /// True once a button was pressed with effect (or the sheet closed): the host closes the window.
    @Published public private(set) var answered = false
    /// Called once, when the review is answered.
    public var onAnswered: (() -> Void)?

    public init(pending: PendingReview, pictures: ReviewPictures? = nil,
                sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.pending = pending
        self.review = pending.review
        self.pictures = pictures
        self.sleep = sleep
    }

    /// The button Return presses (nil: Return does nothing).
    public var defaultRole: ReviewButtons.Role? { review.buttons.defaultButton }
    public var hasReplyField: Bool { review.regions.contains { if case .reply = $0 { true } else { false } } }

    /// Counts the times the window became key: a wait that was started before the last one stops asking.
    private var keyGeneration = 0
    private var everKey = false

    /// The sheet's window became key (review F3: the wait runs only while the user can see and use the sheet). The first
    /// time starts the wait, every later time (after `resignedKey`) starts it over. Enables the confirm button when
    /// `PendingReview` allows it.
    public func becameKey() async {
        keyGeneration += 1
        let generation = keyGeneration
        if everKey { await pending.rearm() } else { everKey = true; await pending.appeared() }
        await refresh()
        guard !confirmEnabled, review.buttons.buttons.contains(where: { $0.role == .confirm }) else { return }
        // A little past the delay, then ask again (and again, should the clock not be there yet).
        for _ in 0..<5 where !confirmEnabled && !answered && generation == keyGeneration {
            await sleep(Double(review.buttons.confirmDelay) + 0.05)
            guard generation == keyGeneration else { return }
            await refresh()
        }
    }

    /// The sheet's window lost the keyboard: the confirm button stops working until it is key again (and has waited).
    public func resignedKey() async {
        keyGeneration += 1
        confirmEnabled = false
        await pending.suspend()
    }

    /// Asks `PendingReview` whether the confirm button works now.
    public func refresh() async { confirmEnabled = await pending.confirmWorks() }

    /// Whether a button can be pressed: the confirm button only once it works; the others always until answered.
    public func isEnabled(_ role: ReviewButtons.Role) -> Bool { !answered && (role != .confirm || confirmEnabled) }

    /// A button was clicked. False when the press did nothing.
    @discardableResult
    public func press(_ role: ReviewButtons.Role) async -> Bool {
        let done = await pending.press(role, reply: role == .decline ? reply : nil)
        if done { finish() }
        return done
    }

    /// Escape. In the reply field the first Escape only leaves the field; the next presses the review's Escape button.
    @discardableResult
    public func escape() async -> Bool {
        if review.keyboard.replyFieldTakesFirstEscape && replyFocused {
            replyFocused = false
            return false
        }
        return await press(review.keyboard.escape)
    }

    /// Return: the default button, when the review has one; nothing otherwise.
    @discardableResult
    public func returnKey() async -> Bool {
        guard let role = review.keyboard.returnKey else { return false }
        return await press(role)
    }

    /// The window closed without a decision.
    public func close() async {
        await pending.close()
        finish()
    }

    private func finish() {
        guard !answered else { return }
        answered = true
        onAnswered?()
    }
}
