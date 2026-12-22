import Foundation

// The trailmate binary embedded in the test host's app bundle.
enum EmbeddedTool {
    // A process that is ready to run, apart from its streams. `redirections` is
    // shell syntax for what Process cannot do, such as 2>&- for no stderr.
    static func process(_ arguments: [String], socket: String, redirections: String = "") -> Process {
        let tool = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/trailmate")
        let process = Process()
        if redirections.isEmpty {
            process.executableURL = tool
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", #"exec "$0" "$@" "# + redirections, tool.path] + arguments
        }
        // Nothing inherited: the test host's injected libraries stay out.
        // A test build is instrumented for coverage, whose runtime would
        // otherwise report on stderr that it cannot write its profile.
        process.environment = ["TRAILMATE_SOCKET": socket, "LLVM_PROFILE_FILE": "/dev/null"]
        return process
    }
}
