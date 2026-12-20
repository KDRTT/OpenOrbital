import Foundation

// The JSON the MCP server and the bridge read and write (docs/history/DESIGN-mcp.md, section 7.2). Hand-written so that the server controls
// every limit itself: the nesting depth, what a number is (kept exactly as written, so a recipe sent as an object reaches
// the validator with the numbers its author wrote), duplicate keys (refused) and how text is escaped on the way out.

/// A JSON value. Objects keep their keys in order, so every answer is written the same way every time.
public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    /// The number exactly as written (`1`, `-0.5`, `2e3`), checked against JSON's grammar.
    case number(String)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public static func int(_ value: Int) -> JSONValue { .number(String(value)) }

    public var stringValue: String? { if case .string(let text) = self { text } else { nil } }
    public var objectValue: JSONObject? { if case .object(let object) = self { object } else { nil } }
    public var arrayValue: [JSONValue]? { if case .array(let items) = self { items } else { nil } }
    public var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }

    /// The number as an integer, when it is one (`3`, `3.0` and `3e0` are; `3.5` is not).
    public var intValue: Int? {
        guard case .number(let literal) = self else { return nil }
        if let value = Int(literal) { return value }
        guard let double = Double(literal), double.rounded() == double, abs(double) < 9_007_199_254_740_992 else { return nil }
        return Int(double)
    }

    public var isNumber: Bool { if case .number = self { true } else { false } }

    public subscript(key: String) -> JSONValue? { objectValue?[key] }
}

/// A JSON object with its keys in order.
public struct JSONObject: Hashable, Sendable {
    public private(set) var keys: [String] = []
    private var values: [String: JSONValue] = [:]

    public init() {}

    public init(_ pairs: KeyValuePairs<String, JSONValue>) {
        for (key, value) in pairs { self[key] = value }
    }

    public subscript(key: String) -> JSONValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
    public var pairs: [(key: String, value: JSONValue)] { keys.map { ($0, values[$0]!) } }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                     ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(String(value)) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var object = JSONObject()
        for (key, value) in elements { object[key] = value }
        self = .object(object)
    }
    public init(nilLiteral: ()) { self = .null }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }
}

// MARK: Reading

/// Why a text is not JSON the server accepts.
public enum JSONParseError: Error, Equatable, Sendable {
    case notUTF8
    case syntax(offset: Int)
    case tooDeep
    case duplicateKey
}

/// A strict RFC 8259 reader with a nesting limit. No comments, no trailing commas, no lone surrogates, no duplicate keys.
public struct JSONParser {
    public static let defaultMaxDepth = 32

    private let bytes: [UInt8]
    private let maxDepth: Int
    private var index = 0
    /// Only for `recoverID`: a repeated key keeps its first value and, at the top level, is noted.
    private var lenient = false
    private var repeatedAtTop = Set<String>()

    private init(_ bytes: [UInt8], maxDepth: Int) { self.bytes = bytes; self.maxDepth = maxDepth }

    /// The top-level `id` of a message refused only for a repeated key (review finding F5), so the refusal can carry
    /// it; nil when the id itself is repeated, or is not a string or an integer.
    public static func recoverID(_ data: Data, maxDepth: Int = defaultMaxDepth) -> JSONValue? {
        var parser = JSONParser([UInt8](data), maxDepth: maxDepth)
        parser.lenient = true
        parser.skipSpace()
        guard let value = try? parser.value(depth: 0), !parser.repeatedAtTop.contains("id") else { return nil }
        switch value["id"] {
        case .string(let text)?: return .string(text)
        case .number(let literal)? where Int(literal) != nil: return .number(literal)
        default: return nil
        }
    }

    public static func parse(_ data: Data, maxDepth: Int = defaultMaxDepth) throws -> JSONValue {
        let bytes = [UInt8](data)
        guard String(bytes: bytes, encoding: .utf8) != nil else { throw JSONParseError.notUTF8 }
        var parser = JSONParser(bytes, maxDepth: maxDepth)
        parser.skipSpace()
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.index == bytes.count else { throw JSONParseError.syntax(offset: parser.index) }
        return value
    }

    public static func parse(_ text: String, maxDepth: Int = defaultMaxDepth) throws -> JSONValue {
        try parse(Data(text.utf8), maxDepth: maxDepth)
    }

    private var syntax: JSONParseError { .syntax(offset: index) }

    private mutating func skipSpace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D: index += 1
            default: return
            }
        }
    }

    private mutating func value(depth: Int) throws -> JSONValue {
        guard index < bytes.count else { throw syntax }
        switch bytes[index] {
        case UInt8(ascii: "{"): return try object(depth: depth + 1)
        case UInt8(ascii: "["): return try array(depth: depth + 1)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        default: return .number(try number())
        }
    }

    private mutating func literal(_ word: String) throws {
        for byte in word.utf8 {
            guard index < bytes.count, bytes[index] == byte else { throw syntax }
            index += 1
        }
    }

    private mutating func object(depth: Int) throws -> JSONValue {
        guard depth <= maxDepth else { throw JSONParseError.tooDeep }
        index += 1
        var object = JSONObject()
        skipSpace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object(object) }
        while true {
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw syntax }
            let key = try string()
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw syntax }
            index += 1
            skipSpace()
            let item = try value(depth: depth)
            if object[key] != nil {
                guard lenient else { throw JSONParseError.duplicateKey }
                if depth == 1 { repeatedAtTop.insert(key) }
            } else {
                object[key] = item
            }
            skipSpace()
            guard index < bytes.count else { throw syntax }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(object) }
            throw syntax
        }
    }

    private mutating func array(depth: Int) throws -> JSONValue {
        guard depth <= maxDepth else { throw JSONParseError.tooDeep }
        index += 1
        var items: [JSONValue] = []
        skipSpace()
        if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
        while true {
            skipSpace()
            items.append(try value(depth: depth))
            skipSpace()
            guard index < bytes.count else { throw syntax }
            if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
            if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
            throw syntax
        }
    }

    private mutating func number() throws -> String {
        let start = index
        func digit(_ i: Int) -> Bool { i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 }
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
        guard digit(index) else { throw syntax }
        if bytes[index] == UInt8(ascii: "0") { index += 1 } else { while digit(index) { index += 1 } }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard digit(index) else { throw syntax }
            while digit(index) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            guard digit(index) else { throw syntax }
            while digit(index) { index += 1 }
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func hex4() throws -> UInt32 {
        guard index + 4 <= bytes.count else { throw syntax }
        var value: UInt32 = 0
        for _ in 0..<4 {
            let byte = bytes[index]
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default: throw syntax
            }
            value = value * 16 + digit
            index += 1
        }
        return value
    }

    private mutating func string() throws -> String {
        index += 1
        var out = [UInt8]()
        while true {
            guard index < bytes.count else { throw syntax }
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") { index += 1; break }
            if byte < 0x20 { throw syntax }
            if byte != UInt8(ascii: "\\") { out.append(byte); index += 1; continue }
            index += 1
            guard index < bytes.count else { throw syntax }
            let escape = bytes[index]
            index += 1
            switch escape {
            case UInt8(ascii: "\""): out.append(0x22)
            case UInt8(ascii: "\\"): out.append(0x5C)
            case UInt8(ascii: "/"): out.append(0x2F)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "u"):
                var code = try hex4()
                if (0xD800...0xDBFF).contains(code) {
                    guard index + 2 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u") else { throw syntax }
                    index += 2
                    let low = try hex4()
                    guard (0xDC00...0xDFFF).contains(low) else { throw syntax }
                    code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                } else if (0xDC00...0xDFFF).contains(code) {
                    throw syntax
                }
                guard let scalar = Unicode.Scalar(code) else { throw syntax }
                out.append(contentsOf: Array(String(Character(scalar)).utf8))
            default: throw syntax
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

// MARK: Writing

public extension JSONValue {
    /// One line of JSON: no newline can appear in it. With `escapeMarkup`, `<`, `>` and `&` are written as `<`,
    /// `>` and `&`, so the text can sit inside `<openorbital-data>` without a value closing the tag.
    func serialized(escapeMarkup: Bool = false) -> String {
        var out = ""
        write(into: &out, escapeMarkup: escapeMarkup)
        return out
    }

    func serializedData(escapeMarkup: Bool = false) -> Data { Data(serialized(escapeMarkup: escapeMarkup).utf8) }

    private func write(into out: inout String, escapeMarkup: Bool) {
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .number(let literal): out += literal
        case .string(let text): JSONValue.writeString(text, into: &out, escapeMarkup: escapeMarkup)
        case .array(let items):
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                item.write(into: &out, escapeMarkup: escapeMarkup)
            }
            out += "]"
        case .object(let object):
            out += "{"
            for (i, pair) in object.pairs.enumerated() {
                if i > 0 { out += "," }
                JSONValue.writeString(pair.key, into: &out, escapeMarkup: escapeMarkup)
                out += ":"
                pair.value.write(into: &out, escapeMarkup: escapeMarkup)
            }
            out += "}"
        }
    }

    private static func writeString(_ text: String, into out: inout String, escapeMarkup: Bool) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x3C where escapeMarkup: out += "\\u003c"
            case 0x3E where escapeMarkup: out += "\\u003e"
            case 0x26 where escapeMarkup: out += "\\u0026"
            case 0x00..<0x20, 0x7F, 0x2028, 0x2029:
                out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}
