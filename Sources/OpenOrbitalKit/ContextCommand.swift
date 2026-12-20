import Foundation
import OpenOrbitalCore

/// The developer command `OpenOrbital --set-context <bundle id> <id>[,<id>…]` (or `-` to clear): it asks the running app
/// to set an app's current context, so a screen per mode can be tried by hand before apps send their mode themselves
/// (stage F). It posts one distributed notification and quits: it starts no app and changes nothing stored. The running
/// app listens only when it was started as a developer run (`CSM_DEBUG=1`), and checks the values again
/// (`StandaloneController.setContext`): any process can post a notification.
public enum ContextCommand {
    public static let notification = Notification.Name("com.kdrtt.openorbital.setContext")
    static let appKey = "app", idsKey = "ids"
    /// The environment switch of a developer run; the app listens for the command only with it.
    public static let developerSwitch = "CSM_DEBUG"

    public static let usage = "usage: OpenOrbital --set-context <bundle id> <context>[,<context>…]   (or - to clear)"

    /// The command's arguments (after `--set-context`): the app and its context ids, or what is wrong.
    public static func parse(_ arguments: [String]) -> Result<(app: String, ids: [String]), Failure> {
        guard arguments.count == 2 else { return .failure(Failure(usage)) }
        let app = arguments[0], spec = arguments[1]
        guard LayoutValidator.isAllowedBundleID(app) else { return .failure(Failure("not a bundle id: \(RecipeText.quote(app))")) }
        let ids = spec == "-" ? [] : spec.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let clean = LayoutContext.clean(ids) else {
            return .failure(Failure("a context is a-z first, then a-z, 0-9, \".\" or \"-\" (at most 40), and at most "
                                    + "\(LayoutContext.maxIDs) of them: \(RecipeText.quote(spec))"))
        }
        return .success((app, clean))
    }

    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
        init(_ text: String) { description = text }
    }

    /// What the notification carries.
    public static func userInfo(app: String, ids: [String]) -> [String: Any] { [appKey: app, idsKey: ids] }

    /// The app and the ids a received notification carries; nil when they aren't a valid request.
    public static func read(_ userInfo: [AnyHashable: Any]?) -> (app: String, ids: [String])? {
        guard let app = userInfo?[appKey] as? String, LayoutValidator.isAllowedBundleID(app),
              let ids = userInfo?[idsKey] as? [String], let clean = LayoutContext.clean(ids) else { return nil }
        return (app, clean)
    }

    /// True when the app should listen for the command (a developer run).
    public static func listens(environment: [String: String]) -> Bool { environment[developerSwitch] == "1" }

    /// Posts the request to the running app.
    public static func post(app: String, ids: [String]) {
        DistributedNotificationCenter.default().postNotificationName(notification, object: nil, userInfo: userInfo(app: app, ids: ids),
                                                                     deliverImmediately: true)
    }
}
