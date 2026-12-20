import Foundation

/// The contract's text rule, and how a refusal quotes a file's own text (docs/history/PLAN-open-platform.md, "Stage A contract",
/// "Text rule" and "What the validator reports").
public enum RecipeText {
    /// The longest piece of a file's own text a refusal repeats, in Unicode scalars.
    public static let quoteLimit = 40

    /// The text rule: the general categories control (Cc), format (Cf), line separator (Zl) and paragraph separator (Zp)
    /// are refused, except U+200C ZERO WIDTH NON-JOINER and U+200D ZERO WIDTH JOINER, which Persian and the Indic scripts
    /// need. The direction marks and overrides (U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) are format characters. Also
    /// refused: the variation selectors U+FE00–U+FE0D and U+E0100–U+E01EF (U+FE0E and U+FE0F stay, emoji need them) and
    /// the invisible fillers U+3164, U+FFA0, U+115F, U+1160, U+034F, U+17B4 and U+17B5.
    public static func isRefused(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value == 0x200C || scalar.value == 0x200D { return false }
        // Invisible characters of other categories that can hide text (B5a/B5b review): the variation selectors except
        // U+FE0E and U+FE0F, which emoji need, and the invisible fillers.
        switch scalar.value {
        case 0xFE00...0xFE0D, 0xE0100...0xE01EF, 0x3164, 0xFFA0, 0x115F, 0x1160, 0x034F, 0x17B4, 0x17B5: return true
        default: break
        }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// True when somebody can see the text: at least one character that is not a space of any kind, not invisible by its
    /// nature (U+200C, U+200D and the other default-ignorable characters) and not the blank Braille pattern U+2800.
    public static func isVisible(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            !scalar.properties.isWhitespace && !scalar.properties.isDefaultIgnorableCodePoint && scalar.value != 0x2800
        }
    }

    /// True when the text holds a character the text rule refuses.
    public static func breaksRule(_ text: String) -> Bool { text.unicodeScalars.contains(where: isRefused) }

    /// The text as a refusal may show it: every character the text rule refuses (and every unassigned code point)
    /// replaced by U+FFFD, cut to `limit` Unicode scalars, with "…" where it was cut.
    public static func excerpt(_ text: String, limit: Int = quoteLimit) -> String {
        var out = String.UnicodeScalarView()
        var count = 0
        for scalar in text.unicodeScalars {
            if count == limit { out.append("…"); break }
            out.append(isRefused(scalar) || scalar.properties.generalCategory == .unassigned ? "\u{FFFD}" : scalar)
            count += 1
        }
        return String(out)
    }

    /// `excerpt` in quotes, as every refusal shows a file's own text; isolated when it holds right-to-left letters.
    public static func quote(_ text: String, limit: Int = quoteLimit) -> String { "“" + isolated(excerpt(text, limit: limit)) + "”" }

    /// The text as `excerpt` shows it, but cut from the left, keeping its last `limit` Unicode scalars after "…": for a
    /// host or an email address, whose end says where it goes (`appleid.apple.com.….attacker.example`).
    public static func excerptEnd(_ text: String, limit: Int = quoteLimit) -> String {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > limit else { return excerpt(text, limit: limit) }
        var tail = String.UnicodeScalarView()
        tail.append(contentsOf: scalars.suffix(limit))
        return "…" + excerpt(String(tail), limit: limit)
    }

    /// First strong isolate (U+2068) and pop directional isolate (U+2069): a quoted text between them can't reorder the
    /// words around it.
    public static let isolates: (open: Unicode.Scalar, close: Unicode.Scalar) = ("\u{2068}", "\u{2069}")

    /// The text between the isolates when it holds a right-to-left letter (Hebrew, Arabic, Syriac, Thaana, N'Ko and the
    /// other right-to-left blocks), else as it is. Only shown text: never a stored value.
    public static func isolated(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isRightToLeft) else { return text }
        return String(isolates.open) + text + String(isolates.close)
    }

    /// True for a letter of a right-to-left script (the blocks whose letters have bidi class R or AL).
    public static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }

    /// `breaksRule` for a sentence the app wrote: the isolates it puts around a quoted text are allowed there.
    public static func sentenceBreaksRule(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 != isolates.open && $0 != isolates.close && isRefused($0) }
    }

    /// `fitted`, and a short line for the user when it changed what was typed (nil when nothing changed).
    public static func fit(_ text: String, limit: Int) -> (text: String, note: String?) {
        let out = fitted(text, limit: limit)
        if out == text { return (out, nil) }
        if text.unicodeScalars.contains(where: isRefused) { return (out, tr("settings.field.note.characters", "Some characters can't be used here.")) }
        return (out, tr("settings.field.note.atMost", "At most {max} characters.", ["max": String(limit)]))
    }

    /// Text typed in the settings made to fit a field: characters the text rule refuses dropped, cut to `limit` Unicode
    /// scalars (never inside a character). What the editor stores then always passes the layout validator.
    public static func fitted(_ text: String, limit: Int) -> String {
        var out = ""
        var count = 0
        for character in text {
            let scalars = character.unicodeScalars.filter { !isRefused($0) }
            guard !scalars.isEmpty else { continue }
            guard count + scalars.count <= limit else { break }
            out.unicodeScalars.append(contentsOf: scalars)
            count += scalars.count
        }
        return out
    }

    /// A whole sentence made safe to show: characters the text rule refuses replaced (nothing is cut).
    static func cleaned(_ text: String) -> String {
        // The isolates `quote` puts around a right-to-left text stay; every other refused character is replaced.
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0 == isolates.open || $0 == isolates.close || !isRefused($0) ? $0 : "\u{FFFD}"
        }))
    }
}
