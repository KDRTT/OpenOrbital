import AppKit

/// Fits a chat title into a small tile: the largest font that shows the whole title, wrapped at word boundaries
/// (long words are also broken after "/", "-", "_" and ".", and by letters only as a last resort), with the lines balanced
/// so they look even. Only when nothing fits does it shrink to the smallest size and end the last line with "…".
public enum TitleFitter {
    public struct Result: Equatable {
        public var lines: [String]
        public var fontSize: CGFloat
        public var lineHeight: CGFloat
        public var truncated: Bool
    }

    public static let sizes: [CGFloat] = [17, 16, 15, 14, 13, 12, 11]

    public static func lineHeight(for size: CGFloat) -> CGFloat { (size * 1.22).rounded(.up) }

    private struct Token { var text: String; var spaceBefore: Bool }

    public static func fit(_ title: String, width: CGFloat, height: CGFloat) -> Result {
        let clean = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for size in sizes {
            let measure = measurer(size)
            let lineHeight = lineHeight(for: size)
            let tokens = tokenize(clean, width: width, measure: measure)
            let lines = wrap(tokens, width: width, measure: measure)
            if CGFloat(lines.count) * lineHeight <= height {
                return Result(lines: balance(tokens, lines: lines.count, width: width, measure: measure),
                              fontSize: size, lineHeight: lineHeight, truncated: false)
            }
        }
        let size = sizes.last!, measure = measurer(size), lineHeight = lineHeight(for: size)
        let maxLines = max(1, Int(height / lineHeight))
        var lines = wrap(tokenize(clean, width: width, measure: measure), width: width, measure: measure)
        if lines.count > maxLines {
            var last = lines[maxLines - 1] + " " + lines[maxLines...].joined(separator: " ")
            while measure(last + "…") > width, !last.isEmpty { last.removeLast() }
            lines = Array(lines[..<(maxLines - 1)]) + [last.trimmingCharacters(in: .whitespaces) + "…"]
        }
        return Result(lines: lines, fontSize: size, lineHeight: lineHeight, truncated: true)
    }

    private static func measurer(_ size: CGFloat) -> (String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]
        return { ($0 as NSString).size(withAttributes: attributes).width }
    }

    /// Words, with words wider than the tile split into pieces.
    private static func tokenize(_ text: String, width: CGFloat, measure: (String) -> CGFloat) -> [Token] {
        var tokens: [Token] = []
        for word in text.split(separator: " ").map(String.init) {
            var first = true
            for piece in split(word, width: width, measure: measure) {
                tokens.append(Token(text: piece, spaceBefore: first && !tokens.isEmpty)); first = false
            }
        }
        return tokens
    }

    private static func split(_ word: String, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        if measure(word) <= width { return [word] }
        var parts: [String] = [], current = ""
        for character in word {                                   // break after / - _ .
            current.append(character)
            if "/-_.".contains(character) { parts.append(current); current = "" }
        }
        if !current.isEmpty { parts.append(current) }
        return parts.flatMap { part -> [String] in
            guard measure(part) > width else { return [part] }
            var pieces: [String] = [], run = ""                    // last resort: by letters
            for character in part {
                if measure(run + String(character)) > width, !run.isEmpty { pieces.append(run); run = "" }
                run.append(character)
            }
            if !run.isEmpty { pieces.append(run) }
            return pieces
        }
    }

    private static func wrap(_ tokens: [Token], width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        var lines: [String] = [], line = ""
        for token in tokens {
            let candidate = line.isEmpty ? token.text : line + (token.spaceBefore ? " " : "") + token.text
            if measure(candidate) <= width || line.isEmpty { line = candidate }
            else { lines.append(line); line = token.text }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    /// The same number of lines, but as narrow as possible, so two lines come out about equally long.
    private static func balance(_ tokens: [Token], lines: Int, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        guard lines > 1 else { return wrap(tokens, width: width, measure: measure) }
        var low = tokens.map { measure($0.text) }.max() ?? 0, high = width
        for _ in 0..<12 {
            let middle = (low + high) / 2
            if wrap(tokens, width: middle, measure: measure).count <= lines { high = middle } else { low = middle }
        }
        return wrap(tokens, width: high, measure: measure)
    }

    /// One line that must fit `width`: the largest size from `sizes` in which it fits, else the smallest size with "…".
    public static func singleLine(_ text: String, width: CGFloat, sizes: [CGFloat] = [13, 12, 11, 10],
                                  weight: NSFont.Weight = .regular) -> (text: String, size: CGFloat) {
        func measure(_ string: String, _ size: CGFloat) -> CGFloat {
            (string as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
        }
        for size in sizes where measure(text, size) <= width { return (text, size) }
        let size = sizes.last!
        var cut = text
        while !cut.isEmpty, measure(cut + "…", size) > width { cut.removeLast() }
        return (cut.trimmingCharacters(in: .whitespaces) + "…", size)
    }
}
