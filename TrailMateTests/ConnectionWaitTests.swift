import Foundation
import Testing
@testable import TrailMate

// `connect --wait` and picking a device, against the app's real socket server.
@MainActor
struct ConnectionWaitTests {
    // CONNECT is acknowledged, then each STATUS reports the next state; the
    // last one repeats.
    private func serve(_ states: [[String: JSONValue]], on app: RunningCommandServer) {
        var remaining = states
        app.dispatcher.respond = { command in
            guard command == .status else { return .success(.object(["state": .string("connecting")])) }
            let entry = remaining.count > 1 ? remaining.removeFirst() : remaining[0]
            return .success(.object(["devices": .array([
                .object(RunningCommandServer.device("OTHER", connected: true, state: "connected")), .object(entry),
            ])]))
        }
    }

    private func connect(_ app: RunningCommandServer, limit: Duration = .seconds(10)) async throws -> ClientReply {
        let path = app.socketPath
        return try await offMainActor {
            try ConnectionWait(limit: limit, interval: .milliseconds(10))
                .connect("D", using: AppClient(socketPath: path, timeouts: RunningCommandServer.clientTimeouts))
        }
    }

    private func device(_ state: String, error: String? = nil) -> [String: JSONValue] {
        RunningCommandServer.device("D", connected: state == "connected", state: state, error: error)
    }

    @Test func pollsUntilTheDeviceItselfIsConnected() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        serve([device("connecting"), device("connecting"), device("connected")], on: app)

        let settled = try await connect(app)

        #expect(settled.data?.devices?.last?.connected == true)
        #expect(app.dispatcher.commands == [.connect(udid: "D"), .status, .status, .status])
    }

    @Test func failedAttemptEndsTheWaitWithTheAppsReason() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        serve([device("connecting"), device("error", error: "Authentication required")], on: app)
        await #expect(throws: ClientFailure.connectionFailed(device: "D", reason: "Authentication required")) {
            try await connect(app)
        }
    }

    @Test func waitIsBounded() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        serve([device("connecting")], on: app)
        await #expect(throws: ClientFailure.connectionTimedOut(device: "D", seconds: 1, state: "connecting")) {
            try await connect(app, limit: .seconds(1))
        }
    }

    @Test func refusedConnectIsReturnedWithoutPolling() async throws {
        let app = try RunningCommandServer()
        defer { app.shutDown() }
        app.dispatcher.respond = { _ in .failure(code: "unknown_device", message: "no such device") }
        #expect(try await connect(app).code == "unknown_device")
        #expect(app.dispatcher.commands == [.connect(udid: "D")])
    }

    @Test func aDeviceIsChosenOnlyWhenExactlyOneIsConnected() throws {
        func status(_ connected: [Bool]) throws -> ClientReply {
            let devices = connected.enumerated().map {
                JSONValue.object(RunningCommandServer.device("D\($0.offset)", connected: $0.element))
            }
            return try ClientReply(line: CommandResponse.success(.object(["devices": .array(devices)])).line())
        }
        #expect(try DeviceChoice.onlyConnected(in: status([false, true])).udid == "D1")
        #expect(throws: ClientFailure.noConnectedDevice) { try DeviceChoice.onlyConnected(in: status([])) }
        #expect(throws: ClientFailure.noConnectedDevice) { try DeviceChoice.onlyConnected(in: status([false])) }
        #expect(throws: ClientFailure.self) { try DeviceChoice.onlyConnected(in: status([true, true])) }
    }

    @Test(arguments: [
        ("connecting", true), ("reconnecting", true), ("cancelling", false), ("error", false), ("disconnected", false),
    ])
    func aDeviceOnItsWayMakesTheChoiceUnclear(state: String, counts: Bool) throws {
        func status(_ devices: [[String: JSONValue]]) throws -> ClientReply {
            try ClientReply(line: CommandResponse.success(.object(["devices": .array(devices.map(JSONValue.object))])).line())
        }
        let other = RunningCommandServer.device("B", connected: false, state: state)
        let both = try status([other, RunningCommandServer.device("A", connected: true, state: "connected")])
        if counts {
            #expect(throws: ClientFailure.severalDevicesInUse(both.data?.devices ?? [])) {
                try DeviceChoice.onlyConnected(in: both)
            }
        } else {
            #expect(try DeviceChoice.onlyConnected(in: both).udid == "A")
        }
        // It cannot take the command itself either way.
        #expect(throws: ClientFailure.noConnectedDevice) { try DeviceChoice.onlyConnected(in: status([other])) }
    }
}
