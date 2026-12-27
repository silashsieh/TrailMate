import Foundation
@testable import TrailMate

// The app's real CommandServer, answering from a fake dispatcher on a socket
// in a private temporary directory. For testing clients of the socket.
@MainActor
final class RunningCommandServer {
    // Under parallel CI load the shared queue can take longer than five
    // seconds to schedule the server's greeting. Keep the normal reply limit.
    nonisolated static let clientTimeouts = AppClient.Timeouts(greeting: .seconds(60))

    let dispatcher = FakeCommandDispatcher()
    let server: CommandServer
    let socketPath: String
    private let runtime: IsolatedTestRuntime

    init(configuration: CommandServer.Configuration = .live) throws {
        runtime = try IsolatedTestRuntime()
        let socketURL = runtime.runtimePaths.aiSocketURL
        socketPath = socketURL.path
        server = CommandServer(dispatcher: dispatcher, socketURL: socketURL, configuration: configuration)
        server.start()
    }

    func shutDown() {
        server.stop()
        runtime.cleanup()
    }

    // STATUS and DEVICES describe these devices; everything else succeeds.
    func serve(devices: [[String: JSONValue]]) {
        dispatcher.respond = { command in
            switch command {
            case .status, .devices:
                return .success(.object(["protocol": .int(1), "devices": .array(devices.map(JSONValue.object))]))
            default:
                return .success()
            }
        }
    }

    static func device(_ udid: String, connected: Bool, state: String? = nil, error: String? = nil) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "udid": .string(udid), "name": .string("iPhone \(udid)"), "connected": .bool(connected),
        ]
        if let state { fields["state"] = .string(state) }
        if let error { fields["error"] = .string(error) }
        return fields
    }
}

// The client blocks its thread, and the server needs the main actor to answer,
// so client calls in tests have to run somewhere else. They get a thread of
// their own: blocked work on the shared queues would hold up the server, which
// runs its connections there, and every other suite.
func offMainActor<Value: Sendable>(_ body: @escaping @Sendable () throws -> Value) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
        Thread { continuation.resume(with: Result(catching: body)) }.start()
    }
}
