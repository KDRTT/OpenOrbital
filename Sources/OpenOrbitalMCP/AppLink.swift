import Foundation

/// How the server asks the running app (docs/history/DESIGN-mcp.md 1.3 and 1.4). `BridgeClient` in the helper; a test gives its
/// own. `ask` may block for as long as `waitMs` and a little more: it runs on a tool call's own thread.
public protocol AppLink: Sendable {
    func ask(_ op: BridgeOp, _ args: JSONObject, waitMs: Int, client: BridgeClientInfo) -> Result<JSONValue, BridgeClient.Failure>
}

extension BridgeClient: AppLink {
    public func ask(_ op: BridgeOp, _ args: JSONObject, waitMs: Int, client: BridgeClientInfo) -> Result<JSONValue, Failure> {
        request(op, args, waitMs: waitMs, client: client)
    }
}

extension BridgeClient.Failure {
    /// The tool error's code, also the reason `get_status` gives. `refused` carries the app's own code.
    var code: String {
        switch self {
        case .unreachable: "appUnreachable"
        case .notTrusted: "notTrusted"
        case .restartClient: "restartClient"
        case .busy: "busy"
        case .timedOut: "timedOut"
        case .refused(let error): error.code
        }
    }
}

/// The tools that ask the app. The app wraps every text from outside (`{"untrusted": …}`) before it answers; here its
/// result is passed on, and every sentence is this server's own, chosen by the app's code.
enum AppTools {
    struct Context {
        let content: MCPContent
        let link: AppLink
        let client: BridgeClientInfo

        func ask(_ op: BridgeOp, _ args: JSONObject = JSONObject(), waitSeconds: Int = 0) -> Result<JSONValue, BridgeClient.Failure> {
            link.ask(op, args, waitMs: waitSeconds * 1000, client: client)
        }
    }

    static func run(_ tool: String, _ arguments: JSONObject, _ context: Context) -> ToolOutcome {
        switch tool {
        case "get_status": return status(context)
        case "validate_recipe": return validate(arguments, context)
        case "list_devices": return pass(context.ask(.devicesList, arguments))
        case "describe_device": return pass(context.ask(.devicesDescribe, arguments))
        case "list_apps": return pass(context.ask(.appsList, arguments))
        case "get_layout": return pass(context.ask(.layoutGet, arguments))
        case "preview_screen": return preview(context.ask(.previewRender, arguments))
        case "propose_recipe", "propose_layout": return propose(tool, arguments, context)
        case "get_proposal_status":
            return pass(context.ask(.proposalStatus, ["proposalId": arguments["proposalId"]!], waitSeconds: arguments["waitSeconds"]?.intValue ?? 0))
        case "watch_device": return watching(context.ask(.watchPoll, arguments, waitSeconds: arguments["waitSeconds"]?.intValue ?? 15))
        case "stop_watching": return pass(context.ask(.watchStop, ["watchId": arguments["watchId"]!]))
        case "get_diagnostics": return diagnostics(arguments, context)
        case "read_app_menus":
            var args: JSONObject = ["app": arguments["app"]!]
            if let id = arguments["requestId"] { args["requestId"] = id }
            return menus(context.ask(.appsMenus, args, waitSeconds: arguments["waitSeconds"]?.intValue ?? 20))
        default: return .error(code: "notYetAvailable", sentence: ServerText.notYetAvailableTool)
        }
    }

    /// While the user has not answered, the result says what to tell the user.
    static func menus(_ answer: Result<JSONValue, BridgeClient.Failure>) -> ToolOutcome {
        guard case .success(let value) = answer, var result = value.objectValue else { return pass(answer) }
        if result["state"] == "waitingForUser" { result["userSees"] = .string(ServerText.menusUserSees) }
        return .result(.object(result))
    }

    /// While the user has not answered, the result says what to tell the user; the app's answer is data only.
    static func watching(_ answer: Result<JSONValue, BridgeClient.Failure>) -> ToolOutcome {
        guard case .success(let value) = answer, var result = value.objectValue else { return pass(answer) }
        switch result["state"]?.stringValue {
        case "waitingForUser": result["userSees"] = .string(ServerText.watchUserSees)
        case "ended": result["userSees"] = .string(ServerText.watchEnded)
        default: break
        }
        return .result(.object(result))
    }

    static func pass(_ answer: Result<JSONValue, BridgeClient.Failure>) -> ToolOutcome {
        switch answer {
        case .success(let value): return .result(value)
        case .failure(let failure): return error(failure)
        }
    }

    static func error(_ failure: BridgeClient.Failure) -> ToolOutcome {
        let code = failure.code
        guard case .refused(let refusal) = failure else { return .error(code: code, sentence: ServerText.appSentence(code)) }
        // Codes the app sends that this version does not know: never passed on as they are.
        guard let sentence = ServerText.sentences[code] else { return .error(code: "failed", sentence: ServerText.appSentence("failed")) }
        if code == "notAskedAgain", let seconds = refusal.detail["seconds"]?.intValue {
            return .error(code: code, sentence: ServerText.notAskedAgainSentence(seconds))
        }
        if code == "rateLimited" || code == "declinedRecently", let seconds = refusal.detail["seconds"]?.intValue {
            return .error(code: code, sentence: code == "rateLimited" ? ServerText.rateLimitedSentence(seconds) : ServerText.declinedSentence(seconds))
        }
        return refusal.detail.isEmpty ? .error(code: code, sentence: sentence) : .refusal(code: code, sentence: sentence, data: .object(refusal.detail))
    }

    /// The picture leaves the JSON and becomes an image block; only base64 is ever passed on as one.
    static func preview(_ answer: Result<JSONValue, BridgeClient.Failure>) -> ToolOutcome {
        guard case .success(let value) = answer, var result = value.objectValue else { return pass(answer) }
        guard let png = result["png"]?.stringValue, SchemaCheck.matches(png, "^[A-Za-z0-9+/]+={0,2}$") else { return error(.refused(BridgeError("failed"))) }
        result["png"] = nil
        return .picture(.object(result), png: png)
    }

    // MARK: Proposing

    /// A file that does not pass here never reaches the user; the app then checks it again before it queues it.
    static func propose(_ tool: String, _ arguments: JSONObject, _ context: Context) -> ToolOutcome {
        let isLayout = tool == "propose_layout"
        guard let sent = (isLayout ? arguments["layout"] : arguments["recipe"])?.objectValue else { return error(.refused(BridgeError("badArguments"))) }
        var file = sent
        // The app the proposal is for: what a key does to the app in front depends on it, so it is checked with it.
        if isLayout, file["app"] == nil, let app = arguments["app"]?.stringValue, app != "any" { file["app"] = .string(app) }
        var check: JSONObject = ["recipe": .object(file)]
        if isLayout { check["device"] = arguments["device"] }
        let checked = OfflineTools.validateRecipe(check)
        guard case .result(let value) = checked else { return checked }
        guard value["valid"] == true, (value["kind"] == "layout") == isLayout else {
            return .refusal(code: "validationFailed", sentence: ServerText.sentences["validationFailed"]!, data: value["error"] ?? ["code": "wrong-kind"])
        }
        switch context.ask(isLayout ? .proposeLayout : .proposeRecipe, arguments) {
        case .failure(let failure): return error(failure)
        case .success(let answer):
            guard var result = answer.objectValue else { return error(.refused(BridgeError("failed"))) }
            result["sensitivePoints"] = points(value["sensitivePoints"], adding: answer["takesIconPrefix"]?.stringValue)
            result["takesIconPrefix"] = nil
            result["userSees"] = .string(ServerText.userSees)
            return .result(.object(result))
        }
    }

    // MARK: get_diagnostics

    /// The app makes the report (this helper reads no file outside its bundle) and wraps every line as untrusted. Without
    /// the app the error says where the log is, for the user to send.
    static func diagnostics(_ arguments: JSONObject, _ context: Context) -> ToolOutcome {
        let lines = min(max(arguments["logLines"]?.intValue ?? 200, 0), 300)
        switch context.ask(.diagnostics, ["logLines": .int(lines)]) {
        case .success(let answer):
            // Only lines the app wrapped: anything else would be outside text passed on bare.
            guard let report = answer["report"]?.arrayValue, report.allSatisfy({ $0["untrusted"]?.stringValue != nil }) else {
                return error(.refused(BridgeError("failed")))
            }
            return .result(answer)
        case .failure(let failure):
            guard case .refused = failure else {
                return .error(code: failure.code, sentence: ServerText.appSentence(failure.code) + " " + ServerText.diagnosticsWithoutApp)
            }
            return error(failure)
        }
    }

    // MARK: get_status

    static func status(_ context: Context) -> ToolOutcome {
        switch context.ask(.status) {
        case .success(let answer):
            var app: JSONObject = ["reachable": true]
            if let version = answer.value("app", "version")?.stringValue, let build = answer.value("app", "build")?.stringValue {
                app["version"] = .string(UntrustedText.clean(version, limit: 40).text)
                app["build"] = .string(UntrustedText.clean(build, limit: 40).text)
            }
            return OfflineTools.status(context.content, app: app, canDo: OfflineTools.canDo + OfflineTools.needsApp, needsApp: [],
                                       waiting: answer.value("waitingForUser", "proposals")?.intValue,
                                       watchRequest: answer.value("waitingForUser", "watchRequest")?.boolValue,
                                       learning: answer.value("learning", "state")?.stringValue,
                                       menuRequests: answer.value("waitingForUser", "menuRequests")?.intValue)
        case .failure(let failure):
            return OfflineTools.status(context.content, app: ["reachable": false, "reason": .string(ServerText.sentences[failure.code] == nil ? "failed" : failure.code)],
                                       canDo: OfflineTools.canDo, needsApp: OfflineTools.needsApp, waiting: nil)
        }
    }

    // MARK: validate_recipe

    /// This helper's own check first; a valid file is then checked by the app against what is installed, when it can be
    /// reached. Without the app the answer is the offline one.
    static func validate(_ arguments: JSONObject, _ context: Context) -> ToolOutcome {
        let offline = OfflineTools.validateRecipe(arguments)
        guard case .result(let value) = offline, var result = value.objectValue, result["valid"] == true else { return offline }
        let isLayout = result["kind"] == "layout"
        let asked = isLayout ? context.ask(.recipeCheck, ["layout": arguments["recipe"]!, "device": result["device"]!])
            : context.ask(.recipeCheck, ["recipe": arguments["recipe"]!])
        // The app's own check can say more: a language file is compared with the English it translates.
        if case .failure(.refused(let no)) = asked, ["invalidRecipe", "invalidLayout"].contains(no.code), !no.detail.isEmpty {
            return .result(["valid": false, "kind": result["kind"] ?? .null, "checkedAgainstInstalled": true, "error": .object(no.detail),
                            "note": .string(ServerText.invalidNote)])
        }
        guard case .success(let answer) = asked else { return offline }
        result["checkedAgainstInstalled"] = true
        if isLayout {
            result["unavailable"] = answer["unavailable"] ?? []
            result["note"] = .string(ServerText.checkedLayoutNote)
            return .result(.object(result))
        }
        result["isUpdate"] = answer["isUpdate"] ?? false
        result["sensitivePoints"] = points(result["sensitivePoints"], adding: answer["takesIconPrefix"]?.stringValue)
        if let clash = answer["clash"] {
            return .result(["valid": false, "kind": result["kind"] ?? .null, "checkedAgainstInstalled": true, "error": clash,
                            "note": .string(ServerText.clashNote)])
        }
        result["note"] = .string(ServerText.checkedNote + (result["kind"] == "device" ? ServerText.deviceInputNote : ""))
        return .result(.object(result))
    }

    /// The sensitive points with the one only the app can find: an icon set's prefix that is in use.
    static func points(_ list: JSONValue?, adding prefix: String?) -> JSONValue {
        .array((list?.arrayValue ?? []) + (prefix.map { OfflineTools.sensitivePoints([.takesIconPrefix(prefix: $0)]) } ?? []))
    }
}

extension JSONValue {
    /// `value("app", "version")`: a path of names.
    func value(_ path: String...) -> JSONValue? { path.reduce(Optional(self)) { $0?[$1] } }
}
