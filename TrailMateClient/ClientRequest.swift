import Foundation

// One command this client can send, and its wire form. The protocol belongs to
// the app (TrailMate/CommandProtocol.swift); this is a separate, thin
// implementation of the sending side, held to the app's parser by
// ClientRequestTests rather than by sharing its sources.
enum ClientRequest: Equatable, Sendable {
    case devices
    case status
    case connect(device: String)
    case disconnect(device: String)
    case teleport(device: String, to: ClientCoordinate)
    case route(device: String, through: [ClientCoordinate])
    case play(device: String)
    case pause(device: String)
    case stop(device: String)
    case seek(device: String, progress: Double)
    case clear(device: String)

    // The greeting's "protocol" value this client was written against.
    static let protocolVersion = 1

    // The app drops a connection whose unfinished line passes this size. It
    // counts the bytes before the newline has arrived, so a line that fits
    // here with its newline is always accepted.
    static let maxLineBytes = 64 * 1024

    // The complete line to write, newline included. Throws instead of sending
    // something the app would misread: above all, whitespace in a UDID would
    // shift the arguments, and a newline would smuggle in a second command.
    func line() throws -> String {
        switch self {
        case .devices: return "DEVICES\n"
        case .status: return "STATUS\n"
        case .connect(let device): return try Self.line("CONNECT", device)
        case .disconnect(let device): return try Self.line("DISCONNECT", device)
        case .teleport(let device, let coordinate):
            return try Self.line("TELEPORT", device, [coordinate.latitude, coordinate.longitude])
        case .route(let device, let coordinates):
            guard coordinates.count >= 2 else {
                throw ClientInputError.routeTooShort(count: coordinates.count)
            }
            let line = try Self.line("ROUTE", device, coordinates.flatMap { [$0.latitude, $0.longitude] })
            guard line.utf8.count <= Self.maxLineBytes else {
                throw ClientInputError.routeTooLong(
                    points: coordinates.count, bytes: line.utf8.count, limit: Self.maxLineBytes)
            }
            return line
        case .play(let device): return try Self.line("PLAY", device)
        case .pause(let device): return try Self.line("PAUSE", device)
        case .stop(let device): return try Self.line("STOP", device)
        case .seek(let device, let progress):
            guard progress.isFinite, (0...1).contains(progress) else {
                throw ClientInputError.progressOutOfRange(progress)
            }
            return try Self.line("SEEK", device, [progress])
        case .clear(let device): return try Self.line("CLEAR", device)
        }
    }

    private static func line(_ verb: String, _ device: String, _ numbers: [Double] = []) throws -> String {
        let isPlainToken = !device.isEmpty && device.utf8.count <= 128
            && device.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value != 0x7F }
        guard isPlainToken else { throw ClientInputError.invalidDevice(device) }
        // Double's own description is the shortest text that reads back as the
        // same value, and is never localized.
        return ([verb, device] + numbers.map(\.description)).joined(separator: " ") + "\n"
    }
}
