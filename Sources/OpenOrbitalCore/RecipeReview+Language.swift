import Foundation

// The review sheet for a language file (kind `language`): it cannot act, so it has no points; the sheet says which language,
// what it translates and how many texts, and which of them this version does not use (when the English is known).

extension Builder {
    func languageFacts(_ language: LanguageRecipe) -> [ReviewField] {
        var fields: [ReviewField] = []
        var languageLine: ReviewLine = [.file(.value(language.languageName)), .file(.identifier(language.language))]
        if language.rightToLeft { languageLine.append(.phrase(ReviewPhrase(.addsRightToLeft))) }
        fields.append(ReviewField(label: .addsLanguage, lines: [languageLine]))

        var english: [String: LanguageRecipe.Entry]?
        if language.isCore {
            fields.append(ReviewField(label: .addsTranslates, lines: [[.phrase(ReviewPhrase(.addsTranslatesCore))]]))
        } else if let target = context.loadedRecipe(language.translates), target.language == nil {
            fields.append(ReviewField(label: .addsTranslates, lines: [[.file(.value(target.recipe.header.name)),
                                                                       .file(.identifier(language.translates))]]))
            english = LanguageRecipe.english(of: target.recipe)
        } else {
            fields.append(ReviewField(label: .addsTranslates, lines: [[.file(.identifier(language.translates)),
                                                                       .phrase(ReviewPhrase(.addsTranslatesNotLoaded))]]))
        }

        if language.isCore { english = context.appTexts() }
        let count = language.texts.count
        var lines: [ReviewLine] = [[.phrase(ReviewPhrase(.addsTextCount, ["count": .count(count)]))]]
        if let english, !english.isEmpty {
            let unused = language.texts.keys.filter { english[$0] == nil }.sorted()
            if !unused.isEmpty {
                lines.append([.phrase(ReviewPhrase(.addsTextsUnused, ["count": .count(unused.count)]))] + Self.identifiers(unused))
            }
        }
        if language.isCore {
            let guarded = language.texts.keys.filter(GuardedTexts.contains).count
            if guarded > 0 { lines.append([.phrase(ReviewPhrase(.addsTextsGuarded, ["count": .count(guarded)]))]) }
        }
        let all = language.texts.keys.sorted().flatMap { textLines($0, language.texts[$0], old: nil, english: english) }
        // A file for one recipe can give a key another meaning ("Delete" for "Keep"): every text beside its original. A core
        // file has hundreds: the whole list opens on request.
        fields.append(Self.textField(.addsTexts, head: lines, all, inline: language.isCore ? 0 : .max))
        return fields
    }

    /// What an update of a language file changes: the new texts, the ones gone, and the old and new words of the others.
    func languageChanges(_ diff: RecipeDiff, approved: LanguageRecipe?, update: LanguageRecipe?) -> [ReviewField] {
        guard let approved, let update else { return [] }
        let english = update.isCore ? context.appTexts() : context.loadedRecipe(update.translates).map { LanguageRecipe.english(of: $0.recipe) }
        func field(_ label: ReviewKey, _ keys: [String]) -> ReviewField {
            guard !keys.isEmpty else { return ReviewField(label: label, lines: [[.phrase(ReviewPhrase(.diffNoChange))]]) }
            let lines = keys.flatMap { textLines($0, update.texts[$0], old: approved.texts[$0], english: english) }
            return Self.textField(label, head: [[.phrase(ReviewPhrase(.diffTextCount, ["count": .count(keys.count)]))] + Self.identifiers(keys)], lines,
                                  inline: update.isCore ? Self.inlineTexts : .max)
        }
        return [field(.diffAdded, diff.textsAdded), field(.diffRemoved, diff.textsRemoved), field(.diffChanged, diff.textsChanged)]
    }

    /// How many lines of a long list show before it is opened.
    static let inlineTexts = 12

    /// A field with a list of texts: all of them in place when there are few, else the first ones and the whole list to open.
    static func textField(_ label: ReviewKey, head: [ReviewLine], _ lines: [ReviewLine], inline: Int) -> ReviewField {
        guard lines.count > inline else { return ReviewField(label: label, lines: head + lines) }
        return ReviewField(label: label, lines: head + lines.prefix(inline),
                           more: ReviewMore(title: ReviewPhrase(.addsAllTexts, ["count": .count(lines.count)]), lines: lines))
    }

    /// One text, each of its plural forms on a line of its own, beside the text it replaces and, in an update, the words it
    /// had. `entry` nil: the update takes the text out. Nothing is cut below what a file may hold.
    func textLines(_ key: String, _ entry: LanguageRecipe.Entry?, old: LanguageRecipe.Entry?, english: [String: LanguageRecipe.Entry]?) -> [ReviewLine] {
        func forms(_ entry: LanguageRecipe.Entry?) -> [PluralCategory?: String] {
            switch entry {
            case .text(let text): [nil: text]
            case .plural(let forms): Dictionary(uniqueKeysWithValues: forms.map { (Optional($0.key), $0.value) })
            case nil: [:]
            }
        }
        let new = forms(entry), before = forms(old), original = forms(english?[key])
        let categories: [PluralCategory?] = [nil] + PluralCategory.allCases
        return categories.compactMap { form in
            let source = (original[form] ?? original[.other] ?? original[nil]).map { ReviewValue.file(.whole($0)) } ?? .file(.identifier(key))
            switch (new[form], before[form]) {
            case (let text?, let old?) where text != old:
                return [.phrase(ReviewPhrase(.diffTranslationChanged, ["text": .file(.whole(text)), "original": source, "old": .file(.whole(old))]))]
            case (let text?, _):
                return [.phrase(ReviewPhrase(original.isEmpty ? .addsTextByKey : .addsTranslationShown, ["text": .file(.whole(text)), "original": source]))]
            case (nil, let old?):
                return [.phrase(ReviewPhrase(.diffTranslationRemoved, ["old": .file(.whole(old)), "original": source]))]
            case (nil, nil): return nil
            }
        }
    }

    /// The `translations` an app or device recipe carries itself. They replace words the sheet quotes elsewhere, so a
    /// recipe can never bring one the sheet does not show: each language with its count; every text, beside the one it
    /// replaces, for the language Open Orbital is shown in now; for the others the first few, and the whole list to open
    /// (the user may change the language later). Nil without any.
    func ownTranslations(_ recipe: Recipe) -> ReviewField? {
        translationField(.addsTranslations, recipe.ownTranslations.sorted { $0.key < $1.key }.map { language, texts in
            (language, texts.mapValues(LanguageRecipe.Entry.text), [:])
        }, recipe: recipe)
    }

    /// What an update changes in them.
    func translationChanges(_ diff: RecipeDiff, approved: Recipe, update: Recipe) -> ReviewField? {
        translationField(.addsTranslations, diff.translationsChanged.map { change in
            let new = update.ownTranslations[change.language] ?? [:], old = approved.ownTranslations[change.language] ?? [:]
            let keys = Set(change.set).union(change.removed)
            func entries(_ texts: [String: String]) -> [String: LanguageRecipe.Entry] { texts.filter { keys.contains($0.key) }.mapValues { .text($0) } }
            return (change.language, entries(new), entries(old))
        }, recipe: update)
    }

    private func translationField(_ label: ReviewKey, _ languages: [(tag: String, new: [String: LanguageRecipe.Entry], old: [String: LanguageRecipe.Entry])],
                                  recipe: Recipe) -> ReviewField? {
        let english = LanguageRecipe.english(of: recipe), shown = LanguageTag.fallbacks(context.shownLanguage())
        var lines: [ReviewLine] = [], folded: [ReviewLine] = []
        for (tag, new, old) in languages where !new.isEmpty || !old.isEmpty {
            let removed = old.keys.filter { new[$0] == nil }.count
            var head: ReviewLine = [.file(.identifier(tag))]
            if !new.isEmpty { head.append(.phrase(ReviewPhrase(.addsTextCount, ["count": .count(new.count)]))) }
            if removed > 0 { head.append(.phrase(ReviewPhrase(.diffTranslationsRemoved, ["count": .count(removed)]))) }
            let texts = Set(new.keys).union(old.keys).sorted().flatMap { textLines($0, new[$0], old: old[$0], english: english) }
            if shown.contains(tag) {
                lines += [head] + texts
            } else {
                let names = new.keys.sorted().compactMap { if case .text(let text)? = new[$0] { text } else { nil } }
                lines.append(names.isEmpty ? head : head + Self.names(names))
                folded += [head] + texts
            }
        }
        guard !lines.isEmpty else { return nil }
        let more = folded.isEmpty ? nil : ReviewMore(title: ReviewPhrase(.addsAllTexts, ["count": .count(folded.count - folded.filter { $0.count > 1 }.count)]), lines: folded)
        return ReviewField(label: label, lines: lines, more: more)
    }

    /// The added language files in use that change this recipe's words, each text beside the one it replaces: also when the
    /// language file was approved first, so the recipe's own sheet never quotes words the user will not see.
    func overrides(of recipe: Recipe) -> ReviewField? {
        if case .language = recipe { return nil }
        let english = LanguageRecipe.english(of: recipe)
        let lines = context.overrides(recipe.header.id).sorted { $0.id < $1.id }.flatMap { file -> [ReviewLine] in
            let keys = file.texts.keys.filter { english[$0] != nil }.sorted()
            guard !keys.isEmpty else { return [] }
            return [[.phrase(ReviewPhrase(.addsOverridesFrom, ["name": .file(.value(file.name)), "language": .file(.quotedIdentifier(file.language))]))]]
                + keys.flatMap { textLines($0, file.texts[$0], old: nil, english: english) }
        }
        return lines.isEmpty ? nil : ReviewField(label: .addsOverrides, lines: lines)
    }

    /// Keys or ids from a file, monospaced, the first few and "and N more".
    static func identifiers(_ names: [String]) -> ReviewLine {
        if names.count <= allNamesUpTo { return [.list(names.map { .file(.identifier($0)) }, .comma)] }
        return [.list(names.prefix(shownNames).map { .file(.identifier($0)) }, .comma),
                .phrase(ReviewPhrase(.addsAndMore, ["count": .count(names.count - shownNames)]))]
    }
}
