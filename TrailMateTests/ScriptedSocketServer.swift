import Darwin
import Foundation

// A peer that misbehaves on cue: it serves one connection after another with
// the same fixed steps. CommandServer cannot be made to send a wrong greeting
// or hang up in the middle of a reply.
final class ScriptedSocketServer: @unchecked Sendable {
    enum Step: Sendable {
        case send(String)
        case receiveLine
        // Says nothing more until the client gives up and hangs up.
        case waitForHangUp
    }

    static let greeting = Step.send("{\"data\":{\"protocol\":1,\"service\":\"trailmate\"},\"ok\":true}\n")

    let path: String
    private let listener: Int32

    init(_ steps: [Step]) throws {
        path = "/tmp/TrailMate-Tests-\(UUID().uuidString.prefix(8)).sock"
        listener = try Self.bind(to: path)
        guard listen(listener, 4) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let listener = listener
        Thread {
            while true {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                for step in steps { Self.perform(step, on: client) }
                close(client)
            }
        }.start()
    }

    func shutDown() {
        close(listener)
        unlink(path)
    }

    // A socket file that a crashed process would leave: bound, never listening.
    static func leaveStaleSocket() throws -> String {
        let path = "/tmp/TrailMate-Tests-\(UUID().uuidString.prefix(8)).sock"
        close(try bind(to: path))
        return path
    }

    private static func perform(_ step: Step, on client: Int32) {
        var byte: UInt8 = 0
        switch step {
        case .send(let text):
            var remaining = ArraySlice(text.utf8)
            while !remaining.isEmpty {
                let written = remaining.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
                guard written > 0 else { return }
                remaining = remaining.dropFirst(written)
            }
        case .receiveLine:
            while read(client, &byte, 1) == 1, byte != 0x0A {}
        case .waitForHangUp:
            while read(client, &byte, 1) == 1 {}
        }
    }

    private static func bind(to path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard descriptor >= 0, result == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return descriptor
    }
}
