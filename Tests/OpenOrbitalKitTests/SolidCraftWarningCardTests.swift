import Foundation
import Testing
@testable import OpenOrbitalCore
@testable import OpenOrbitalSettingsUI

/// The settings' "SolidCraft is not connected" card (design W11/W12): when it shows, and what its link does.
struct SolidCraftWarningCardTests {
    @Test func itShowsOnlyWhileSolidCraftIsOpenButNotConnected() {
        for link in SolidCraftLink.allCases {
            #expect(SolidCraftWarningCard.shows(link) == (link == .notConnected), "\(link)")
        }
        #expect(SolidCraftWarningCard.shows(.notConnected, app: "io.tangencylabs.solidcraft"))
        #expect(!SolidCraftWarningCard.shows(.notConnected, app: "com.apple.dt.Xcode"), "only on SolidCraft's own page")
    }

    @Test func openSolidCraftAsksMacOSToOpenItAndNothingElse() {
        let asked = Box(), opened = Box()
        let opener = SolidCraftOpener(locate: { asked.add($0); return URL(fileURLWithPath: "/Applications/SolidCraft.app") },
                                      launch: { opened.add($0.path) })
        #expect(opener.open())
        #expect(asked.values == ["io.tangencylabs.solidcraft"] && opened.values == ["/Applications/SolidCraft.app"])
        let missing = SolidCraftOpener(locate: { _ in nil }, launch: { opened.add($0.path) })
        #expect(!missing.open() && opened.values.count == 1, "not installed: nothing is launched")
    }

    @Test func theCardsWordsAreTheDesignsKeys() throws {
        let file = try Data(contentsOf: Shipped.root.appendingPathComponent("Resources/Languages/en.core.openorbital-recipe"))
        let english = try #require((try JSONSerialization.jsonObject(with: file) as? [String: Any])?["texts"] as? [String: Any])
        #expect(english["settings.apps.solidcraft.notConnected.title"] as? String == "SolidCraft is not connected")
        #expect(english["settings.apps.solidcraft.openSolidCraft"] as? String == "Open SolidCraft")
        #expect((english["settings.apps.solidcraft.notConnected.fix"] as? String)?.contains("Preferences › 3D mouse › Advanced") == true)
        #expect(GuardedTexts.contains("settings.apps.solidcraft.notConnected.fix"))
    }
}

final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ value: String) { lock.lock(); list.append(value); lock.unlock() }
    var values: [String] { lock.lock(); defer { lock.unlock() }; return list }
}
