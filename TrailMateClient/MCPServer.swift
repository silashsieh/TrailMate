import Foundation
import Synchronization

// The Model Context Protocol server behind `trailmate mcp`: JSON-RPC 2.0, one
// message per line. It holds no TrailMate state and connects to the app only
// inside a tool call, so it starts and lists its tools while the app is closed.
//
// MCP has two eras, and clients of both are in use. Up to 2025-11-25 a client
// opens with an `initialize` handshake. From 2026-07-28 there is no handshake:
// every request names its protocol version in `_meta`. Whether that field is
// there decides, per request, which rules apply.
final class MCPServer: Sendable {
    static let statelessVersion = "2026-07-28"
    static let handshakeVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let handshake = Mutex<String?>(nil)
    // The ids of tool calls that are neither answered nor cancelled.
    private let pendingCalls = Mutex<Set<JSON>>([])
    // Tool calls run one at a time and in order, because clients send several
    // at once and "route" has to reach the app before "play". They run apart
    // from receive(_:) so that a slow one does not hold up a ping.
    private let calls = DispatchQueue(label: "com.harry.trailmate.mcp.calls")
    private let client: AppClient
    private let identity: JSON
    private let send: @Sendable (String) -> Void
    private let log: @Sendable (String) -> Void

    // `send` and `log` get one line at a time, without its newline, from any
    // thread. `log` must not wait: a client need not read what it writes.
    init(client: AppClient, version: String,
         send: @escaping @Sendable (String) -> Void, log: @escaping @Sendable (String) -> Void) {
        self.client = client
        self.identity = ["name": "trailmate", "title": "TrailMate", "version": .string(version)]
        self.send = send
        self.log = log
    }

    // Takes the next line from the client. Does not wait for tool calls.
    func receive(_ line: String) {
        guard !line.allSatisfy(\.isWhitespace) else { return }
        guard let message = try? JSON(parsing: line) else { return answer(JSONRPCError.parse.response(to: nil)) }
        if case .array(let batch) = message, !batch.isEmpty, handshakeVersion == "2025-03-26" {
            // The only version with batches, which it requires servers to accept.
            calls.async { [self, entries = batch.map(begin)] in
                let replies = entries.compactMap { $0() }
                if !replies.isEmpty { answer(.array(replies)) }
            }
        } else if message["method"] == "tools/call" {
            calls.async { [self, call = begin(message)] in call().map(answer) }
        } else if let reply = reply(to: message) {
            answer(reply)
        }
    }

    // Handles a message as far as possible right away. What is returned gives
    // its reply, and has to run on the queue, since for a tool call it is the
    // call itself.
    private func begin(_ message: JSON) -> @Sendable () -> JSON? {
        guard message["method"] == "tools/call", let id = message["id"] else {
            let reply = reply(to: message)
            return { reply }
        }
        guard pendingCalls.withLock({ $0.insert(id).inserted }) else {
            return { JSONRPCError.invalidRequest("This id is already in use.").response(to: id) }
        }
        return { [self] in
            // A call cancelled while it waited never reaches the app. One
            // cancelled later cannot be undone, but is not answered.
            guard pendingCalls.withLock({ $0.contains(id) }) else { return nil }
            let reply = reply(to: message)
            return pendingCalls.withLock({ $0.remove(id) }) == nil ? nil : reply
        }
    }

    // Waits for the calls already received, so input that ends right after a
    // request, as in `echo ... | trailmate mcp`, still gets its answer.
    func finish() {
        calls.sync {}
    }

    private var handshakeVersion: String? { handshake.withLock { $0 } }

    private func answer(_ message: JSON) {
        if case .string(let problem)? = message["error"]?["message"] { log(problem) }
        send(message.line)
    }

    // nil for whatever must not be answered: notifications, and responses,
    // which nobody owes a server that sends no requests.
    private func reply(to message: JSON) -> JSON? {
        let usableID: JSON? = switch message["id"] {
        case .string?, .integer?: message["id"]
        default: nil
        }
        guard case .string(let method)? = message["method"] else {
            if message["result"] != nil || message["error"] != nil { return nil }
            return JSONRPCError.invalidRequest("The message has no method.").response(to: usableID)
        }
        guard message["id"] != nil else {
            if method == "notifications/cancelled", let cancelled = message["params"]?["requestId"] {
                pendingCalls.withLock { _ = $0.remove(cancelled) }
            }
            return nil
        }
        guard let id = usableID, message["jsonrpc"] == "2.0" else {
            return JSONRPCError.invalidRequest("A request needs jsonrpc \"2.0\" and a string or integer id.")
                .response(to: usableID)
        }
        do throws(JSONRPCError) {
            guard case .object(let params) = message["params"] ?? [:] else {
                throw .invalidParams("params must be an object.")
            }
            return ["jsonrpc": "2.0", "id": id, "result": .object(try result(of: method, params))]
        } catch {
            return error.response(to: id)
        }
    }

    private func result(of method: String, _ params: [String: JSON]) throws(JSONRPCError) -> [String: JSON] {
        let meta = params["_meta"]
        guard let requested = meta?["io.modelcontextprotocol/protocolVersion"] else {
            return try handshakeResult(of: method, params)
        }
        guard case .string(let version) = requested else {
            throw .invalidParams("The protocol version in _meta must be a string.")
        }
        guard version == Self.statelessVersion else {
            throw .unsupportedVersion(version, supported: Self.statelessVersion)
        }
        guard case .object? = meta?["io.modelcontextprotocol/clientCapabilities"] else {
            throw .invalidParams("_meta must include io.modelcontextprotocol/clientCapabilities.")
        }
        return try statelessResult(of: method, params)
    }

    private func statelessResult(of method: String, _ params: [String: JSON]) throws(JSONRPCError) -> [String: JSON] {
        var result: [String: JSON]
        switch method {
        case "server/discover":
            result = ["supportedVersions": [.string(Self.statelessVersion)], "capabilities": ["tools": [:]],
                      "instructions": .string(MCPTool.instructions)]
        case "tools/list": result = try toolList(params)
        case "tools/call": result = try callTool(params)
        default: throw .methodNotFound(method)
        }
        if method != "tools/call" {
            // The same for everyone, and fixed until the app is updated.
            result["ttlMs"] = 3_600_000
            result["cacheScope"] = "public"
        }
        result["resultType"] = "complete"
        result["_meta"] = ["io.modelcontextprotocol/serverInfo": identity]
        return result
    }

    private func handshakeResult(of method: String, _ params: [String: JSON]) throws(JSONRPCError) -> [String: JSON] {
        switch method {
        case "initialize":
            guard case .string(let requested)? = params["protocolVersion"] else {
                throw .invalidParams("initialize needs a protocolVersion.")
            }
            // A client that cannot use the version offered instead disconnects.
            let version = Self.handshakeVersions.contains(requested) ? requested : Self.handshakeVersions[0]
            handshake.withLock { $0 = version }
            return ["protocolVersion": .string(version), "capabilities": ["tools": [:]],
                    "serverInfo": identity, "instructions": .string(MCPTool.instructions)]
        case "ping":
            return [:]
        case "tools/list" where handshakeVersion != nil:
            return try toolList(params)
        case "tools/call" where handshakeVersion != nil:
            return try callTool(params)
        case "tools/list", "tools/call", "server/discover":
            throw .invalidParams("Send initialize first, or name protocol version \(Self.statelessVersion) in _meta.")
        default:
            throw .methodNotFound(method)
        }
    }

    private func toolList(_ params: [String: JSON]) throws(JSONRPCError) -> [String: JSON] {
        // The list is never split into pages, so no cursor can be one of ours.
        guard (params["cursor"] ?? .null) == .null else { throw .invalidParams("Unknown cursor.") }
        return ["tools": .array(MCPTool.all.map(\.definition))]
    }

    private func callTool(_ params: [String: JSON]) throws(JSONRPCError) -> [String: JSON] {
        guard case .string(let name)? = params["name"] else {
            throw .invalidParams("tools/call needs the name of a tool.")
        }
        guard let tool = MCPTool.all.first(where: { $0.name == name }) else {
            throw .invalidParams("Unknown tool: \(name)")
        }
        guard case .object(let arguments) = params["arguments"] ?? [:] else {
            throw .invalidParams("arguments must be an object.")
        }
        do {
            let text = try tool.action(MCPArguments(arguments, allowed: tool.parameters.keys), client)
            return ["content": [["type": "text", "text": .string(text)]], "isError": false]
        } catch {
            let problem = MCPToolError.explain(error, from: name)
            log("\(name): \(problem)")
            return ["content": [["type": "text", "text": .string(problem)]], "isError": true]
        }
    }
}
