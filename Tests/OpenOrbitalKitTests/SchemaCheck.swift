import Foundation

/// A JSON Schema (draft 2020-12) checker for the keywords the files in `Schemas/` use, and no more (release review,
/// 2026-12-20, finding 4). Written here, in the tests, so `scripts/test.sh` checks every fixture and built-in recipe
/// against its schema with nothing to install: the schemas use a small, plain part of the standard (no `format`, no
/// dynamic or remote references, no `unevaluated*`). A keyword it does not know is an error, never skipped, so a schema
/// that grows past this subset fails the test instead of passing unchecked. It was compared with Python's `jsonschema`
/// 4.25.1 on every file in `Tests/Fixtures` and `Resources` (2026-12-20): the same verdict for each.
struct SchemaCheck {
    struct Unsupported: Error, CustomStringConvertible {
        var description: String
    }

    /// Keywords that only describe.
    static let annotations: Set<String> = ["$schema", "$id", "$defs", "$comment", "title", "description", "default", "examples"]
    /// Keywords that check, all implemented below.
    static let assertions: Set<String> = [
        "type", "enum", "const", "properties", "patternProperties", "additionalProperties", "required", "dependentRequired",
        "propertyNames", "minProperties", "maxProperties", "items", "contains", "minItems", "maxItems", "uniqueItems",
        "minLength", "maxLength", "pattern", "minimum", "maximum", "allOf", "anyOf", "oneOf", "not", "if", "then", "else", "$ref",
    ]

    let root: [String: Any]
    private let patterns = PatternCache()

    init(_ root: [String: Any]) { self.root = root }

    init(contentsOf url: URL) throws {
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw Unsupported(description: "\(url.lastPathComponent) is not a JSON object")
        }
        self.init(root)
    }

    /// The places where `instance` breaks the schema, as "path: keyword"; empty when it is valid.
    func errors(_ instance: Any) throws -> [String] {
        var out: [String] = []
        try check(root, instance, "", &out)
        return out
    }

    private func check(_ schema: Any, _ value: Any, _ path: String, _ out: inout [String]) throws {
        if let bool = schema as? Bool {
            if !bool { out.append("\(path): false") }
            return
        }
        guard let schema = schema as? [String: Any] else { throw Unsupported(description: "a schema at \(path) is not an object") }
        for key in schema.keys where !Self.annotations.contains(key) && !Self.assertions.contains(key) {
            throw Unsupported(description: "keyword \(key) (at \(path))")
        }
        func fail(_ keyword: String) { out.append("\(path.isEmpty ? "/" : path): \(keyword)") }
        func valid(_ sub: Any, _ v: Any, _ p: String) throws -> Bool {
            var inner: [String] = []
            try check(sub, v, p, &inner)
            return inner.isEmpty
        }

        if let ref = schema["$ref"] as? String {
            try check(try resolve(ref), value, path, &out)
        }
        if let type = schema["type"] {
            let types = (type as? [String]) ?? [(type as? String) ?? ""]
            if !types.contains(where: { Self.isType($0, value) }) { fail("type") }
        }
        if let list = schema["enum"] as? [Any], !list.contains(where: { Self.equal($0, value) }) { fail("enum") }
        if let constant = schema["const"], !Self.equal(constant, value) { fail("const") }
        for keyword in ["allOf", "anyOf", "oneOf"] {
            guard let list = schema[keyword] as? [Any] else { continue }
            let passing = try list.filter { try valid($0, value, path) }.count
            switch keyword {
            case "allOf": if passing != list.count { try list.forEach { try check($0, value, path, &out) } }
            case "anyOf": if passing == 0 { fail("anyOf") }
            default: if passing != 1 { fail("oneOf") }
            }
        }
        if let not = schema["not"], try valid(not, value, path) { fail("not") }
        if let condition = schema["if"] {
            if try valid(condition, value, path) {
                if let then = schema["then"] { try check(then, value, path, &out) }
            } else if let otherwise = schema["else"] {
                try check(otherwise, value, path, &out)
            }
        }

        if let object = value as? [String: Any] {
            let properties = schema["properties"] as? [String: Any] ?? [:]
            let patternProperties = schema["patternProperties"] as? [String: Any] ?? [:]
            for (key, item) in object {
                let child = path + "/" + key
                var known = false
                if let sub = properties[key] { known = true; try check(sub, item, child, &out) }
                for (pattern, sub) in patternProperties where try patterns.search(pattern, key) {
                    known = true
                    try check(sub, item, child, &out)
                }
                if !known, let additional = schema["additionalProperties"] { try check(additional, item, child, &out) }
                if let names = schema["propertyNames"], !(try valid(names, key, child)) { fail("propertyNames \(key)") }
            }
            for name in schema["required"] as? [String] ?? [] where object[name] == nil { fail("required \(name)") }
            for (name, needed) in schema["dependentRequired"] as? [String: [String]] ?? [:] where object[name] != nil {
                for other in needed where object[other] == nil { fail("dependentRequired \(name) → \(other)") }
            }
            if let min = Self.number(schema["minProperties"]), Double(object.count) < min { fail("minProperties") }
            if let max = Self.number(schema["maxProperties"]), Double(object.count) > max { fail("maxProperties") }
        }

        if let list = value as? [Any] {
            if let items = schema["items"] {
                for (index, item) in list.enumerated() { try check(items, item, "\(path)/\(index)", &out) }
            }
            if let contains = schema["contains"] {
                if try !list.enumerated().contains(where: { try valid(contains, $1, "\(path)/\($0)") }) { fail("contains") }
            }
            if let min = Self.number(schema["minItems"]), Double(list.count) < min { fail("minItems") }
            if let max = Self.number(schema["maxItems"]), Double(list.count) > max { fail("maxItems") }
            if schema["uniqueItems"] as? Bool == true {
                for i in list.indices where list[(i + 1)...].contains(where: { Self.equal($0, list[i]) }) { fail("uniqueItems"); break }
            }
        }

        if let text = value as? String {
            // Lengths count Unicode code points, as JSON Schema says.
            let length = Double(text.unicodeScalars.count)
            if let min = Self.number(schema["minLength"]), length < min { fail("minLength") }
            if let max = Self.number(schema["maxLength"]), length > max { fail("maxLength") }
            if let pattern = schema["pattern"] as? String, try !patterns.search(pattern, text) { fail("pattern") }
        }

        if let number = Self.numeric(value) {
            if let min = Self.number(schema["minimum"]), number < min { fail("minimum") }
            if let max = Self.number(schema["maximum"]), number > max { fail("maximum") }
        }
    }

    /// `#/$defs/<name>` and other paths inside this schema; nothing outside it.
    private func resolve(_ ref: String) throws -> Any {
        guard ref.hasPrefix("#/") else { throw Unsupported(description: "$ref \(ref)") }
        var node: Any = root
        for part in ref.dropFirst(2).split(separator: "/") {
            guard let next = (node as? [String: Any])?[String(part)] else { throw Unsupported(description: "$ref \(ref) not found") }
            node = next
        }
        return node
    }

    // MARK: JSON values as JSONSerialization gives them

    static func isBool(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// A number that is not a boolean.
    static func numeric(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, !isBool(value) else { return nil }
        return number.doubleValue
    }

    static func number(_ value: Any?) -> Double? { value.flatMap(numeric) }

    static func isType(_ type: String, _ value: Any) -> Bool {
        switch type {
        case "object": value is [String: Any]
        case "array": value is [Any]
        case "string": value is String
        case "boolean": isBool(value)
        case "null": value is NSNull
        case "number": numeric(value) != nil
        // A number with no fraction, `1.0` included (the app is stricter: it refuses `1.0`, a rule the schema can't say).
        case "integer": numeric(value).map { $0.rounded() == $0 && $0.isFinite } ?? false
        default: false
        }
    }

    static func equal(_ a: Any, _ b: Any) -> Bool {
        if isBool(a) || isBool(b) { return isBool(a) && isBool(b) && (a as! NSNumber).boolValue == (b as! NSNumber).boolValue }
        if let x = numeric(a), let y = numeric(b) { return x == y }
        if let x = a as? String, let y = b as? String { return x.unicodeScalars.elementsEqual(y.unicodeScalars) }
        if a is NSNull || b is NSNull { return a is NSNull && b is NSNull }
        if let x = a as? [Any], let y = b as? [Any] { return x.count == y.count && zip(x, y).allSatisfy(equal) }
        if let x = a as? [String: Any], let y = b as? [String: Any] {
            return x.count == y.count && x.allSatisfy { key, value in y[key].map { equal(value, $0) } ?? false }
        }
        return false
    }
}

/// Compiled patterns. JSON Schema's `pattern` is an ECMA-262 expression that matches anywhere in the text; the schemas
/// use only the part that ICU reads the same way (classes, `\uXXXX`, groups, anchors, counts).
private final class PatternCache: @unchecked Sendable {
    private var compiled: [String: NSRegularExpression] = [:]
    private let lock = NSLock()

    func search(_ pattern: String, _ text: String) throws -> Bool {
        let regex = try lock.withLock {
            if let known = compiled[pattern] { return known }
            let made = try NSRegularExpression(pattern: pattern)
            compiled[pattern] = made
            return made
        }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
