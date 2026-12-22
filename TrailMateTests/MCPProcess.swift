import Foundation

// `trailmate mcp`, the binary embedded in the test host's app bundle, driven
// over pipes the way an MCP client drives it.
final class MCPProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    // Only the one request being made at a time touches it.
    private var buffer = Data()

    static func start(socketPath: String, arguments: [String] = []) async throws -> MCPProcess {
        try await offMainActor { try MCPProcess(socketPath: socketPath, arguments: arguments) }
    }

    private init(socketPath: String, arguments: [String]) throws {
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/trailmate")
        process.arguments = ["mcp"] + arguments
        // See CommandLineToolTests for the second variable.
        process.environment = ["TRAILMATE_SOCKET": socketPath, "LLVM_PROFILE_FILE": "/dev/null"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A server that quit early must fail the test, not kill its host.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    func send(_ message: JSON) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((message.line + "\n").utf8))
    }

    // nil once the server has closed its end.
    func nextLine() async throws -> String? {
        try await offMainActor { [self] in
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer = Data(buffer[buffer.index(after: newline)...])
                    return line
                }
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { return nil }
                buffer.append(chunk)
            }
        }
    }

    func reply(to message: JSON) async throws -> JSON {
        try send(message)
        guard let line = try await nextLine() else { throw CocoaError(.fileReadUnknown) }
        return try JSON(parsing: line)
    }

    func closeInput() throws { try input.fileHandleForWriting.close() }
    func stopReading() throws { try output.fileHandleForReading.close() }

    // Waits for the server to quit on its own.
    func exit() async throws -> (code: Int32, stderr: String) {
        try await offMainActor { [self] in
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationReason == .exit ? process.terminationStatus : -1, text)
        }
    }
}
