import Foundation

// Why the client has no usable answer from the app. A reply with ok:false is
// not one of these: that is an answer, and stays a ClientReply.
enum ClientFailure: Error, Equatable, LocalizedError {
    // Nothing to talk to.
    case notRunning(path: String)
    case staleSocket(path: String)
    case permissionDenied(path: String)
    case notASocket(path: String)
    case pathTooLong(path: String, limit: Int)
    case connectFailed(path: String, reason: String)

    // Something answered, but not a TrailMate this client understands.
    case noGreeting(path: String)
    case wrongService(path: String)
    case versionMismatch(app: Int, client: Int)

    // The command was sent (or partly sent) and its outcome is unknown.
    case closedBeforeReply
    case replyTimedOut(seconds: Int)
    case unreadableReply(String)

    // No device was named and the app's state does not pick one, or the app
    // did not report it. Either way, the command itself was never sent.
    case noConnectedDevice
    case severalDevicesInUse([ClientDevice])
    case deviceNotReported

    // `connect --wait` ended without a connection.
    case connectionFailed(device: String, reason: String?)
    case connectionTimedOut(device: String, seconds: Int, state: String?)

    var errorDescription: String? {
        switch self {
        case .notRunning(let path):
            return "TrailMate is not running, or AI control is off. Open TrailMate and turn on Settings > AI Control > Enable AI control. (No socket at \(path).)"
        case .staleSocket(let path):
            return "TrailMate is not running. It left a socket file behind at \(path), but nothing is listening. Open TrailMate again; it replaces the file."
        case .permissionDenied(let path):
            return "No permission to open \(path). Run this as the same macOS user that runs TrailMate, without sudo."
        case .notASocket(let path):
            return "\(path) is not a socket."
        case .pathTooLong(let path, let limit):
            return "The socket path is \(path.utf8.count) bytes, but macOS allows \(limit): \(path)"
        case .connectFailed(let path, let reason):
            return "Could not connect to \(path): \(reason)."
        case .noGreeting(let path):
            return "Something is listening at \(path), but it did not send TrailMate's greeting."
        case .wrongService(let path):
            return "The service listening at \(path) is not TrailMate."
        case .versionMismatch(let app, let client):
            return "The running TrailMate speaks protocol version \(app), but this tool speaks version \(client). Quit and reopen TrailMate so both come from the same version, or reinstall the tool from Settings > AI Control."
        case .closedBeforeReply:
            return "TrailMate closed the connection before replying. The command may or may not have been carried out; check 'trailmate status'."
        case .replyTimedOut(let seconds):
            return "TrailMate did not reply within \(seconds) seconds. The command may still be carried out; check 'trailmate status'."
        case .unreadableReply(let text):
            return "TrailMate sent a reply this tool cannot read: \(text)"
        case .noConnectedDevice:
            return "No device is connected. 'trailmate devices' lists them, and 'trailmate connect --device <udid> --wait' connects one."
        case .severalDevicesInUse(let devices):
            let list = devices.map { "  \($0.udid)  \($0.name ?? "")  \($0.stateText)" }.joined(separator: "\n")
            return "\(devices.count) devices are connected or connecting. Choose one with --device:\n\(list)"
        case .deviceNotReported:
            return "TrailMate did not say which device is connected, so the command was not sent. Try again, or choose a device with --device."
        case .connectionFailed(let device, let reason):
            return "\(device) did not connect: \(reason ?? "the attempt ended without an error message")."
        case .connectionTimedOut(let device, let seconds, let state):
            return "\(device) was not connected after \(seconds) seconds (last state: \(state ?? "unknown")). TrailMate may still be waiting for someone to approve the administrator prompt on the Mac; check 'trailmate status'."
        }
    }
}
