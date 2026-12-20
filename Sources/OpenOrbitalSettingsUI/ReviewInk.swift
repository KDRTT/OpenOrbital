import SwiftUI
import OpenOrbitalCore

/// How the review sheet turns its model into text (docs/history/DESIGN-stage-B.md 2.1, the law of the layout). There are exactly
/// two ways to draw text here, and every `Text` is made with `Text(verbatim:)` (no Markdown, no link detection, no
/// localisation lookup of a file's text):
/// - `phrase`: app text, a key of the stage B table with its typed values;
/// - `file`: a value from a file, an assistant or the file system: quoted (or monospaced), secondary colour, one line,
///   inside a first-strong isolate (U+2068 … U+2069) so right-to-left text can never reorder the app's words around it.
/// `SourceScanTests` checks that no file of the sheet makes a `Text` any other way.
enum ReviewInk {
    static let isolateStart = "\u{2068}", isolateEnd = "\u{2069}"

    /// A number and a date as the sheet's own language writes them.
    static func number(_ n: Int) -> String { n.formatted(.number.locale(Strings.current.guardedLocale)) }
    static func day(_ date: Date, _ style: Date.FormatStyle.DateStyle = .abbreviated, time: Date.FormatStyle.TimeStyle = .omitted) -> String {
        date.formatted(Date.FormatStyle(date: style, time: time, locale: Strings.current.guardedLocale))
    }

    /// The text of a key, plain.
    static func key(_ key: ReviewKey) -> Text { Text(verbatim: StageBText.text(key.rawValue)) }

    /// The English of a key, for a button label or an accessibility label.
    static func string(_ key: ReviewKey) -> String { StageBText.text(key.rawValue) }

    /// An app sentence: its key's text with each placeholder drawn as its typed value.
    static func phrase(_ phrase: ReviewPhrase) -> Text {
        StageBText.pieces(phrase.key.rawValue, count: phrase.count).reduce(Text(verbatim: "")) { text, piece in
            switch piece {
            case .text(let words): text + Text(verbatim: words)
            case .placeholder(let name): text + (phrase.arguments[name].map(value) ?? Text(verbatim: "{\(name)}"))
            }
        }
    }

    /// File text: the one way it is drawn.
    static func file(_ text: FileText) -> Text {
        switch text.form {
        case .quoted:
            // `display` is “…”: the isolate goes inside the quotes, around the value.
            let inner = String(text.display.dropFirst().dropLast())
            return Text(verbatim: "“" + isolateStart + inner + isolateEnd + "”").foregroundColor(.secondary)
        case .monospaced:
            return Text(verbatim: isolateStart + text.display + isolateEnd).font(.body.monospaced()).foregroundColor(.secondary)
        }
    }

    /// File text as a plain string (an alert's title): quoted, inside a first-strong isolate.
    static func isolated(_ text: FileText) -> String {
        text.form == .quoted ? "“" + isolateStart + String(text.display.dropFirst().dropLast()) + isolateEnd + "”"
                             : isolateStart + text.display + isolateEnd
    }

    /// One typed value.
    static func value(_ value: ReviewValue) -> Text {
        switch value {
        case .file(let text): return file(text)
        case .system(let text): return Text(verbatim: text.display)
        case .app(let app):
            if let name = app.name { return Text(verbatim: name.display) }
            return file(app.bundleID) + Text(verbatim: " ") + key(.addsNotInstalled).foregroundColor(.secondary)
        case .shortcut(let shortcut):
            switch shortcut.key {
            case .named(let name): return Text(verbatim: shortcut.modifiers + string(name))
            case .character(let character): return Text(verbatim: shortcut.modifiers + character)
            }
        case .host(let host): return Text(verbatim: isolateStart + host.display + isolateEnd).bold()
        case .count(let n): return Text(verbatim: number(n))
        case .deviceIDs(let vendor, let product): return Text(verbatim: String(format: "%04X:%04X", vendor, product))
        case .hex(let n): return Text(verbatim: String(format: "%04X", n))
        case .date(let date): return Text(verbatim: day(date, time: .shortened))
        case .mediaKey(let media): return key(.media(media))
        case .systemAction(let action): return key(.system(action))
        case .phrase(let inner): return phrase(inner)
        case .list(let values, let style):
            let separator: Text = switch style {
            case .comma: key(.listComma)
            case .dot: key(.listDot)
            case .plain: Text(verbatim: " ")
            }
            return values.enumerated().reduce(Text(verbatim: "")) { text, item in
                (item.offset == 0 ? text : text + separator) + self.value(item.element)
            }
        }
    }

    /// A line of values, separated by a space.
    static func line(_ values: ArraySlice<ReviewValue>) -> Text {
        values.enumerated().reduce(Text(verbatim: "")) { text, item in
            (item.offset == 0 ? text : text + Text(verbatim: "  ")) + value(item.element)
        }
    }

    /// True for a line that ends with "and N more": the view cuts the names before it and keeps it visible.
    static func endsWithAndMore(_ line: ReviewLine) -> Bool {
        if case .phrase(let phrase) = line.last, phrase.key == .addsAndMore { return true }
        return false
    }

    /// Plain text of a line for VoiceOver: what the line says, file text quoted as drawn.
    static func spoken(_ line: ReviewLine) -> String { line.map(spoken).joined(separator: " ") }

    static func spoken(_ phrase: ReviewPhrase) -> String {
        StageBText.pieces(phrase.key.rawValue, count: phrase.count).map { piece in
            switch piece {
            case .text(let words): words
            case .placeholder(let name): phrase.arguments[name].map(spoken) ?? ""
            }
        }.joined()
    }

    static func spoken(_ value: ReviewValue) -> String {
        switch value {
        case .file(let text): isolated(text)
        case .system(let text): text.display
        case .app(let app): app.name?.display ?? (app.bundleID.display + " " + string(.addsNotInstalled))
        case .shortcut(let shortcut):
            switch shortcut.key {
            case .named(let name): shortcut.modifiers + string(name)
            case .character(let character): shortcut.modifiers + character
            }
        case .host(let host): host.display
        case .count(let n): number(n)
        case .deviceIDs(let vendor, let product): String(format: "%04X:%04X", vendor, product)
        case .hex(let n): String(format: "%04X", n)
        case .date(let date): day(date, time: .shortened)
        case .mediaKey(let media): string(.media(media))
        case .systemAction(let action): string(.system(action))
        case .phrase(let inner): spoken(inner)
        case .list(let values, let style):
            values.map(spoken).joined(separator: style == .comma ? string(.listComma) : (style == .dot ? string(.listDot) : " "))
        }
    }
}

/// A review phrase or line as one plain string, for an `NSAlert` (file text quoted and isolated, as `ReviewInk` draws it).
public enum ReviewWords {
    /// "13 December 2026", for "Added on …".
    public static func addedOn(_ date: Date) -> String { ReviewInk.day(date, .long) }
    @MainActor public static func text(_ phrase: ReviewPhrase) -> String { ReviewInk.spoken(phrase) }
    @MainActor public static func text(_ line: ReviewLine?) -> String { line.map(ReviewInk.spoken) ?? "" }
}
