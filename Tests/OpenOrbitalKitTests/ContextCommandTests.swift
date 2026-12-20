import Testing
import Foundation
@testable import OpenOrbitalKit

/// The developer command `--set-context`: its pure part (the running app is never started or asked here).
struct ContextCommandTests {
    @Test func theArgumentsAreCheckedBeforeAnythingIsSent() {
        func parsed(_ arguments: [String]) -> String {
            switch ContextCommand.parse(arguments) {
            case .success(let request): return request.app + " " + request.ids.joined(separator: ",")
            case .failure(let failure): return "error: " + failure.description
            }
        }
        #expect(parsed(["io.tangencylabs.solidcraft", "sketch,sheetmetal,design"]) == "io.tangencylabs.solidcraft sketch,sheetmetal,design")
        #expect(parsed(["io.tangencylabs.solidcraft", "-"]) == "io.tangencylabs.solidcraft ")
        #expect(parsed(["io.tangencylabs.solidcraft", "sketch,sketch"]) == "io.tangencylabs.solidcraft sketch")
        #expect(parsed([]) == "error: " + ContextCommand.usage && parsed(["io.tangencylabs.solidcraft"]).hasPrefix("error: usage"))
        #expect(parsed(["a", "b", "c"]).hasPrefix("error: usage"))
        #expect(parsed(["not a bundle", "sketch"]).hasPrefix("error: not a bundle id"))
        for bad in ["Sketch", "sketch,,design", "", "sketch,", (1...9).map { "m\($0)" }.joined(separator: ",")] {
            #expect(parsed(["io.tangencylabs.solidcraft", bad]).hasPrefix("error: a context is"), "\(bad)")
        }
    }

    @Test func theRequestReadsBackAndABadOneIsDropped() {
        let info = ContextCommand.userInfo(app: "io.tangencylabs.solidcraft", ids: ["sketch", "design"])
        let read = ContextCommand.read(info)
        #expect(read?.app == "io.tangencylabs.solidcraft" && read?.ids == ["sketch", "design"])
        #expect(ContextCommand.read(ContextCommand.userInfo(app: "x", ids: []))?.ids == [])
        #expect(ContextCommand.read(nil) == nil && ContextCommand.read(["app": "x"]) == nil)
        #expect(ContextCommand.read(ContextCommand.userInfo(app: "x y", ids: ["sketch"])) == nil)
        #expect(ContextCommand.read(ContextCommand.userInfo(app: "x", ids: ["Bad"])) == nil)
        #expect(ContextCommand.read(["app": "x", "ids": [1, 2]]) == nil)
    }

    @Test func theAppListensOnlyInADeveloperRun() {
        #expect(ContextCommand.listens(environment: ["CSM_DEBUG": "1"]))
        #expect(!ContextCommand.listens(environment: [:]) && !ContextCommand.listens(environment: ["CSM_DEBUG": "0"]))
    }
}
