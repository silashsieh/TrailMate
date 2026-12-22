import Foundation

// Picks the target when the caller names none. Only a single device in use is
// unambiguous; guessing among several could move the wrong phone.
enum DeviceChoice {
    static func onlyConnected(using client: AppClient) throws -> ClientDevice {
        let status: ClientReply
        do {
            status = try client.perform(.status)
        } catch let failure as ClientFailure where ExitStatus(failure) == .outcomeUnknown {
            throw ClientFailure.deviceNotReported
        }
        guard status.ok else { throw ClientFailure.deviceNotReported }
        return try onlyConnected(in: status)
    }

    static func onlyConnected(in status: ClientReply) throws -> ClientDevice {
        let devices = status.data?.devices ?? []
        guard let device = devices.first(where: \.connected) else { throw ClientFailure.noConnectedDevice }
        // A phone that is on its way (back) counts too. Otherwise a moment's
        // lost connection would send its commands to the other phone.
        let inUse = devices.filter { $0.connected || $0.state == "connecting" || $0.state == "reconnecting" }
        guard inUse.count == 1 else { throw ClientFailure.severalDevicesInUse(inUse) }
        return device
    }
}
