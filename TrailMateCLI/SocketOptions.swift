import ArgumentParser

// Which socket to talk to; the one option that `mcp` shares with the commands.
struct SocketOptions: ParsableArguments {
    @Option(help: ArgumentHelp(
        "Use this socket instead of TrailMate's own. Overrides $\(SocketLocation.environmentKey).",
        valueName: "path"))
    var socket: String?

    // Most likely an unset variable in a script. Falling back to TrailMate's own
    // socket would move a real iPhone, which naming a socket is there to avoid.
    func validate() throws {
        guard socket?.allSatisfy(\.isWhitespace) != true else {
            throw ValidationError("--socket needs a path, but it is empty.")
        }
    }

    var client: AppClient { AppClient(socketPath: SocketLocation.resolve(explicit: socket)) }
}
