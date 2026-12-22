import ArgumentParser
import Foundation

// Options every command takes, and the one place that turns the client's
// results into stdout, stderr, and exit codes.
struct ConnectionOptions: ParsableArguments {
    @Flag(help: "Print TrailMate's JSON reply, and nothing else, on stdout.")
    var json = false

    @Option(help: ArgumentHelp(
        "Use this socket instead of TrailMate's own. Overrides $\(SocketLocation.environmentKey).",
        valueName: "path"))
    var socket: String?

    var client: AppClient { AppClient(socketPath: SocketLocation.resolve(explicit: socket)) }

    // For validate(): turns a request that cannot be sent into a usage error.
    static func check(_ request: @autoclosure () throws -> ClientRequest) throws {
        do {
            _ = try request().line()
        } catch let error as ClientInputError {
            throw ValidationError(error.localizedDescription)
        }
    }

    // Sends one request and prints its outcome. `text` words an accepted reply.
    func run(_ request: ClientRequest, text: (ClientReply) -> String) throws {
        try show(attempt { try client.perform(request) }, text: text)
    }

    func show(_ reply: ClientReply, text: (ClientReply) -> String) throws {
        guard reply.ok else { throw refusal(reply) }
        print(json ? reply.rawLine : text(reply))
    }

    // Reports an ok:false reply and returns the error to throw for it.
    func refusal(_ reply: ClientReply) -> ExitCode {
        if json { print(reply.rawLine) }
        Self.note("Error: \(ReplyText.refusal(reply))")
        return ExitCode(ExitStatus(reply).rawValue)
    }

    // Reports a missing answer on stderr and turns it into its exit code.
    func attempt<Value>(_ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch let failure as ClientFailure {
            Self.note("Error: \(failure.localizedDescription)")
            throw ExitCode(ExitStatus(failure).rawValue)
        }
    }

    static func note(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
