import Darwin
import Foundation

// One blocking-style connection to an AF_UNIX stream socket, built on a
// non-blocking descriptor and poll() so every wait has a deadline.
final class SocketConnection {
    enum ReadResult: Equatable {
        case line(String)
        case closed      // the peer hung up; any partial line is dropped
        case timedOut
        case tooLong
    }

    private let descriptor: Int32
    private var buffer = Data()

    init(path: String) throws {
        descriptor = try Self.connect(to: path)
    }

    deinit {
        close(descriptor)
    }

    // True once every byte has been handed to the kernel.
    func write(_ text: String, timeout: Duration) -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var remaining = ArraySlice(text.utf8)
        while !remaining.isEmpty {
            let written = remaining.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                remaining = remaining.dropFirst(written)
            } else if errno == EAGAIN {
                guard wait(for: POLLOUT, until: deadline) else { return false }
            } else if errno != EINTR {
                return false
            }
        }
        return true
    }

    func readLine(timeout: Duration, maxBytes: Int = .max) -> ReadResult {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var searched = 0
        while true {
            // Only look at bytes not seen yet; a long STATUS document arrives
            // in many pieces.
            if let newline = buffer.dropFirst(searched).firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                buffer = Data(buffer[buffer.index(after: newline)...])
                return .line(line)
            }
            searched = buffer.count
            guard searched <= maxBytes else { return .tooLong }

            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk[..<count])
            } else if count == 0 {
                return .closed
            } else if errno == EAGAIN {
                guard wait(for: POLLIN, until: deadline) else { return .timedOut }
            } else if errno != EINTR {
                return .closed
            }
        }
    }

    // False when the deadline passes. Hang-ups and errors count as ready: the
    // read or write that follows reports them precisely.
    private func wait(for events: Int32, until deadline: ContinuousClock.Instant) -> Bool {
        while true {
            let left = ContinuousClock.now.duration(to: deadline)
            guard left > .zero else { return false }
            let (seconds, attoseconds) = left.components
            // Round up, so a sub-millisecond remainder does not spin.
            let milliseconds = min(seconds, 86_400) * 1000 + attoseconds / 1_000_000_000_000_000 + 1
            var request = pollfd(fd: descriptor, events: Int16(events), revents: 0)
            if poll(&request, 1, Int32(milliseconds)) > 0 { return true }
        }
    }

    private static func connect(to path: String) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = Array(path.utf8)
        guard bytes.count < capacity else {
            throw ClientFailure.pathTooLong(path: path, limit: capacity - 1)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

        var attempts = 0
        while true {
            attempts += 1
            let code: Int32
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            if descriptor >= 0 {
                // Without this, writing to an app that has just quit would
                // kill the process with SIGPIPE instead of returning EPIPE.
                var on: Int32 = 1
                setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
                let result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                if result == 0 {
                    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
                    return descriptor
                }
                code = errno
                close(descriptor)
            } else {
                code = errno
            }

            switch code {
            case EINTR:
                continue
            case ECONNREFUSED where attempts < 20:
                // macOS refuses both when nobody listens and when the app's
                // short accept queue is full, as it can be when an agent runs
                // many commands at once. Only the second one clears up, so
                // allow it a second before calling the socket stale.
                usleep(50_000)
            case ECONNREFUSED: throw ClientFailure.staleSocket(path: path)
            case ENOENT, ENOTDIR: throw ClientFailure.notRunning(path: path)
            case EACCES, EPERM: throw ClientFailure.permissionDenied(path: path)
            case ENOTSOCK: throw ClientFailure.notASocket(path: path)
            default: throw ClientFailure.connectFailed(path: path, reason: String(cString: strerror(code)))
            }
        }
    }
}
