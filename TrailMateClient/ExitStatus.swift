import Foundation

// The CLI's documented exit codes. A script branches on these, so a value
// never changes meaning; 64 is swift-argument-parser's own usage-error code.
enum ExitStatus: Int32, CaseIterable, Sendable {
    case accepted = 0
    case refused = 1
    case unreachable = 2
    case incompatible = 3
    case outcomeUnknown = 4
    case deviceNotChosen = 5
    case notConnected = 6
    case usage = 64

    var summary: String {
        switch self {
        case .accepted: return "TrailMate accepted the command."
        case .refused: return "TrailMate refused the command; its message says why."
        case .unreachable: return "TrailMate is not running, or AI control is off."
        case .incompatible: return "The socket is not a TrailMate this tool can talk to."
        case .outcomeUnknown: return "No complete answer in time. The command may still take effect."
        case .deviceNotChosen: return "--device was left out and no device could be chosen. Nothing was sent."
        case .notConnected: return "'connect --wait' ended without a connection."
        case .usage: return "The command line is wrong; nothing was sent."
        }
    }

    init(_ failure: ClientFailure) {
        switch failure {
        case .notRunning, .staleSocket, .permissionDenied, .notASocket, .pathTooLong, .connectFailed:
            self = .unreachable
        case .noGreeting, .wrongService, .versionMismatch:
            self = .incompatible
        case .closedBeforeReply, .replyTimedOut, .unreadableReply:
            self = .outcomeUnknown
        case .noConnectedDevice, .severalDevicesInUse, .deviceNotReported:
            self = .deviceNotChosen
        case .connectionFailed, .connectionTimedOut:
            self = .notConnected
        }
    }

    // The app answers code "timeout" when its own dispatch limit passes while
    // the command is still running, which is no more a refusal than silence is.
    init(_ reply: ClientReply) {
        if reply.ok {
            self = .accepted
        } else {
            self = reply.code == "timeout" ? .outcomeUnknown : .refused
        }
    }
}
