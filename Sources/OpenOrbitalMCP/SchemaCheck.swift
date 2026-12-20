import Foundation

// A small JSON Schema checker for the schemas this server writes itself (tool arguments in, structured results out in
// the tests). It knows only the keywords those schemas use: type, properties, required, additionalProperties (false),
// enum, const, minLength, maxLength, pattern, minimum, maximum, items, minItems, maxItems, oneOf. `$ref` is never
// used: ToolCatalog writes every shared piece in place. An unknown keyword is ignored, as JSON Schema says.
// A refusal names a path built only from the schema's own property names, never from the client's keys or values.

public enum SchemaCheck {
    /// Nil when the value fits the schema, else where and why it does not (server text only).
    public static func problem(_ value: JSONValue, _ schema: JSONValue, path: String = "") -> String? {
        guard let rules = schema.objectValue else { return nil }
        let here = path.isEmpty ? "the arguments" : path

        if let type = rules["type"]?.stringValue, !hasType(value, type) {
            return "\(here) must be \(article(type))"
        }
        if let options = rules["enum"]?.arrayValue, !options.contains(where: { same($0, value) }) {
            let list = options.compactMap { $0.serializedOrNil }.joined(separator: ", ")
            return "\(here) must be one of \(list)"
        }
        if let constant = rules["const"], !same(constant, value) {
            return "\(here) must be \(constant.serializedOrNil ?? "a fixed value")"
        }
        if case .string(let text) = value {
            let length = text.unicodeScalars.count
            if let min = rules["minLength"]?.intValue, length < min { return "\(here) must be at least \(min) characters long" }
            if let max = rules["maxLength"]?.intValue, length > max { return "\(here) may be at most \(max) characters long" }
            if let pattern = rules["pattern"]?.stringValue, !matches(text, pattern) {
                return "\(here) does not have the required form (\(pattern))"
            }
        }
        if case .number(let literal) = value, let number = Double(literal) {
            if let min = rules["minimum"].flatMap({ $0.numberValue }), number < min { return "\(here) must be at least \(format(min))" }
            if let max = rules["maximum"].flatMap({ $0.numberValue }), number > max { return "\(here) must be at most \(format(max))" }
        }
        if case .array(let items) = value {
            if let min = rules["minItems"]?.intValue, items.count < min { return "\(here) must have at least \(min) entries" }
            if let max = rules["maxItems"]?.intValue, items.count > max { return "\(here) may have at most \(max) entries" }
            if let itemSchema = rules["items"] {
                for (i, item) in items.enumerated() {
                    if let found = problem(item, itemSchema, path: "\(path.isEmpty ? "" : path)[\(i)]") { return found }
                }
            }
        }
        if case .object(let object) = value {
            let properties = rules["properties"]?.objectValue ?? JSONObject()
            for name in rules["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] where object[name] == nil {
                return "\(join(path, name)) is missing"
            }
            if rules["additionalProperties"]?.boolValue == false, object.keys.contains(where: { properties[$0] == nil }) {
                return "\(here) hold\(path.isEmpty ? "" : "s") a field this schema does not have"
            }
            for (name, propertySchema) in properties.pairs {
                if let item = object[name], let found = problem(item, propertySchema, path: join(path, name)) { return found }
            }
        }
        if let options = rules["oneOf"]?.arrayValue {
            let fitting = options.filter { problem(value, $0, path: path) == nil }.count
            if fitting != 1 {
                return fitting == 0 ? "\(here) fits none of the allowed forms" : "\(here) fits more than one of the allowed forms"
            }
        }
        return nil
    }

    private static func join(_ path: String, _ name: String) -> String { path.isEmpty ? name : path + "." + name }

    private static func hasType(_ value: JSONValue, _ type: String) -> Bool {
        switch (type, value) {
        case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("null", .null),
             ("number", .number): true
        case ("integer", .number): value.intValue != nil
        default: false
        }
    }

    private static func article(_ type: String) -> String {
        switch type {
        case "object": "an object"
        case "array": "a list"
        case "integer": "a whole number"
        case "boolean": "true or false"
        default: "a \(type)"
        }
    }

    private static func same(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if case .number(let x) = a, case .number(let y) = b { return Double(x) == Double(y) }
        return a == b
    }

    private static func format(_ number: Double) -> String {
        number.rounded() == number ? String(Int(number)) : String(number)
    }

    /// Patterns are anchored by the schemas themselves (`^…$`), as JSON Schema leaves them unanchored.
    static func matches(_ text: String, _ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}

extension JSONValue {
    var numberValue: Double? { if case .number(let literal) = self { Double(literal) } else { nil } }
    /// Short server-side rendering of an enum or const value from our own schemas.
    var serializedOrNil: String? {
        switch self {
        case .string(let text): "\"\(text)\""
        case .number(let literal): literal
        case .bool(let value): value ? "true" : "false"
        default: nil
        }
    }
}
