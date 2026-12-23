import Foundation

// Follows a CONNECT, which the app only acknowledges, until STATUS shows how it
// ended. The wait is bounded because connecting can stall on a person: the app
// may be showing an administrator prompt.
struct ConnectionWait {
    var limit: Duration
    var interval: Duration = .seconds(1)

    // Sends CONNECT, then polls. Returns the reply that settled it: the final
    // STATUS on success, or whichever reply the app refused. `onStatus` sees
    // every STATUS, so a caller can still show the last one after a throw.
    func connect(_ device: String, using client: AppClient,
                 onStatus: (ClientReply) -> Void = { _ in }) throws -> ClientReply {
        let acknowledged = try client.perform(.connect(device: device))
        guard acknowledged.ok else { return acknowledged }

        let deadline = ContinuousClock.now.advanced(by: limit)
        var state = acknowledged.data?.state
        var alreadyConnected = state == "connected"
        while true {
            if !alreadyConnected {
                let left = ContinuousClock.now.duration(to: deadline)
                guard left > .zero else {
                    throw ClientFailure.connectionTimedOut(
                        device: device, seconds: Int(limit.components.seconds), state: state)
                }
                let pause = min(left, interval)
                Thread.sleep(forTimeInterval: pause / .seconds(1))
            }
            alreadyConnected = false

            let status = try client.perform(.status)
            onStatus(status)
            // A busy app can time out one STATUS; the next may be fine.
            guard status.ok else { continue }
            let entry = status.data?.devices?.first { $0.udid == device }
            state = entry?.state ?? state
            if entry?.connected == true { return status }
            // "connecting", "reconnecting" and "cancelling" are still moving.
            // The app enters "connecting" before it answers another command,
            // so these two are this attempt's outcome, not an older one's.
            if let entry, entry.state == "error" || entry.state == "disconnected" {
                throw ClientFailure.connectionFailed(device: device, reason: entry.error)
            }
        }
    }
}
