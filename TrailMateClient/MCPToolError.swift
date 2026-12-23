import Foundation

// A tool call that failed in a way the model may be able to put right. The
// advice depends on the tool as well as the problem, because a model tends to
// do what it is told.
struct MCPToolError: LocalizedError, Equatable {
    var errorDescription: String?

    init(_ message: String) { errorDescription = message }

    // The app's own ok:false answer, with the step that usually fixes it.
    init(refusal reply: ClientReply, of tool: String) {
        let advice = switch reply.code {
        case "unknown_device": " Call devices to list the iPhones TrailMate can see."
        case "not_connected": " " + Self.whenNotConnected(tool)
        case "no_route": " Call route first."
        case "timeout": " The command may still take effect; call status to find out."
        default: ""
        }
        self.init("TrailMate reported an error: \(ReplyText.refusal(reply)).\(advice)")
    }

    // Connecting takes over an iPhone and can need a person at the Mac, so it
    // is no way to end something. While TrailMate is reconnecting, though, its
    // route still runs, and the iPhone follows it again afterwards.
    private static func whenNotConnected(_ tool: String) -> String {
        ["disconnect", "pause", "stop", "clear"].contains(tool)
            ? "Do not connect an iPhone just for this. Call status: if the state is reconnecting, repeat the call once it is connected; otherwise there is nothing left to do."
            : "Call connect with a UDID from devices, then status until it is connected."
    }

    // The client's errors advise people at a command line. A model may not
    // have one, so advice that names a command names the tool here instead.
    static func explain(_ error: any Error, from tool: String) -> String {
        switch error {
        case ClientFailure.closedBeforeReply, ClientFailure.replyTimedOut:
            return "TrailMate did not answer completely, so the command may or may not take effect. Call status before trying again."
        case ClientFailure.deviceNotReported:
            return "TrailMate did not say which iPhone is connected, so \(tool) was not sent. Try again, or set device to a UDID from devices."
        case ClientFailure.noConnectedDevice:
            return "No iPhone is connected. \(whenNotConnected(tool))"
        case ClientFailure.severalDevicesInUse(let devices):
            return "\(devices.count) iPhones are connected or connecting. Repeat the call with device set to one of these UDIDs: "
                + devices.map { "\($0.label), \($0.stateText)" }.joined(separator: "; ") + "."
        case ClientInputError.invalidDevice(let device):
            return "'\(device)' is not a device UDID. Call devices to list them."
        default:
            return error.localizedDescription
        }
    }
}
