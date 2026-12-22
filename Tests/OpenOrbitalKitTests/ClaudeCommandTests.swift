import Testing
@testable import OpenOrbitalKit
@testable import OpenOrbitalCore

struct ClaudeCommandTests {
    @Test func identifiersAreUnique() {
        let ids = ClaudeCommands.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func identifiersFollowTheNavlibRule() {
        for command in ClaudeCommands.all {
            #expect(ClaudeCommands.isValidIdentifier(command.id), "bad id \(command.id)")
        }
        #expect(ClaudeCommands.isValidIdentifier(ClaudeCommands.actionSetID))
        #expect(!ClaudeCommands.isValidIdentifier("claude new chat"))
        #expect(!ClaudeCommands.isValidIdentifier("claude/new"))
        #expect(!ClaudeCommands.isValidIdentifier(""))
        #expect(!ClaudeCommands.isValidIdentifier("claudé"))
    }

    @Test func fitsTheTwelveFunctionKeys() {
        #expect(ClaudeCommands.all.count <= 12)
    }

    @Test func releasedIdentifiersNeverChange() {
        // These ids are stored in users' 3DxWare key assignments.
        #expect(ClaudeCommands.all.map(\.id) == [
            "claude.newchat", "claude.sidebar", "claude.search",
            "claude.send", "claude.accept", "claude.stop", "claude.lock", "claude.usage",
        ])
        #expect(ClaudeCommands.actionSetID == "claude.set")

        // The public identifiers of the file formats, the stream and the settings (maintainer's decision, 2026-12-20: they
        // stay as they are; docs/recipes/README.md, "Stable names"). Users' files and settings store them.
        #expect([DeviceKind.spaceMouseEnterprise, .spaceMouseWireless, .cadMouseProWireless, .other].map(\.settingsKey)
                == ["spaceMouseEnterprise", "spaceMouseWireless", "cadMouseProWireless", "other"])
        #expect(DeviceDrivers.all.map(\.name) == ["tdx-enterprise", "tdx-cadmouse", "tdx-receiver"])
        #expect(SystemAction.allCases.map(\.rawValue) == ["lockMac", "sleepDisplay", "handBack"])
        #expect(MediaKey.allCases.map(\.rawValue) == ["playPause", "next", "previous", "volumeUp", "volumeDown", "mute"])
        #expect(RecipeValidator.builtInProviders == ["claude", "music", "solidcraft"])
        #expect(Block.reservedKinds == ["action", "built"])
        #expect(StreamAxis.allCases.map(\.rawValue) == ["x", "y", "z", "rx", "ry", "rz"])
        #expect(StreamTone.allCases.map(\.rawValue) == ["neutral", "go", "warn", "alert", "gold"])
        #expect(StreamHello.Profile.allCases.map(\.rawValue) == ["axes", "navigation"])
        #expect(Set(RecipeCheck.builtInRecipes().filter { $0.language == nil }.map(\.id)) == [
            "openorbital.claude", "openorbital.music", "openorbital.solidcraft", "openorbital.cad-icons",
            "openorbital.spacemouse-enterprise", "openorbital.spacemouse-wireless", "openorbital.cadmouse-pro-wireless",
        ])
        #expect(Set(RecipeCheck.builtInRecipes().compactMap(\.app).map(\.module)) == ["claude", "music", "solidcraft"])
    }

    @Test func lockLabelShowsTheNextAction() {
        #expect(ClaudeCommands.commands(locked: false).first { $0.id == ClaudeCommands.lockID }?.label == "Lock display")
        #expect(ClaudeCommands.commands(locked: true).first { $0.id == ClaudeCommands.lockID }?.label == "Unlock display")
        #expect(ClaudeCommands.commands(locked: true).count == ClaudeCommands.all.count)
    }

    @Test func usageTileShowsThePercentage() throws {
        #expect(ClaudeCommands.commands(locked: false, usagePercent: 63).last?.label == "Usage 63%")
        #expect(ClaudeCommands.commands(locked: false).last?.label == "Usage")
        #expect(try #require(IconRenderer.usagePNG(percent: 63)).starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(IconRenderer.usagePNG(percent: nil) != nil)
        #expect(IconRenderer.usagePNG(percent: 250) != nil)  // clamped, never crashes
    }

    @Test func lookupByID() {
        #expect(ClaudeCommands.command(withID: "claude.send")?.label == "Send")
        #expect(ClaudeCommands.command(withID: "nope") == nil)
    }

    @Test func iconRendersAsPNG() throws {
        let data = try #require(IconRenderer.png(glyph: "+"))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }
}

struct FocusPolicyTests {
    let config = HelperConfiguration.default

    @Test func claimsWhenTargetIsInFront() {
        #expect(FocusPolicy.decide(frontmostBundleID: "com.anthropic.claudefordesktop", isHolding: false, configuration: config) == .claim)
        #expect(FocusPolicy.decide(frontmostBundleID: "com.anthropic.claudefordesktop", isHolding: true, configuration: config) == .claim)
    }

    @Test func keepsTheSessionWhileTheSettingsAreOpen() {
        #expect(FocusPolicy.decide(frontmostBundleID: "com.3dconnexion.driver.helper", isHolding: true, configuration: config) == .keep)
        #expect(FocusPolicy.decide(frontmostBundleID: "com.apple.systempreferences", isHolding: true, configuration: config) == .keep)
    }

    @Test func settingsAloneDoNotClaim() {
        #expect(FocusPolicy.decide(frontmostBundleID: "com.3dconnexion.driver.helper", isHolding: false, configuration: config) == .release)
    }

    @Test func releasesForOtherApps() {
        #expect(FocusPolicy.decide(frontmostBundleID: "com.apple.finder", isHolding: true, configuration: config) == .release)
        #expect(FocusPolicy.decide(frontmostBundleID: nil, isHolding: true, configuration: config) == .release)
    }

    @Test func holdAlwaysKeepsTheSessionForEveryApp() {
        var held = config
        held.holdAlways = true
        #expect(FocusPolicy.decide(frontmostBundleID: "com.apple.finder", isHolding: false, configuration: held) == .claim)
        #expect(FocusPolicy.decide(frontmostBundleID: "com.apple.finder", isHolding: true, configuration: held) == .keep)
        #expect(FocusPolicy.decide(frontmostBundleID: nil, isHolding: true, configuration: held) == .keep)
    }
}
