import SwiftUI
import OpenOrbitalCore

/// The layout direction a language is written in: right to left for Arabic and Hebrew, else left to right. Only Open
/// Orbital's own windows follow it; the device's screen is never flipped.
@MainActor
public func languageLayoutDirection(_ strings: Strings = .shared) -> LayoutDirection {
    strings.isRightToLeft ? .rightToLeft : .leftToRight
}

/// The direction of a window where the user approves something (the review sheet, the import sheet, the backups): that of
/// its own texts, which an added language file never changes (`GuardedTexts`).
@MainActor
public func guardedLayoutDirection(_ strings: Strings = .shared) -> LayoutDirection {
    strings.guardedTextsAreRightToLeft ? .rightToLeft : .leftToRight
}

/// For a window's root view (docs/history/DESIGN-languages.md, "Changing language without a restart"): the view is built again
/// when the language changes, and the layout direction follows the language. Used at the roots only, so a view below
/// needs nothing of its own.
private struct LanguageRoot: ViewModifier {
    @StateObject private var language: StringsRevision
    private let strings: Strings
    private let guarded: Bool

    init(_ strings: Strings, guarded: Bool) {
        self.strings = strings
        self.guarded = guarded
        _language = StateObject(wrappedValue: StringsRevision(strings))
    }

    func body(content: Content) -> some View {
        content
            .id(language.revision)
            .environment(\.layoutDirection, guarded ? guardedLayoutDirection(strings) : languageLayoutDirection(strings))
    }
}

extension View {
    /// Builds this view again in the new language when it changes, and sets the layout direction (a window's root).
    public func languageRoot(_ strings: Strings = .shared) -> some View { modifier(LanguageRoot(strings, guarded: false)) }

    /// The root of a window where the user approves something.
    public func guardedLanguageRoot(_ strings: Strings = .shared) -> some View { modifier(LanguageRoot(strings, guarded: true)) }
}
