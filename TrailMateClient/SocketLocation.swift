import Foundation

// Where the app's command socket is. Must agree with AppRuntimePaths.live in
// the app (SocketLocationTests compares the two).
enum SocketLocation {
    static let environmentKey = "TRAILMATE_SOCKET"

    // An explicit path wins over the environment, which wins over the app's
    // own location. A blank variable counts as absent, since that is how many
    // shells and clients unset one. An explicit path never does: whoever named
    // a socket must not end up at the app's own.
    static func resolve(explicit: String? = nil,
                        environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let variable = environment[environmentKey].flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        guard let path = explicit ?? variable else { return appDefault }
        return (path as NSString).expandingTildeInPath
    }

    static var appDefault: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("TrailMate/ai.sock", isDirectory: false).path
    }
}
