import Foundation
import Testing
@testable import TrailMate

// What the MCP tools promise, refuse, and send to the app's real socket server.
// Only tests that run that server are on the main actor: other suites measure
// how quickly it answers, and parsing a long route there would slow it down.
// Serialized to keep down the number of connections open at once, since the
// server parks a shared-pool thread for each.
@Suite(.serialized)
struct MCPToolTests {
    private func call(_ tool: String, _ arguments: JSON = [:],
                      socketPath: String = MCPExchange.absentSocket) async throws -> JSON {
        let exchange = MCPExchange(socketPath: socketPath)
        exchange.shakeHands()
        let reply = try await exchange.reply(to: MCPExchange.call(tool, arguments))
        // Whatever goes wrong with a tool is for the model to read.
        #expect(reply["error"] == nil)
        return reply
    }

    // MARK: - What clients are told

    @Test func everyToolIsDescribedCompletely() throws {
        for tool in MCPTool.all {
            let definition = tool.definition
            #expect(tool.name.wholeMatch(of: /[a-z]+/) != nil)
            #expect(!tool.title.isEmpty)
            #expect(definition["inputSchema"]?["type"] == "object")
            #expect(definition["inputSchema"]?["additionalProperties"] == false)
            #expect(Set(tool.required).isSubset(of: tool.parameters.keys))
            for (name, schema) in tool.parameters {
                #expect(schema["type"] != nil && schema["description"] != nil, "\(tool.name).\(name)")
            }
            if tool.effect != .readOnly {
                #expect(tool.description.contains("call status"), "\(tool.name) must point to status")
            }
        }
        #expect(MCPTool.instructions.contains("not that it finished"))
    }

    @Test func toolsMirrorTheCommands() {
        #expect(MCPTool.all.map(\.name) == [
            "devices", "status", "connect", "disconnect", "teleport", "route", "play", "pause", "stop", "seek", "clear",
        ])
        let required = Dictionary(uniqueKeysWithValues: MCPTool.all.map { ($0.name, $0.required) })
            .filter { !$0.value.isEmpty }
        #expect(required == [
            "connect": ["device"], "teleport": ["latitude", "longitude"], "route": ["points"], "seek": ["progress"],
        ])
    }

    @Test func annotationsSayWhatEachToolCanUndo() {
        func names(_ hint: String, _ value: JSON) -> [String] {
            MCPTool.all.filter { $0.definition["annotations"]?[hint] == value }.map(\.name)
        }
        #expect(names("readOnlyHint", true) == ["devices", "status"])
        #expect(names("destructiveHint", true) == ["disconnect", "route", "clear"])
        #expect(names("destructiveHint", false) == ["connect", "teleport", "play", "pause", "stop", "seek"])
        // Play starts over once the route has ended.
        #expect(names("idempotentHint", false) == ["play"])
        #expect(names("openWorldHint", false).count == MCPTool.all.count)
    }

    // A client may check arguments against the schema itself, so the schema
    // must not refuse a UDID the socket client accepts, or the reverse.
    @Test(arguments: ["00008140-001A2B3C4D5E801C", "!", "~", String(repeating: "x", count: 128),
                      "", " ", "A B", "A\nB", "裝置", String(repeating: "x", count: 129)])
    func devicePatternIsTheClientsOwnRule(device: String) throws {
        let play = try #require(MCPTool.all.first { $0.name == "play" })
        guard case .string(let pattern)? = play.parameters["device"]?["pattern"] else {
            Issue.record("device has no pattern"); return
        }
        let matches = try device.wholeMatch(of: Regex(pattern)) != nil
        #expect(matches == ((try? ClientRequest.play(device: device).line()) != nil))
    }

    // MARK: - Refused before connecting

    // The socket does not exist, so any other message would mean the
    // arguments were not checked first.
    @Test(arguments: [
        ("teleport", ["longitude": 1], "latitude is missing."),
        ("teleport", ["latitude": "25", "longitude": 1], "latitude must be a number."),
        ("teleport", ["latitude": .null, "longitude": 1], "latitude must be a number."),
        ("teleport", ["latitude": 121.5, "longitude": 25], "Latitude 121.5 is outside -90...90."),
        ("teleport", ["latitude": 1, "longitude": 181], "Longitude 181.0 is outside -180...180."),
        ("teleport", ["latitude": 1, "longitude": 2, "udid": "D"],
         "Unknown argument 'udid'. Allowed here: device, latitude, longitude."),
        ("teleport", ["latitude": 1, "longitude": 2, "device": 7], "device must be a string."),
        ("play", ["device": "A B"], "'A B' is not a device UDID. Call devices"),
        ("play", ["device": ""], "'' is not a device UDID."),
        ("connect", [:], "device is missing."),
        ("status", ["device": "D"], "Unknown argument 'device'. Allowed here: none."),
        ("seek", ["progress": 1.5], "Progress 1.5 is outside 0...1."),
        ("seek", [:], "progress is missing."),
        ("route", [:], "points must be a list of points"),
        ("route", ["points": "1,2 3,4"], "points must be a list of points"),
        ("route", ["points": [["latitude": 1, "longitude": 2]]], "A route needs at least 2 coordinates, but got 1."),
        ("route", ["points": [[1, 2], [3, 4]]], "points[0] must be an object with latitude and longitude."),
        ("route", ["points": [["latitude": 1, "longitude": 2], ["latitude": 3]]], "points[1].longitude is missing."),
        ("route", ["points": [["latitude": 1, "longitude": 2], ["latitude": 3, "longitude": 4, "z": 5]]],
         "Unknown argument 'points[1].z'."),
    ] as [(String, JSON, String)])
    func wrongArgumentsAreExplained(tool: String, arguments: JSON, problem: String) async throws {
        let reply = try await call(tool, arguments)
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText?.hasPrefix(problem) == true, "\(reply.resultText ?? "no text")")
    }

    @Test func routeTooLongForTheSocketIsExplained() async throws {
        let point: JSON = ["latitude": 25.033, "longitude": 121.5654]
        let reply = try await call("route", ["points": .array(Array(repeating: point, count: 5000))])
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText?.contains("too long to send") == true)
    }

    // MARK: - What reaches the app

    @MainActor @Test(arguments: [
        ("connect", ["device": "D"], .connect(udid: "D")),
        ("disconnect", ["device": "D"], .disconnect(udid: "D")),
        ("teleport", ["device": "D", "latitude": 37.7749, "longitude": -122.4194],
         .teleport(udid: "D", latitude: 37.7749, longitude: -122.4194)),
        ("teleport", ["device": "D", "latitude": -90, "longitude": 180],
         .teleport(udid: "D", latitude: -90, longitude: 180)),
        ("route", ["device": "D", "points": [["latitude": 1, "longitude": -2], ["latitude": -3.5, "longitude": 4]]],
         .route(udid: "D", coordinates: [.init(latitude: 1, longitude: -2), .init(latitude: -3.5, longitude: 4)])),
        ("play", ["device": "D"], .play(udid: "D")),
        ("pause", ["device": "D"], .pause(udid: "D")),
        ("stop", ["device": "D"], .stop(udid: "D")),
        ("seek", ["device": "D", "progress": 0.5], .seek(udid: "D", progress: 0.5)),
        ("seek", ["device": "D", "progress": 1], .seek(udid: "D", progress: 1)),
        ("clear", ["device": "D"], .clear(udid: "D")),
    ] as [(String, JSON, Command)])
    func actionSendsItsCommand(tool: String, arguments: JSON, command: Command) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let reply = try await call(tool, arguments, socketPath: app.socketPath)
        #expect(reply["result"]?["isError"] == false)
        #expect(reply.resultText
            == "TrailMate accepted \(tool) for D. It may not have taken effect yet; call status to see the result.")
        #expect(app.dispatcher.commands == [command])
    }

    @MainActor @Test(arguments: [("devices", Command.devices), ("status", .status)])
    func reportPassesOnTheAppsReply(tool: String, command: Command) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let reply = try await call(tool, socketPath: app.socketPath)
        #expect(reply["result"] == ["content": [["type": "text", "text": #"{"data":{"seq":0},"ok":true}"#]], "isError": false])
        #expect(app.dispatcher.commands == [command])
    }

    @MainActor @Test func onlyConnectedDeviceIsUsedAndNamed() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: false), RunningCommandServer.device("B", connected: true)])
        let reply = try await call("play", socketPath: app.socketPath)
        #expect(reply.resultText?.hasPrefix("TrailMate accepted play for iPhone B (B).") == true)
        #expect(app.dispatcher.commands == [.status, .play(udid: "B")])
    }

    // MARK: - Failures on TrailMate's side

    @MainActor @Test(arguments: [0, 2])
    func withoutExactlyOneConnectedDeviceNothingMoves(connected: Int) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: ["A", "B"].enumerated().map { RunningCommandServer.device($1, connected: $0 < connected) })
        let reply = try await call("teleport", ["latitude": 1, "longitude": 2], socketPath: app.socketPath)
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText == (connected == 0
            ? "No iPhone is connected. Call connect with a UDID from devices, then status until it is connected."
            : "2 iPhones are connected or connecting. Repeat the call with device set to one of these UDIDs: iPhone A (A), connected; iPhone B (B), connected."))
        #expect(app.dispatcher.commands == [.status])
    }

    // While B's connection is down for a moment, a command that may be meant
    // for it must not move A.
    @MainActor @Test func reconnectingIPhoneStillCounts() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true, state: "connected"),
                            RunningCommandServer.device("B", connected: false, state: "reconnecting")])
        let reply = try await call("clear", socketPath: app.socketPath)
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText?.hasSuffix("iPhone A (A), connected; iPhone B (B), reconnecting.") == true)
        #expect(app.dispatcher.commands == [.status])
    }

    @MainActor @Test func unansweredStatusMeansNothingWasSent() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: "timeout", message: "command timed out") }
        let reply = try await call("play", socketPath: app.socketPath)
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText == "TrailMate did not say which iPhone is connected, so play was not sent. "
            + "Try again, or set device to a UDID from devices.")
        #expect(app.dispatcher.commands == [.status])
    }

    // Connecting an iPhone in order to disconnect it, or to stop something on
    // it, is not what anyone asked for, and may raise the administrator prompt.
    @MainActor @Test(arguments: [
        ("disconnect", false), ("pause", false), ("stop", false), ("clear", false), ("play", true), ("seek", true),
        ("teleport", true), ("route", true),
    ])
    func connectingIsSuggestedOnlyWhereItHelps(tool: String, isSuggested: Bool) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let status = RunningCommandServer.device("D", connected: false, state: "reconnecting")
        app.dispatcher.respond = { command in
            command == .status ? .success(.object(["devices": .array([.object(status)])]))
                : .failure(code: "not_connected", message: "device D is not connected")
        }
        var arguments: [String: JSON] = switch tool {
        case "teleport": ["latitude": 1, "longitude": 2]
        case "route": ["points": [["latitude": 1, "longitude": 2], ["latitude": 3, "longitude": 4]]]
        case "seek": ["progress": 0.5]
        default: [:]
        }
        for device in [nil, "D"] as [JSON?] {
            arguments["device"] = device
            let text = try #require(try await call(tool, .object(arguments), socketPath: app.socketPath).resultText)
            #expect(text.contains("Call connect") == isSuggested, "\(text)")
            #expect(text.contains("Do not connect") != isSuggested, "\(text)")
            #expect(text.contains("status"), "\(text)")
        }
    }

    @MainActor @Test(arguments: [
        ("unknown_device", "Call devices"), ("not_connected", "Call connect"), ("no_route", "Call route first."),
        ("timeout", "may still take effect"), ("bad_route", "(bad_route)."),
    ])
    func appsRefusalComesWithTheNextStep(code: String, advice: String) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: code, message: "it said no") }
        let reply = try await call("play", ["device": "D"], socketPath: app.socketPath)
        #expect(reply["result"]?["isError"] == true)
        #expect(reply.resultText?.hasPrefix("TrailMate reported an error: it said no (\(code)).") == true)
        #expect(reply.resultText?.contains(advice) == true)
    }

    @Test func closedAppIsExplained() async throws {
        for tool in ["devices", "status"] {
            let reply = try await call(tool)
            #expect(reply["result"]?["isError"] == true)
            #expect(reply.resultText?.contains("Enable AI control") == true)
        }
    }

    // A model may have no command line to follow such advice with.
    @Test func explanationsNeverSendTheModelToTheCommandLine() {
        let device = ClientDevice(udid: "D", connected: true)
        let errors: [any Error] = [
            ClientFailure.notRunning(path: "/s"), ClientFailure.staleSocket(path: "/s"),
            ClientFailure.permissionDenied(path: "/s"), ClientFailure.notASocket(path: "/s"),
            ClientFailure.pathTooLong(path: "/s", limit: 1), ClientFailure.connectFailed(path: "/s", reason: "r"),
            ClientFailure.noGreeting(path: "/s"), ClientFailure.wrongService(path: "/s"),
            ClientFailure.versionMismatch(app: 2, client: 1), ClientFailure.closedBeforeReply,
            ClientFailure.replyTimedOut(seconds: 1), ClientFailure.unreadableReply("x"),
            ClientFailure.noConnectedDevice, ClientFailure.severalDevicesInUse([device, device]),
            ClientFailure.deviceNotReported,
            ClientInputError.latitudeOutOfRange(91), ClientInputError.longitudeOutOfRange(181),
            ClientInputError.progressOutOfRange(2), ClientInputError.routeTooShort(count: 1),
            ClientInputError.routeTooLong(points: 1, bytes: 1, limit: 1), ClientInputError.invalidDevice("A B"),
        ]
        for error in errors {
            for tool in ["play", "stop"] {
                let text = MCPToolError.explain(error, from: tool)
                #expect(!text.contains("'trailmate") && !text.contains("--"), "\(text)")
            }
        }
    }

    // MARK: - Several calls at once

    @MainActor @Test func callsReachTheAppInOrderWhilePingsOvertakeThem() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.holdDispatch = true
        let exchange = MCPExchange(socketPath: app.socketPath)
        exchange.shakeHands()
        for (id, tool) in ["route", "play", "pause", "stop"].enumerated() {
            let points: JSON = [["latitude": 1, "longitude": 2], ["latitude": 3, "longitude": 4]]
            exchange.receive(MCPExchange.call(tool, id: .integer(id), tool == "route"
                ? ["device": "D", "points": points] : ["device": "D"]))
        }
        try await waitUntil { app.dispatcher.commands.count == 1 }

        // The first call is held by the app, and the others wait behind it.
        exchange.receive(MCPExchange.request("ping", id: "ping"))
        #expect(exchange.sentLines.count == 1)
        exchange.receive(MCPExchange.request("tools/call", id: 1, ["name": "clear"]))
        exchange.receive(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 0]])
        exchange.receive(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 2]])
        app.dispatcher.holdDispatch = false
        app.dispatcher.releaseHeldDispatches()

        // Call 0 had reached the app before it was cancelled; call 2 had not.
        let replies = try await exchange.replies()
        // The second use of id 1 is refused after the genuine reply to it.
        #expect(replies.map { $0["id"] } == ["ping", 1, 3, 1])
        #expect(replies.map(\.errorCode) == [nil, nil, nil, -32600])
        #expect(app.dispatcher.commands.count == 3)
        #expect(app.dispatcher.commands.dropFirst() == [.play(udid: "D"), .stop(udid: "D")])
    }

    @MainActor @Test func aCallInABatchCanBeCancelledBeforeItsTurn() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.holdDispatch = true
        let exchange = MCPExchange(socketPath: app.socketPath)
        exchange.shakeHands(version: "2025-03-26")
        exchange.receive([MCPExchange.call("play", id: 1, ["device": "D"]), MCPExchange.call("clear", id: 2, ["device": "D"]),
                          MCPExchange.request("ping", id: 3)])
        try await waitUntil { app.dispatcher.commands.count == 1 }
        exchange.receive(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 2]])
        app.dispatcher.holdDispatch = false
        app.dispatcher.releaseHeldDispatches()

        guard case .array(let replies)? = try await exchange.replies().first else {
            Issue.record("expected an array"); return
        }
        #expect(replies.map { $0["id"] } == [1, 3])
        #expect(app.dispatcher.commands == [.play(udid: "D")])
    }

    @MainActor private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !condition() {
            try #require(ContinuousClock.now < deadline, "timed out")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
