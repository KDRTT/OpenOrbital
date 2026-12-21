import Foundation

// Text from outside is data (docs/history/DESIGN-mcp.md, section 2.3). Three layers, the same for every tool:
// 1. a value written by a third party is never a bare string: it is `{"untrusted": "…"}`;
// 2. every result's JSON is returned inside <openorbital-data>…</openorbital-data> with `<`, `>` and `&` escaped, after
//    one fixed line of server text that says so;
// 3. every outside string is cleaned first: NFC, controls and invisible direction or width characters removed, cut to
//    the field's limit, and marked `"altered": true` when anything changed.

public enum UntrustedText {
    /// Field limits, in Unicode scalars (design 2.3; error sentences are this server's choice).
    public static let deviceNameLimit = 64
    public static let labelLimit = 80
    public static let recipeNameLimit = 80
    public static let errorSentenceLimit = 400
    public static let linkLimit = 200
    public static let promptArgumentLimit = 40
    /// One line of the diagnostic report or of the app's log (`get_diagnostics`).
    public static let reportLineLimit = 400

    /// Removed from every outside string: C0 and C1 controls, U+200B–U+200F, U+202A–U+202E, U+2060–U+2069, U+FEFF;
    /// and (review finding F3) the characters that draw nothing and can carry hidden text: the variation selectors
    /// U+FE00–U+FE0D and U+E0100–U+E01EF (U+FE0E and U+FE0F stay: emoji need them), the tag characters U+E0000–U+E007F,
    /// and the fillers U+034F, U+115F, U+1160, U+17B4, U+17B5 and U+3164. The helper removes them whatever the validator
    /// allows.
    public static func isRemoved(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2069, 0xFEFF,
             0xFE00...0xFE0D, 0xE0100...0xE01EF, 0xE0000...0xE007F,
             0x034F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x3164: true
        default: false
        }
    }

    /// The cleaned text and whether cleaning changed anything.
    public static func clean(_ text: String, limit: Int) -> (text: String, altered: Bool) {
        let normalized = text.precomposedStringWithCanonicalMapping
        var scalars = String.UnicodeScalarView()
        var removed = false
        var count = 0
        var cut = false
        for scalar in normalized.unicodeScalars {
            if isRemoved(scalar) { removed = true; continue }
            if count == limit { cut = true; break }
            scalars.append(scalar)
            count += 1
        }
        let result = String(scalars)
        return (result, removed || cut || normalized.unicodeScalars.elementsEqual(text.unicodeScalars) == false)
    }

    /// `{"untrusted": "…"}`, with `"altered": true` when the text had to be cleaned or cut.
    public static func wrap(_ text: String, limit: Int) -> JSONValue {
        let (cleaned, altered) = clean(text, limit: limit)
        var object = JSONObject()
        object["untrusted"] = .string(cleaned)
        if altered { object["altered"] = true }
        return .object(object)
    }

    public static let openTag = "<openorbital-data>"
    public static let closeTag = "</openorbital-data>"

    /// The second text block of every result: the structured result as JSON, escaped, inside the data tags.
    public static func dataBlock(_ value: JSONValue) -> String {
        openTag + value.serialized(escapeMarkup: true) + closeTag
    }
}
