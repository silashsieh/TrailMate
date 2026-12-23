import Foundation

// Runs a short /bin/sh script, as the user or as the administrator. Paths are
// passed as arguments and never pasted into the script text, so no character
// in them can change what runs.
nonisolated enum ScriptProcess {
    enum Result: Equatable, Sendable {
        case finished(code: Int32, message: String)
        // The user dismissed the administrator prompt.
        case cancelled
    }

    static func run(_ script: String, arguments: [String]) async throws -> Result {
        let (code, message) = try await launch("/bin/sh", ["-c", script, "sh"] + arguments)
        return .finished(code: code, message: message)
    }

    static func runAsAdministrator(_ script: String, arguments: [String]) async throws -> Result {
        let prompt = String(localized: "TrailMate needs your approval to change the trailmate command.")
        let (code, message) = try await launch(
            "/usr/bin/osascript",
            administratorScript.flatMap { ["-e", $0] } + [prompt, "/bin/sh", "-c", script, "sh"] + arguments)
        return code == 0 ? .finished(code: 0, message: "") : result(fromAppleScriptError: message)
    }

    // The first argument is the prompt; the rest are the command, each quoted
    // for the shell by AppleScript itself.
    static let administratorScript = [
        "on run argv",
        "set commandLine to \"\"",
        "repeat with argument in rest of argv",
        "set commandLine to commandLine & quoted form of (contents of argument) & \" \"",
        "end repeat",
        "do shell script commandLine with prompt (item 1 of argv) with administrator privileges",
        "end run",
    ]

    // osascript always exits with 1 and puts the real code last, as in
    // "0:123: execution error: ln: ...: File exists (1)"; -128 is Cancel.
    static func result(fromAppleScriptError text: String) -> Result {
        guard let match = text.firstMatch(of: /\((-?\d+)\)\s*$/), let code = Int32(match.1) else {
            return .finished(code: 1, message: text)
        }
        if code == -128 { return .cancelled }
        // macOS may write log lines of its own before the error.
        let output = text[..<match.range.lowerBound]
        let start = output.firstRange(of: "execution error: ")?.upperBound ?? output.startIndex
        let message = output[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        return .finished(code: code, message: message)
    }

    private static func launch(_ executable: String, _ arguments: [String]) async throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: (process.terminationStatus, text))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
