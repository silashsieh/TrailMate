import Foundation

// A device as DEVICES or STATUS describes it. Fields a reply leaves out stay
// nil: DEVICES has `connection` (USB or WiFi), STATUS has the live state.
struct ClientDevice: Decodable, Equatable, Sendable {
    var udid: String
    var name: String?
    var connected: Bool
    var connection: String?
    var state: String?
    var error: String?
    var attempt: Int?
    var maxAttempts: Int?
    var playback: String?
    var progress: Double?
    var hasRoute: Bool?
    var recording: Bool?
    var latitude: Double?
    var longitude: Double?

    // DEVICES leaves out the state, which STATUS alone has.
    var stateText: String { state ?? (connected ? "connected" : "not connected") }

    var label: String {
        guard let name, !name.isEmpty else { return udid }
        return "\(name) (\(udid))"
    }
}
