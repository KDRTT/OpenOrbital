import AppKit
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

/// `preview_screen` (docs/history/DESIGN-mcp.md 3.12): the device's renderer, sample data only.
@Suite struct ScreenPreviewTests {
    private static func layout(_ blocks: String) throws -> JSONValue {
        try JSONParser.parse(#"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise","app":"com.example.x","blocks":\#(blocks)}"#)
    }
    private func render(_ args: JSONObject, _ fixture: ApprovalFixture = ApprovalFixture(registry: HostServicesTests.builtIn())) async -> Result<JSONValue, BridgeError> {
        await HostServicesTests.services(fixture).answer(MCPCall(op: .previewRender, args: args))
    }
    private func code(_ args: JSONObject) async -> String? { if case .failure(let error) = await render(args) { error.code } else { nil } }
    private func picture(_ value: JSONValue) throws -> NSBitmapImageRep {
        let data = try #require(Data(base64Encoded: value["png"]?.stringValue ?? ""))
        return try #require(NSBitmapImageRep(data: data))
    }

    @Test func aLayoutIsDrawnAtBothScales() async throws {
        let file = try Self.layout(#"[{"kind":"action","keys":[1],"actions":{"1":"media:mute"},"labels":{"1":"Mute"}}]"#)
        let large = try await render(["layout": file]).get()
        #expect(large["width"] == 1280 && large["height"] == 300 && large["sampleData"] == true && large["problems"] == [])
        let rep = try picture(large)
        #expect(rep.pixelsWide == 1280 && rep.pixelsHigh == 300)
        let small = try picture(try await render(["layout": file, "scale": 1]).get())
        #expect(small.pixelsWide == 640 && small.pixelsHigh == 150)
        let pressed = try await render(["layout": file, "pressed": [1]]).get()
        #expect(pressed["png"] != large["png"])
    }

    /// Whatever the app knows, the picture is the same: the live blocks draw the sample.
    @Test @MainActor func liveBlocksShowTheSampleAndNothingOfTheUsers() async throws {
        let file = try Self.layout(#"[{"kind":"claude.chats","keys":[1,2,3,7,8,9]},{"kind":"claude.usageAndStatus","keys":[10,11]},{"kind":"claude.voice","keys":[6]}]"#)
        let checked = try LayoutValidator.read(file.serializedData(), device: "spaceMouseEnterprise")
        let state = ScreenPreview.state(Layout(id: "p", name: "", device: "spaceMouseEnterprise", app: "com.example.x", blocks: checked.file.blocks), pressed: [], registry: HostServicesTests.builtIn())
        #expect(state.sessions.map(\.title) == (1...6).map { "Sample chat \($0)" })
        #expect(state.media.title == "Sample song" && state.media.artwork == nil && state.usagePercent == 42)
        #expect(state.planName == nil && state.note.isEmpty && state.lockedAppName == nil && state.pinned.isEmpty && state.chatsNeedingYou == 0)
        let first = try await render(["layout": file]).get(), second = try await render(["layout": file]).get()
        #expect(first["png"] == second["png"])
    }

    @Test func aRecipesBlockIsDrawnWithoutAddingTheRecipe() async throws {
        let fixture = ApprovalFixture(registry: HostServicesTests.builtIn()), before = fixture.registry.allRecipes.count
        let recipe = try JSONParser.parse(ScanFixture.robotArm)
        let kind = try #require(try RecipeValidator.read(ScanFixture.robotArm, source: .user).app?.blocks.first)
        let size = try #require(kind.sizes.first)
        let drawn = try await render(["recipe": recipe, "block": ["kind": .string(kind.kind), "size": .int(size), "at": 4]], fixture).get()
        let empty = try await render(["layout": Self.layout("[]")], fixture).get()
        #expect(drawn["png"] != empty["png"])
        #expect(fixture.registry.allRecipes.count == before && fixture.settings.recipesApproved.isEmpty)
        #expect(await code(["recipe": recipe, "block": ["kind": "no.such", "size": 1]]) == "unknownBlock")
        #expect(await code(["recipe": recipe, "block": ["kind": .string(kind.kind), "size": .int(size), "at": 64]]) == "badArguments")
    }

    @Test func whatIsWrongIsSaid() async throws {
        let built = #"{"id":"b-a","size":1,"icon":{"source":"line:presentaton"},"text":{"label":"Show"}}"#
        let file = try Self.layout(#"[{"kind":"built","keys":[1],"built":\#(built)},{"kind":"nobody.block","keys":[2]}]"#)
        let reasons = try await render(["layout": file]).get()["problems"]?.arrayValue?.compactMap { $0["reason"]?.stringValue }
        #expect(Set(reasons ?? []) == ["unknownIcon", "unknownBlock"])
        #expect(await code(["layout": ["x": 1]]) == "invalidLayout")
        #expect(try await code(["layout": Self.layout("[]"), "device": "cadMouseProWireless"]) == "noScreen")
        #expect(try await code(["layout": Self.layout("[]"), "scale": 3]) == "badArguments")
        #expect(await code([:]) == "badArguments")
        #expect(try await code(["layout": Self.layout(#"[{"kind":"action","keys":[1],"actions":{"1":"open:http://x"}}]"#)]) == nil)
        #expect(try await code(["layout": Self.layout(#"[{"kind":"action","keys":[1],"actions":{"1":"open:file:///etc/hosts"}}]"#)]) == "invalidLayout")
    }

    @Test func aBlocksKeysFollowTheGrid() {
        #expect(ScreenPreview.keys(size: 3, at: 4) == [4, 5, 6] && ScreenPreview.keys(size: 2, at: 8) == [8, 9] && ScreenPreview.keys(size: 6, at: 5) == [4, 5, 6, 10, 11, 12])
        #expect(ScreenPreview.keys(size: 2, at: 3) == nil && ScreenPreview.keys(size: 3, at: 12) == nil && ScreenPreview.keys(size: 1, at: 64) == nil)
    }
}
