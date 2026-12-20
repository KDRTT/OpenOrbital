import Foundation

/// One way of driving the device. The app runs exactly one route at a time.
@MainActor
public protocol Route: AnyObject {
    /// Starts the route. Throws a readable message when it cannot (driver missing, device busy, ...).
    func start() async throws
    /// Stops the route and lets go of the device. Safe to call when it is not running.
    func stop()
    /// The route calls this when it stops working by itself (for example the device was unplugged).
    var onFailure: ((String) -> Void)? { get set }
    /// The user asked on the device to give it back to 3DxWare (key 12 in own mode).
    var onHandBackRequest: (() -> Void)? { get set }
    /// False when the route can't run at all now (own mode: the Enterprise's device recipe is off). Checked before the
    /// mode controller quits 3DxWare's helper, so nothing is taken from 3DxWare for a start that can't happen.
    var isAvailable: Bool { get }
    /// False when the route's device is not connected (own mode: no SpaceMouse Enterprise). Checked before 3DxWare's helper
    /// is quit, so a start that can't take the device takes nothing from 3DxWare either.
    var isDevicePresent: Bool { get }
}

public extension Route {
    var isAvailable: Bool { true }
    var isDevicePresent: Bool { true }
}

public struct RouteError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
