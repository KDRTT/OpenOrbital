import Foundation

// A review sheet as plain text lines, for tests and logs only (step B6). The texts come from a lookup the caller passes
// (the tests load docs/STAGE-B-KEYS.md; stage C's language lookup will replace it), so the model never holds English.
// A key the lookup lacks shows as ⟨key⟩. File text shows as the sheet draws it: quoted, or as is for monospaced values.

enum ReviewText {
    /// The sheet, top to bottom. Marks: [!!] red, [!] orange, (i) grey info, none for a note; "NEW" for a new point.
    static func lines(_ review: RecipeReview, text: @escaping (String) -> String?) -> [String] {
        let r = Renderer(lookup: text)
        var out: [String] = []
        var title = "[\(review.symbol.rawValue)] " + r.key(review.title)
        if let queue = review.queue { title += "  (" + r.phrase(queue) + ")" }
        out.append(title)
        for line in review.headerLines { out.append(r.line(line)) }
        for region in review.regions {
            switch region {
            case .points(let group):
                if let header = group.header { out.append("## " + r.phrase(header)) }
                for row in group.rows {
                    let mark: String = switch row.mark { case .risky: "[!!] "; case .warning: "[!] "; case .info: "(i) "; case .none: "" }
                    let tag: String = row.isNew ? r.key(.updateNewTag).uppercased() + " " : ""
                    out.append(mark + tag + r.phrase(row.title))
                    for detail in row.details { out.append("    " + r.line(detail)) }
                }
            case .facts(let facts):
                out.append("## " + r.key(facts.header))
                for field in facts.fields { out += r.field(field) }
            case .screens(let screens):
                let display: String = screens.changes.displayKeys.isEmpty ? "none" : screens.changes.displayKeys.map { String($0) }.joined(separator: ",")
                let side: String = screens.changes.sideKeys.isEmpty ? "none" : screens.changes.sideKeys.joined(separator: ",")
                let captions: String = r.key(screens.nowCaption) + " / " + r.key(screens.proposedCaption)
                out.append("## " + captions + ": display keys " + display + "; side keys " + side)
            case .assistantMessage(let header, let message):
                out.append("┌ " + r.key(header))
                out.append("│ " + message.display)
            case .fileBox(let box):
                out.append("┌ " + r.key(box.header))
                for field in box.fields { for line in r.field(field) { out.append("│ " + line) } }
            case .refusal(let refusal):
                out.append(r.phrase(refusal.phrase))
                out.append(r.key(refusal.closing))
            case .reply(let reply):
                out.append(r.key(reply.label) + " [" + r.key(reply.placeholder) + "]")
            }
        }
        var buttons = review.buttons.buttons.map { button -> String in
            var name = r.key(button.key)
            if review.buttons.defaultButton == button.role { name = "[" + name + "]" }
            return "[" + name + "]"
        }
        if let note = review.footnote { buttons.insert(r.key(note), at: 0) }
        out.append(buttons.joined(separator: " "))
        let keys = review.keyboard
        var keyboard: String = "Escape: " + name(keys.escape, review, r) + ". Return: "
        keyboard += keys.returnKey.map { name($0, review, r) } ?? "nothing"
        keyboard += "."
        if let confirm = review.buttons.buttons.first(where: { $0.role == .confirm }) {
            keyboard += " " + r.key(confirm.key) + " after \(review.buttons.confirmDelay) s."
        }
        if keys.replyFieldTakesFirstEscape { keyboard += " First Escape in the reply field leaves the field." }
        out.append(keyboard)
        return out
    }

    private static func name(_ role: ReviewButtons.Role, _ review: RecipeReview, _ r: Renderer) -> String {
        review.buttons.buttons.first { $0.role == role }.map { r.key($0.key) } ?? role.rawValue
    }

    struct Renderer {
        let lookup: (String) -> String?

        func key(_ key: ReviewKey) -> String { lookup(key.rawValue) ?? "⟨\(key.rawValue)⟩" }

        func phrase(_ phrase: ReviewPhrase) -> String {
            var text = (phrase.count == 1 ? StageBText.singular[phrase.key.rawValue] : nil) ?? key(phrase.key)
            guard lookup(phrase.key.rawValue) != nil else {
                // A key the lookup lacks: its arguments after it, so a test still sees them.
                let args = phrase.arguments.keys.sorted().map { "\($0)=" + value(phrase.arguments[$0]!) }
                return args.isEmpty ? text : text + "{" + args.joined(separator: ", ") + "}"
            }
            // One pass over the template: a value that holds "{app}" is never filled in again.
            var out = ""
            while let open = text.firstIndex(of: "{") {
                out += text[..<open]
                guard let close = text[open...].firstIndex(of: "}") else { break }
                let name = String(text[text.index(after: open)..<close])
                out += phrase.arguments[name].map(value) ?? "{\(name)}"
                text = String(text[text.index(after: close)...])
            }
            return out + text
        }

        func value(_ value: ReviewValue) -> String {
            switch value {
            case .file(let text): text.display
            case .system(let text): text.display
            case .app(let app): app.name?.display ?? (app.bundleID.display + " " + key(.addsNotInstalled))
            case .shortcut(let shortcut):
                switch shortcut.key {
                case .named(let name): shortcut.modifiers + key(name)
                case .character(let character): shortcut.modifiers + character
                }
            case .host(let host): host.display
            case .count(let n): String(n)
            case .deviceIDs(let vendor, let product): String(format: "%04X:%04X", vendor, product)
            case .hex(let n): String(format: "%04X", n)
            case .date(let date): String(Backup.dateText(date).prefix(10))
            case .mediaKey(let media): key(.media(media))
            case .systemAction(let action): key(.system(action))
            case .phrase(let inner): phrase(inner)
            case .list(let values, let style):
                values.map { self.value($0) }.joined(separator: style == .comma ? key(.listComma) : (style == .dot ? key(.listDot) : " "))
            }
        }

        func line(_ line: ReviewLine) -> String { line.map { value($0) }.joined(separator: " ") }

        func field(_ field: ReviewField) -> [String] {
            let label = key(field.label)
            let indent = String(repeating: " ", count: label.count + 2)
            var out: [String] = []
            for (index, values) in field.lines.enumerated() { out.append((index == 0 ? label + ": " : indent) + line(values)) }
            if let more = field.more { out.append(indent + "▸ " + phrase(more.title)); out += more.lines.map { indent + "  " + line($0) } }
            return out
        }
    }
}
