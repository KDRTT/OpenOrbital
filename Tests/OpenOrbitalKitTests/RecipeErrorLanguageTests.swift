import Foundation
import Testing
@testable import OpenOrbitalCore

// Stage C: the recipe and layout refusals, the problem rows and the icon path problems go through the lookup. A made-up
// language is installed on a lookup of the test's own (`withTestLanguage`) for the length of one synchronous test and taken away again. The code and
// the path of a refusal never change; only the sentence does, and a value from a file is never filled in again.
struct RecipeErrorLanguageTests {
    @Test func refusalsAreTranslatedAndCodesAndPathsAreNot() {
        let table = LanguageTable(
            id: "lang.tq.core", language: "tq", languageName: "Testish",
            texts: [
                "error.recipe.read.missing": "TQ geen {field}.",
                "error.layout.read.missing": "TQ layout geen {field}.",
                "error.recipe.read.badValue": "TQ {field} {value} niet toegestaan.",
                "error.recipe.problem.missing": "TQ {name} weg.",
                "error.icon.path.badNumber": "TQ {text} is geen getal",
                "error.recipe.point.opens": "TQ {command} opent {thing}.",
            ],
            plurals: ["error.recipe.device.noFit": [.one: "TQ {full} past niet in {count} byte", .other: "TQ {full} past niet in {count} bytes"],
                      "error.recipe.device.noFitSigned": [.one: "TQ {count} byte met teken", .other: "TQ {count} bytes met teken"]])
        let missing = RecipeError.missing("blocks[0].label"), bad = RecipeError.badValue("id", "x{field}y")
        let device = RecipeError.badDevice("input.reports[0].axes[0].full", RecipeValidator.doesNotFit(128, size: 1, signed: false))
        let english = (missing.description, missing.description(for: .layout), bad.description,
                       RecipeProblem.missing(id: "a", name: "Arm").description, IconPath.Problem.badNumber("x").description,
                       SensitivePoint.opens(command: "a.b", thing: "c").description,
                       RecipeValidator.doesNotFit(2, size: 2, signed: true))
        #expect(english.0 == "The recipe has no blocks[0].label.")
        #expect(english.1 == "The layout has no blocks[0].label.")
        #expect(english.2 == "The recipe's id “x{field}y” is not allowed there.")
        #expect(english.3 == "“Arm”'s file is no longer in the Recipes folder. It is off.")
        #expect(english.4 == "“x” is not a number")
        #expect(english.5.hasSuffix(" opens c.") && english.5.contains("a.b"))
        #expect(english.6 == "2 does not fit 2 bytes with a sign")

        let translated = withTestLanguage(table) {
            (missing.description, missing.description(for: .layout), bad.description,
                              RecipeProblem.missing(id: "a", name: "Arm").description, IconPath.Problem.badNumber("x").description,
                              SensitivePoint.opens(command: "a.b", thing: "c").description,
                              RecipeValidator.doesNotFit(1, size: 1, signed: true), RecipeValidator.doesNotFit(128, size: 1, signed: false))
        }

        #expect(translated.0 == "TQ geen blocks[0].label.")
        #expect(translated.1 == "TQ layout geen blocks[0].label.")
        #expect(translated.2 == "TQ id “x{field}y” niet toegestaan.")      // a value is never filled again
        #expect(translated.3 == "TQ “Arm” weg.")
        #expect(translated.4 == "TQ “x” is geen getal")
        #expect(translated.5.hasPrefix("TQ ") && translated.5.hasSuffix(" opent c.") && translated.5.contains("a.b"))
        #expect(translated.6 == "TQ 1 byte met teken" && translated.7 == "TQ 128 past niet in 1 byte")
        #expect(missing.code == "missing" && missing.path == "blocks[0].label" && bad.code == "bad-value" && bad.path == "id")
        #expect(device.code == "bad-device" && device.path == "input.reports[0].axes[0].full")
    }
}
