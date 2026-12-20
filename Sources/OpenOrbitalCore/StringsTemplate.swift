import Foundation

/// A text cut at its placeholders, so a value can be filled in (or drawn in its own style) without ever reading the text
/// a second time (docs/history/DESIGN-languages.md, "Placeholders").
public enum TemplatePiece: Hashable, Sendable {
    case text(String)
    case placeholder(String)
}

extension Strings {
    /// The longest placeholder name: `^[a-z][A-Za-z0-9]{0,23}$`.
    public static let placeholderNameLimit = 24

    /// The template cut into text and placeholders. `{name}` with a valid name is a placeholder; `{{` and `}}` write one
    /// brace; any other brace (unclosed, empty, a name that breaks the rule, nested) is plain text. Never fails.
    public static func pieces(ofTemplate template: String) -> [TemplatePiece] {
        let scalars = Array(template.unicodeScalars)
        var out: [TemplatePiece] = []
        var text = String.UnicodeScalarView()
        func flush() {
            if !text.isEmpty { out.append(.text(String(text))); text = String.UnicodeScalarView() }
        }
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            if (scalar == "{" || scalar == "}") && next == scalar {
                text.append(scalar)
                index += 2
            } else if scalar == "{", let (name, end) = placeholder(in: scalars, openingAt: index) {
                flush()
                out.append(.placeholder(name))
                index = end + 1
            } else {
                text.append(scalar)
                index += 1
            }
        }
        flush()
        return out
    }

    /// The name and the index of the closing brace of a placeholder opening at `open`, or nil when there is none.
    private static func placeholder(in scalars: [Unicode.Scalar], openingAt open: Int) -> (String, Int)? {
        var name = String.UnicodeScalarView()
        var index = open + 1
        while index < scalars.count, name.count <= placeholderNameLimit {
            let scalar = scalars[index]
            if scalar == "}" { break }
            let isLower = ("a"..."z").contains(scalar)
            let allowed = name.isEmpty ? isLower : isLower || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
            guard allowed else { return nil }
            name.append(scalar)
            index += 1
        }
        guard index < scalars.count, scalars[index] == "}", !name.isEmpty, name.count <= placeholderNameLimit else { return nil }
        return (String(name), index)
    }

    /// The template with its placeholders filled, in one pass: a value is never read again, so a value holding "{x}"
    /// stays as it is. A placeholder without a value stays as written. With `isolate`, every value is put between U+2068
    /// and U+2069 (for a right-to-left text, so a left-to-right value keeps its order).
    public static func substitute(_ template: String, _ values: [String: String], isolate: Bool = false) -> String {
        var out = ""
        for piece in pieces(ofTemplate: template) {
            switch piece {
            case .text(let text): out += text
            case .placeholder(let name):
                if let value = values[name] {
                    out += isolate ? String(RecipeText.isolates.open) + value + String(RecipeText.isolates.close) : value
                } else {
                    out += "{\(name)}"
                }
            }
        }
        return out
    }
}
