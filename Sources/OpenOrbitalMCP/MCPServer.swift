import Foundation

// The dual-era MCP dispatcher (docs/history/DESIGN-mcp.md, 1.5 and 7.2, checked against the 2026-07-28 specification): one line
// in, at most one line out, no I/O of its own (a tool that needs the app asks an `AppLink`, outside the lock). A request that carries `io.modelcontextprotocol/protocolVersion` in its
// `_meta` is served statelessly by that revision; `initialize` starts the older handshake, which then serves the requests
// without that field. Every limit is checked before any work: the line length (StdioLoop), the nesting depth (here),
// the size of each argument (the tools' schemas) and the number of tool calls (RateLimiter).

public final class MCPServer: @unchecked Sendable {
    public static let maxDepth = 32
    static let cacheTTL = 86_400_000
    static let serverName = "openorbital-mcp"

    /// What a line gives: nothing, an answer, or work that may take a while (it asks the app, maybe for as long as 25
    /// seconds) and then gives the answer, or nothing when the client cancelled the call meanwhile.
    public enum Handled: Sendable {
        case nothing
        case answer(Data)
        case later(@Sendable () -> Data?)
    }

    private enum Reply {
        case now(JSONValue)
        case later(@Sendable () -> JSONValue)
    }

    private let content: MCPContent
    private let link: AppLink?
    private let clock: @Sendable () -> Double
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var legacyVersion: String?
    private var limiter = RateLimiter.tools
    /// What the client says about itself, for the app's activity list; from `initialize` or the last request's `_meta`.
    private var client = BridgeClientInfo(name: "", version: "")
    /// Calls that ask the app now, by their id as written; true once the client cancelled them.
    private var asking: [String: Bool] = [:]

    /// `link`: the way to the app; nil: the tools that need it answer `noAppLink`.
    public init(content: MCPContent, link: AppLink? = nil, clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
                log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.content = content; self.link = link; self.clock = clock; self.log = log
    }

    /// The answer to one line (without its newline), or nil when there is nothing to answer (a notification). Waits for
    /// the app when the call needs it.
    public func handle(line: Data) -> Data? {
        switch take(line: line) {
        case .nothing: nil
        case .answer(let data): data
        case .later(let work): work()
        }
    }

    /// Reads one line and does what can be done at once.
    public func take(line: Data) -> Handled {
        lock.lock(); defer { lock.unlock() }
        switch answer(line) {
        case nil: return .nothing
        case .now(let value)?: return .answer(value.serializedData())
        case .later(let work)?:
            // Every `later` is an answer to a request, so the line has an id.
            let key = ((try? JSONParser.parse(line, maxDepth: Self.maxDepth))?["id"] ?? .null).serialized()
            asking[key] = false
            return .later { [self] in
                let value = work()
                lock.lock(); defer { lock.unlock() }
                return asking.removeValue(forKey: key) == true ? nil : value.serializedData()
            }
        }
    }

    /// The answer to a line that was longer than the limit and was dropped unread.
    public static func lineTooLong(limit: Int) -> Data {
        errorResponse(id: .null, code: RPCError.invalidRequest,
                      message: "Request refused: a line may be at most \(limit) bytes.").serializedData()
    }

    // MARK: Reading the message

    private func answer(_ line: Data) -> Reply? {
        let message: JSONValue
        do {
            message = try JSONParser.parse(line, maxDepth: Self.maxDepth)
        } catch JSONParseError.tooDeep {
            log("refused: nested more than \(Self.maxDepth) levels")
            return .now(Self.errorResponse(id: .null, code: RPCError.parse, message: "Parse error: nested more than \(Self.maxDepth) levels."))
        } catch JSONParseError.duplicateKey {
            return .now(Self.errorResponse(id: JSONParser.recoverID(line, maxDepth: Self.maxDepth) ?? .null, code: RPCError.parse,
                                      message: "Parse error: an object names a key twice."))
        } catch {
            log("refused: not JSON")
            return .now(Self.errorResponse(id: .null, code: RPCError.parse, message: "Parse error: the line is not JSON."))
        }
        if case .array = message {
            return .now(Self.errorResponse(id: .null, code: RPCError.invalidRequest, message: "Batches are not supported: send one message per line."))
        }
        guard let object = message.objectValue else {
            return .now(Self.errorResponse(id: .null, code: RPCError.invalidRequest, message: "A message must be a JSON object."))
        }

        // A response from the client (whatever its id): this server sends no requests, so there is nothing to match it
        // to, and nothing is sent back.
        if object["method"] == nil, object["result"] != nil || object["error"] != nil { return nil }

        // The id: absent for a notification; else a string or an integer, never null.
        var id: JSONValue?
        if let raw = object["id"] {
            switch raw {
            case .string: id = raw
            case .number(let literal) where Int(literal) != nil: id = raw
            default:
                return .now(Self.errorResponse(id: .null, code: RPCError.invalidRequest, message: "A request id must be a string or an integer."))
            }
        }
        guard object["jsonrpc"] == "2.0" else {
            return id.map { .now(Self.errorResponse(id: $0, code: RPCError.invalidRequest, message: "Only JSON-RPC 2.0 is spoken.")) }
        }
        guard let method = object["method"]?.stringValue else {
            return .now(Self.errorResponse(id: id ?? .null, code: RPCError.invalidRequest, message: "A request needs a method."))
        }
        let params: JSONObject
        switch object["params"] {
        case nil: params = JSONObject()
        case .object(let given)?: params = given
        default:
            return id.map { .now(Self.errorResponse(id: $0, code: RPCError.invalidParams, message: "params must be an object.")) }
        }
        guard let id else {
            log("notification \(Self.loggable(method))")
            if method == "notifications/cancelled", let cancelled = params["requestId"]?.serialized(), asking[cancelled] != nil { asking[cancelled] = true }
            return nil
        }
        log("request \(Self.loggable(method))")
        return request(id: id, method: method, params: params)
    }

    /// A method name for the log: only when it looks like one.
    private static func loggable(_ method: String) -> String {
        SchemaCheck.matches(method, "^[A-Za-z0-9/_.-]{1,64}$") ? method : "(unreadable)"
    }

    // MARK: Choosing the revision

    private func request(id: JSONValue, method: String, params: JSONObject) -> Reply {
        if method == "initialize" { return .now(initialize(id: id, params: params)) }

        let meta = params["_meta"]?.objectValue
        if params["_meta"] != nil, meta == nil {
            return .now(Self.errorResponse(id: id, code: RPCError.invalidParams, message: "_meta must be an object."))
        }
        let version: String
        switch meta?["io.modelcontextprotocol/protocolVersion"] {
        case .string(let requested)?:
            if ProtocolVersions.modern.contains(requested) {
                guard meta?["io.modelcontextprotocol/clientCapabilities"]?.objectValue != nil else {
                    return .now(Self.errorResponse(id: id, code: RPCError.invalidParams,
                                              message: "Invalid params: _meta needs io.modelcontextprotocol/clientCapabilities."))
                }
                version = requested
            } else if requested == legacyVersion {
                version = requested
            } else {
                return .now(Self.errorResponse(id: id, code: RPCError.unsupportedProtocolVersion, message: "Unsupported protocol version",
                                          data: ["supported": .array(ProtocolVersions.supported.map { .string($0) }),
                                                 "requested": .string(UntrustedText.clean(requested, limit: 40).text)]))
            }
        case nil:
            guard let legacyVersion else {
                return .now(Self.errorResponse(id: id, code: RPCError.invalidParams,
                                          message: "Invalid params: _meta needs io.modelcontextprotocol/protocolVersion (revision "
                                            + "2026-07-28), or start with initialize (earlier revisions)."))
            }
            version = legacyVersion
        default:
            return .now(Self.errorResponse(id: id, code: RPCError.invalidParams, message: "Invalid params: the protocol version must be a string."))
        }

        let features = ProtocolVersions.features(version)
        if let info = meta?["io.modelcontextprotocol/clientInfo"] { remember(info) }
        let result: Result<JSONObject, RPCFailure>
        switch method {
        case "server/discover" where features.modern: result = .success(discover())
        case "ping" where !features.modern: result = .success(JSONObject())
        case "tools/list": result = noCursor(params).map { tools(features) }
        case "tools/call":
            switch callTool(params, features) {
            case .now(let done): result = done
            case .later(let work):
                return .later { [self] in Self.resultResponse(id: id, body: finish(work(), method: method, features: features)) }
            }
        case "resources/list": result = noCursor(params).map { resources(features) }
        case "resources/templates/list": result = noCursor(params).map { ["resourceTemplates": []] }
        case "resources/read": result = readResource(params, features)
        case "prompts/list": result = noCursor(params).map { prompts(features) }
        case "prompts/get": result = getPrompt(params)
        default: result = .failure(RPCFailure(code: RPCError.methodNotFound, message: "Method not found."))
        }
        switch result {
        case .success(let body): return .now(Self.resultResponse(id: id, body: finish(body, method: method, features: features)))
        case .failure(let failure): return .now(Self.errorResponse(id: id, code: failure.code, message: failure.message))
        }
    }

    private func remember(_ info: JSONValue) {
        client = BridgeClientInfo(name: info["name"]?.stringValue ?? "", version: info["version"]?.stringValue ?? "")
    }

    /// `resultType`, `serverInfo` and the caching hints of 2026-07-28; nothing added for earlier revisions.
    private func finish(_ body: JSONObject, method: String, features: ProtocolFeatures) -> JSONObject {
        guard features.modern else { return body }
        var out = JSONObject()
        out["resultType"] = "complete"
        for (key, value) in body.pairs { out[key] = value }
        if ["server/discover", "tools/list", "prompts/list", "resources/list", "resources/templates/list", "resources/read"].contains(method) {
            out["ttlMs"] = .int(Self.cacheTTL)
            out["cacheScope"] = "public"
        }
        out["_meta"] = ["io.modelcontextprotocol/serverInfo": serverInfo(features)]
        return out
    }

    private func serverInfo(_ features: ProtocolFeatures) -> JSONValue {
        var info = JSONObject()
        info["name"] = .string(Self.serverName)
        if features.titles { info["title"] = "Open Orbital" }
        info["version"] = .string(content.version)
        return .object(info)
    }

    private static let capabilities: JSONValue = ["tools": [:], "resources": [:], "prompts": [:]]

    // MARK: Handshake and discovery

    private func initialize(id: JSONValue, params: JSONObject) -> JSONValue {
        // One handshake per connection: the revision never changes mid-connection (review finding F5).
        if legacyVersion != nil {
            return Self.errorResponse(id: id, code: RPCError.invalidRequest, message: "Already initialized: start a new connection for another revision.")
        }
        guard let requested = params["protocolVersion"]?.stringValue else {
            return Self.errorResponse(id: id, code: RPCError.invalidParams, message: "Invalid params: initialize needs protocolVersion.")
        }
        let version = ProtocolVersions.legacy.contains(requested) ? requested : ProtocolVersions.newestLegacy
        legacyVersion = version
        if let info = params["clientInfo"] { remember(info) }
        log("initialize: \(version)")
        let features = ProtocolVersions.features(version)
        return Self.resultResponse(id: id, body: [
            "protocolVersion": .string(version),
            "capabilities": Self.capabilities,
            "serverInfo": serverInfo(features),
            "instructions": .string(ServerText.instructions),
        ])
    }

    private func discover() -> JSONObject {
        [
            "supportedVersions": .array(ProtocolVersions.supported.map { .string($0) }),
            "capabilities": Self.capabilities,
            "instructions": .string(ServerText.instructions),
        ]
    }

    private func noCursor(_ params: JSONObject) -> Result<Void, RPCFailure> {
        // Every list fits one page, so no cursor was ever given out.
        params["cursor"] == nil || params["cursor"] == .null
            ? .success(()) : .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid cursor."))
    }

    // MARK: Tools

    private func tools(_ features: ProtocolFeatures) -> JSONObject {
        ["tools": .array(ToolCatalog.all.map { ToolCatalog.listing($0, features: features) })]
    }

    private enum Call {
        case now(Result<JSONObject, RPCFailure>)
        case later(@Sendable () -> JSONObject)
    }

    private func callTool(_ params: JSONObject, _ features: ProtocolFeatures) -> Call {
        func invalid(_ message: String) -> Call { .now(.failure(RPCFailure(code: RPCError.invalidParams, message: message))) }
        guard let name = params["name"]?.stringValue else { return invalid("Invalid params: tools/call needs a tool name.") }
        let arguments: JSONObject
        switch params["arguments"] {
        case nil: arguments = JSONObject()
        case .object(let given)?: arguments = given
        default: return invalid("Invalid params: arguments must be an object.")
        }
        guard let tool = ToolCatalog.tool(named: name) else { return invalid("Unknown tool.") }
        func now(_ outcome: ToolOutcome) -> Call { .now(.success(Self.toolResult(outcome, tool: tool, features))) }
        if let wait = limiter.admit(tool.name, now: clock()) {
            return now(.error(code: "rateLimited", sentence: ServerText.rateLimitedSentence(wait)))
        }
        if tool.needs == .later { return now(.error(code: "notYetAvailable", sentence: ServerText.notYetAvailableTool)) }
        if tool.needs == .app, link == nil { return now(.error(code: "noAppLink", sentence: ServerText.noAppLink)) }
        if let problem = SchemaCheck.problem(.object(arguments), tool.inputSchema) {
            return now(.error(code: "badArguments", sentence: ServerText.badArguments(problem)))
        }
        if let link, tool.needs == .app || ["get_status", "validate_recipe"].contains(tool.name) {
            let context = AppTools.Context(content: content, link: link, client: client)
            return .later { Self.toolResult(AppTools.run(tool.name, arguments, context), tool: tool, features) }
        }
        switch tool.name {
        case "get_status": return now(OfflineTools.status(content))
        case "get_recipe_format": return now(OfflineTools.recipeFormat(arguments, content))
        case "validate_recipe": return now(OfflineTools.validateRecipe(arguments))
        case "search_icons": return now(OfflineTools.searchIcons(arguments, content))
        default: return now(.error(code: "noAppLink", sentence: ServerText.noAppLink))
        }
    }

    /// Two text blocks (fixed server text, then the JSON inside the data tags) and the same JSON as `structuredContent`;
    /// an error is one text block `<code>: <sentence>` with `isError` and no `structuredContent` (design 3.0).
    private static func toolResult(_ outcome: ToolOutcome, tool: ToolSpec, _ features: ProtocolFeatures) -> JSONObject {
        switch outcome {
        case .picture(let value, let png):
            var body = toolResult(.result(value), tool: tool, features)
            body["content"] = .array([["type": "image", "data": .string(png), "mimeType": "image/png"]] + (body["content"]?.arrayValue ?? []))
            return body
        case .result(let value):
            var body: JSONObject = [
                "content": [
                    ["type": "text", "text": .string(ServerText.resultLead(tool.name))],
                    ["type": "text", "text": .string(UntrustedText.dataBlock(value))],
                ],
            ]
            if features.structuredContent { body["structuredContent"] = value }
            body["isError"] = false
            return body
        case .error(let code, let sentence):
            return ["content": [["type": "text", "text": .string("\(code): \(sentence)")]], "isError": true]
        case .refusal(let code, let sentence, let data):
            return ["content": [["type": "text", "text": .string("\(code): \(sentence) " + ServerText.refusalLead)],
                                ["type": "text", "text": .string(UntrustedText.dataBlock(data))]], "isError": true]
        }
    }

    // MARK: Resources

    private func resources(_ features: ProtocolFeatures) -> JSONObject {
        let list: [JSONValue] = content.resources.map { loaded in
            var item = JSONObject()
            item["uri"] = .string(loaded.entry.uri)
            item["name"] = .string(loaded.entry.name)
            if features.titles { item["title"] = .string(loaded.entry.title) }
            item["description"] = .string(loaded.entry.description)
            item["mimeType"] = .string(loaded.entry.mimeType)
            item["size"] = .int(loaded.text.utf8.count)
            return .object(item)
        }
        return ["resources": .array(list)]
    }

    private func readResource(_ params: JSONObject, _ features: ProtocolFeatures) -> Result<JSONObject, RPCFailure> {
        guard let uri = params["uri"]?.stringValue else {
            return .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid params: resources/read needs a uri."))
        }
        // Only an exact match with a listed URI: a client's text never becomes a path.
        guard let loaded = content.resource(uri: uri) else {
            return .failure(RPCFailure(code: features.modern ? RPCError.invalidParams : RPCError.legacyResourceNotFound,
                                       message: "Resource not found."))
        }
        return .success(["contents": [["uri": .string(loaded.entry.uri), "mimeType": .string(loaded.entry.mimeType),
                                       "text": .string(loaded.text)]]])
    }

    // MARK: Prompts

    private func prompts(_ features: ProtocolFeatures) -> JSONObject {
        let list: [JSONValue] = PromptCatalog.all.map { prompt in
            var item = JSONObject()
            item["name"] = .string(prompt.name)
            if features.titles { item["title"] = .string(prompt.title) }
            item["description"] = .string(prompt.description)
            item["arguments"] = .array(prompt.arguments.map { ["name": .string($0.name), "description": .string($0.description),
                                                               "required": false] })
            return .object(item)
        }
        return ["prompts": .array(list)]
    }

    private func getPrompt(_ params: JSONObject) -> Result<JSONObject, RPCFailure> {
        guard let name = params["name"]?.stringValue, let prompt = PromptCatalog.prompt(named: name) else {
            return .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid params: unknown prompt."))
        }
        var values: [String: String] = [:]
        switch params["arguments"] {
        case nil, .null?: break
        case .object(let given)?:
            for (key, value) in given.pairs {
                guard prompt.arguments.contains(where: { $0.name == key }) else {
                    return .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid params: this prompt does not take that argument."))
                }
                guard let text = value.stringValue else {
                    return .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid params: prompt arguments are strings."))
                }
                values[key] = text
            }
        default: return .failure(RPCFailure(code: RPCError.invalidParams, message: "Invalid params: arguments must be an object."))
        }
        return .success([
            "description": .string(prompt.description),
            "messages": [["role": "user", "content": ["type": "text", "text": .string(prompt.text(values))]]],
        ])
    }

    // MARK: Messages

    static func resultResponse(id: JSONValue, body: JSONObject) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": .object(body)]
    }

    static func errorResponse(id: JSONValue, code: Int, message: String, data: JSONValue? = nil) -> JSONValue {
        var error: JSONObject = ["code": .int(code), "message": .string(message)]
        if let data { error["data"] = data }
        return ["jsonrpc": "2.0", "id": id, "error": .object(error)]
    }
}

struct RPCFailure: Error {
    let code: Int
    let message: String
}
