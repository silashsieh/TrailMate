import Foundation

// The entry an MCP client such as Claude Desktop needs to start TrailMate's
// MCP server, which is the command-line tool run as `trailmate mcp`. It names
// the installed link rather than the tool inside the app, so it keeps working
// when the app is moved and the link reinstalled.
nonisolated enum MCPRegistration {
    static func json(command: URL = CommandLineToolInstaller.installedURL) -> String {
        struct Server: Encodable {
            var command: String
            var args: [String]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let document = ["mcpServers": ["trailmate": Server(command: command.path, args: ["mcp"])]]
        // Encoding a dictionary of strings cannot fail.
        return (try? encoder.encode(document)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
