import Foundation

// Contexts: a screen and side keys per mode of an app (docs/history/PLAN-open-platform.md, "Contexts"; docs/DESIGN-motion-stream.md,
// "Addition: the app's mode chooses the screen"). An app tells which modes it is in, most specific first
// (`["sketch", "sheetmetal", "design"]`); the device shows the layout of the first one that has a layout. Pure: no device.

public enum LayoutContext {
    /// A context id: `^[a-z][a-z0-9.-]{0,39}$`. Never holds "@", so a context layout's id can't be another layout's.
    public static let pattern = "[a-z][a-z0-9.-]{0,39}"
    /// At most this many ids in one current context.
    public static let maxIDs = 8
    /// Joins an app's layout id and a context in a context layout's id (and its stored name).
    public static let separator: Character = "@"

    public static func isValid(_ id: some StringProtocol) -> Bool {
        guard id.utf8.count <= 40, let first = id.unicodeScalars.first, (1...40).contains(id.unicodeScalars.count), ("a"..."z").contains(first) else { return false }
        return id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-" }
    }

    /// The current context as the controller keeps it: each id valid, at most `maxIDs`, a repeated id kept once (at its
    /// first place). Nil when an id is not valid or there are too many: the whole list is refused.
    /// More than `maxIDs` in the input is refused before anything else (another program's text: no work in its size).
    public static func clean(_ ids: [String]) -> [String]? {
        guard ids.count <= maxIDs else { return nil }
        var out: [String] = []
        for id in ids {
            guard isValid(id) else { return nil }
            if !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// The longest bundle id `setContext` takes (the layout bundle pattern's limit).
    public static let maxBundleIDLength = 155

    /// True for an app id a context may be set for: at most `maxBundleIDLength` characters, letters, digits, "." and "-"
    /// (`LayoutValidator`'s bundle pattern), checked by length first.
    public static func isValidApp(_ bundleID: String) -> Bool {
        guard (1...maxBundleIDLength).contains(bundleID.utf8.count) else { return false }
        return bundleID.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-"
        }
    }

    /// The id of a context layout: `<the app's layout id>@<context>` (the app's layout id is its bundle id, or its recipe's
    /// screen layer). Stored under `layout.<device>.<this id>`.
    public static func layoutID(appLayoutID: String, context: String) -> String { appLayoutID + String(separator) + context }

    /// True for the id of a context layout (no other layout id holds "@").
    public static func isContextLayoutID(_ id: some StringProtocol) -> Bool { id.contains(separator) }

    /// True for a stored layout that can be a context layout: an app's (not a layer), with a valid context, under an id
    /// that ends in "@<context>".
    public static func isContextLayout(_ layout: Layout) -> Bool {
        guard let context = layout.context, layout.app != nil, !layout.isLayer, isValid(context) else { return false }
        return layout.id.hasSuffix(String(separator) + context) && layout.id.count > context.count + 1
    }

    /// The app's context layouts in the order of `contexts` (most specific first): for each id, the first layout of the
    /// app with that context.
    public static func layouts(_ layouts: [Layout], device: String, app: String, contexts: [String]) -> [Layout] {
        contexts.compactMap { context in layouts.first { $0.device == device && $0.app == app && $0.context == context && !$0.isLayer } }
    }

    /// The screen of the app's current context: the first of `contexts` whose layout has blocks. Nil: the app's own screen.
    public static func screen(_ layouts: [Layout], device: String, app: String, contexts: [String]) -> Layout? {
        Self.layouts(layouts, device: device, app: app, contexts: contexts).first { !$0.blocks.isEmpty }
    }

    /// The side keys the app's current context sets: per key, the first context layout (in `contexts` order) that sets it.
    public static func keys(_ layouts: [Layout], device: String, app: String, contexts: [String]) -> [String: Action] {
        var keys: [String: Action] = [:]
        for layout in Self.layouts(layouts, device: device, app: app, contexts: contexts) {
            keys.merge(layout.keys) { first, _ in first }
        }
        return keys
    }
}
