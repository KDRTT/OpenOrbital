import Foundation

// A recipe of kind `device` (docs/history/DESIGN-device-recipe.md, "Kind `device`, format version 1"): what the app knows about
// one input device, read from a plain JSON file. It describes the device and how its reports are read; it can never send
// anything to a device. Every field name is in users' files: never rename one.

/// A recipe of kind `device`.
public struct DeviceRecipe: Hashable, Sendable {
    /// The device's exact USB ids (no list, range or wildcard), and optionally the HID interface's usage page and usage.
    public struct Match: Hashable, Sendable {
        public var vendorID: Int
        public var productID: Int
        public var usagePage: Int?
        public var usage: Int?

        public init(vendorID: Int, productID: Int, usagePage: Int? = nil, usage: Int? = nil) {
            self.vendorID = vendorID; self.productID = productID; self.usagePage = usagePage; self.usage = usage
        }

        /// "0x256F:0xC633" (with the page when there is one), as the settings and the messages show it.
        public var text: String {
            String(format: "0x%04X:0x%04X", vendorID, productID) + (usagePage.map { String(format: " page 0x%04X", $0) } ?? "")
        }
    }

    /// The device's screen: its size, one cell's size and gaps, and where the groups of cells are.
    public struct Screen: Hashable, Sendable {
        public struct Cell: Hashable, Sendable {
            public var width: Int, height: Int, gapX: Int, gapY: Int
        }
        public struct Group: Hashable, Sendable {
            public var x: Int, y: Int
            /// Cell numbers, row by row.
            public var rows: [[Int]]
        }

        public var width: Int
        public var height: Int
        public var cell: Cell
        public var groups: [Group]

        /// How many cells there are (they are numbered 1…n).
        public var cellCount: Int { groups.reduce(0) { $0 + $1.rows.reduce(0) { $0 + $1.count } } }

        /// Where a cell is, in pixels with the origin at the top left; nil for a number that is no cell.
        public func rect(ofCell number: Int) -> (x: Int, y: Int, width: Int, height: Int)? {
            for group in groups {
                for (row, cells) in group.rows.enumerated() {
                    guard let column = cells.firstIndex(of: number) else { continue }
                    return (group.x + column * (cell.width + cell.gapX), group.y + row * (cell.height + cell.gapY), cell.width, cell.height)
                }
            }
            return nil
        }
    }

    /// What the device has. It has keys when `keys` is not empty.
    public struct Has: Hashable, Sendable {
        public var screen: Screen?
        /// The cap's axes, in the recipe's order; nil when it has no cap.
        public var cap: [CapAxis]?
        public var wheel = false
        public var pointer = false
        public var lights: [String] = []
        public var battery = false

        public init(screen: Screen? = nil, cap: [CapAxis]? = nil, wheel: Bool = false, pointer: Bool = false,
                    lights: [String] = [], battery: Bool = false) {
            self.screen = screen; self.cap = cap; self.wheel = wheel; self.pointer = pointer; self.lights = lights; self.battery = battery
        }
    }

    /// What a key is for.
    public enum Job: String, Hashable, Sendable {
        /// A key the user can give a command (the default).
        case key
        /// A key under a screen cell: it runs what the screen shows above it.
        case screenKey
        /// Shows a screen over every app (V1, V2, V3).
        case showScreen
        /// The Lock key.
        case lock
    }

    public struct Key: Hashable, Sendable {
        /// Stable id, stored in users' settings (`device.<settingsKey>.key.<id>`, `special.<device>.pair.<a>.<b>`).
        public var id: String
        /// As printed on the key.
        public var label: String
        public var job: Job
        /// With job `screenKey`: the screen cell it is under.
        public var cell: Int?
        /// With job `showScreen`: "V1", "V2" or "V3".
        public var shows: String?
        /// The user can give it another job (only a job `key` can be assignable).
        public var assignable: Bool
        /// What it does out of the box, in the layouts' stored form (`.builtIn` when the recipe says nothing).
        public var defaultAction: Action
        /// What it does when nothing is assigned, in one sentence (job `key` only).
        public var does: String?
        /// The key may be the first key of a pair.
        public var canHold: Bool
        /// The key does nothing alone (a pair that starts with it slows no key).
        public var modifier: Bool
    }

    /// A default special action: hold `first`, press `second`.
    public struct Pair: Hashable, Sendable {
        public var first: String
        public var second: String
        public var run: Action
    }

    /// How to read the device (validated and stored in stage A; stage D's reader uses it).
    public struct Input: Hashable, Sendable {
        public enum ByteOrder: String, Hashable, Sendable { case little, big }

        public struct Axis: Hashable, Sendable {
            public var axis: CapAxis
            public var byte: Int
            public var size: Int
            public var signed: Bool
            public var order: ByteOrder
            /// The raw value at full push; the reader scales it to ±350.
            public var full: Int
            public var invert: Bool
        }

        public struct Bit: Hashable, Sendable {
            public var key: String
            public var byte: Int
            public var bit: Int
        }

        public struct Code: Hashable, Sendable {
            public struct Entry: Hashable, Sendable {
                public var key: String
                public var code: Int
            }
            public var byte: Int
            public var release: Int
            public var codes: [Entry]
        }

        public struct Battery: Hashable, Sendable {
            public var byte: Int
            /// The value at 100 percent.
            public var max: Int
        }

        public struct Report: Hashable, Sendable {
            /// 0 when the device sends no report id.
            public var id: Int
            public var minLength: Int?
            public var axes: [Axis]
            public var bits: [Bit]
            public var code: Code?
            public var battery: Battery?
        }

        public var reports: [Report]
    }

    /// One shape of a drawing, in the drawing's own units.
    public enum Shape: Hashable, Sendable {
        case rect(x: Int, y: Int, width: Int, height: Int, radius: Int)
        case ellipse(x: Int, y: Int, width: Int, height: Int)
        /// Absolute M, L, C and Z with whole numbers (`DrawingPath` reads it).
        case path(String)
    }

    /// A drawing of the device whose keys can be clicked.
    public struct Drawing: Hashable, Sendable {
        public enum Style: String, Hashable, Sendable { case line, fine, accent }

        public struct Detail: Hashable, Sendable {
            public var shape: Shape
            public var style: Style
        }

        public struct Key: Hashable, Sendable {
            public var key: String
            public var shape: Shape
            /// The name the settings show for it (nil: the key's label).
            public var name: String?
            public var text: String?
            public var textSize: Int
            public var textRotation: Int
            /// False: the shape only takes the clicks (its outline is part of the drawing already).
            public var drawn: Bool
        }

        public var id: String
        public var width: Int
        public var height: Int
        public var outline: Shape
        public var details: [Detail]
        public var keys: [Key]
    }

    public var header: RecipeHeader
    /// The settings group devices by it.
    public var brand: String
    /// Settings, layouts, focus and special actions are stored under it. Never changes once released.
    public var settingsKey: String
    public var match: Match
    /// A core driver by name (`DeviceDrivers`); an unknown one loads, and what needs it counts as absent.
    public var driver: String?
    public var has: Has
    /// In the order the settings list them.
    public var keys: [Key]
    public var pairs: [Pair]
    public var input: Input?
    public var drawings: [Drawing]
    /// Language → text key → text (stage C reads them).
    public var translations: [String: [String: String]]

    public var id: String { header.id }
    public var name: String { header.name }

    public func key(_ id: String) -> Key? { keys.first { $0.id == id } }

    /// The driver of the core's table that this recipe names; nil for none or an unknown name.
    public var knownDriver: DeviceDrivers.Driver? { driver.flatMap(DeviceDrivers.driver(named:)) }

    /// The settings tabs the device gets, from what it has (design, "Settings tabs from `has`"; shown in stage D). A part
    /// that needs a driver counts only when the driver is known.
    public var tabs: [String] {
        let driver = knownDriver
        let screen = has.screen != nil && driver?.screen != nil
        let wheel = has.wheel && driver?.wheel == true
        var tabs = ["Device"]
        if screen { tabs += ["Apps", "Screen"] }
        if screen && !keys.isEmpty { tabs.append("Keys") }
        if keys.contains(where: \.canHold) { tabs.append("Special") }
        if wheel { tabs.append("Scrolling") }
        if has.cap != nil { tabs.append("Cap") }
        if !keys.isEmpty && !screen { tabs.append("Buttons") }
        if driver?.hasSetupChecks == true { tabs.append("Tools") }
        return tabs
    }
}

/// Reads the path text of a drawing: absolute `M`, `L`, `C` and `Z` with whole numbers, separated by spaces and commas.
/// Pure (no drawing code), so the validator and the settings read it the same way. Split by `PathScanner`, which
/// `IconPath` uses too.
public enum DrawingPath {
    public enum Command: Hashable, Sendable {
        case move(Int, Int)
        case line(Int, Int)
        case curve(Int, Int, Int, Int, Int, Int)
        case close
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case doesNotStartWithMove
        case badToken(String)
        case numberCount(command: String)
        case outOfRange(Int)

        public var description: String {
            switch self {
            case .doesNotStartWithMove: tr("error.recipe.path.noMove", "it does not start with M")
            case .badToken(let token): tr("error.recipe.path.badToken", "{token} is not M, L, C, Z or a whole number", ["token": RecipeText.quote(token)])
            case .numberCount(let command): tr("error.recipe.path.numberCount", "{command} has the wrong count of numbers", ["command": "\(command)"])
            case .outOfRange(let value): tr("error.recipe.path.outOfRange", "{value} is outside −4096…8192", ["value": "\(value)"])
            }
        }
    }

    public static let numberRange = -4096...8192

    /// The commands, or the first problem.
    public static func parse(_ text: String) throws -> [Command] {
        var scanner = PathScanner(text)              // the scanner `IconPath` uses too
        var tokens: [String] = []
        while true {
            scanner.skip(while: PathScanner.isSeparator)
            if scanner.atEnd { break }
            tokens.append(scanner.token())
        }
        guard tokens.first == "M" else { throw Problem.doesNotStartWithMove }
        var commands: [Command] = []
        var i = 0
        func numbers(_ count: Int, for command: String) throws -> [Int] {
            var out: [Int] = []
            while i < tokens.count, !["M", "L", "C", "Z"].contains(tokens[i]) {
                let token = tokens[i]
                guard let value = PathScanner.wholeNumber(token, maxDigits: 5) else {
                    throw Problem.badToken(token)
                }
                guard numberRange.contains(value) else { throw Problem.outOfRange(value) }
                out.append(value)
                i += 1
            }
            guard out.count == count else { throw Problem.numberCount(command: command) }
            return out
        }
        while i < tokens.count {
            let command = tokens[i]
            i += 1
            switch command {
            case "M": let n = try numbers(2, for: command); commands.append(.move(n[0], n[1]))
            case "L": let n = try numbers(2, for: command); commands.append(.line(n[0], n[1]))
            case "C": let n = try numbers(6, for: command); commands.append(.curve(n[0], n[1], n[2], n[3], n[4], n[5]))
            case "Z": _ = try numbers(0, for: command); commands.append(.close)
            default: throw Problem.badToken(command)
            }
        }
        return commands
    }

    /// How many numbers the commands hold.
    public static func numberCount(_ commands: [Command]) -> Int {
        commands.reduce(0) { total, command in
            switch command {
            case .move, .line: total + 2
            case .curve: total + 6
            case .close: total
            }
        }
    }
}
