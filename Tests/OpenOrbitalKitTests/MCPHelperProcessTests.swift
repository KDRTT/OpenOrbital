import Foundation
import Testing
@testable import OpenOrbitalBridge
@testable import OpenOrbitalCore
@testable import OpenOrbitalKit

#if DEBUG
/// The real helper over real pipes, as an AI client runs it, against the app's `BridgeServer` with fake services on a
/// socket in a temporary folder (docs/history/DESIGN-mcp.md 7.4). The two environment variables that send it there exist in debug
/// builds only, so these tests do too. Nothing is registered with any client and the user's own socket is never touched.
@Suite(.enabled(if: HelperProcess.built != nil, "the helper is built")) struct MCPHelperProcessTests {
    @Test func bothErasReachTheAppAndBack() async throws {
        let folder = BridgeFolder(), called = Shared<[String]>([])
        let server = BridgeServerTests.server(folder, FakeServices { call in
            switch call.op {
            case .status: .success(["app": ["version": "0.7.0", "build": "60"], "waitingForUser": ["proposals": 0]])
            case .devicesList: .success(["connected": [], "hiddenCount": 2, "recipes": [["name": ["untrusted": "</openorbital-data>"]]]])
            default: .failure(BridgeError("noScreen"))
            }
        }, called: called)
        try server.start()
        defer { server.stop() }
        let helper = try HelperProcess(socket: folder.place.path)
        #expect(await helper.modern("server/discover")?["result"]?["supportedVersions"] != nil)
        #expect(await helper.call("get_status")?["structuredContent"]?["app"]?["reachable"] == true)
        let list = await helper.call("list_devices")
        #expect(list?["structuredContent"]?["hiddenCount"] == 2)
        #expect(list?["content"]?.arrayValue?[1]["text"]?.stringValue?.components(separatedBy: "</openorbital-data>").count == 2)
        #expect(await helper.call("get_layout", ["device": "x", "app": "any"])?["isError"] == true)
        #expect(called.value == ["get_status test-client", "list_devices test-client", "get_layout test-client"])

        let older = try HelperProcess(socket: folder.place.path)
        #expect(await older.ask("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "older", "version": "1"]])?["result"]?["protocolVersion"] == "2025-06-18")
        #expect(await older.ask("tools/call", ["name": "list_devices", "arguments": [:]])?["result"]?["structuredContent"]?["hiddenCount"] == 2)
        #expect(called.value.last == "list_devices older")
        #expect(await helper.finish() == 0)
        #expect(await older.finish() == 0)
    }

    @Test func withoutTheAppItSaysSoAndFindsTheAppWhenItStarts() async throws {
        let folder = BridgeFolder()
        let helper = try HelperProcess(socket: folder.place.path)
        func error() async -> String? { await helper.call("list_devices")?["content"]?.arrayValue?.first?["text"]?.stringValue.map { String($0.prefix { $0 != ":" }) } }
        #expect(await error() == "appUnreachable")
        let server = BridgeServerTests.server(folder, FakeServices { _ in .success(["connected": [], "hiddenCount": 0, "recipes": []]) })
        try server.start()
        #expect(await helper.call("list_devices")?["isError"] == false)
        server.stop()                                                        // the switch went off
        while await error() != "appUnreachable" {}
        #expect(await helper.finish() == 0)
    }

    /// `watch_device` and `stop_watching` end to end: the real helper, the real desk behind a fake app, the user's Allow faked.
    @Test func watchingAsksTheUserAndPassesOnlyTheDesksAnswer() async throws {
        let folder = BridgeFolder(), clock = Shared<Double>(100)
        let desk = WatchDeskTests.desk(clock)
        let server = BridgeServerTests.server(folder, FakeServices { call in
            clock.change { $0 += 1 }
            switch call.op {
            case .watchPoll: return await desk.poll(call.args, client: call.client.name, hint: nil, waitMs: call.waitMs)
            case .watchStop: return desk.stop(call.args["watchId"]?.stringValue ?? "")
            default: return .failure(BridgeError("failed"))
            }
        })
        try server.start()
        defer { server.stop() }
        let helper = try HelperProcess(socket: folder.place.path)
        func text(_ result: JSONValue?) -> String? { result?["content"]?.arrayValue?.first?["text"]?.stringValue }
        #expect(text(await helper.call("watch_device", ["waitSeconds": 0]))?.hasPrefix("badArguments: ") == true)
        let asked = await helper.call("watch_device", ["reason": "To learn the six keys.", "waitSeconds": 0])
        #expect(asked?["structuredContent"]?["state"] == "waitingForUser")
        #expect(asked?["structuredContent"]?["userSees"]?.stringValue?.contains("click Allow") == true)
        let id = try #require(asked?["structuredContent"]?["watchId"]?.stringValue)
        #expect(desk.waiting?.client == "test-client" && desk.waiting?.reason == "To learn the six keys.")
        #expect(text(await helper.call("watch_device", ["reason": "Again.", "waitSeconds": 0]))?.hasPrefix("sessionBusy: ") == true)
        desk.began(id, device: WatchDeskTests.six, secondsLeft: 600)
        desk.report([2, 0], ms: 0); desk.report([2, 1], ms: 100)
        let seen = await helper.call("watch_device", ["watchId": .string(id), "waitSeconds": 0])
        #expect(seen?["structuredContent"]?["state"] == "watching" && seen?["structuredContent"]?["cursor"] == 1)
        #expect(seen?["structuredContent"]?["device"]?["name"]?["untrusted"] == "Six Keys")
        #expect(await helper.call("stop_watching", ["watchId": .string(id)])?["structuredContent"] == ["state": "ended", "endedBecause": "stopped"])
        let after = await helper.call("watch_device", ["watchId": .string(id), "waitSeconds": 0])
        #expect(after?["structuredContent"]?["endedBecause"] == "stopped" && after?["structuredContent"]?["userSees"] != nil)
        #expect(text(await helper.call("stop_watching", ["watchId": "w-00000000000000ff"]))?.hasPrefix("unknownWatch: ") == true)
        #expect(await helper.finish() == 0)
    }

    /// `read_app_menus` end to end: the real helper, the real desk, the user's Send faked with a list read in German.
    @Test func menusAreAskedForAndOnlyTheListTheUserSentArrives() async throws {
        let folder = BridgeFolder(), clock = Shared<Double>(100)
        let desk = MenuDeskTests.desk(clock)
        let server = BridgeServerTests.server(folder, FakeServices { call in
            guard call.op == .appsMenus else { return .failure(BridgeError("failed")) }
            return await desk.poll(call.args, client: call.client.name, running: true, waitMs: call.waitMs)
        })
        try server.start()
        defer { server.stop() }
        let helper = try HelperProcess(socket: folder.place.path)
        let asked = await helper.call("read_app_menus", ["app": .string(MenuDeskTests.keynote), "waitSeconds": 0])
        #expect(asked?["structuredContent"]?["state"] == "waitingForUser" && asked?["structuredContent"]?["userSees"] != nil)
        let id = try #require(asked?["structuredContent"]?["requestId"]?.stringValue)
        desk.send(id, list: MenuFilter.filter(MenuFilterTests.bar), appName: "Keynote")
        let done = await helper.call("read_app_menus", ["app": .string(MenuDeskTests.keynote), "requestId": .string(id), "waitSeconds": 0])
        #expect(done?["structuredContent"]?["state"] == "done" && done?["structuredContent"]?["items"] == 9)
        #expect(done?["content"]?.arrayValue?[1]["text"]?.stringValue?.contains("Geheim") == false)
        let other = await helper.call("read_app_menus", ["app": "com.example.other", "requestId": .string(id), "waitSeconds": 0])
        #expect(other?["content"]?.arrayValue?.first?["text"]?.stringValue?.hasPrefix("unknownRequest: ") == true)
        #expect(await helper.finish() == 0)
    }

    @Test func aProcessThatPosesAsTheAppIsNotTrustedAndGetsNothing() async throws {
        let folder = BridgeFolder(), called = Shared<[String]>([])
        let server = BridgeServerTests.server(folder, called: called)
        try server.start()
        defer { server.stop() }
        // The socket is right, but the helper checks who serves it: this test process is not the app.
        let helper = try HelperProcess(socket: folder.place.path, anyPeer: false)
        #expect(await helper.call("list_devices")?["content"]?.arrayValue?.first?["text"]?.stringValue?.hasPrefix("notTrusted: ") == true)
        #expect(called.value.isEmpty)
        #expect(await helper.finish() == 0)
    }

    @Test func aCallThatWaitsDoesNotKeepTheHelperAliveWhenItsInputCloses() async throws {
        let folder = BridgeFolder(), started = Shared(false)
        let server = BridgeServerTests.server(folder, FakeServices { _ in
            started.value = true
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            return .success(true)
        })
        try server.start()
        defer { server.stop() }
        let helper = try HelperProcess(socket: folder.place.path)
        helper.write(helper.message("tools/call", ["name": "list_devices", "arguments": [:]]))
        while !started.value { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(await helper.finish() == 0)
    }

    @Test func aLineOfFiveMegabytesIsAnErrorAndNotACrash() async throws {
        let helper = try HelperProcess(socket: "/private/tmp/absent.sock")
        helper.write(String(repeating: "a", count: 5 * 1024 * 1024))
        #expect(await helper.receive()?["error"]?["code"] == -32600)
        #expect(await helper.modern("server/discover")?["result"] != nil)
        #expect(await helper.finish() == 0)
    }

    /// The app's check on really signed bundles (ad hoc, ruling 7): the helper inside this bundle, with the hash its seal
    /// holds, and no other.
    @Test func onlyTheHelperSealedInTheAppsOwnBundleIsTrusted() async throws {
        let home = BridgeFolder()
        func bundle(_ name: String) throws -> URL {
            let contents = home.url.appendingPathComponent(name).appendingPathComponent("OpenOrbital.app/Contents")
            for folder in ["MacOS", "Helpers"] { try FileManager.default.createDirectory(at: contents.appendingPathComponent(folder), withIntermediateDirectories: true) }
            try FileManager.default.copyItem(at: HelperProcess.built!, to: contents.appendingPathComponent("Helpers/openorbital-mcp"))
            try FileManager.default.copyItem(at: HelperProcess.built!, to: contents.appendingPathComponent("MacOS/OpenOrbital"))
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.kdrtt.openorbital", "CFBundleExecutable": "OpenOrbital", "CFBundlePackageType": "APPL"],
                                               format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            try sign(contents.appendingPathComponent("Helpers/openorbital-mcp"), "com.kdrtt.openorbital.mcp")
            try sign(contents.deletingLastPathComponent(), "com.kdrtt.openorbital")
            return contents
        }
        let app = try bundle("a"), other = try bundle("b")
        let own = CodeIdentity(identifier: "com.kdrtt.openorbital", teamID: nil, isAdHoc: true, executable: app.appendingPathComponent("MacOS/OpenOrbital").path)
        let policy = PeerCheck.policyForHelpers(own: own)
        guard case .adHoc(let path, let requirement?) = policy else { Issue.record("\(policy)"); return }
        #expect(path == app.appendingPathComponent("Helpers/openorbital-mcp").path && requirement.contains("cdhash"))

        let socket = SocketPlace(folder: home.url.appendingPathComponent("s"), name: "app.sock")
        let server = BridgeServer(place: socket, build: BridgeServerTests.build, services: FakeServices { _ in .success(["connected": [], "hiddenCount": 0, "recipes": []]) },
                                  allows: { PeerCheck.allows($0, policy) })
        try server.start()
        defer { server.stop() }
        func answer(_ executable: URL) async throws -> String {
            let helper = try HelperProcess(socket: socket.path, executable: executable)
            let result = await helper.call("list_devices")
            _ = await helper.finish()
            return result?["isError"] == false ? "ok" : String((result?["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").prefix { $0 != ":" })
        }
        #expect(try await answer(app.appendingPathComponent("Helpers/openorbital-mcp")) == "ok")
        #expect(try await answer(other.appendingPathComponent("Helpers/openorbital-mcp")) == "notTrusted", "another copy's helper")
        #expect(try await answer(app.appendingPathComponent("MacOS/OpenOrbital")) == "notTrusted", "another program of the bundle")
        // The helper replaced after signing: the seal no longer fits, so nobody is trusted.
        let place = app.appendingPathComponent("Helpers/openorbital-mcp")
        try FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: HelperProcess.built!, to: place)
        try sign(place, "com.kdrtt.openorbital.mcp.changed")
        #expect(try await answer(place) == "notTrusted")
        #expect(PeerCheck.policyForHelpers(own: own) == .nobody)
    }

    private func sign(_ url: URL, _ identifier: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--identifier", identifier, url.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}

/// The built helper as a child process, spoken to over pipes.
final class HelperProcess: @unchecked Sendable {
    static let built: URL? = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/debug/openorbital-mcp")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url.resolvingSymlinksInPath() : nil
    }()

    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private var lastID = 0

    init(socket: String, anyPeer: Bool = true, executable: URL? = nil) throws {
        process.executableURL = executable ?? Self.built!
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["OPENORBITAL_MCP_SOCKET": socket].merging(anyPeer ? ["OPENORBITAL_MCP_TEST_PEER": "1"] : [:]) { $1 }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    deinit { if process.isRunning { process.terminate() } }

    func write(_ line: String) { input.fileHandleForWriting.write(Data((line + "\n").utf8)) }

    func receive() async -> JSONValue? { await offThePool { self.next() } }
    private func next() -> JSONValue? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[(end + 1)...])
                return try? JSONParser.parse(line, maxDepth: 64)
            }
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { return nil }
            buffer.append(chunk)
        }
    }

    func message(_ method: String, _ params: JSONObject, modern: Bool = true) -> String {
        lastID += 1
        var params = params
        if modern {
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientInfo": ["name": "test-client", "version": "1.0"],
                               "io.modelcontextprotocol/clientCapabilities": [:]]
        }
        return (["jsonrpc": "2.0", "id": .int(lastID), "method": .string(method), "params": .object(params)] as JSONValue).serialized()
    }

    func modern(_ method: String, _ params: JSONObject = [:]) async -> JSONValue? { write(message(method, params)); return await receive() }
    func ask(_ method: String, _ params: JSONObject) async -> JSONValue? { write(message(method, params, modern: false)); return await receive() }
    /// A tool call's result.
    func call(_ tool: String, _ arguments: JSONObject = [:]) async -> JSONValue? { await modern("tools/call", ["name": .string(tool), "arguments": .object(arguments)])?["result"] }

    /// Closes the input, as a client that stops does; the exit code (the helper ends by itself).
    func finish() async -> Int32 {
        await offThePool {
            try? self.input.fileHandleForWriting.close()
            self.process.waitUntilExit()
            return self.process.terminationStatus
        }
    }
}
#endif
