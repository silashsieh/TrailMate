import Foundation

// Plain text for people reading a terminal. Anything that parses output should
// use the reply's rawLine instead, so this wording is free to change.
enum ReplyText {
    static func devices(_ reply: ClientReply) -> String {
        let devices = reply.data?.devices ?? []
        guard !devices.isEmpty else {
            return "No devices found. Connect an iPhone by USB, unlock it, and trust this Mac."
        }
        return devices.map { device in
            [device.udid, device.name ?? "(unnamed)", device.connection,
             device.connected ? "connected" : "not connected"]
                .compactMap { $0 }.joined(separator: "  ")
        }.joined(separator: "\n")
    }

    static func status(_ reply: ClientReply) -> String {
        let devices = reply.data?.devices ?? []
        guard !devices.isEmpty else { return "TrailMate is running. No devices found." }
        return devices.map(status).joined(separator: "\n")
    }

    static func status(_ device: ClientDevice) -> String {
        var parts = [device.state ?? (device.connected ? "connected" : "not connected")]
        if let attempt = device.attempt, let maxAttempts = device.maxAttempts {
            parts[0] += " (attempt \(attempt) of \(maxAttempts))"
        }
        if let error = device.error { parts[0] += ": \(error)" }
        if let latitude = device.latitude, let longitude = device.longitude {
            parts.append("at \(coordinate(latitude, longitude))")
        } else if device.connected {
            parts.append("no simulated location")
        }
        if let playback = device.playback {
            if device.hasRoute == true {
                let percent = Int(((device.progress ?? 0) * 100).rounded())
                parts.append("route \(playback) at \(percent)%")
            } else if device.hasRoute == false {
                parts.append("no route")
            }
        }
        if device.recording == true { parts.append("recording") }
        return "\(device.label): \(parts.joined(separator: ", "))"
    }

    static func coordinate(_ latitude: Double, _ longitude: Double) -> String {
        let format = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .precision(.fractionLength(0...6)).grouping(.never)
        return "\(latitude.formatted(format)), \(longitude.formatted(format))"
    }

    static func refusal(_ reply: ClientReply) -> String {
        let message = reply.error ?? "no reason given"
        return reply.code.map { "\(message) (\($0))" } ?? message
    }
}
