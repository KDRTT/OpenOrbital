import Foundation

/// A CLDR plural category (cardinal).
public enum PluralCategory: String, Sendable, CaseIterable, Hashable, Codable {
    case zero, one, two, few, many, other
}

/// The CLDR operands of a number, as the plural rules read them: `i` (the integer digits), `v` (how many fraction digits
/// are shown) and whether the fraction is zero. The sign is dropped. An integer part longer than 18 digits keeps its last
/// 18 digits (enough for every `%` the rules use) and is marked `isHuge`.
public struct PluralOperands: Sendable, Hashable {
    public let i: UInt64
    public let v: Int
    public let fractionIsZero: Bool
    public let isHuge: Bool

    public init(_ value: Int) {
        i = UInt64(value.magnitude)
        v = 0
        fractionIsZero = true
        isHuge = false
    }

    /// A number as written ("1.50" has v = 2); nil for anything but `-?digits(.digits)?`.
    public init?(_ text: String) {
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "-" || scalars.first == "+" { scalars.removeFirst() }
        let dot = scalars.firstIndex(of: ".")
        let whole = scalars[..<(dot ?? scalars.endIndex)]
        let fraction = dot.map { scalars[($0 + 1)...] } ?? []
        let isDigit: (Unicode.Scalar) -> Bool = { ("0"..."9").contains($0) }
        guard !whole.isEmpty, whole.allSatisfy(isDigit), dot == nil || !fraction.isEmpty, fraction.allSatisfy(isDigit)
        else { return nil }
        let digits = whole.drop(while: { $0 == "0" })
        isHuge = digits.count > 18
        i = digits.suffix(18).reduce(UInt64(0)) { $0 * 10 + UInt64($1.value - 48) }
        v = fraction.count
        fractionIsZero = fraction.allSatisfy { $0 == "0" }
    }

    /// A Double as Swift writes it (1.5 → "1.5"); nil for infinity, NaN and exponents.
    public init?(_ value: Double) {
        guard value.isFinite else { return nil }
        if value == value.rounded(), value.magnitude < 1e15 { self.init(Int(value)); return }
        self.init("\(value)")
    }

    /// True when the number is exactly `k` (n = k).
    func isExactly(_ k: UInt64) -> Bool { !isHuge && fractionIsZero && i == k }
}

/// The plural rule families the app knows (docs/history/DESIGN-languages.md, "Plurals"; CLDR cardinal rules). A language file
/// names its family; a language whose rules are none of these needs a new family here.
public enum PluralFamily: String, Sendable, CaseIterable, Hashable, Codable {
    /// en, nl, de, sv, da, no, it, es, pt-PT, el, …: one (i = 1 and v = 0), other.
    case oneOther = "one-other"
    /// fr, pt-BR: one (i = 0,1), many (millions), other.
    case french
    /// ja, zh, ko, th, vi, id: other.
    case none
    /// ru, uk, be: one, few, many, other.
    case eastSlavic = "east-slavic"
    /// pl: one, few, many, other.
    case polish
    /// cs, sk: one, few, many (decimals), other.
    case czech
    /// ar: zero, one, two, few, many, other.
    case arabic

    /// The categories a translation of a plural entry must give, exactly.
    public var categories: [PluralCategory] {
        switch self {
        case .oneOther: [.one, .other]
        case .french: [.one, .many, .other]
        case .none: [.other]
        case .eastSlavic, .polish, .czech: [.one, .few, .many, .other]
        case .arabic: [.zero, .one, .two, .few, .many, .other]
        }
    }

    /// True for a form that always means one number (0, 1 or 2), so its text may say it in words: "één icoon". In Russian
    /// `one` is also 21, in French also 0: there the text needs the number.
    public func meansOneNumber(_ category: PluralCategory) -> Bool {
        switch (self, category) {
        case (.oneOther, .one), (.polish, .one), (.czech, .one), (.arabic, .zero), (.arabic, .one), (.arabic, .two): true
        default: false
        }
    }

    /// The families that fit a language, nil for a language this version knows nothing about (any family passes then).
    /// `pt` alone may follow Brazil or Portugal.
    static func families(of tag: String) -> [PluralFamily]? {
        let parts = tag.split(separator: "-").map(String.init)
        switch parts.first ?? "" {
        case "pt": return parts.contains("PT") ? [.oneOther] : parts.contains("BR") ? [.french] : [.french, .oneOther]
        case "fr": return [.french]
        case "en", "nl", "de", "sv", "da", "no", "nb", "nn", "it", "es", "ca", "el", "fi", "et", "hu", "tr", "bg", "af", "eu", "gl": return [.oneOther]
        case "ja", "zh", "ko", "th", "vi", "id", "ms", "my", "lo", "km": return [PluralFamily.none]
        case "ru", "uk", "be": return [.eastSlavic]
        case "pl": return [.polish]
        case "cs", "sk": return [.czech]
        case "ar": return [.arabic]
        default: return nil
        }
    }

    public func category(_ count: Int) -> PluralCategory { category(PluralOperands(count)) }

    public func category(_ n: PluralOperands) -> PluralCategory {
        let i10 = n.i % 10, i100 = n.i % 100
        let integer = n.v == 0
        switch self {
        case .oneOther:
            return n.i == 1 && !n.isHuge && integer ? .one : .other
        case .french:
            if !n.isHuge && n.i <= 1 { return .one }
            return integer && n.i % 1_000_000 == 0 ? .many : .other
        case .none:
            return .other
        case .eastSlavic:
            guard integer else { return .other }
            if i10 == 1 && i100 != 11 { return .one }
            if (2...4).contains(i10) && !(12...14).contains(i100) { return .few }
            return .many
        case .polish:
            guard integer else { return .other }
            if n.i == 1 && !n.isHuge { return .one }
            if (2...4).contains(i10) && !(12...14).contains(i100) { return .few }
            return .many
        case .czech:
            guard integer else { return .many }
            if n.isHuge { return .other }
            if n.i == 1 { return .one }
            return (2...4).contains(n.i) ? .few : .other
        case .arabic:
            if n.isExactly(0) { return .zero }
            if n.isExactly(1) { return .one }
            if n.isExactly(2) { return .two }
            guard n.fractionIsZero else { return .other }
            if (3...10).contains(i100) { return .few }
            if (11...99).contains(i100) { return .many }
            return .other
        }
    }
}
