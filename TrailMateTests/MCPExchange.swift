import Foundation
import Synchronization
import Testing

// An MCPServer running in the test itself, with what it sends and logs kept
// for inspection. The default socket does not exist, so nothing it does can
// reach an app.
final class MCPExchange: Sendable {
    static let absentSocket = "/tmp/TrailMate-Tests-absent/ai.sock"

    private final class Transcript: Sendable {
        let sent = Mutex<[String]>([])
        let logged = Mutex<[String]>([])
    }

    let server: MCPServer
    private let transcript: Transcript

    init(socketPath: String = absentSocket) {
        let transcript = Transcript()
        self.transcript = transcript
        let client = AppClient(socketPath: socketPath, timeouts: RunningCommandServer.clientTimeouts)
        server = MCPServer(client: client, version: "9.9",
                           send: { line in transcript.sent.withLock { $0.append(line) } },
                           log: { line in transcript.logged.withLock { $0.append(line) } })
    }

    var sentLines: [String] { transcript.sent.withLock { $0 } }
    var logged: [String] { transcript.logged.withLock { $0 } }

    func receive(_ message: JSON) { server.receive(message.line) }

    // Opens the connection as a client before 2026-07-28 does, and forgets
    // the answer.
    func shakeHands(version: String = "2025-11-25") {
        receive(["jsonrpc": "2.0", "id": "hello", "method": "initialize", "params": [
            "protocolVersion": .string(version), "capabilities": [:], "clientInfo": ["name": "test", "version": "1"],
        ]])
        receive(["jsonrpc": "2.0", "method": "notifications/initialized"])
        transcript.sent.withLock { $0.removeAll() }
    }

    // Everything sent so far, once all calls have finished.
    func replies() async throws -> [JSON] {
        let server = server
        try await offMainActor { server.finish() }
        return try sentLines.map(JSON.init(parsing:))
    }

    // Receives the messages and returns the only reply to them.
    func reply(to messages: JSON...) async throws -> JSON {
        messages.forEach(receive)
        let replies = try await replies()
        try #require(replies.count == 1, "expected one reply, got \(replies)")
        return replies[0]
    }

    static func request(_ method: String, id: JSON = 1, _ params: JSON? = nil) -> JSON {
        var fields: [String: JSON] = ["jsonrpc": "2.0", "id": id, "method": .string(method)]
        fields["params"] = params
        return .object(fields)
    }

    static func call(_ tool: String, id: JSON = 1, _ arguments: JSON = [:]) -> JSON {
        request("tools/call", id: id, ["name": .string(tool), "arguments": arguments])
    }

    // The `_meta` that makes a request a 2026-07-28 one.
    static func meta(version: JSON = .string(MCPServer.statelessVersion)) -> JSON {
        ["io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientCapabilities": [:]]
    }
}

extension JSON: ExpressibleByFloatLiteral {
    init(floatLiteral value: Double) { self = .number(value) }
}

extension JSON {
    var errorCode: Int? {
        guard case .integer(let code)? = self["error"]?["code"] else { return nil }
        return code
    }

    // The text of a tool result.
    var resultText: String? {
        guard case .array(let content)? = self["result"]?["content"], content.count == 1,
              content[0]["type"] == "text", case .string(let text)? = content[0]["text"] else { return nil }
        return text
    }

    var tools: [JSON]? {
        guard case .array(let tools)? = self["result"]?["tools"] else { return nil }
        return tools
    }
}
