import Foundation

// The whole client in one call: a fresh connection per request, so there is no
// session to keep alive, reconnect, or resynchronize when the app restarts or
// AI control is toggled. perform(_:) blocks its thread.
//
// This is the seam for other front ends (the CLI's commands today, an MCP
// server next): build a ClientRequest, call perform, and pass on the reply's
// rawLine.
struct AppClient: Sendable {
    struct Timeouts: Sendable {
        // The app greets from its own thread as soon as it accepts.
        var greeting: Duration = .seconds(5)
        // Longer than the 15 s after which the app itself answers "timeout",
        // so its answer arrives instead of ours pre-empting it.
        var reply: Duration = .seconds(20)
    }

    let socketPath: String
    var timeouts = Timeouts()

    // Returns the app's answer, including ok:false. Throws ClientInputError
    // before connecting, or ClientFailure when there is no usable answer.
    func perform(_ request: ClientRequest) throws -> ClientReply {
        let line = try request.line()
        let connection = try SocketConnection(path: socketPath)
        try checkGreeting(on: connection)
        // A failed write is not reported yet: the app may have said why
        // (line_too_long) before it hung up.
        let delivered = connection.write(line, timeout: timeouts.reply)
        switch connection.readLine(timeout: timeouts.reply) {
        case .line(let text):
            return try ClientReply(line: text)
        case .timedOut where delivered:
            throw ClientFailure.replyTimedOut(seconds: Int(timeouts.reply.components.seconds))
        case .timedOut, .closed, .tooLong:
            throw ClientFailure.closedBeforeReply
        }
    }

    private func checkGreeting(on connection: SocketConnection) throws {
        // Capped, unlike replies: until the greeting is checked, the peer
        // could be anything, including something that never sends a newline.
        guard case .line(let text) = connection.readLine(timeout: timeouts.greeting, maxBytes: 4096) else {
            throw ClientFailure.noGreeting(path: socketPath)
        }
        guard let greeting = try? ClientReply(line: text), greeting.ok,
              greeting.data?.service == "trailmate", let version = greeting.data?.protocol else {
            throw ClientFailure.wrongService(path: socketPath)
        }
        guard version == ClientRequest.protocolVersion else {
            throw ClientFailure.versionMismatch(app: version, client: ClientRequest.protocolVersion)
        }
    }
}
