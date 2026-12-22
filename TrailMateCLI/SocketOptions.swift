import ArgumentParser

// Which socket to talk to; the one option that `mcp` shares with the commands.
struct SocketOptions: ParsableArguments {
    @Option(help: ArgumentHelp(
        "Use this socket instead of TrailMate's own. Overrides $\(SocketLocation.environmentKey).",
        valueName: "path"))
    var socket: String?

    var client: AppClient { AppClient(socketPath: SocketLocation.resolve(explicit: socket)) }
}
