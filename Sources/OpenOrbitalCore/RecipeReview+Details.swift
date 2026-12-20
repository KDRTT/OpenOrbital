import Foundation

extension RecipeReview {
    /// An added recipe's details, read only (the General page's "Show Details…", docs/history/DESIGN-stage-B.md 3.1): the content
    /// of its add sheet, with "Added on …" under the intro, no file row, no trust note and one Done button (Escape and
    /// Return). Nothing on it approves anything. `addedOn`: the approval's date as the app formats it.
    public static func details(of recipe: ValidatedRecipe, addedOn: String, context: ReviewContext) -> RecipeReview {
        var lookups = context
        lookups.approved = { _ in nil }   // always the add sheet's content, never an update against itself
        var review = make(.recipe(recipe), source: .file(name: AppFolders.approvedName(recipe.id), arrival: .folder), context: lookups)
        review.headerLines.append([.phrase(ReviewPhrase(.detailsAddedOn, ["date": .system(.make(addedOn))]))])
        review.regions = review.regions.map { region in
            guard case .fileBox(var box) = region else { return region }
            box.fields.removeAll { $0.label == .fileFile }
            return .fileBox(box)
        }
        review.footnote = nil
        review.buttons = ReviewButtons(buttons: [.init(key: .done, role: .dismiss)], escape: .dismiss, defaultButton: .dismiss, confirmDelay: 0)
        review.keyboard = ReviewKeyboard(escape: .dismiss, returnKey: .dismiss, replyFieldTakesFirstEscape: false)
        return review
    }
}

extension RecipeReview {
    /// A refusal as the sheet says it, for the General page's problem rows (review F1): the table's sentence when it has
    /// one, else the check's code and the field (quoted, monospaced file text after an app word). Never the validator's
    /// finished English, which can hold a name the file chose.
    public static func refusalPhrase(_ error: RecipeError) -> ReviewPhrase { Builder.phrase(for: error) }

    /// A refusal known only by its code (a file that is not a plain file, could not be read, is a device recipe…).
    public static func refusalPhrase(code: String) -> ReviewPhrase {
        code == RecipeProblem.UnreadableCode.deviceRecipeLater ? ReviewPhrase(.refusedDeviceRecipeLater)
            : Builder.generic(code: code, path: nil, value: nil)
    }
}
