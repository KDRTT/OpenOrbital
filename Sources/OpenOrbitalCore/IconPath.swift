import Foundation

// Path text, read without drawing anything. One scanner for both kinds of path a recipe may hold: a device drawing's
// (`DrawingPath`: absolute M L C Z, whole numbers) and an icon's (`IconPath`: the icon set's path grammar,
// docs/history/PLAN-open-platform.md, "Kind `icons`, format version 1"). The drawing code (`SVGPath`) never sees a path that
// these refused.

/// Reads path text byte by byte. Every method moves forward or not at all, so a reading is linear in the length.
struct PathScanner {
    let bytes: [UInt8]
    private(set) var position = 0
    /// How many times a byte was looked at (tests: the reading stays linear).
    private(set) var reads = 0

    init(_ text: String) { bytes = Array(text.utf8) }

    var atEnd: Bool { position >= bytes.count }

    /// The byte `offset` places ahead, without moving.
    mutating func peek(_ offset: Int = 0) -> UInt8? {
        reads += 1
        let index = position + offset
        return index < bytes.count ? bytes[index] : nil
    }

    mutating func advance() { position += 1 }

    mutating func skip(while condition: (UInt8) -> Bool) {
        while let byte = peek(), condition(byte) { advance() }
    }

    static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
    static func isSeparator(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x2C }

    /// The text from here to the next space or comma (or the end), and moves past it.
    mutating func token() -> String {
        let start = position
        skip { !Self.isSeparator($0) }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// The text from here to the next space or comma, without moving (to quote what could not be read).
    mutating func upcomingToken() -> String {
        let start = position
        let text = token()
        position = start
        return text
    }

    /// A number here, read as long as it matches: `-?[0-9]+`, or with `decimals` `-?([0-9]+(\.[0-9]+)?|\.[0-9]+)`. Its
    /// text, or nil with nothing moved.
    mutating func number(decimals: Bool) -> String? {
        let start = position
        if peek() == 0x2D { advance() }                                   // -
        let whole = position
        skip(while: Self.isDigit)
        let hasWhole = position > whole
        if decimals, peek() == 0x2E, let next = peek(1), Self.isDigit(next) {   // . and a digit
            advance()
            skip(while: Self.isDigit)
        } else if !hasWhole {
            position = start
            return nil
        }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// `text` is one whole number `-?[0-9]{1,maxDigits}`.
    static func wholeNumber(_ text: String, maxDigits: Int) -> Int? {
        var scanner = PathScanner(text)
        guard let number = scanner.number(decimals: false), scanner.atEnd,
              number.utf8.count - (number.hasPrefix("-") ? 1 : 0) <= maxDigits else { return nil }
        return Int(number)
    }
}

/// The path grammar of an icon set (docs/history/PLAN-open-platform.md, "Path grammar"). A pure check: it says whether a path
/// follows the grammar and how many values it holds; `SVGPath` draws it afterwards.
///
/// - Characters: the command letters `M m L l H h V v C c S s Q q T t A a Z z`, the digits, `.`, `-`, space and comma.
/// - It starts with `M` or `m` (spaces before it are allowed).
/// - A number is `-?([0-9]+(\.[0-9]+)?|\.[0-9]+)`, read as long as it matches (`4.039-9.69` and `.5.5` are two numbers
///   each), at most 24 characters, absolute value at most 96 (four grids), except an arc's rotation (its 3rd value), an
///   angle in degrees: at most 360.
/// - An arc flag (the 4th and 5th value of `A` and `a`) is one character, `0` or `1`, and may touch the next value.
/// - Spaces may stand between any two parts. A comma stands only between two values, at most one there.
/// - After a letter come one or more whole groups of its values; after `Z` or `z` a letter or the end.
/// - At most 300 values (flags count) and 11 sub-paths (`M` or `m`).
/// - The pen stays inside −96…96 on both axes: every end point and control point (also the one `S` and `T` mirror),
///   relative commands added up.
public enum IconPath {
    public static let maxCharacters = 4_000
    public static let maxValues = 300
    /// Sub-paths (`M` or `m`) in one path: a third above Lucide's largest (8).
    public static let maxSubpaths = 11
    public static let maxNumberCharacters = 24
    /// Every value but an arc's rotation: four grids, room for overshoot and control points (Lucide's largest is 51).
    public static let maxMagnitude: Double = 96
    /// An arc's rotation, in degrees (Lucide's largest is 135).
    public static let maxAngle: Double = 360

    public enum Problem: Error, Equatable, CustomStringConvertible {
        /// A character the grammar does not allow (quoted, cleaned).
        case badCharacter(String)
        case doesNotStartWithMove
        /// Text where a number belongs that is not one.
        case badNumber(String)
        case longNumber(String)
        case outOfRange(String, limit: Int)
        /// Text where an arc flag belongs that is not `0` or `1`.
        case badFlag(String)
        case misplacedComma
        /// A command letter that is not followed by whole groups of its values.
        case valueCount(command: String, count: Int)
        /// A value right after `Z` or `z`.
        case valueAfterClose(String)
        case tooManyValues
        case tooManySubpaths
        /// A point of the path (after the command quoted) lies outside −96…96.
        case pointOutside(command: String)

        public var description: String {
            switch self {
            case .badCharacter(let character):
                tr("error.icon.path.badCharacter",
                   "{character} can't be used in a path: only the letters M L H V C S Q T A Z (and their lower case), digits, “.”, “-”, spaces and commas",
                   ["character": RecipeText.quote(character)])
            case .doesNotStartWithMove: tr("error.icon.path.noMove", "it does not start with M or m")
            case .badNumber(let text): tr("error.icon.path.badNumber", "{text} is not a number", ["text": RecipeText.quote(text)])
            case .longNumber(let text):
                tr("error.icon.path.longNumber", "{text} has more than {max} characters", ["text": RecipeText.quote(text), "max": String(maxNumberCharacters)])
            case .outOfRange(let text, let limit):
                tr("error.icon.path.outOfRange", "{text} is outside −{limit}…{limit}", ["text": RecipeText.quote(text), "limit": String(limit)])
            case .badFlag(let text): tr("error.icon.path.badFlag", "{text} is not an arc flag (0 or 1)", ["text": RecipeText.quote(text)])
            case .misplacedComma: tr("error.icon.path.misplacedComma", "a comma stands only between two values, at most one there")
            case .valueCount(let command, let count):
                tr("error.icon.path.valueCount", "{command} needs its values in whole groups of {count}", ["command": command, "count": String(count)])
            case .valueAfterClose(let command): tr("error.icon.path.valueAfterClose", "after {command} comes a letter or the end", ["command": command])
            case .tooManyValues: tr("error.icon.path.tooManyValues", "a path has at most {max} values", ["max": String(maxValues)])
            case .tooManySubpaths: tr("error.icon.path.tooManySubpaths", "a path has at most {max} sub-paths (M or m)", ["max": String(maxSubpaths)])
            case .pointOutside(let command):
                tr("error.icon.path.pointOutside", "a point of its {command} lies outside −96…96 (relative values add up)", ["command": command])
            }
        }
    }

    /// How many values each command letter takes; nil for a byte that is no command letter.
    static func valueCount(_ letter: UInt8) -> Int? {
        switch letter | 0x20 {                                            // lower case
        case UInt8(ascii: "m"), UInt8(ascii: "l"), UInt8(ascii: "t"): 2
        case UInt8(ascii: "h"), UInt8(ascii: "v"): 1
        case UInt8(ascii: "c"): 6
        case UInt8(ascii: "s"), UInt8(ascii: "q"): 4
        case UInt8(ascii: "a"): 7
        case UInt8(ascii: "z"): 0
        default: nil
        }
    }

    static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.isASCII else { return false }
        let byte = UInt8(scalar.value)
        return PathScanner.isDigit(byte) || PathScanner.isSeparator(byte) || byte == 0x2E || byte == 0x2D || valueCount(byte) != nil
    }

    /// What a path that passed holds: its values (flags count), its sub-paths, and its sub-paths that draw only a point
    /// (every point of them equals their start: a dot, `M1 1z`).
    public struct Summary: Equatable, Sendable {
        public var values = 0
        public var subpaths = 0
        public var zeroLength = 0
    }

    /// The count of values in `text` (flags count), or the first problem. The length limit is the caller's.
    public static func check(_ text: String) throws -> Int { try read(text).values }

    /// What `text` holds, or the first problem.
    public static func read(_ text: String) throws -> Summary {
        var reads = 0
        var values: [Double]?
        return try read(text, reads: &reads, values: &values)
    }

    /// `check`, also saying how many times a byte was looked at.
    static func check(_ text: String, reads: inout Int) throws -> Int {
        var values: [Double]?
        return try read(text, reads: &reads, values: &values).values
    }

    /// `read`, also saying how many times a byte was looked at, and (when `values` is not nil) every value read, flags as
    /// 0 and 1 (tests compare them with what `SVGPath` reads).
    static func read(_ text: String, reads: inout Int, values recorded: inout [Double]?) throws -> Summary {
        for scalar in text.unicodeScalars where !isAllowed(scalar) { throw Problem.badCharacter(String(scalar)) }
        var scanner = PathScanner(text)
        defer { reads = scanner.reads }
        scanner.skip { $0 == 0x20 }
        guard let first = scanner.peek(), first | 0x20 == UInt8(ascii: "m") else { throw Problem.doesNotStartWithMove }

        var letter = first, count = 0     // the current command and its count of values
        var index = 0                     // the place of the next value in its group
        var sinceLetter = 0               // values since the letter
        var values = 0
        var pen = Pen()
        var group: [Double] = []
        group.reserveCapacity(7)
        var afterValue = false, afterComma = false
        while true {
            scanner.skip { $0 == 0x20 }
            guard let byte = scanner.peek() else { break }
            if byte == 0x2C {                                             // ,
                guard afterValue else { throw Problem.misplacedComma }
                scanner.advance()
                afterValue = false; afterComma = true
                continue
            }
            if let next = valueCount(byte) {
                guard !afterComma else { throw Problem.misplacedComma }
                guard index == 0, count == 0 || sinceLetter > 0 else {
                    throw Problem.valueCount(command: String(UnicodeScalar(letter)), count: count)
                }
                scanner.advance()
                if next == 0 { try pen.apply(byte, [], first: true) }
                letter = byte; count = next; index = 0; sinceLetter = 0
                afterValue = false
                continue
            }
            guard count > 0 else { throw Problem.valueAfterClose(String(UnicodeScalar(letter))) }
            if letter | 0x20 == UInt8(ascii: "a"), index == 3 || index == 4 {
                guard byte == 0x30 || byte == 0x31 else { throw Problem.badFlag(scanner.upcomingToken()) }
                scanner.advance()
                group.append(byte == 0x31 ? 1 : 0)
            } else {
                guard let number = scanner.number(decimals: true) else { throw Problem.badNumber(scanner.upcomingToken()) }
                guard number.utf8.count <= maxNumberCharacters else { throw Problem.longNumber(number) }
                let limit = letter | 0x20 == UInt8(ascii: "a") && index == 2 ? maxAngle : maxMagnitude
                guard let value = Double(number), abs(value) <= limit else { throw Problem.outOfRange(number, limit: Int(limit)) }
                group.append(value)
            }
            recorded?.append(group[group.count - 1])
            values += 1
            guard values <= maxValues else { throw Problem.tooManyValues }
            index = (index + 1) % count
            if index == 0 {
                try pen.apply(letter, group, first: sinceLetter + 1 == count)
                group.removeAll(keepingCapacity: true)
            }
            sinceLetter += 1
            afterValue = true; afterComma = false
        }
        guard !afterComma else { throw Problem.misplacedComma }
        guard index == 0, count == 0 || sinceLetter > 0 else {
            throw Problem.valueCount(command: String(UnicodeScalar(letter)), count: count)
        }
        pen.endSubpath()
        return Summary(values: values, subpaths: pen.subpaths, zeroLength: pen.zeroLength)
    }

    /// Follows the pen through the commands, as `SVGPath` will draw them: the current point, the sub-path's start, the
    /// control point `S` and `T` mirror. Checks every point against the bounds and counts sub-paths and dots.
    struct Pen {
        var x = 0.0, y = 0.0, startX = 0.0, startY = 0.0
        var controlX = 0.0, controlY = 0.0
        var last: UInt8 = 0                     // the previous command, lower case
        var subpaths = 0, zeroLength = 0
        var drawn = false, onePoint = true      // the open sub-path: drew a segment; every point is its start

        mutating func endSubpath() {
            if drawn && onePoint { zeroLength += 1 }
            drawn = false; onePoint = true
        }

        /// A point the drawing passes or bends towards.
        mutating func point(_ px: Double, _ py: Double, _ letter: UInt8) throws {
            guard abs(px) <= IconPath.maxMagnitude, abs(py) <= IconPath.maxMagnitude else {
                throw Problem.pointOutside(command: String(UnicodeScalar(letter)))
            }
            if px != startX || py != startY { onePoint = false }
        }

        /// One whole group of values of `letter`; `first`: the first group after the letter (a move; later pairs after
        /// `M` are lines).
        mutating func apply(_ letter: UInt8, _ v: [Double], first: Bool) throws {
            let command = letter | 0x20
            let relative = letter == command
            let bx = relative ? x : 0, by = relative ? y : 0
            var mirrored = false
            switch command {
            case UInt8(ascii: "m") where first:
                endSubpath()
                subpaths += 1
                guard subpaths <= IconPath.maxSubpaths else { throw Problem.tooManySubpaths }
                x = bx + v[0]; y = by + v[1]; startX = x; startY = y
                try point(x, y, letter)
            case UInt8(ascii: "m"), UInt8(ascii: "l"):
                x = bx + v[0]; y = by + v[1]
            case UInt8(ascii: "h"):
                x = bx + v[0]
            case UInt8(ascii: "v"):
                y = by + v[0]
            case UInt8(ascii: "c"):
                try point(bx + v[0], by + v[1], letter)
                controlX = bx + v[2]; controlY = by + v[3]; mirrored = true
                try point(controlX, controlY, letter)
                x = bx + v[4]; y = by + v[5]
            case UInt8(ascii: "s"):
                let reflects = last == UInt8(ascii: "c") || last == UInt8(ascii: "s")
                try point(reflects ? 2 * x - controlX : x, reflects ? 2 * y - controlY : y, letter)
                controlX = bx + v[0]; controlY = by + v[1]; mirrored = true
                try point(controlX, controlY, letter)
                x = bx + v[2]; y = by + v[3]
            case UInt8(ascii: "q"):
                controlX = bx + v[0]; controlY = by + v[1]; mirrored = true
                try point(controlX, controlY, letter)
                x = bx + v[2]; y = by + v[3]
            case UInt8(ascii: "t"):
                let reflects = last == UInt8(ascii: "q") || last == UInt8(ascii: "t")
                controlX = reflects ? 2 * x - controlX : x; controlY = reflects ? 2 * y - controlY : y; mirrored = true
                try point(controlX, controlY, letter)
                x = bx + v[0]; y = by + v[1]
            case UInt8(ascii: "a"):
                x = bx + v[5]; y = by + v[6]
            case UInt8(ascii: "z"):
                x = startX; y = startY
            default:
                break
            }
            if !(command == UInt8(ascii: "m") && first) {
                drawn = true
                try point(x, y, letter)
            }
            if !mirrored { controlX = x; controlY = y }
            last = command == UInt8(ascii: "m") ? UInt8(ascii: "l") : command
        }
    }
}
