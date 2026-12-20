import AppKit
import ApplicationServices

// Reads one running app's menu bar through Accessibility, for `read_app_menus` (docs/history/DESIGN-mcp.md 3.6, stage E7). Only
// attributes are read: titles and the four shortcut attributes. It performs no action on any element, sets no attribute and
// opens no menu, so the app and the screen do not change. It runs off the main thread (CLAUDE.md: never block the main thread
// on another app) with a 2-second time-out for every message to the app and a limit for the whole read. What is kept of it
// is `MenuFilter`'s work.

public enum MenuReading: Sendable, Equatable {
    case read([MenuNode])
    /// Open Orbital is not allowed Accessibility.
    case notTrusted
    case notRunning
    /// The app did not answer in time, or has no menu bar.
    case failed
}

public enum MenuReader {
    /// Seconds for one message to the app (one menu or item).
    static let messageTimeout: Float = 2
    /// Seconds for the whole menu bar: what is not read by then is left out.
    static let wholeRead: TimeInterval = 10
    /// Items read at most, at every depth together.
    static let maxNodes = 3000

    /// The app's menu bar, read on a queue of its own.
    public static func read(bundleID: String) async -> MenuReading {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: readNow(bundleID: bundleID)) }
        }
    }

    static func readNow(bundleID: String) -> MenuReading {
        guard AXIsProcessTrusted() else { return .notTrusted }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return .notRunning }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let deadline = Date().addingTimeInterval(wholeRead)
        guard let bar = value(element, kAXMenuBarAttribute, deadline), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return .failed }
        var budget = maxNodes
        let menus = children(bar as! AXUIElement, deadline).compactMap { item -> MenuNode? in
            guard Date() < deadline else { return nil }
            return node(item, depth: 0, deadline: deadline, budget: &budget)
        }
        return menus.isEmpty ? .failed : .read(menus)
    }

    /// A menu bar item or menu item with what its submenu holds. A menu bar item's menu is its only child.
    private static func node(_ element: AXUIElement, depth: Int, deadline: Date, budget: inout Int) -> MenuNode? {
        guard budget > 0, Date() < deadline else { return nil }
        budget -= 1
        let role = value(element, kAXRoleAttribute, deadline) as? String
        var node = MenuNode(value(element, kAXTitleAttribute, deadline) as? String ?? "",
                            char: value(element, kAXMenuItemCmdCharAttribute, deadline) as? String,
                            key: (value(element, kAXMenuItemCmdVirtualKeyAttribute, deadline) as? NSNumber)?.intValue,
                            modifiers: (value(element, kAXMenuItemCmdModifiersAttribute, deadline) as? NSNumber)?.intValue ?? 0,
                            search: role == (kAXTextFieldRole as String) || role == "AXSearchField")
        guard depth < MenuFilter.maxDepth, let menu = children(element, deadline).first(where: { (value($0, kAXRoleAttribute, deadline) as? String) == (kAXMenuRole as String) }) else {
            return node
        }
        node.children = children(menu, deadline).compactMap { self.node($0, depth: depth + 1, deadline: deadline, budget: &budget) }
        return node
    }

    private static func children(_ element: AXUIElement, _ deadline: Date) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute, deadline) as? [AXUIElement]) ?? []
    }

    /// One message to the app. The time-out is set on every element: one set on the app does not hold for its menus and items,
    /// which would wait macOS's own 6 seconds each. After the deadline nothing is asked any more.
    private static func value(_ element: AXUIElement, _ attribute: String, _ deadline: Date) -> AnyObject? {
        guard Date() < deadline else { return nil }
        AXUIElementSetMessagingTimeout(element, messageTimeout)
        var result: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}
