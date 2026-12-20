import Foundation

// Text from outside on the review sheet (docs/history/DESIGN-stage-B.md 2.1, step B6). The sheet is the security boundary between
// a stranger's file and the user: every sentence on it is the app's, and a file's own text appears only as a value after
// an app word. These two types make that a property of the types: a value from a file can only be made by `FileText`'s
// one cleaning and cutting function, and can only be read back in the form the sheet draws it (quoted, or monospaced for
// a file name, a bundle id or a link). There is no way to get the raw text back out.

/// Text a file, an AI assistant or the user's file system supplied: cleaned, cut, and drawn only quoted (or monospaced).
///
/// The view draws every value in a first-strong isolate (U+2068 … U+2069) inside its quotes, so right-to-left text in a
/// value can never reorder the app's words around it; and with `Text(verbatim:)`: no Markdown, no link detection.
public struct FileText: Hashable, Sendable, CustomStringConvertible {
    /// How the sheet draws it.
    public enum Form: Hashable, Sendable {
        /// Inside “…”, in secondary colour, plain text (`Text(verbatim:)`): names, labels, versions, messages.
        case quoted
        /// Monospaced, no quotes: a file name, a bundle id, a link. Never sits where app text could.
        case monospaced
    }

    /// Where it was cut when it was too long.
    enum Cut { case end, middle, link }

    /// Names, labels, versions, authors, the summary (the contract's quote limit).
    public static let valueLimit = RecipeText.quoteLimit
    /// An assistant's own message (MCP design 3.13: at most 280 characters).
    public static let messageLimit = 280
    /// The name an assistant gives itself (MCP design 2.3: 64 characters).
    public static let clientLimit = 64
    /// A file name, cut in the middle so its extension stays visible.
    public static let fileNameLimit = 60
    /// A link, cut in the middle so its host and its end stay visible.
    public static let linkLimit = 80
    /// A bundle id or a settings key from the file.
    public static let identifierLimit = 40
    /// A link's host, and its path.
    public static let hostLimit = 40

    /// A host shown from its end: past `limit` characters it is cut at the start, at a label boundary when it can be,
    /// with "…" first ("…example.co.uk"), so the registrable part is what shows.
    static func hostTail(_ host: String, limit: Int) -> String {
        guard host.count > limit else { return host }
        var tail = String(host.suffix(limit))
        if !host.dropLast(limit).hasSuffix("."), let dot = tail.firstIndex(of: "."), tail.index(after: dot) < tail.endIndex {
            tail = String(tail[tail.index(after: dot)...])
        }
        return "…" + tail
    }

    /// The authority of a link as written (between "://" and the first "/", "?" or "#"); nil without "://".
    static func authority(of link: String) -> String? {
        guard let start = link.range(of: "://") else { return nil }
        let rest = link[start.upperBound...]
        return String(rest[..<(rest.firstIndex(where: { "/?#".contains($0) }) ?? rest.endIndex)])
    }

    public let form: Form
    /// The cleaned and cut text, without quotes. Internal on purpose: the sheet reads `display`.
    let shown: String
    /// True when the text was longer than its limit and "…" stands for the rest.
    public let wasCut: Bool
    /// True when characters the text rule refuses were replaced by U+FFFD.
    public let wasCleaned: Bool

    private init(form: Form, shown: String, wasCut: Bool, wasCleaned: Bool) {
        self.form = form; self.shown = shown; self.wasCut = wasCut; self.wasCleaned = wasCleaned
    }

    /// What the sheet draws: in quotes for `quoted`, as is for `monospaced`. The only way to read the text.
    public var display: String { form == .quoted ? "“" + shown + "”" : shown }
    public var description: String { display }

    // MARK: The makers (all go through `make`)

    /// A name, label, version, author, licence or summary: quoted, at most 40 characters.
    public static func value(_ raw: String) -> FileText { make(raw, form: .quoted, limit: valueLimit, cut: .end) }
    /// A translated text, or the text it replaces, quoted whole: as long as any text of a file may be (`RecipeValidator.maxText`).
    public static func whole(_ raw: String) -> FileText { make(raw, form: .quoted, limit: RecipeValidator.maxText, cut: .end) }
    /// An assistant's message: quoted, at most 280 characters (the sheet shows at most 4 lines).
    public static func message(_ raw: String) -> FileText { make(raw, form: .quoted, limit: messageLimit, cut: .end) }
    /// The name an assistant gives itself: quoted, at most 64 characters.
    public static func client(_ raw: String) -> FileText { make(raw, form: .quoted, limit: clientLimit, cut: .end) }
    /// A bundle id or settings key from the file: monospaced, at most 40 characters.
    public static func identifier(_ raw: String) -> FileText { make(raw, form: .monospaced, limit: identifierLimit, cut: .end) }
    /// A settings key from the file, shown quoted ("stored as “picoKeys”").
    public static func quotedIdentifier(_ raw: String) -> FileText { make(raw, form: .quoted, limit: identifierLimit, cut: .end) }
    /// A file name from the file system: monospaced, cut in the middle.
    public static func fileName(_ raw: String) -> FileText { make(raw, form: .monospaced, limit: fileNameLimit, cut: .middle) }
    /// A link from the file: monospaced. Never cut inside its host: the scheme, the host shown from its end (cut at its
    /// start past 40 characters), then the path cut at its end (40).
    public static func link(_ raw: String) -> FileText { make(raw, form: .monospaced, limit: linkLimit, cut: .link) }

    /// Two different links, each cut so that the place where they first differ shows: the site, then what is around that place.
    static func links(_ a: String, _ b: String) -> (FileText, FileText) {
        let same = zip(a, b).prefix { $0 == $1 }.count
        func around(_ link: String) -> FileText {
            let whole = self.link(link)
            let site = (authority(of: link)?.count ?? 0) + (link.range(of: "://").map { link.distance(from: link.startIndex, to: $0.upperBound) } ?? 0)
            guard whole.wasCut, same > site + hostLimit / 2 else { return whole }
            let start = link.index(link.startIndex, offsetBy: min(same, link.count) - 12)
            let head = String(link.prefix(site)), host = head.count > linkLimit ? "…" + head.suffix(hostLimit) : head
            let part = make(String(link[start...]), form: .monospaced, limit: hostLimit, cut: .end)
            return FileText(form: .monospaced, shown: host + "/…" + part.shown, wasCut: true, wasCleaned: whole.wasCleaned)
        }
        return (around(a), around(b))
    }

    /// The one cleaning and cutting function. NFC first; then every character the text rule refuses (controls, format
    /// and direction characters, line and paragraph separators, invisible fillers and variation selectors) and every
    /// unassigned code point becomes U+FFFD, so the text is on one line and hides nothing; then it is cut to `limit`
    /// Unicode scalars, never inside a character, with "…" where it was cut (spaces just before "…" dropped). Spaces
    /// stay otherwise: a label of 20 spaces and "Add Recipe" shows its spaces inside the quotes.
    static func make(_ raw: String, form: Form, limit: Int, cut: Cut) -> FileText {
        var cleanedAny = false
        let characters: [String] = raw.precomposedStringWithCanonicalMapping.map { character in
            var scalars = String.UnicodeScalarView()
            for scalar in character.unicodeScalars {
                if RecipeText.isRefused(scalar) || scalar.properties.generalCategory == .unassigned {
                    scalars.append("\u{FFFD}"); cleanedAny = true
                } else {
                    scalars.append(scalar)
                }
            }
            return String(scalars)
        }
        let total = characters.reduce(0) { $0 + $1.unicodeScalars.count }
        guard total > limit || cut == .link else { return FileText(form: form, shown: characters.joined(), wasCut: false, wasCleaned: cleanedAny) }
        let room = limit   // as `RecipeText.excerpt`: `limit` scalars, then "…"
        func take(_ list: [String], _ budget: Int) -> [String] {
            var out: [String] = [], used = 0
            for character in list {
                let size = character.unicodeScalars.count
                guard used + size <= budget else { break }
                out.append(character); used += size
            }
            return out
        }
        switch cut {
        case .link:
            let text = characters.joined()
            guard let schemeEnd = text.range(of: "://") else { return make(raw, form: form, limit: limit, cut: .end) }
            let afterScheme = text[schemeEnd.upperBound...]
            let hostEnd = afterScheme.firstIndex(where: { "/?#".contains($0) }) ?? afterScheme.endIndex
            let host = String(afterScheme[..<hostEnd]), rest = String(afterScheme[hostEnd...])
            let path = make(rest, form: form, limit: hostLimit, cut: .end).shown
            let shown = String(text[..<schemeEnd.upperBound]) + hostTail(host, limit: hostLimit) + path
            return FileText(form: form, shown: shown, wasCut: shown != text, wasCleaned: cleanedAny)
        case .end:
            // Trailing spaces before "…" are dropped (ruling 8): "Click …" reads as "Click…".
            let head = take(characters, room).joined().replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            return FileText(form: form, shown: head + "…", wasCut: true, wasCleaned: cleanedAny)
        case .middle:
            let head = take(characters, (room + 1) / 2)
            let tail = take(Array(characters.reversed()), room / 2).reversed()
            return FileText(form: form, shown: head.joined() + "…" + tail.joined(), wasCut: true, wasCleaned: cleanedAny)
        }
    }
}

/// A name the app got from macOS or from its own recipes: an app's name from Launch Services, a device's name, the name
/// printed on a key. Not the file's text, so it is drawn plain (no quotes); still cleaned and cut, as another app chose it.
public struct SystemText: Hashable, Sendable, CustomStringConvertible {
    let shown: String
    private init(shown: String) { self.shown = shown }

    public static let limit = RecipeText.quoteLimit

    /// Cleaned and cut as `FileText.value`, drawn without quotes. Internal: only the app's own tables make one (app
    /// names from the lookup, key labels from a loaded device recipe, the validator's codes); a name nobody knows is a
    /// `FileText`.
    static func make(_ raw: String) -> SystemText {
        let text = FileText.make(raw, form: .monospaced, limit: limit, cut: .end)
        return SystemText(shown: text.shown)
    }

    public var display: String { shown }
    public var description: String { shown }
}

/// An optional reply the user typed to an assistant (docs/history/DESIGN-stage-B.md 11.1): untrusted text that goes back to the
/// assistant as `{"fromUser": …}`, cleaned and cut like file text (at most 280 characters).
public struct ReviewReply: Hashable, Sendable {
    public static let limit = FileText.messageLimit
    /// The cleaned text, for the MCP server's `fromUser` field. Nothing on the sheet shows it.
    public let text: String

    /// Nil when nothing but spaces was typed.
    public init?(typed: String) {
        let cleaned = FileText.make(typed, form: .monospaced, limit: Self.limit, cut: .end).shown
        guard !cleaned.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        text = cleaned
    }
}
