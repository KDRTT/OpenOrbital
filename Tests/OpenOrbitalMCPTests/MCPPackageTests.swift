import Foundation
import Testing
@testable import OpenOrbitalMCP

/// What the helper is built from and what it may touch (docs/history/DESIGN-mcp.md, 2.1 invariants 4 and 7): checked in
/// Package.swift, in the sources, in the built binary when there is one, and against the real executable over pipes.
@Suite struct MCPPackageTests {
    static let root = MCPFileLocations.repositoryRoot

    static func source(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text of one target declaration in Package.swift, from its `name:` to the closing `),`.
    static func targetDeclaration(_ name: String) throws -> String {
        let package = try source("Package.swift")
        let marker = "name: \"\(name)\","
        let start = try #require(package.range(of: marker), "Package.swift declares \(name)")
        let end = try #require(package.range(of: "\n        ),", range: start.upperBound..<package.endIndex))
        return String(package[start.lowerBound..<end.lowerBound])
    }

    @Test func theTargetsDependOnFoundationCoreAndTheBridgeOnly() throws {
        let library = try Self.targetDeclaration("OpenOrbitalMCP")
        #expect(library.contains("dependencies: [\"OpenOrbitalCore\", \"OpenOrbitalBridge\"]"))
        let bridge = try Self.targetDeclaration("OpenOrbitalBridge")
        #expect(!bridge.contains("dependencies") && !bridge.contains("linkerSettings"))
        let helper = try Self.targetDeclaration("OpenOrbitalMCPHelper")
        #expect(helper.contains("dependencies: [\"OpenOrbitalMCP\"]"))
        for declaration in [library, helper] {
            for forbidden in ["linkerSettings", "unsafeFlags", "OpenOrbitalKit", "TDxDirect", "TDxNavlib", "OpenOrbitalDrawing",
                              "OpenOrbitalSettingsUI", "OpenOrbitalProviders", "AppKit", "IOKit", ".package("] {
                #expect(!declaration.contains(forbidden), "\(forbidden)")
            }
        }
        #expect(try Self.source("Package.swift").contains(".executable(name: \"openorbital-mcp\", targets: [\"OpenOrbitalMCPHelper\"])"))
        // Core itself links nothing that reads a device or draws a window.
        let core = try Self.targetDeclaration("OpenOrbitalCore")
        #expect(!core.contains("dependencies") && !core.contains("linkerSettings"))
    }

    static func swiftFiles(_ folder: String) throws -> [(name: String, text: String)] {
        let url = root.appendingPathComponent(folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.hasSuffix(".swift") }.sorted()
        return try names.map { ($0, try String(contentsOf: url.appendingPathComponent($0), encoding: .utf8)) }
    }

    @Test func theSourcesImportOnlyFoundationCoreAndTheBridge() throws {
        let allowed: Set<String> = ["Foundation", "OpenOrbitalCore", "OpenOrbitalMCP", "OpenOrbitalBridge"]
        for folder in ["Sources/OpenOrbitalMCP", "Sources/openorbital-mcp", "Sources/OpenOrbitalCore", "Sources/OpenOrbitalBridge"] {
            for file in try Self.swiftFiles(folder) {
                for line in file.text.split(separator: "\n") where line.hasPrefix("import ") || line.contains(" import ") && line.hasPrefix("@") {
                    let module = String(line.split(separator: " ").last ?? "")
                    let ok = folder == "Sources/OpenOrbitalBridge" ? ["Foundation", "Security"].contains(module)
                        : allowed.contains(module) || (folder == "Sources/OpenOrbitalCore" && ["CoreGraphics", "CryptoKit"].contains(module))
                    #expect(ok, "\(folder)/\(file.name) imports \(module)")
                }
            }
        }
    }

    @Test func theHelperHasNoNetworkNoProcessesNoWritesAndNoDeviceAccess() throws {
        let forbidden = ["Bundle.main", "executableURL", "CFProcessPath", "AF_INET", "AF_UNIX", "socket(", "connect(", "URLSession", "NWConnection", "Network.", "Process(", "NSTask",
                         "posix_spawn", "fork(", "execv", "system(", "NSWorkspace", "NSRunningApplication", "IOHID", "IOUSBHost",
                         "IOServiceGetMatching", "CGEventPost", "AXUIElement", "createFile", ".write(to:", "removeItem", "moveItem",
                         "copyItem", "createDirectory", "open(", "fopen", "dlopen", "ProcessInfo.processInfo.environment", "getenv",
                         "CommandLine.arguments", "UserDefaults", "SecItem", "Keychain"]
        for folder in ["Sources/OpenOrbitalMCP", "Sources/openorbital-mcp"] {
            // The test hooks read the environment; `theTestHooksAreCompiledOutOfReleaseBuilds` has them.
            for file in try Self.swiftFiles(folder) where file.name != "TestHooks.swift" {
                // Opening a file is allowed in one place only, and only without following links.
                let words = file.name == "BundledFile.swift" ? forbidden.filter { $0 != "open(" } : forbidden
                if file.name == "BundledFile.swift" { #expect(file.text.contains("O_RDONLY | O_NOFOLLOW | O_NONBLOCK")) }
                for word in words {
                    // As a whole word: `forThisProcess()` is not `Process(`.
                    let pattern = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: word)
                    #expect(!SchemaCheck.matches(file.text, pattern), "\(folder)/\(file.name) contains \(word)")
                }
            }
        }
    }

    /// The bridge is the one part with a socket: a Unix socket only, and nothing else of what the helper may not have.
    @Test func theBridgeOpensOnlyUnixSocketsAndTouchesNoDevice() throws {
        let forbidden = ["AF_INET", "PF_INET", "sockaddr_in", "URLSession", "NWConnection", "NWListener", "Network.", "Process(", "posix_spawn", "fork(",
                         "system(", "NSWorkspace", "NSRunningApplication", "IOHID", "IOUSBHost", "IOService", "CGEvent", "AXUIElement", "dlopen",
                         "UserDefaults", "SecItem", "Keychain", ".write(to:", "removeItem", "moveItem", "umask("]
        for file in try Self.swiftFiles("Sources/OpenOrbitalBridge") {
            for word in forbidden {
                #expect(!SchemaCheck.matches(file.text, "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: word)), "\(file.name) contains \(word)")
            }
        }
    }

    /// The environment variables of the process tests exist in debug builds only: the one file that names them is inside
    /// `#if DEBUG`, its one use too, and a release binary (this configuration's, when it is built) does not hold them.
    @Test func theTestHooksAreCompiledOutOfReleaseBuilds() throws {
        for folder in ["Sources/OpenOrbitalMCP", "Sources/openorbital-mcp", "Sources/OpenOrbitalBridge", "Sources/OpenOrbitalKit/MCPHost"] {
            for file in try Self.swiftFiles(folder) {
                let lines = file.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                if file.name == "TestHooks.swift" {
                    #expect(lines.first == "#if DEBUG" && lines.last { !$0.isEmpty } == "#endif")
                    #expect(lines.filter { $0.hasPrefix("#") }.count == 2, "nothing in between ends the condition")
                    continue
                }
                #expect(!file.text.contains("OPENORBITAL_MCP"), "\(file.name)")
                for (index, line) in lines.enumerated() where line.contains("TestHooks.") {
                    #expect(index > 0 && lines[index - 1].trimmingCharacters(in: .whitespaces) == "#if DEBUG", "\(file.name):\(index + 1)")
                }
            }
        }
        #if !DEBUG
        let binary = try Data(contentsOf: try #require(Self.builtHelper))
        #expect(binary.range(of: Data("OPENORBITAL_MCP".utf8)) == nil)
        #endif
    }

    /// The binary SwiftPM built for this configuration, when it exists.
    static var builtHelper: URL? {
        #if DEBUG
        let config = "debug"
        #else
        let config = "release"
        #endif
        let url = root.appendingPathComponent(".build/\(config)/openorbital-mcp")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    @Test(.enabled(if: builtHelper != nil, "the helper is built"))
    func theBuiltHelperLinksNoAppKitAndNoDeviceFramework() throws {
        let binary = try Data(contentsOf: try #require(Self.builtHelper))
        // Each linked library is named by its install path in the load commands.
        for framework in ["AppKit.framework", "IOKit.framework", "IOUSBHost.framework", "3DconnexionNavlib", "Network.framework",
                          "SwiftUI.framework"] {
            #expect(binary.range(of: Data(framework.utf8)) == nil, "\(framework)")
        }
        #expect(binary.range(of: Data("Foundation.framework".utf8)) != nil, "the check reads load commands at all")
    }

    @Test func everyResourceTheHelperListsExistsInTheRepository() throws {
        let locations = MCPFileLocations.repository()
        for entry in ResourceCatalog.entries {
            let url = locations.folder(entry.folder).appendingPathComponent(entry.file)
            #expect(FileManager.default.fileExists(atPath: url.path), "\(entry.uri)")
        }
        #expect(repoContent.missing.isEmpty, "\(repoContent.missing)")
        #expect(repoContent.resources.count == ResourceCatalog.entries.count)
        #expect(Set(ResourceCatalog.entries.map(\.uri)).count == ResourceCatalog.entries.count)
        for entry in ResourceCatalog.entries where entry.folder == .schemas {
            let text = try #require(repoContent.resource(uri: entry.uri)?.text)
            #expect((try? JSONParser.parse(text, maxDepth: 64))?.objectValue != nil, "\(entry.uri) is a JSON object")
        }
        // An example is served as data: the fixed warning, then the file's JSON inside the data tags.
        for entry in ResourceCatalog.entries where entry.folder == .examples {
            let text = try #require(repoContent.resource(uri: entry.uri)?.text)
            #expect(text.hasPrefix(ServerText.exampleLead + "\n" + UntrustedText.openTag))
            #expect(text.hasSuffix(UntrustedText.closeTag))
            let inner = text.dropFirst(ServerText.exampleLead.count + 1 + UntrustedText.openTag.count).dropLast(UntrustedText.closeTag.count)
            let file = try String(contentsOf: locations.examples.appendingPathComponent(entry.file), encoding: .utf8)
            #expect(try JSONParser.parse(String(inner), maxDepth: 64) == JSONParser.parse(file, maxDepth: 64))
            #expect(entry.mimeType == "text/plain")
        }
        #expect(repoContent.icons?.icons.isEmpty == false)
    }

    @Test func theBundleLayoutIsFoundFromTheHelpersPlace() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-bundle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let contents = temp.appendingPathComponent("OpenOrbital.app/Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources/MCP"), withIntermediateDirectories: true)
        let helper = contents.appendingPathComponent("Helpers/openorbital-mcp")
        let found = try #require(MCPFileLocations.bundle(executable: helper))
        #expect(found.guides.path.hasSuffix("Contents/Resources/MCP/guides"))
        #expect(found.icons.path.hasSuffix("Contents/Resources/lucide-icons.json"))
        #expect(found.infoPlist?.path.hasSuffix("Contents/Info.plist") == true)
        #expect(MCPFileLocations.bundle(executable: temp.appendingPathComponent("loose/openorbital-mcp")) == nil)
    }

    // MARK: The real executable

    @Test(.enabled(if: builtHelper != nil, "the helper is built"))
    func theRealHelperAnswersOverPipesAndExitsWhenInputCloses() throws {
        let process = Process()
        process.executableURL = Self.builtHelper
        process.currentDirectoryURL = URL(fileURLWithPath: "/")   // Claude Desktop starts servers in /.
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let meta = MCPTestClient.modernMeta
        let lines: [JSONValue] = [
            ["jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": ["_meta": meta]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/call",
             "params": ["name": "validate_recipe", "arguments": ["recipe": "{}"], "_meta": meta]],
        ]
        input.fileHandleForWriting.write(Data((lines.map { $0.serialized() }.joined(separator: "\n") + "\n").utf8))
        try input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        #expect(!process.isRunning, "the helper exits when its input closes")
        if process.isRunning { process.terminate() }
        let out = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let answers = out.split(separator: "\n").map { try? JSONParser.parse(String($0), maxDepth: 64) }
        #expect(answers.count == 2, "standard output holds only the two answers")
        #expect(answers.first??.at("result", "supportedVersions", 0) == "2026-07-28")
        #expect(answers.last??.at("result", "structuredContent", "valid") == false)
        let log = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(log.contains("openorbital-mcp: ready"))
        #expect(!log.contains("{}"), "arguments are never logged")
        #expect(process.terminationStatus == 0)
    }
}
