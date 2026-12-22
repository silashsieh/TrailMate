import Foundation

// Picks the target when the caller names none. Only a single connected device
// is unambiguous; guessing among several could move the wrong phone.
enum DeviceChoice {
    static func onlyConnected(in status: ClientReply) throws -> ClientDevice {
        let connected = (status.data?.devices ?? []).filter(\.connected)
        guard let device = connected.first else { throw ClientFailure.noConnectedDevice }
        guard connected.count == 1 else { throw ClientFailure.severalConnectedDevices(connected) }
        return device
    }
}
