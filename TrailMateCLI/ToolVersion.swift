import Foundation

// The tool has no version of its own: it ships inside TrailMate.app and reports
// that app's version, found from its real location even when started through
// the /usr/local/bin symlink.
enum ToolVersion {
    static var current: String {
        "\(app) (protocol \(ClientRequest.protocolVersion))"
    }

    static var app: String {
        guard let tool = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "unknown" }
        // <app>/Contents/Helpers/trailmate -> <app>/Contents/Info.plist
        let plist = tool.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String ?? "unknown"
    }
}
