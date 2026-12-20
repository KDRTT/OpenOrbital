import Foundation
import OpenOrbitalBridge

// `read_app_menus` (docs/history/DESIGN-mcp.md 3.6, stage E7): what is left of an app's menu bar before the user sees it and
// decides to send it. Pure: the menu bar as `MenuReader` read it in, the list the assistant may get out. Only items that
// have a keyboard shortcut are kept: their title, their path and the shortcut. What is left out is decided by the menu
// bar's structure and by the absence of a shortcut, never by English titles, so it works in every language:
// - the first menu (Apple's) and the last one (Help, or Window in an app without Help) are left out whole;
// - a menu with a search field (Help, wherever it is), the menu before it, and any menu that holds Minimize (⌘M, so the
//   Window menu) are left out whole;
// - in the app's own menu (the second) every submenu is left out (Services);
// - an item without a shortcut is left out (recent files, history, bookmarks, open windows and documents have none);
// - three or more neighbours numbered in a row (⌘1, ⌘2, ⌘3 …) are left out (tabs, windows or favourites, named by the user);
// - text between quotation marks of any script is replaced by "…" (a document's name in "Close “Report”").
// What can still slip through is listed in the design (3.6, "What can still slip through").

/// One menu item as read from the app (Accessibility), with its submenu's items.
public struct MenuNode: Sendable, Equatable {
    public var title: String
    /// `AXMenuItemCmdChar`: the key's character, when it has a shortcut.
    public var cmdChar: String?
    /// `AXMenuItemCmdVirtualKey`: the key's code, for keys without a character (arrows, Return…).
    public var cmdVirtualKey: Int?
    /// `AXMenuItemCmdModifiers`: shift 1, option 2, control 4, no command 8.
    public var cmdModifiers: Int
    /// The item is a search field (macOS's Help menu has one).
    public var isSearchField: Bool
    public var children: [MenuNode]

    public init(_ title: String, char: String? = nil, key: Int? = nil, modifiers: Int = 0, search: Bool = false, children: [MenuNode] = []) {
        self.title = title; cmdChar = char; cmdVirtualKey = key; cmdModifiers = modifiers; isSearchField = search; self.children = children
    }
}

/// What the user sees and may send.
public struct MenuList: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Hashable {
        /// The menus above the item, top first, then the item's own title.
        public var path: [String]
        public var title: String
        /// In a recipe's stored form ("cmd+shift+n"); nil when the key has no such form.
        public var shortcut: String?
        /// The shortcut as the menu shows it, when it has no stored form: one character after the modifiers.
        public var raw: String?
    }
    public struct Menu: Sendable, Equatable {
        public var title: String
        public var items: [Item]
    }
    public var menus: [Menu] = []
    /// Codes of what was left out by its structure (`appleMenu`, `helpMenu`, `windowMenu`, `appSubmenus`, `numberedList`,
    /// `withoutShortcut`, `tooMany`): no text of the app.
    public var skipped: [String] = []
    public var count: Int { menus.reduce(0) { $0 + $1.items.count } }
}

public enum MenuFilter {
    /// The most items sent.
    public static let maxItems = 500
    static let maxDepth = 4
    static let titleLimit = 80

    public static func filter(_ bar: [MenuNode]) -> MenuList {
        var list = MenuList(), skipped = Set<String>()
        let help = Set(bar.indices.filter { bar[$0].children.contains(where: \.isSearchField) })
        var whole: [Int: String] = [:]
        if !bar.isEmpty { whole[0] = "appleMenu"; whole[bar.count - 1] = "helpMenu" }
        for index in help { whole[index] = "helpMenu"; if index > 1 { whole[index - 1] = whole[index - 1] ?? "windowMenu" } }
        for (index, menu) in bar.enumerated() where index > 1 && menu.children.contains(where: isMinimize) { whole[index] = whole[index] ?? "windowMenu" }
        var total = 0
        for (index, menu) in bar.enumerated() {
            if let reason = whole[index] { skipped.insert(reason); continue }
            let title = shown(menu.title)
            var items: [MenuList.Item] = []
            collect(menu.children, path: [title], depth: 1, submenus: index != 1, into: &items, skipped: &skipped)
            guard !items.isEmpty else { continue }
            let room = maxItems - total
            if items.count > room { items = Array(items.prefix(room)); skipped.insert("tooMany") }
            total += items.count
            if !items.isEmpty { list.menus.append(.init(title: title, items: items)) }
        }
        list.skipped = ["appleMenu", "helpMenu", "windowMenu", "appSubmenus", "numberedList", "withoutShortcut", "tooMany"].filter(skipped.contains)
        return list
    }

    private static func collect(_ nodes: [MenuNode], path: [String], depth: Int, submenus: Bool, into items: inout [MenuList.Item], skipped: inout Set<String>) {
        let numbered = numberedRuns(nodes)
        for (index, node) in nodes.enumerated() {
            let title = shown(node.title)
            if !node.children.isEmpty {
                guard submenus else { skipped.insert("appSubmenus"); continue }
                if depth < maxDepth, !title.isEmpty { collect(node.children, path: path + [title], depth: depth + 1, submenus: true, into: &items, skipped: &skipped) }
                continue
            }
            guard !title.isEmpty, !node.isSearchField else { continue }
            guard let key = shortcut(node) else { skipped.insert("withoutShortcut"); continue }
            if numbered.contains(index) { skipped.insert("numberedList"); continue }
            items.append(.init(path: path, title: title, shortcut: key.stored, raw: key.raw))
        }
    }

    // MARK: Shortcuts

    /// AX modifier bits.
    static let shift = 1, option = 2, control = 4, noCommand = 8

    /// Key names of the recipe's stored form by US virtual key code, for keys that have no printable character.
    static let namedKeys: [Int: String] = [36: "return", 48: "tab", 49: "space", 51: "delete", 53: "escape", 76: "enter",
                                           123: "left", 124: "right", 125: "down", 126: "up"]

    /// The item's shortcut; nil when it has none.
    static func shortcut(_ node: MenuNode) -> (stored: String?, raw: String?)? {
        var key: String?
        if let char = node.cmdChar, char.unicodeScalars.count == 1, let scalar = char.unicodeScalars.first, scalar.value > 0x20, scalar.value != 0x7F {
            key = char.lowercased()
        } else if let code = node.cmdVirtualKey, let name = namedKeys[code] {
            key = name
        }
        guard let key else { return nil }
        let bits = node.cmdModifiers
        var parts: [String] = []
        if bits & control != 0 { parts.append("ctrl") }
        if bits & option != 0 { parts.append("opt") }
        if bits & shift != 0 { parts.append("shift") }
        if bits & noCommand == 0 { parts.append("cmd") }
        let text = (parts + [key]).joined(separator: "+")
        if KeyShortcut(text) != nil { return (text, nil) }
        // A key the stored form has no name for (a letter of another layout): shown as it is, one character, never text.
        guard key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first,
              scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar.properties.generalCategory.isPunctuationOrSymbol else { return nil }
        return (nil, text)
    }

    private static func isMinimize(_ node: MenuNode) -> Bool {
        node.children.isEmpty && node.cmdChar?.lowercased() == "m" && node.cmdModifiers & (shift | option | control | noCommand) == 0
    }

    /// Indexes of items in a run of at least three neighbours whose shortcuts are the same modifiers and 1, 2, 3 … in a row.
    static func numberedRuns(_ nodes: [MenuNode]) -> Set<Int> {
        var result = Set<Int>(), run: [Int] = []
        func digit(_ node: MenuNode) -> Int? { node.cmdChar.flatMap { $0.count == 1 ? Int($0) : nil } }
        func flush() { if run.count >= 3 { result.formUnion(run) }; run = [] }
        for (index, node) in nodes.enumerated() {
            guard let value = digit(node), node.children.isEmpty else { if !node.title.isEmpty || !run.isEmpty { flush() }; continue }
            if let last = run.last, let before = digit(nodes[last]), value == before + 1, nodes[last].cmdModifiers == node.cmdModifiers {
                run.append(index)
            } else {
                flush(); run = [index]
            }
        }
        flush()
        return result
    }

    // MARK: Titles

    /// A title as it may be shown and sent: what is quoted inside it replaced by "…", cleaned and cut.
    static func shown(_ title: String) -> String {
        var out = String.UnicodeScalarView(), inside = false
        for scalar in title.unicodeScalars {
            if isQuote(scalar) {
                if !inside { out.append(contentsOf: "…".unicodeScalars) }
                inside.toggle()
                continue
            }
            if !inside { out.append(scalar) }
        }
        return UntrustedText.clean(String(out), limit: titleLimit).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isQuote(_ scalar: Unicode.Scalar) -> Bool {
        // Single quotes are apostrophes too ("Don't", "Don’t"): only double marks of every script count. A name in single
        // quotes slips through (design 3.6).
        !["'", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}", "\u{02BC}"].contains(scalar)
            && (scalar.properties.isQuotationMark || ["「", "」", "『", "』", "«", "»", "‹", "›"].contains(scalar))
    }

    // MARK: As the assistant gets it

    /// The answer of `read_app_menus`: every text of the app wrapped as data.
    static func answer(_ list: MenuList, app: String, name: String) -> JSONValue {
        func wrap(_ text: String) -> JSONValue { UntrustedText.wrap(text, limit: titleLimit) }
        return ["state": "done", "app": .string(app), "name": wrap(name),
                "menus": .array(list.menus.map { menu in
                    ["title": wrap(menu.title), "items": .array(menu.items.map { item in
                        var object: JSONObject = ["title": wrap(item.title), "path": .array(item.path.map(wrap)),
                                                  "shortcut": item.shortcut.map { .string($0) } ?? .null]
                        if let raw = item.raw { object["rawShortcut"] = wrap(raw) }
                        return .object(object)
                    })]
                }),
                "skipped": .array(list.skipped.map { .string($0) }), "items": .int(list.count)]
    }
}

private extension Unicode.GeneralCategory {
    var isPunctuationOrSymbol: Bool {
        switch self {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation,
             .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: true
        default: false
        }
    }
}
