import Foundation
import Testing
@testable import TrailMate

// End to end: the trailmate binary embedded in the test host's app bundle, run
// as a subprocess the way an agent runs it, against the app's real socket
// server. Every run names its socket, so none can reach a live TrailMate.
// Serialized: dozens of processes starting at once would slow down the suites
// running alongside, some of which measure real time.
@Suite(.serialized) @MainActor
struct CommandLineToolTests {
    private struct Outcome: Equatable, Sendable {
        var stdout: String
        var stderr: String
        var code: Int32

        var status: ExitStatus? { ExitStatus(rawValue: code) }
    }

    private func trailmate(_ arguments: [String], socket: String, redirections: String = "") async throws -> Outcome {
        try await offMainActor {
            let process = EmbeddedTool.process(arguments, socket: socket, redirections: redirections)
            process.standardInput = FileHandle.nullDevice
            let stdout = Pipe(), stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            // Neither stream is ever longer than the pipe's buffer here.
            let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let errors = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return Outcome(stdout: output, stderr: errors, code: process.terminationStatus)
        }
    }

    private static let absentSocket = "/tmp/TrailMate-Tests-absent/ai.sock"

    // MARK: - Commands

    @Test(arguments: [
        (["devices"], Command.devices),
        (["status"], .status),
        (["connect", "--device", "D"], .connect(udid: "D")),
        (["disconnect", "--device", "D"], .disconnect(udid: "D")),
        (["teleport", "25.033", "121.5654", "--device", "D"], .teleport(udid: "D", latitude: 25.033, longitude: 121.5654)),
        (["teleport", "37.7749", "-122.4194", "-d", "D"], .teleport(udid: "D", latitude: 37.7749, longitude: -122.4194)),
        (["teleport", "-d", "D", "-33.8568,-70.5"], .teleport(udid: "D", latitude: -33.8568, longitude: -70.5)),
        (["teleport", "-33.8568, -70.5", "--device=D"], .teleport(udid: "D", latitude: -33.8568, longitude: -70.5)),
        (["route", "1,-2", "-3,4", "-.5,-6", "-d", "D"], .route(udid: "D", coordinates: [
            .init(latitude: 1, longitude: -2), .init(latitude: -3, longitude: 4), .init(latitude: -0.5, longitude: -6),
        ])),
        (["play", "-d", "D"], .play(udid: "D")),
        (["pause", "-d", "D"], .pause(udid: "D")),
        (["stop", "-d", "D"], .stop(udid: "D")),
        (["seek", "0.5", "-d", "D"], .seek(udid: "D", progress: 0.5)),
        (["clear", "-d", "D"], .clear(udid: "D")),
    ])
    func jsonOutputIsTheAppsReplyAndNothingElse(arguments: [String], command: Command) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }

        let outcome = try await trailmate(arguments + ["--json"], socket: app.socketPath)

        #expect(outcome == Outcome(stdout: #"{"data":{"seq":0},"ok":true}"# + "\n", stderr: "", code: 0))
        #expect(app.dispatcher.commands == [command])
    }

    @Test func plainOutputSaysAcceptedAndPointsToStatus() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let outcome = try await trailmate(["teleport", "37.7749", "-122.4194", "-d", "D"], socket: app.socketPath)
        #expect(outcome == Outcome(
            stdout: "Accepted: teleport to 37.7749 -122.4194. Run 'trailmate status' to see the result.\n",
            stderr: "", code: 0))
    }

    @Test func plainStatusDescribesEachDevice() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        var moving = RunningCommandServer.device("A", connected: true, state: "connected")
        moving.merge([
            "latitude": .double(37.7749), "longitude": .double(-122.4194), "hasRoute": .bool(true),
            "playback": .string("playing"), "progress": .double(0.421), "recording": .bool(true),
        ]) { $1 }
        app.serve(devices: [moving, RunningCommandServer.device("B", connected: false, state: "error", error: "No tunnel")])

        let outcome = try await trailmate(["status"], socket: app.socketPath)

        #expect(outcome == Outcome(stdout: """
            iPhone A (A): connected, at 37.7749, -122.4194, route playing at 42%, recording
            iPhone B (B): error: No tunnel

            """, stderr: "", code: 0))
    }

    @Test func socketOptionWinsOverTheEnvironment() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        let outcome = try await trailmate(["status", "--json", "--socket", app.socketPath], socket: Self.absentSocket)
        #expect(outcome.status == .accepted)
        #expect(app.dispatcher.commands == [.status])
    }

    // MARK: - Leaving out --device

    @Test func onlyConnectedDeviceIsUsedAndNamedOnStderr() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: false), RunningCommandServer.device("B", connected: true)])

        let outcome = try await trailmate(["play", "--json"], socket: app.socketPath)

        #expect(outcome == Outcome(
            stdout: #"{"ok":true}"# + "\n", stderr: "Using iPhone B (B), the only connected device.\n", code: 0))
        #expect(app.dispatcher.commands == [.status, .play(udid: "B")])
    }

    @Test func severalConnectedDevicesAreListedAndNoneIsMoved() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true), RunningCommandServer.device("B", connected: true)])

        let outcome = try await trailmate(["teleport", "1", "2"], socket: app.socketPath)

        #expect(outcome.status == .deviceNotChosen)
        #expect(outcome.stdout.isEmpty)
        #expect(outcome.stderr.contains("A  iPhone A  connected\n") && outcome.stderr.contains("B  iPhone B  connected\n"))
        #expect(app.dispatcher.commands == [.status])
    }

    // While B's connection is down for a moment, a command that may be meant
    // for it must not move A.
    @Test func reconnectingDeviceStillCounts() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true, state: "connected"),
                            RunningCommandServer.device("B", connected: false, state: "reconnecting")])

        let outcome = try await trailmate(["teleport", "1", "2"], socket: app.socketPath)

        #expect(outcome.status == .deviceNotChosen)
        #expect(outcome.stderr.contains("B  iPhone B  reconnecting\n"))
        #expect(app.dispatcher.commands == [.status])
    }

    // Exit code 4 would say that the command may have been carried out.
    @Test func unansweredStatusMeansNothingWasSent() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: "timeout", message: "command timed out") }

        let outcome = try await trailmate(["play", "--json"], socket: app.socketPath)

        #expect(outcome.status == .deviceNotChosen)
        #expect(outcome.stdout.isEmpty)
        #expect(outcome.stderr.contains("the command was not sent"))
        #expect(app.dispatcher.commands == [.status])
    }

    // MARK: - Missing streams

    // The note about the chosen device is printed before the command is sent,
    // so failing to print it must not be the end.
    @Test(arguments: ["2>&-", "<&- 2>&-", "<&- >&- 2>&-", "2</dev/null"])
    func commandIsSentWithoutAWorkingStderr(redirections: String) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true)])

        let outcome = try await trailmate(["play", "--json"], socket: app.socketPath, redirections: redirections)

        #expect(outcome == Outcome(
            stdout: redirections.contains(" >&-") ? "" : #"{"ok":true}"# + "\n", stderr: "", code: 0))
        #expect(app.dispatcher.commands == [.status, .play(udid: "A")])
    }

    @Test func commandIsSentWhenNobodyReadsStderr() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true)])
        let socketPath = app.socketPath

        let code = try await offMainActor {
            let process = EmbeddedTool.process(["play"], socket: socketPath)
            process.standardOutput = FileHandle.nullDevice
            let stderr = Pipe()
            process.standardError = stderr
            try stderr.fileHandleForReading.close()
            try process.run()
            process.waitUntilExit()
            return process.terminationReason == .exit ? process.terminationStatus : -1
        }

        #expect(code == 0)
        #expect(app.dispatcher.commands == [.status, .play(udid: "A")])
    }

    // MARK: - connect --wait

    @Test func connectWaitPrintsTheStatusThatSettledIt() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: true, state: "connected")])
        let outcome = try await trailmate(["connect", "-d", "A", "--wait"], socket: app.socketPath)
        #expect(outcome == Outcome(stdout: "iPhone A (A): connected, no simulated location\n", stderr: "", code: 0))
        #expect(app.dispatcher.commands == [.connect(udid: "A"), .status])
    }

    @Test func connectWaitFailureKeepsTheLastStatusOnStdout() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.serve(devices: [RunningCommandServer.device("A", connected: false, state: "error", error: "No tunnel")])
        let outcome = try await trailmate(["connect", "-d", "A", "--wait", "--json"], socket: app.socketPath)
        #expect(outcome.status == .notConnected)
        #expect(outcome.stderr == "Error: A did not connect: No tunnel.\n")
        #expect(outcome.stdout == #"{"data":{"devices":[{"connected":false,"error":"No tunnel","name":"iPhone A","state":"error","udid":"A"}],"protocol":1},"ok":true}"# + "\n")
    }

    // MARK: - Failures

    @Test(arguments: [true, false])
    func refusalExitsWithOneAndExplainsItself(json: Bool) async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: "no_route", message: "no route loaded to play") }
        let outcome = try await trailmate(["play", "-d", "D"] + (json ? ["--json"] : []), socket: app.socketPath)
        #expect(outcome == Outcome(
            stdout: json ? #"{"code":"no_route","error":"no route loaded to play","ok":false}"# + "\n" : "",
            stderr: "Error: no route loaded to play (no_route)\n", code: 1))
    }

    @Test func absentAppAndStaleSocketExitWithTwo() async throws {
        let absent = try await trailmate(["status", "--json"], socket: Self.absentSocket)
        #expect(absent.status == .unreachable)
        #expect(absent.stdout.isEmpty)
        #expect(absent.stderr.contains("Enable AI control"))

        let stalePath = try ScriptedSocketServer.leaveStaleSocket()
        defer { unlink(stalePath) }
        let stale = try await trailmate(["play"], socket: stalePath)
        #expect(stale.status == .unreachable)
        #expect(stale.stdout.isEmpty)
        #expect(stale.stderr.contains("nothing is listening"))
    }

    @Test func incompatiblePeersExitWithThree() async throws {
        for (greeting, message) in [
            (#"{"data":{"protocol":99,"service":"trailmate"},"ok":true}"#, "protocol version 99"),
            (#"{"data":{"protocol":1,"service":"other"},"ok":true}"#, "is not TrailMate"),
        ] {
            let peer = try ScriptedSocketServer([.send(greeting + "\n"), .waitForHangUp])
            defer { peer.shutDown() }
            let outcome = try await trailmate(["status"], socket: peer.path)
            #expect(outcome.status == .incompatible)
            #expect(outcome.stdout.isEmpty)
            #expect(outcome.stderr.contains(message))
        }
    }

    @Test func hangingUpMidReplyExitsWithFour() async throws {
        let peer = try ScriptedSocketServer([ScriptedSocketServer.greeting, .receiveLine, .send(#"{"ok":tr"#)])
        defer { peer.shutDown() }
        let outcome = try await trailmate(["status", "--json"], socket: peer.path)
        #expect(outcome.status == .outcomeUnknown)
        #expect(outcome.stdout.isEmpty)
        #expect(outcome.stderr.contains("closed the connection"))
    }

    // Checked against an absent app: a wrong command line is reported as one
    // before anything is sent.
    @Test(arguments: [
        ["teleport", "121.5", "25.0"], ["teleport", "1", "2", "3"], ["teleport", "1", "2", "3", "4"],
        ["teleport", "north", "2"], ["route", "1,2"], ["seek", "1.5"], ["seek", "-0.5"],
        ["play", "--device", "A B"], ["connect"], ["connect", "-d", "A", "--timeout", "0"],
        ["teleport", "1", "2", "--jsno"], ["fly"],
        // Not the environment's socket, and never TrailMate's own.
        ["status", "--socket", ""], ["play", "-d", "A", "--socket", " "], ["mcp", "--socket", ""],
    ])
    func usageErrorsExitWithSixtyFour(arguments: [String]) async throws {
        let outcome = try await trailmate(arguments, socket: Self.absentSocket)
        #expect(outcome.status == .usage)
        #expect(outcome.stdout.isEmpty)
        #expect(outcome.stderr.hasPrefix("Error: "))
    }

    // MARK: - Help

    @Test func helpCoversEveryCommandAndExitCode() async throws {
        let help = try await trailmate(["--help"], socket: Self.absentSocket)
        #expect(help.code == 0)
        for command in ["devices", "status", "connect", "disconnect", "teleport", "route",
                        "play", "pause", "stop", "seek", "clear", "mcp"] {
            #expect(help.stdout.contains("\n  \(command) "), "\(command) is missing")
        }
        for status in ExitStatus.allCases {
            #expect(help.stdout.contains("\(status.rawValue) ") && help.stdout.contains(status.summary))
        }
    }

    @Test func versionIsTheAppsVersion() async throws {
        let app = try #require(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        let outcome = try await trailmate(["--version"], socket: Self.absentSocket)
        #expect(outcome.stdout == "\(app) (protocol \(AIProtocol.version))\n")
    }
}
