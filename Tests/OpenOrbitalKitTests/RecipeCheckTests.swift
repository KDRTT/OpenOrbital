import Testing
import Foundation
@testable import OpenOrbitalCore

/// `OpenOrbital --validate-recipe`: the pure part (lines and exit status). The command itself only reads files and prints.
struct RecipeCheckTests {
    typealias F = RecipeFixture
    typealias D = DeviceFixture

    /// A fake file system: the paths given here exist, every other path can't be read.
    func run(_ files: [String: Data], _ paths: [String]) -> RecipeCheck.Report {
        RecipeCheck.run(paths: paths) { files[$0] }
    }

    @Test func aValidAppRecipeIsOk() {
        let report = run(["a.openorbital-recipe": F.data(F.base)], ["a.openorbital-recipe"])
        #expect(report.status == 0)
        #expect(report.lines.first == "a.openorbital-recipe: ok (kind app, id com.example.robot, 0 sensitive points)")
        #expect(report.lines.count == 1)
    }

    @Test func aValidDeviceRecipeIsOk() {
        let report = run(["d.openorbital-recipe": F.data(D.base)], ["d.openorbital-recipe"])
        #expect(report.status == 0)
        #expect(report.lines.first?.hasPrefix("d.openorbital-recipe: ok (kind device, id ") == true)
    }

    @Test func aRefusedRecipeNamesCodePathAndSentence() throws {
        var recipe = F.base
        recipe["id"] = "Bad Id"
        let report = run(["x": F.data(recipe)], ["x"])
        #expect(report.status == 1)
        #expect(report.lines.count == 1)
        let line = try #require(report.lines.first)
        #expect(line.hasPrefix("x: refused (code bad-id, path id): "))
        #expect(line.contains("is not a recipe id"))
    }

    @Test func aRefusalForTheWholeFileHasNoPath() {
        let report = run(["x": Data("not json".utf8)], ["x"])
        #expect(report.status == 1)
        #expect(report.lines == ["x: refused (code not-json, path -): This recipe is not a JSON object."])
    }

    @Test func aFileIsCheckedAsAUserRecipe() {
        var recipe = F.base
        recipe["id"] = "openorbital.mine"      // reserved for the recipes that come with the app
        let report = run(["x": F.data(recipe)], ["x"])
        #expect(report.status == 1)
        #expect(report.lines.first?.contains("code reserved-id") == true)
    }

    @Test func aMissingFileIsUnreadableAndGivesStatusTwo() {
        let report = run([:], ["nowhere.openorbital-recipe"])
        #expect(report.status == 2)
        #expect(report.lines.count == 1 && report.lines[0].hasPrefix("nowhere.openorbital-recipe: unreadable"))
    }

    @Test func noFileIsAUsageError() {
        let report = run([:], [])
        #expect(report.status == 2)
        #expect(report.lines == [RecipeCheck.usage])
    }

    @Test func oneRefusedFileGivesStatusOneAndEveryFileHasItsLine() {
        var bad = F.base
        bad["kind"] = "robot"
        let report = run(["good": F.data(F.base), "bad": F.data(bad)], ["good", "bad", "good"])
        #expect(report.status == 1)
        #expect(report.lines.count == 3)
        #expect(report.lines[0].hasPrefix("good: ok") && report.lines[1].hasPrefix("bad: refused (code unknown-kind, path kind)") && report.lines[2].hasPrefix("good: ok"))
    }

    @Test func anUnreadableFileBeatsARefusedOne() {
        var bad = F.base
        bad["kind"] = "robot"
        #expect(run(["bad": F.data(bad)], ["bad", "gone"]).status == 2)
    }

    @Test func sensitivePointsAreListedBelowTheFile() {
        var recipe = F.base
        F.command(["run": "key:cmd+q@com.apple.finder"])(&recipe)
        let report = run(["s": F.data(recipe)], ["s"])
        #expect(report.status == 0)
        #expect(report.lines.count == 2)
        #expect(report.lines[0] == "s: ok (kind app, id com.example.robot, 1 sensitive point)")
        #expect(report.lines[1].hasPrefix("    robot.x sends ") && report.lines[1].hasSuffix(" to com.apple.finder."))
    }

    @Test func everyFixtureFileOnDiskIsOk() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes")
        let paths = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix("." + RecipeValidator.fileExtension) }.map { folder.appendingPathComponent($0).path }
        #expect(!paths.isEmpty)
        let report = RecipeCheck.run(paths: paths) { FileManager.default.contents(atPath: $0) }
        #expect(report.status == 0, "\(report.lines)")
    }

    @Test func aPathIsPrintedCleanedAndCut() {
        let long = String(repeating: "a", count: 500) + ".openorbital-recipe"
        let line = run([:], ["bad\u{202E}name\u{0007}", long]).lines
        #expect(!RecipeText.breaksRule(line.joined()))
        #expect(line[0].hasPrefix("bad\u{FFFD}name\u{FFFD}: unreadable"))
        #expect(line[1].count < 300 && line[1].contains("…"))
    }

    @Test func onlyARegularFileIsRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recipecheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.openorbital-recipe")
        try F.data(F.base).write(to: file)
        let link = folder.appendingPathComponent("link.openorbital-recipe")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(RecipeCheck.readRegularFile(file.path) != nil)
        #expect(RecipeCheck.readRegularFile(link.path) == nil)          // a symbolic link, though its target is a regular file
        #expect(RecipeCheck.readRegularFile(folder.path) == nil)        // a folder
        #expect(RecipeCheck.readRegularFile(folder.appendingPathComponent("nope").path) == nil)
        let report = RecipeCheck.run(paths: [link.path]) { RecipeCheck.readRegularFile($0) }
        #expect(report.status == 2)
    }

    @Test func aValidLayoutFileIsCheckedByTheLayoutValidator() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/recipes/layout-1-example.openorbital-layout")
        let data = try Data(contentsOf: url)
        let report = run(["l": data], ["l"])
        #expect(report.status == 0, "\(report.lines)")
        #expect(report.lines.first?.hasPrefix("l: ok (kind layout, device spaceMouseEnterprise, ") == true)
    }

    @Test func aBadLayoutFileIsRefusedWithCodeAndPath() throws {
        let object: [String: Any] = ["format": "openorbital.layout", "version": 1, "device": "spaceMouseEnterprise", "blocks": "no"]
        let report = run(["l": try JSONSerialization.data(withJSONObject: object)], ["l"])
        #expect(report.status == 1)
        #expect(report.lines.count == 1 && report.lines[0].hasPrefix("l: refused (code "))
        #expect(report.lines[0].contains("path blocks"), "\(report.lines)")
    }

    @Test func aLayoutFileWithoutADeviceIsRefused() throws {
        let object: [String: Any] = ["format": "openorbital.layout", "version": 1]
        let report = run(["l": try JSONSerialization.data(withJSONObject: object)], ["l"])
        #expect(report.status == 1)
    }
}
