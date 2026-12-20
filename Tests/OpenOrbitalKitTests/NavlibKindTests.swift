import Testing
import Foundation
@testable import OpenOrbitalKit

/// The driver bridge is a stub only when OPENORBITAL_NO_NAVLIB is exactly 1, and a release can never be one by accident.
struct NavlibKindTests {
    static var packageText: String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Package.swift")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @Test func theBridgeIsAStubOnlyWhenTheVariableIsExactlyOne() {
        // A normal run (on a Mac with the driver, no variable) is a real build.
        let asked = ProcessInfo.processInfo.environment["OPENORBITAL_NO_NAVLIB"] == "1"
        #expect(NavlibKind.isStub == asked)
        #expect(NavlibKind.name == (asked ? "stub" : "real"))
    }

    @Test func packageSwiftNeverLooksAtTheMacToChooseTheStub() {
        let text = Self.packageText
        #expect(!text.isEmpty)
        #expect(!text.contains("fileExists"), "the stub must not be chosen by a file-existence check")
        #expect(!text.contains("3DconnexionNavlib.framework"), "no check of the framework path")
        #expect(text.contains(#"environment["OPENORBITAL_NO_NAVLIB"] != "1""#))
    }

    @Test func theBuildScriptRefusesAStub() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = try String(contentsOf: root.appendingPathComponent("scripts/build.sh"), encoding: .utf8)
        #expect(build.contains("Navlib bridge: STUB") && build.contains("ALLOW_STUB"))
        let dmg = try String(contentsOf: root.appendingPathComponent("scripts/make-dmg.sh"), encoding: .utf8)
        #expect(dmg.contains("unset OPENORBITAL_NO_NAVLIB ALLOW_STUB"))
        #expect(!dmg.contains("ALLOW_STUB=1"))
    }
}
