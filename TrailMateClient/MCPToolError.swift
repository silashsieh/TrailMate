import Foundation

// A tool call that failed in a way the model may be able to put right.
struct MCPToolError: LocalizedError, Equatable {
    var errorDescription: String?

    init(_ message: String) { errorDescription = message }

    // The app's own ok:false answer, with the step that usually fixes it.
    init(refusal reply: ClientReply) {
        let advice: String
        switch reply.code {
        case "unknown_device": advice = " Call devices to list the iPhones TrailMate can see."
        case "not_connected": advice = " Call connect, then status until it is connected."
        case "no_route": advice = " Call route first."
        case "timeout": advice = " The command may still take effect; call status to find out."
        default: advice = ""
        }
        self.init("TrailMate reported an error: \(ReplyText.refusal(reply)).\(advice)")
    }

    // The client's errors advise people at a command line. A model may not
    // have one, so advice that names a command names the tool here instead.
    static func explain(_ error: any Error) -> String {
        switch error {
        case ClientFailure.closedBeforeReply, ClientFailure.replyTimedOut:
            return "TrailMate did not answer completely, so the command may or may not take effect. Call status before trying again."
        case ClientFailure.noConnectedDevice:
            return "No iPhone is connected. Call devices, then connect, then status until it is connected."
        case ClientFailure.severalConnectedDevices(let devices):
            return "\(devices.count) iPhones are connected. Repeat the call with device set to one of these UDIDs: "
                + devices.map(\.label).joined(separator: ", ") + "."
        case ClientInputError.invalidDevice(let device):
            return "'\(device)' is not a device UDID. Call devices to list them."
        default:
            return error.localizedDescription
        }
    }
}
