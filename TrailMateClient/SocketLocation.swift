import Foundation

// Where the app's command socket is. Must agree with AppRuntimePaths.live in
// the app (SocketLocationTests compares the two).
enum SocketLocation {
    static let environmentKey = "TRAILMATE_SOCKET"

    // An explicit path wins over the environment, which wins over the app's
    // own location. Blank values count as absent, so an empty exported
    // variable does not turn into a connection to "".
    static func resolve(explicit: String? = nil,
                        environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        for candidate in [explicit, environment[environmentKey]] {
            if let candidate, !candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                return (candidate as NSString).expandingTildeInPath
            }
        }
        return appDefault
    }

    static var appDefault: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("TrailMate/ai.sock", isDirectory: false).path
    }
}
