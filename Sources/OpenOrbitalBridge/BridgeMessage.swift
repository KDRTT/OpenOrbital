import Foundation

// The messages between the MCP helper and the app (docs/history/DESIGN-mcp.md 1.3): one JSON object per line. Private and
// versioned; never MCP, so the app never parses JSON-RPC from a client. Each side reads only the other side's messages,
// strictly: anything else is nil and the reader closes the connection. Unknown fields are ignored (a newer peer of the same
// version may add one).

/// A version and build of the app's bundle.
public struct BridgeBuild: Hashable, Sendable {
    public var version: String
    public var build: String
    public init(version: String, build: String) { self.version = version; self.build = build }

    init?(_ value: JSONValue?) {
        guard let version = value?["version"]?.stringValue, let build = value?["build"]?.stringValue,
              version.utf8.count <= 40, build.utf8.count <= 40 else { return nil }
        self.init(version: version, build: build)
    }

    var json: JSONValue { ["version": .string(version), "build": .string(build)] }
}

/// What the AI client says about itself (MCP `clientInfo`). Nobody checks it; the app shows it only as "calls itself …".
public struct BridgeClientInfo: Hashable, Sendable {
    public static let limit = 64
    public var name: String
    public var version: String

    /// Cleaned and cut when made, on both sides.
    public init(name: String, version: String) {
        self.name = UntrustedText.clean(name, limit: Self.limit).text
        self.version = UntrustedText.clean(version, limit: Self.limit).text
    }

    init(_ value: JSONValue?) {
        self.init(name: value?["name"]?.stringValue ?? "", version: value?["version"]?.stringValue ?? "")
    }

    var json: JSONValue { ["name": .string(name), "version": .string(version)] }
}

/// Why the app refuses a helper.
public enum BridgeRefusal: String, CaseIterable, Hashable, Sendable {
    /// Four helpers are connected already.
    case busy
    /// The peer is not this app's signed helper.
    case notTrusted
    /// The helper speaks no version the app takes.
    case bridgeVersion
}

/// What the helper sends.
public enum HelperMessage: Hashable, Sendable {
    case hello(versions: [Int], helper: BridgeBuild, client: BridgeClientInfo)
    case request(id: Int, op: String, args: JSONObject, waitMs: Int)

    public var line: Data {
        switch self {
        case .hello(let versions, let helper, let client):
            let value: JSONValue = ["type": "hello", "bridge": .array(versions.map { .int($0) }), "helper": helper.json, "client": client.json]
            return value.serializedData()
        case .request(let id, let op, let args, let waitMs):
            var object: JSONObject = ["id": .int(id), "op": .string(op), "args": .object(args)]
            if waitMs > 0 { object["waitMs"] = .int(waitMs) }
            return JSONValue.object(object).serializedData()
        }
    }

    public init?(line: Data) {
        guard let value = try? JSONParser.parse(line, maxDepth: BridgeLimits.maxDepth), let object = value.objectValue else { return nil }
        if object["type"] == "hello" {
            guard let list = object["bridge"]?.arrayValue, (1...16).contains(list.count) else { return nil }
            let versions = list.compactMap(\.intValue)
            guard versions.count == list.count, let helper = BridgeBuild(object["helper"]) else { return nil }
            self = .hello(versions: versions, helper: helper, client: BridgeClientInfo(object["client"]))
            return
        }
        guard object["type"] == nil, let id = object["id"]?.intValue, id > 0, let op = object["op"]?.stringValue, op.utf8.count <= 64,
              let args = object["args"]?.objectValue else { return nil }
        var waitMs = 0
        if let wait = object["waitMs"] {
            guard let given = wait.intValue, (0...BridgeLimits.maxWaitMs).contains(given) else { return nil }
            waitMs = given
        }
        self = .request(id: id, op: op, args: args, waitMs: waitMs)
    }
}

/// An answer that says no: a code from a fixed list. The helper writes the sentence the AI reads, so no text of the app's
/// answer ever becomes a sentence; `detail` holds numbers and values as data.
public struct BridgeError: Error, Hashable, Sendable {
    public var code: String
    public var detail: JSONObject
    public init(_ code: String, _ detail: JSONObject = JSONObject()) { self.code = code; self.detail = detail }
}

/// What the app sends.
public enum AppMessage: Hashable, Sendable {
    case welcome(version: Int, app: BridgeBuild)
    case refused(BridgeRefusal, app: BridgeBuild?)
    case answer(id: Int, Result<JSONValue, BridgeError>)
    /// The app lets this connection go because nothing was asked for a while. Every request it had taken is answered
    /// before this line; one that is not was never run.
    case leaving

    public var line: Data {
        switch self {
        case .welcome(let version, let app):
            return (["type": "welcome", "bridge": .int(version), "app": app.json] as JSONValue).serializedData()
        case .leaving: return (["type": "leaving"] as JSONValue).serializedData()
        case .refused(let reason, let app):
            var object: JSONObject = ["type": "refused", "reason": .string(reason.rawValue)]
            if let app { object["app"] = app.json }
            return JSONValue.object(object).serializedData()
        case .answer(let id, .success(let result)):
            return (["id": .int(id), "ok": true, "result": result] as JSONValue).serializedData()
        case .answer(let id, .failure(let error)):
            return (["id": .int(id), "ok": false, "error": ["code": .string(error.code), "detail": .object(error.detail)]] as JSONValue).serializedData()
        }
    }

    public init?(line: Data) {
        guard let value = try? JSONParser.parse(line, maxDepth: BridgeLimits.maxDepth), let object = value.objectValue else { return nil }
        switch object["type"] {
        case "welcome"?:
            guard let version = object["bridge"]?.intValue, let app = BridgeBuild(object["app"]) else { return nil }
            self = .welcome(version: version, app: app)
        case "leaving"?: self = .leaving
        case "refused"?:
            guard let reason = object["reason"]?.stringValue.flatMap(BridgeRefusal.init(rawValue:)) else { return nil }
            self = .refused(reason, app: BridgeBuild(object["app"]))
        case nil:
            guard let id = object["id"]?.intValue, let ok = object["ok"]?.boolValue else { return nil }
            if ok {
                guard let result = object["result"] else { return nil }
                self = .answer(id: id, .success(result))
            } else {
                guard let code = object["error"]?["code"]?.stringValue, code.utf8.count <= 64 else { return nil }
                self = .answer(id: id, .failure(BridgeError(code, object["error"]?["detail"]?.objectValue ?? JSONObject())))
            }
        default: return nil
        }
    }
}
