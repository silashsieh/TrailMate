import Foundation

// Several terminal outcomes share the user's "Connection lost" preference.
enum SessionNotice {
    enum Category: String, CaseIterable {
        case lost, reconnected, failed, finished, stopped

        var title: String {
            switch self {
            case .lost: String(localized: "Connection lost")
            case .reconnected: String(localized: "Reconnected")
            case .failed: String(localized: "Connection failed")
            case .finished: String(localized: "Route finished")
            case .stopped: String(localized: "Route stopped")
            }
        }

        var key: String { "notifications." + rawValue }
    }

    case lost, gaveUp, needsAuthorization, reconnected, failed, finished, stopped

    var category: Category {
        switch self {
        case .lost, .gaveUp, .needsAuthorization: .lost
        case .reconnected: .reconnected
        case .failed: .failed
        case .finished: .finished
        case .stopped: .stopped
        }
    }

    func body(device: String, multiple: Bool) -> String {
        switch self {
        case .lost: String(localized: "\(device) disconnected unexpectedly.")
        case .gaveUp: String(localized: "Couldn’t reconnect to \(device). Choose Connect to try again.")
        case .needsAuthorization: String(localized: "Choose Connect to authorize access to \(device).")
        case .reconnected: String(localized: "TrailMate reconnected to \(device).")
        case .failed: String(localized: "Couldn’t connect to \(device).")
        case .finished:
            multiple
                ? String(localized: "Playback finished for \(device).")
                : String(localized: "Playback reached the end of the route.")
        case .stopped:
            multiple
                ? String(localized: "\(device) was more than 200 m off route for 10 seconds.")
                : String(localized: "You were more than 200 m off route for 10 seconds.")
        }
    }
}
