import Foundation
import TDxDirect

/// Where the LED byte goes. The real one is `TDxLEDControl`; tests use a fake.
@MainActor
public protocol LEDOutput: AnyObject {
    func write(mask: UInt8) -> Bool
    func close()
}

@MainActor
final class LiveLEDOutput: LEDOutput {
    let control: TDxLEDControl
    init(_ control: TDxLEDControl) { self.control = control }
    func write(mask: UInt8) -> Bool { control.setMask(mask) }
    func close() { control.close() }
}

/// Drives the blue ring and the lock LED: steady on, lock bit, a pulse while Claude needs you, three blinks when it finished.
/// Also listens for the lock key. Works in both modes (3DxWare and own screen).
@MainActor
public final class LEDController {
    public private(set) var state = LEDState()
    private var tracker = AttentionTracker()
    private var output: LEDOutput?
    private var lastMask: UInt8?
    private var lastWrite: TimeInterval = 0
    private var lastConnectAttempt: TimeInterval = -100
    private var timer: Timer?
    /// The output of a device that is held exclusively (own mode): a second handle would be refused, so this one is used.
    private var borrowed: LEDOutput?
    /// Claude Code's hook events (part of the Claude provider); nil while the Claude recipe is off: then nothing is read.
    private var file: AttentionFile?
    private let now: () -> TimeInterval
    private let connect: () -> LEDOutput?
    /// Between `start` and `stop` (tests set it by hand): only then does it touch the device. A stopped controller never
    /// opens the device, also not when own mode gives its handle back.
    var enabled = false

    /// The lock key (key code 27) was pressed.
    public var onLockKey: (() -> Void)?
    /// Optional diagnostics (the app writes them to stderr when CSM_DEBUG=1).
    public var debug: ((String) -> Void)?

    public init(file: AttentionFile = AttentionFile(), now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                connect: @escaping () -> LEDOutput?) {
        self.file = file; self.now = now; self.connect = connect
    }

    /// The real device. Opens HID next to 3DxWare and forwards the lock key.
    public static func live() -> LEDController {
        var controller: LEDController?
        let made = LEDController(connect: {
            guard let control = TDxLEDControl.open() else { return nil }
            control.onKey = { code, down in
                MainActor.assumeIsolated { if code == 27 && down { controller?.onLockKey?() } }
            }
            return LiveLEDOutput(control)
        })
        controller = made
        return made
    }

    /// Use the device handle own mode holds (nil: give it back and open the device the usual way again).
    public func borrow(_ output: LEDOutput?) {
        guard enabled || output == nil else { return }
        if let current = self.output, borrowed == nil { current.close() }
        borrowed = output
        self.output = output
        lastMask = nil
        lastConnectAttempt = -100
        tick()
    }

    public func start() {
        enabled = true
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Leaves the ring on and the lock LED off (what 3DxWare shows when nothing special is going on).
    public func stop() {
        timer?.invalidate(); timer = nil
        _ = output?.write(mask: 1)
        if borrowed == nil { output?.close() }
        output = nil; borrowed = nil; lastMask = nil
        enabled = false
    }

    public func setLocked(_ locked: Bool) { state.lockOn = locked; tick() }
    public func setAttentionEnabled(_ enabled: Bool) { state.attentionEnabled = enabled; tick() }

    /// Reads Claude Code's hook events (the Claude recipe is on), or stops reading them and forgets any call.
    public func setAttentionSource(_ on: Bool) {
        guard on != (file != nil) else { return }
        file = on ? AttentionFile() : nil
        if !on { tracker = AttentionTracker(); state.attention = tracker.attention }
        tick()
    }

    /// Feed an event directly (tests, or a future in-app trigger).
    public func apply(_ event: AttentionEvent) {
        tracker.apply(event, at: now())
        state.attention = tracker.attention
        tick()
    }

    func tick() {
        guard enabled else { return }
        let time = now()
        for event in file?.poll() ?? [] { tracker.apply(event, at: time); debug?("LED: event \(event.rawValue) → \(tracker.attention)") }
        tracker.tick(at: time)
        state.attention = tracker.attention

        if output == nil, borrowed == nil, time - lastConnectAttempt >= 3 {          // device (re)appeared?
            lastConnectAttempt = time
            output = connect()
            lastMask = nil
            debug?(output == nil ? "LED: device not found (will retry)" : "LED: device connected")
        }
        guard let output else { return }
        let mask = state.mask(at: time)
        // write when it changes; repeat now and then because 3DxWare may set the LEDs itself
        if mask != lastMask || time - lastWrite > 2 {
            if output.write(mask: mask) { lastMask = mask; lastWrite = time; debug?("LED: wrote mask \(mask)") }
            else if borrowed != nil { lastWrite = time; debug?("LED: write refused by the device") }
            else { output.close(); self.output = nil; lastMask = nil; debug?("LED: write failed, reconnecting") }   // unplugged: try again in a few seconds
        }
    }
}
