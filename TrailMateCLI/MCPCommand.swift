import ArgumentParser
import Darwin
import Foundation

struct MCPCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "Run as an MCP server, for AI apps such as Claude Desktop.",
        discussion: """
        An MCP client starts this command itself and talks to it over stdin and
        stdout. To register it in Claude Code:
          claude mcp add --scope user trailmate -- /usr/local/bin/trailmate mcp
        Other clients take the command /usr/local/bin/trailmate and the argument mcp.

        The tools match the commands here. They are listed even when TrailMate is
        not running; calling one then returns an error that says what to do.
        Diagnostics go to stderr. The server exits when the client closes its end.
        """
    )

    @OptionGroup var options: SocketOptions

    func run() {
        // A client that went away shows up as a failed write instead.
        signal(SIGPIPE, SIG_IGN)
        if isatty(STDIN_FILENO) == 1 {
            Self.log("waiting for an MCP client on stdin. This is not meant to be typed; press Control-D to quit.")
        }
        let output = StandardOutput()
        let server = MCPServer(client: options.client, version: ToolVersion.app, send: output.write, log: Self.log)
        while let line = readLine() {
            server.receive(line)
        }
        server.finish()
    }

    @Sendable private static func log(_ message: String) {
        ConnectionOptions.note("trailmate mcp: \(message)")
    }
}
