import Darwin
import Foundation
import Synchronization

// Notes and errors for people. Whatever happens to stderr, at most the message
// is lost: the reader may be gone, and FileHandle's plain write(_:) would then
// raise an exception that nothing can catch.
enum StandardError {
    private static let turn = Mutex(())

    // For the commands, which wait for a slow reader as any other tool does.
    static func write(_ message: String) {
        try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
    }

    // For the MCP server, whose client is free to leave stderr unread for days:
    // drops the message once there is no room for it. A pipe or socket that
    // polls as writable takes PIPE_BUF bytes at once, so longer messages are
    // cut. O_NONBLOCK would not do, because stderr may be shared with stdout
    // or with the terminal of whoever started the server.
    static func offer(_ message: String) {
        // Room for a cut character's replacement and the newline.
        let line = Array((String(decoding: message.utf8.prefix(Int(PIPE_BUF) - 4), as: UTF8.self) + "\n").utf8)
        turn.withLock { _ in
            var stream = pollfd(fd: STDERR_FILENO, events: Int16(POLLOUT), revents: 0)
            guard poll(&stream, 1, 0) > 0 else { return }
            _ = Darwin.write(STDERR_FILENO, line, line.count)
        }
    }
}
