import Foundation
import Testing
@testable import OpenOrbitalSettingsUI

/// The text a user copies to connect an assistant must work as it is, also when the app sits in a folder with a space,
/// a quote or a dollar sign in its name.
struct AssistantSetupTests {
    static let paths = ["/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp",
                        "/Users/a b/it's $HOME `x` \"q\"\\/OpenOrbital.app/Contents/Helpers/openorbital-mcp"]

    @Test(arguments: paths) func theCommandGivesTheShellOneWord(_ path: String) throws {
        for setup in AssistantSetup.allCases where setup.file == nil {
            let text = setup.text(helper: path)
            let marker = try #require(text.range(of: " -- "))
            let shell = Process(), out = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", "printf '%s|' " + text[marker.upperBound...]]
            shell.standardOutput = out
            try shell.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            shell.waitUntilExit()
            #expect(String(decoding: data, as: UTF8.self) == path + "|", "\(setup)")
        }
    }

    @Test(arguments: paths) func theFileTextIsJSONWithThePath(_ path: String) throws {
        for setup in AssistantSetup.allCases where setup.file != nil {
            let root = try #require(try JSONSerialization.jsonObject(with: Data(setup.text(helper: path).utf8)) as? [String: Any])
            let servers = try #require(root[setup == .vsCode ? "servers" : "mcpServers"] as? [String: Any])
            let server = try #require(servers["open-orbital"] as? [String: Any])
            #expect(server["command"] as? String == path, "\(setup)")
        }
    }
}
