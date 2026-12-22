import Foundation
import Testing

// The protocol side of `trailmate mcp`, message by message: framing, both of
// MCP's eras, and everything a client can get wrong. No app is involved.
struct MCPServerTests {
    private let exchange = MCPExchange()

    // MARK: - Handshake (up to 2025-11-25)

    @Test(arguments: [
        ("2025-11-25", "2025-11-25"), ("2025-06-18", "2025-06-18"), ("2025-03-26", "2025-03-26"),
        ("2024-11-05", "2024-11-05"),
        // Unknown versions, and the one without a handshake, get our newest.
        ("1.0", "2025-11-25"), ("2026-07-28", "2025-11-25"),
    ])
    func initializeAgreesOnAVersion(requested: String, answered: String) async throws {
        let reply = try await exchange.reply(
            to: MCPExchange.request("initialize", ["protocolVersion": .string(requested), "capabilities": [:]]))
        #expect(reply == ["jsonrpc": "2.0", "id": 1, "result": [
            "protocolVersion": .string(answered), "capabilities": ["tools": [:]],
            "serverInfo": ["name": "trailmate", "title": "TrailMate", "version": "9.9"],
            "instructions": .string(MCPTool.instructions),
        ]])
    }

    @Test func initializeNeedsAVersion() async throws {
        #expect(try await exchange.reply(to: MCPExchange.request("initialize", [:])).errorCode == -32602)
    }

    @Test func toolsNeedAHandshakeOrAVersion() async throws {
        exchange.receive(MCPExchange.request("tools/list", id: 1))
        exchange.receive(MCPExchange.call("status", id: 2))
        exchange.receive(MCPExchange.request("server/discover", id: 3))
        #expect(try await exchange.replies().map(\.errorCode) == [-32602, -32602, -32602])
    }

    @Test func pingIsAnsweredBeforeAndAfterTheHandshake() async throws {
        let empty: JSON = ["jsonrpc": "2.0", "id": 1, "result": [:]]
        #expect(try await exchange.reply(to: MCPExchange.request("ping")) == empty)
        exchange.shakeHands()
        #expect(try await exchange.reply(to: MCPExchange.request("ping")) == empty)
    }

    @Test func handshakeClientsGetNoFieldsFromTheLaterVersion() async throws {
        exchange.shakeHands()
        exchange.receive(MCPExchange.request("tools/list", id: 1))
        exchange.receive(MCPExchange.call("status", id: 2))
        let replies = try await exchange.replies()
        #expect(replies.count == 2)
        for reply in replies {
            for field in ["resultType", "_meta", "ttlMs", "cacheScope"] { #expect(reply["result"]?[field] == nil) }
        }
        #expect(replies.first?.tools?.count == MCPTool.all.count)
    }

    // A handshake-era client may send _meta for its own purposes.
    @Test func metaWithoutAVersionIsStillAHandshakeRequest() async throws {
        exchange.shakeHands()
        let reply = try await exchange.reply(to: MCPExchange.request("tools/list", ["_meta": ["progressToken": 7]]))
        #expect(reply.tools != nil)
    }

    // MARK: - No handshake (2026-07-28)

    @Test func discoverDescribesTheServer() async throws {
        let reply = try await exchange.reply(to: MCPExchange.request("server/discover", ["_meta": MCPExchange.meta()]))
        #expect(reply["result"] == [
            "resultType": "complete", "supportedVersions": ["2026-07-28"], "capabilities": ["tools": [:]],
            "instructions": .string(MCPTool.instructions), "ttlMs": 3_600_000, "cacheScope": "public",
            "_meta": ["io.modelcontextprotocol/serverInfo": [
                "name": "trailmate", "title": "TrailMate", "version": "9.9",
            ]],
        ])
    }

    @Test func requestsNamingTheirVersionNeedNoHandshake() async throws {
        exchange.receive(MCPExchange.request("tools/list", id: 1, ["_meta": MCPExchange.meta()]))
        exchange.receive(MCPExchange.request("tools/call", id: 2, ["name": "status", "_meta": MCPExchange.meta()]))
        let replies = try await exchange.replies()
        #expect(replies.first?.tools?.count == MCPTool.all.count)
        #expect(replies.first?["result"]?["cacheScope"] == "public")
        #expect(replies.last?["result"]?["isError"] == true)
        #expect(replies.last?["result"]?["ttlMs"] == nil)
        for reply in replies {
            #expect(reply["result"]?["resultType"] == "complete")
            #expect(reply["result"]?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"] == "trailmate")
        }
    }

    @Test(arguments: ["2025-11-25", "2099-01-01"])
    func unsupportedVersionNamesTheSupportedOne(version: String) async throws {
        let meta = MCPExchange.meta(version: .string(version))
        let reply = try await exchange.reply(to: MCPExchange.request("tools/list", ["_meta": meta]))
        #expect(reply["error"] == [
            "code": -32022, "message": "Unsupported protocol version",
            "data": ["supported": ["2026-07-28"], "requested": .string(version)],
        ])
    }

    @Test(arguments: [
        ["io.modelcontextprotocol/protocolVersion": "2026-07-28"],
        ["io.modelcontextprotocol/protocolVersion": 20260728, "io.modelcontextprotocol/clientCapabilities": [:]],
    ] as [JSON])
    func malformedMetaIsRefused(meta: JSON) async throws {
        let reply = try await exchange.reply(to: MCPExchange.request("tools/list", ["_meta": meta]))
        #expect(reply.errorCode == -32602)
    }

    @Test(arguments: ["initialize", "ping", "subscriptions/listen", "resources/list"])
    func methodsThisVersionOrServerLacksAreNotFound(method: String) async throws {
        let reply = try await exchange.reply(to: MCPExchange.request(method, ["_meta": MCPExchange.meta()]))
        #expect(reply.errorCode == -32601)
    }

    // MARK: - Framing

    @Test(arguments: ["{", "nonsense", #"{"jsonrpc":"2.0","id":1,"method":"ping""#, "{} {}"])
    func brokenJSONIsAParseErrorWithoutAnID(line: String) async throws {
        exchange.server.receive(line)
        #expect(try await exchange.replies() == [JSONRPCError.parse.response(to: nil)])
        #expect(exchange.sentLines.first?.contains(#""id""#) == false)
        #expect(!exchange.logged.isEmpty)
    }

    @Test func serverKeepsGoingAfterABrokenLine() async throws {
        exchange.server.receive("{")
        exchange.receive(MCPExchange.request("ping", id: 2))
        #expect(try await exchange.replies().last?["id"] == 2)
    }

    @Test(arguments: ["", " ", "\t", "\r"])
    func blankLinesAreSkipped(line: String) async throws {
        exchange.server.receive(line)
        #expect(try await exchange.replies().isEmpty)
    }

    @Test func aReplyIsAlwaysOneLine() async throws {
        exchange.shakeHands()
        let reply = try await exchange.reply(to: MCPExchange.call("a\nb\r\u{2028}c"))
        #expect(reply["error"]?["message"] == "Unknown tool: a\nb\r\u{2028}c")
        #expect(exchange.sentLines.allSatisfy { !$0.utf8.contains(0x0A) && !$0.utf8.contains(0x0D) })
    }

    // MARK: - Ids

    @Test(arguments: [0, -1, .integer(.max), "", "1", "ü\n\"", "550e8400-e29b"] as [JSON])
    func idComesBackUnchanged(id: JSON) async throws {
        #expect(try await exchange.reply(to: MCPExchange.request("ping", id: id))["id"] == id)
    }

    @Test(arguments: [.null, .number(1.5), true, [1], ["a": 1]] as [JSON])
    func unusableIDsAreRefusedWithoutEchoingThem(id: JSON) async throws {
        exchange.shakeHands()
        exchange.receive(MCPExchange.request("ping", id: id))
        exchange.receive(MCPExchange.call("status", id: id))
        let replies = try await exchange.replies()
        #expect(replies.map(\.errorCode) == [-32600, -32600])
        #expect(replies.allSatisfy { $0["id"] == nil })
    }

    // MARK: - Messages that are not requests

    @Test func notificationsAndResponsesGetNoReply() async throws {
        exchange.shakeHands()
        for message: JSON in [
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "method": "notifications/unheard-of", "params": ["a": 1]],
            ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": "gone"]],
            ["jsonrpc": "2.0", "method": "notifications/cancelled"],
            ["jsonrpc": "2.0", "method": "tools/call", "params": ["name": "status"]],
            ["jsonrpc": "2.0", "id": 4, "result": [:]],
            ["jsonrpc": "2.0", "id": 4, "error": ["code": -1, "message": "no"]],
            ["jsonrpc": "2.0", "error": ["code": -1, "message": "no"]],
        ] { exchange.receive(message) }
        #expect(try await exchange.replies().isEmpty)
        #expect(exchange.logged.isEmpty)
    }

    @Test(arguments: [
        ("[]", nil), ("7", nil), (#""ping""#, nil), ("{}", nil), (#"{"id":5}"#, 5),
        (#"{"id":5,"method":"ping"}"#, 5), (#"{"jsonrpc":"1.0","id":5,"method":"ping"}"#, 5),
        (#"{"jsonrpc":"2.0","id":5,"method":6}"#, 5),
    ] as [(String, JSON?)])
    func messagesThatAreNotJSONRPCAreInvalid(line: String, id: JSON?) async throws {
        exchange.server.receive(line)
        let replies = try await exchange.replies()
        #expect(replies.map(\.errorCode) == [-32600])
        #expect(replies.first?["id"] == id)
    }

    // MARK: - Requests that cannot be served

    @Test(arguments: [
        (MCPExchange.request("resources/list"), -32601), (MCPExchange.request("notifications/initialized"), -32601),
        (MCPExchange.request("tools/list", [1]), -32602), (MCPExchange.request("tools/list", ["cursor": "2"]), -32602),
        (MCPExchange.request("tools/call"), -32602), (MCPExchange.request("tools/call", ["name": 3]), -32602),
        (MCPExchange.call("fly"), -32602), (MCPExchange.call("Teleport"), -32602),
        (MCPExchange.call("teleport", [1, 2]), -32602),
    ])
    func badRequestsAreProtocolErrors(request: JSON, code: Int) async throws {
        exchange.shakeHands()
        let reply = try await exchange.reply(to: request)
        #expect(reply.errorCode == code)
        #expect(reply["id"] == 1)
        #expect(reply["result"] == nil)
    }

    // MARK: - Batches (2025-03-26 only)

    @Test func batchIsAnsweredWithOneArray() async throws {
        exchange.shakeHands(version: "2025-03-26")
        exchange.receive([
            MCPExchange.request("ping", id: 1), ["jsonrpc": "2.0", "method": "notifications/initialized"],
            MCPExchange.call("status", id: "b"), 9,
        ])
        guard case .array(let replies)? = try await exchange.replies().first else {
            Issue.record("expected an array"); return
        }
        #expect(exchange.sentLines.count == 1)
        #expect(replies.map { $0["id"] } == [1, "b", nil])
        #expect(replies.last?.errorCode == -32600)
    }

    @Test func anIDCannotBeUsedTwiceInABatch() async throws {
        exchange.shakeHands(version: "2025-03-26")
        exchange.receive([MCPExchange.call("status", id: 1), MCPExchange.call("clear", id: 1)])
        guard case .array(let replies)? = try await exchange.replies().first else {
            Issue.record("expected an array"); return
        }
        #expect(replies.map { $0["result"]?["isError"] } == [true, nil])
        #expect(replies.map(\.errorCode) == [nil, -32600])
    }

    @Test func batchOfNotificationsGetsNoReply() async throws {
        exchange.shakeHands(version: "2025-03-26")
        exchange.receive([["jsonrpc": "2.0", "method": "notifications/initialized"]])
        #expect(try await exchange.replies().isEmpty)
    }

    @Test func otherVersionsHaveNoBatches() async throws {
        exchange.shakeHands(version: "2025-06-18")
        #expect(try await exchange.reply(to: [MCPExchange.request("ping")]).errorCode == -32600)
    }
}
