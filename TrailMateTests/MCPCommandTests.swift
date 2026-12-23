import Foundation
import Testing
@testable import TrailMate

// End to end: an MCP client's side of a session with the embedded binary,
// against the app's real socket server. Serialized for the same reason as
// CommandLineToolTests.
@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor
struct MCPCommandTests {
    @Test func aSessionTeleportsAndEndsWithItsInput() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let server = try await MCPProcess.start(socketPath: app.socketPath)

        let hello = try await server.reply(to: MCPExchange.request("initialize", id: 0, [
            "protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "test", "version": "1"],
        ]))
        #expect(hello["result"]?["protocolVersion"] == "2025-06-18")
        let version = try #require(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        #expect(hello["result"]?["serverInfo"]?["version"] == .string(version))
        try server.send(["jsonrpc": "2.0", "method": "notifications/initialized"])

        let list = try await server.reply(to: MCPExchange.request("tools/list", id: 1))
        #expect(list["id"] == 1)
        #expect(list.tools == MCPTool.all.map(\.definition))

        let result = try await server.reply(to: MCPExchange.call("teleport", id: "t", [
            "device": "D", "latitude": 25.033, "longitude": 121.5654,
        ]))
        #expect(result["id"] == "t")
        #expect(result["result"]?["isError"] == false)
        #expect(app.dispatcher.commands == [.teleport(udid: "D", latitude: 25.033, longitude: 121.5654)])

        try server.closeInput()
        #expect(try await server.nextLine() == nil)
        let end = try await server.exit()
        #expect(end.code == 0)
        #expect(end.stderr.isEmpty)
    }

    @Test func aSessionWithoutAHandshakeWorksToo() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let server = try await MCPProcess.start(socketPath: MCPExchange.absentSocket, arguments: ["--socket", app.socketPath])

        let found = try await server.reply(to: MCPExchange.request("server/discover", ["_meta": MCPExchange.meta()]))
        #expect(found["result"]?["supportedVersions"] == ["2026-07-28"])
        let result = try await server.reply(to: MCPExchange.request("tools/call", id: 2, [
            "name": "clear", "arguments": ["device": "D"], "_meta": MCPExchange.meta(),
        ]))
        #expect(result["result"]?["isError"] == false)
        #expect(app.dispatcher.commands == [.clear(udid: "D")])
    }

    // One process outlives the app being closed, opened, and closed again.
    @Test func serverWorksBeforeTrailMateOpensAndAfterItCloses() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.server.stop()
        let server = try await MCPProcess.start(socketPath: app.socketPath)
        _ = try await server.reply(to: MCPExchange.request("initialize", ["protocolVersion": "2025-11-25"]))
        #expect(try await server.reply(to: MCPExchange.request("tools/list")).tools?.count == MCPTool.all.count)
        #expect(try await server.reply(to: MCPExchange.call("status"))["result"]?["isError"] == true)

        app.server.start()
        #expect(try await server.reply(to: MCPExchange.call("status"))["result"]?["isError"] == false)
        app.server.stop()
        #expect(try await server.reply(to: MCPExchange.call("status"))["result"]?["isError"] == true)

        try server.closeInput()
        let end = try await server.exit()
        #expect(end.code == 0)
        #expect(end.stderr.components(separatedBy: "trailmate mcp: status: ").count == 3)
    }

    // As with `echo ... | trailmate mcp`: the input ends before the answers.
    @Test func requestsReceivedBeforeTheInputEndsAreAnswered() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let server = try await MCPProcess.start(socketPath: app.socketPath)
        try server.send(MCPExchange.request("initialize", id: 1, ["protocolVersion": "2025-11-25"]))
        try server.send(MCPExchange.call("route", id: 2, ["device": "D", "points": [
            ["latitude": 1, "longitude": 2], ["latitude": 3, "longitude": 4],
        ]]))
        try server.send(MCPExchange.call("play", id: 3, ["device": "D"]))
        try server.closeInput()

        var ids: [JSON?] = []
        while let line = try await server.nextLine() { ids.append(try JSON(parsing: line)["id"]) }
        #expect(ids == [1, 2, 3])
        #expect(app.dispatcher.commands.last == .play(udid: "D"))
        #expect(try await server.exit().code == 0)
    }

    @Test func clientThatStopsReadingEndsTheServer() async throws {
        let server = try await MCPProcess.start(socketPath: MCPExchange.absentSocket)
        _ = try await server.reply(to: MCPExchange.request("ping"))
        try server.stopReading()
        // The input stays open, so only the failed write can end it.
        try server.send(MCPExchange.request("ping"))
        #expect(try await server.exit().code == 0)
    }

    // MARK: - Clients that do not care about stderr

    @Test func serverSurvivesItsLogReader() async throws {
        let server = try await MCPProcess.start(socketPath: MCPExchange.absentSocket)
        _ = try await server.reply(to: MCPExchange.request("initialize", ["protocolVersion": "2025-11-25"]))
        try server.stopReadingErrors()
        #expect(try await server.reply(to: MCPExchange.request("resources/list")).errorCode == -32601)
        #expect(try await server.reply(to: MCPExchange.call("status"))["result"]?["isError"] == true)
        #expect(try await server.reply(to: MCPExchange.request("ping"))["result"] == [:])
    }

    // A pipe holds 64 KiB, and each of these messages would log 2 KiB. Both
    // the thread that reads requests and the queue of tool calls log.
    @Test func serverNeverWaitsForItsLogToBeRead() async throws {
        let server = try await MCPProcess.start(socketPath: MCPExchange.absentSocket)
        _ = try await server.reply(to: MCPExchange.request("initialize", ["protocolVersion": "2025-11-25"]))
        let long = String(repeating: "裝置", count: 350)
        for id in 0..<200 {
            let request = id.isMultiple(of: 2) ? MCPExchange.request(long, id: .integer(id))
                : MCPExchange.call("play", id: .integer(id), ["device": .string(long)])
            #expect(try await server.reply(to: request)["id"] == .integer(id))
        }
        try server.closeInput()
        let end = try await server.exit()
        #expect(end.code == 0)
        // What did fit is made of whole lines, however long the message was.
        #expect(end.stderr.split(separator: "\n").allSatisfy { $0.hasPrefix("trailmate mcp: ") && $0.utf8.count < 512 })
    }

    // Without a stderr, the app's socket would get its number, and the log
    // would reach the app as commands.
    @Test func logNeverReachesTheAppsSocket() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.holdDispatch = true
        let server = try await MCPProcess.start(socketPath: app.socketPath, redirections: "2>&-")
        _ = try await server.reply(to: MCPExchange.request("initialize", ["protocolVersion": "2025-11-25"]))
        try server.send(MCPExchange.call("play", id: 2, ["device": "D"]))
        while app.dispatcher.commands.isEmpty { try await Task.sleep(for: .milliseconds(5)) }

        let refusal = try await server.reply(to: MCPExchange.request("x\nCLEAR D\n", id: 3))
        #expect(refusal.errorCode == -32601)
        app.dispatcher.holdDispatch = false
        app.dispatcher.releaseHeldDispatches()
        let line = try #require(try await server.nextLine())
        #expect(try JSON(parsing: line)["id"] == 2)

        // The app closes its end once it has handled everything it was sent.
        while app.server.connectionCountForTesting > 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(app.dispatcher.commands == [.play(udid: "D")])
    }

    @Test func nothingButMessagesOnStdout() async throws {
        let server = try await MCPProcess.start(socketPath: MCPExchange.absentSocket)
        try server.send("not a message")
        try server.send(MCPExchange.call("status"))
        try server.closeInput()
        var lines: [String] = []
        while let line = try await server.nextLine() { lines.append(line) }
        #expect(lines.count == 2)
        for line in lines { #expect(try JSON(parsing: line)["jsonrpc"] == "2.0") }
        #expect(try await server.exit().stderr.hasPrefix("trailmate mcp: "))
    }
}
