import Foundation
import Testing
@testable import TrailMate

// The socket client against the app's real CommandServer, and against peers
// that break the protocol in ways the app never would.
@MainActor
struct AppClientTests {
    private func perform(_ request: ClientRequest, at path: String,
                         timeouts: AppClient.Timeouts = .init()) async throws -> ClientReply {
        try await offMainActor { try AppClient(socketPath: path, timeouts: timeouts).perform(request) }
    }

    // MARK: - Against the app's server

    private func perform(_ request: ClientRequest, on app: RunningCommandServer) async throws -> ClientReply {
        try await perform(request, at: app.socketPath, timeouts: RunningCommandServer.clientTimeouts)
    }

    @Test func requestReachesTheAppAndItsReplyComesBackVerbatim() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }

        let first = try await perform(.play(device: "DEV-1"), on: app)
        let second = try await perform(.status, on: app)

        #expect(app.dispatcher.commands == [.play(udid: "DEV-1"), .status])
        #expect(first.rawLine == #"{"data":{"seq":0},"ok":true}"#)
        #expect(second.rawLine == #"{"data":{"seq":1},"ok":true}"#)
        #expect(first.ok)
    }

    @Test func refusalIsAReplyAndNotAnError() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: "not_connected", message: "device DEV-1 is not connected") }

        let reply = try await perform(.play(device: "DEV-1"), on: app)

        #expect(!reply.ok)
        #expect(reply.code == "not_connected")
        #expect(reply.error == "device DEV-1 is not connected")
        #expect(ExitStatus(reply) == .refused)
    }

    @Test func longestRouteAndAMuchLongerReplyBothArriveWhole() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let filler = String(repeating: "é", count: 400_000)
        app.dispatcher.respond = { _ in .success(.object(["filler": .string(filler)])) }
        let point = try ClientCoordinate(latitude: 25.033, longitude: 121.5654)
        let route = Array(repeating: point, count: 4095)

        let reply = try await perform(.route(device: "D", through: route), on: app)

        #expect(reply.rawLine == #"{"data":{"filler":"\#(filler)"},"ok":true}"#)
        guard case .route(_, let coordinates) = app.dispatcher.commands.first else {
            Issue.record("expected a route"); return
        }
        #expect(coordinates.count == route.count)
    }

    @Test func appsOwnTimeoutArrivesBeforeTheClientGivesUp() async throws {
        #expect(AppClient.Timeouts().reply > CommandServer.Configuration.live.dispatchTimeout)
        let app = try RunningCommandServer(configuration: .init(dispatchTimeout: .milliseconds(100)))
        defer { app.shutDown() }
        app.dispatcher.holdDispatch = true

        let reply = try await perform(.clear(device: "D"), on: app)
        app.dispatcher.releaseHeldDispatches()

        #expect(reply.code == "timeout")
        #expect(ExitStatus(reply) == .outcomeUnknown)
    }

    @Test func manyClientsAtOnceAreAllServed() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let client = AppClient(socketPath: app.socketPath, timeouts: RunningCommandServer.clientTimeouts)

        try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<24 {
                group.addTask { try await offMainActor { try client.perform(.status).ok } }
            }
            for try await ok in group { #expect(ok) }
        }
        #expect(app.dispatcher.commands.count == 24)
    }

    // MARK: - Nobody to talk to

    @Test func missingSocketMeansNotRunning() async throws {
        let path = "/tmp/TrailMate-Tests-\(UUID().uuidString)/ai.sock"
        await #expect(throws: ClientFailure.notRunning(path: path)) { try await perform(.status, at: path) }
    }

    @Test func turningAIControlOffMeansNotRunning() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.server.stop()
        await #expect(throws: ClientFailure.notRunning(path: app.socketPath)) {
            try await perform(.status, on: app)
        }
    }

    @Test func abandonedSocketFileIsReportedAsStale() async throws {
        let path = try ScriptedSocketServer.leaveStaleSocket()
        defer { unlink(path) }
        await #expect(throws: ClientFailure.staleSocket(path: path)) { try await perform(.status, at: path) }
    }

    @Test func pathsThatCannotBeTheSocketAreNamed() async throws {
        let long = "/tmp/" + String(repeating: "x", count: 99)
        await #expect(throws: ClientFailure.pathTooLong(path: long, limit: 103)) {
            try await perform(.status, at: long)
        }
        await #expect(throws: ClientFailure.notASocket(path: "/etc/hosts")) {
            try await perform(.status, at: "/etc/hosts")
        }
    }

    // MARK: - Somebody else, or a different version

    @Test(arguments: [
        "SSH-2.0-OpenSSH_9.9\r\n",
        #"{"data":{"protocol":1,"service":"other"},"ok":true}"# + "\n",
        #"{"ok":true}"# + "\n",
    ])
    func otherServicesAreRecognized(greeting: String) async throws {
        let peer = try ScriptedSocketServer([.send(greeting), .waitForHangUp])
        defer { peer.shutDown() }
        await #expect(throws: ClientFailure.wrongService(path: peer.path)) {
            try await perform(.status, at: peer.path)
        }
    }

    @Test func silentOrEndlessPeersDoNotHangTheClient() async throws {
        let timeouts = AppClient.Timeouts(greeting: .milliseconds(100))
        for steps in [[], [.waitForHangUp], [.send(String(repeating: "x", count: 100_000)), .waitForHangUp]]
            as [[ScriptedSocketServer.Step]] {
            let peer = try ScriptedSocketServer(steps)
            defer { peer.shutDown() }
            await #expect(throws: ClientFailure.noGreeting(path: peer.path)) {
                try await perform(.status, at: peer.path, timeouts: timeouts)
            }
        }
    }

    @Test func otherProtocolVersionIsRefusedBeforeSending() async throws {
        let peer = try ScriptedSocketServer([
            .send(#"{"data":{"protocol":2,"service":"trailmate"},"ok":true}"# + "\n"), .waitForHangUp,
        ])
        defer { peer.shutDown() }
        await #expect(throws: ClientFailure.versionMismatch(app: 2, client: 1)) {
            try await perform(.status, at: peer.path)
        }
    }

    // MARK: - No complete answer

    @Test func hangingUpMidReplyIsNotMistakenForAnAnswer() async throws {
        for steps in [[.receiveLine], [.receiveLine, .send(#"{"ok":tr"#)]] as [[ScriptedSocketServer.Step]] {
            let peer = try ScriptedSocketServer([ScriptedSocketServer.greeting] + steps)
            defer { peer.shutDown() }
            await #expect(throws: ClientFailure.closedBeforeReply) {
                try await perform(.status, at: peer.path)
            }
        }
    }

    // The peer hangs up without reading. The write then fails with EPIPE,
    // which must not reach the process as a fatal SIGPIPE.
    @Test func writingToAPeerThatHungUpIsSurvivable() async throws {
        let peer = try ScriptedSocketServer([ScriptedSocketServer.greeting])
        defer { peer.shutDown() }
        let point = try ClientCoordinate(latitude: 25.033, longitude: 121.5654)
        await #expect(throws: ClientFailure.closedBeforeReply) {
            try await perform(.route(device: "D", through: Array(repeating: point, count: 4000)), at: peer.path)
        }
    }

    @Test func silenceAfterACommandTimesOut() async throws {
        let peer = try ScriptedSocketServer([ScriptedSocketServer.greeting, .waitForHangUp])
        defer { peer.shutDown() }
        await #expect(throws: ClientFailure.replyTimedOut(seconds: 1)) {
            try await perform(.status, at: peer.path, timeouts: .init(reply: .seconds(1)))
        }
    }

    @Test func replyThatIsNotTheProtocolIsReported() async throws {
        let peer = try ScriptedSocketServer([ScriptedSocketServer.greeting, .receiveLine, .send("hello\n")])
        defer { peer.shutDown() }
        await #expect(throws: ClientFailure.unreadableReply("hello")) {
            try await perform(.status, at: peer.path)
        }
    }
}
