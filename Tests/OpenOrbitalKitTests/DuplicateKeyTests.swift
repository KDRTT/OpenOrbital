import Foundation
import Testing
@testable import OpenOrbitalCore

/// Release review (2026-12-20), finding 1: a key named twice in one object. JSONSerialization keeps the first value, Python
/// and jq the last, so the GitHub check, a reviewer's tools and the app could each read another `run`. Every format the app
/// reads from outside refuses it, as a backup always did: recipes of every kind, screen files of both versions, and the
/// motion stream's lines.
struct DuplicateKeyTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/release-review")

    static func recipeError(_ data: Data) -> RecipeError? {
        do { _ = try RecipeValidator.read(data, source: .user); return nil } catch { return error as? RecipeError }
    }

    static func recipeError(_ text: String) -> RecipeError? { recipeError(Data(text.utf8)) }

    static func fixture(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }

    @Test func aRecipeWithARunTwiceIsRefusedWhicheverComesFirst() throws {
        // The reviewer's files: the Terminal keystroke first (the app read it) and last (Python read it).
        #expect(Self.recipeError(try Self.fixture("app/a36-dup-run.openorbital-recipe")) == .duplicateKey("commands[0].run"))
        #expect(Self.recipeError(try Self.fixture("app/a37-dup-run2.openorbital-recipe")) == .duplicateKey("commands[0].run"))
        #expect(Self.recipeError(try Self.fixture("app/a35-dup-json-key.openorbital-recipe")) == .duplicateKey("module"))
    }

    @Test func everyKindOfRecipeIsChecked() {
        // A key twice at the top, before the kind is even known.
        for kind in ["app", "device", "icons", "language", "macro"] {
            let text = #"{"format":"openorbital.recipe","kind":"\#(kind)","formatVersion":1,"formatVersion":1}"#
            #expect(Self.recipeError(text) == .duplicateKey("formatVersion"), "\(kind)")
        }
        // Deep inside: a language file's texts, an icon set's icons.
        let language = #"{"format":"openorbital.recipe","kind":"language","formatVersion":1,"id":"lang.nl","name":"N","texts":{"menu.quit":"a","menu.quit":"b"}}"#
        #expect(Self.recipeError(language) == .duplicateKey("texts.menu.quit"))
        let icons = #"{"format":"openorbital.recipe","kind":"icons","formatVersion":1,"id":"com.example.i","name":"I","icons":[{"name":"a"},{"name":"b","path":"M0 0","path":"M1 1"}]}"#
        #expect(Self.recipeError(icons) == .duplicateKey("icons[1].path"))
    }

    @Test func theSameKeyInTwoObjectsIsFine() throws {
        let data = RecipeFixture.data(RecipeFixture.base)
        #expect(Self.recipeError(data) == nil)
        // Every command has an `id` and a `run`: one per object is allowed.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.components(separatedBy: #""run""#).count > 2)
    }

    @Test func aKeyWrittenWithAnEscapeIsTheSameKey() {
        let text = #"{"format":"openorbital.recipe","kind":"app","formatVersion":1,"id":"com.example.t","name":"T","app":"com.example.t","module":"t","mod\u0075le":"u"}"#
        #expect(Self.recipeError(text) == .duplicateKey("module"))
    }

    @Test func thePathIsCutAndCleaned() throws {
        let long = String(repeating: "k", count: 100)
        let text = #"{"format":"openorbital.recipe","\#(long)":1,"\#(long)":2}"#
        let error = try #require(Self.recipeError(text))
        #expect(error.code == "duplicate-key")
        #expect(error.path == String(repeating: "k", count: 40) + "…")
        #expect(error.description == "The recipe names \(error.path!) twice in one object.")
    }

    @Test func aScreenFileOfEitherVersionIsChecked() {
        let one = #"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","keys":{"esc":"none","esc":"key:a@com.apple.Terminal"}}"#
        let two = #"{"format":"openorbital.layout","version":2,"device":"spaceMouseEnterprise","screens":[{"blocks":[],"blocks":[]}]}"#
        for (text, path) in [(one, "keys.esc"), (two, "screens[0].blocks")] {
            do {
                _ = try LayoutValidator.readFile(Data(text.utf8), device: "spaceMouseEnterprise", known: .init(commands: [], layers: [], blockKinds: []))
                Issue.record("read: \(path)")
            } catch let error as LayoutFile.ReadError {
                #expect(error.code == "duplicate-key" && error.path == path, "\(error)")
                #expect("\(error)" == "The layout names \(path) twice in one object.")
            } catch { Issue.record("\(error)") }
        }
    }

    @Test func theCommandLineCheckSaysSo() throws {
        let report = RecipeCheck.run(paths: ["a36"]) { _ in try? Self.fixture("app/a36-dup-run.openorbital-recipe") }
        #expect(report.status == 1)
        #expect(report.lines == ["a36: refused (code duplicate-key, path commands[0].run): The recipe names commands[0].run twice in one object."])
    }

    @Test func aStreamLineWithAKeyTwiceIsABadLine() throws {
        func refusal(_ line: String) -> StreamRefusal? {
            do { _ = try StreamDecoder.read(Data(line.utf8), version: 2); return nil } catch { return error as? StreamRefusal }
        }
        #expect(refusal(#"{"t":"show","kind":"robotarm.status","kind":"robotarm.grip"}"#) == StreamRefusal(code: "duplicate-key", field: "kind"))
        #expect(refusal(#"{"t":"hello","stream":2,"name":"A","profile":"axes","want":{"rate":30,"rate":60}}"#)
                == StreamRefusal(code: "duplicate-key", field: "want.rate"))
        // A name that is not the protocol's own never comes back.
        #expect(refusal(#"{"t":"show","kind":"robotarm.status","secret":1,"secret":2}"#) == StreamRefusal(code: "duplicate-key", field: nil))
        #expect(refusal(#"{"t":"show","t":"context","kind":"robotarm.status"}"#) == StreamRefusal(code: "duplicate-key", field: "t"))

        // In a session: a hello with a key twice is a hello error; later, a refused line with its notice (version 2).
        var fresh = StreamSession(recipe: try StreamSessionTests.app())
        #expect(fresh.receive(Data(#"{"t":"hello","stream":2,"name":"A","name":"B","profile":"axes"}"#.utf8), now: 0)
                == .close(.helloError(field: "name")))
        var s = try StreamNoticeTests.session()
        let (outcome, notices) = StreamNoticeTests.send(&s, #"{"t":"show","kind":"robotarm.status","title":"A","title":"B"}"#)
        #expect(outcome == .ignored(StreamRefusal(code: "duplicate-key", field: "title")))
        #expect(notices == [#"{"t":"refused","of":"show","code":"duplicate-key","field":"title","kind":"robotarm.status"}"#])
    }

    @Test func everyGuideSaysTheRule() throws {
        let guides = Self.folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs")
        for name in ["recipes/app.md", "recipes/device.md", "recipes/icons.md", "recipes/language.md", "recipes/screen.md", "recipes/backup.md", "motion-stream.md"] {
            let text = try String(contentsOf: guides.appendingPathComponent(name), encoding: .utf8)
            #expect(text.contains("`duplicate-key`"), "\(name)")
        }
    }
}
