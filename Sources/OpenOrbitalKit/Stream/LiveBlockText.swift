import Foundation
import OpenOrbitalCore

/// The texts of a live block: what its app sent, or the block's label and "–" while it sends nothing.
struct LiveBlockText: Equatable {
    var title: String
    /// The large text: the value with its unit; without a value, the line.
    var main: String?
    var line: String?

    init(label: String, show: StreamShow?, locale: Locale = .current) {
        guard let show else { title = label; main = "–"; line = nil; return }
        title = show.title ?? label
        let text = show.line.flatMap { $0.isEmpty ? nil : $0 }
        if let value = show.value {
            main = Self.number(value, locale: locale) + (show.unit.flatMap { $0.isEmpty ? nil : " " + $0 } ?? "")
            line = text
        } else {
            main = text
            line = nil
        }
    }

    /// At most 6 significant digits, never an exponent.
    static func number(_ value: Double, locale: Locale = .current) -> String {
        let format = NumberFormatter()
        format.locale = locale
        format.numberStyle = .decimal
        format.usesSignificantDigits = true
        format.maximumSignificantDigits = 6
        format.minimumSignificantDigits = 1
        return format.string(from: NSNumber(value: value == 0 ? 0 : value)) ?? "–"
    }
}
