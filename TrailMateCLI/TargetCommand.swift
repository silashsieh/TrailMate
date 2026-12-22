import ArgumentParser

// A command that sends one request to one connected device. Conforming types
// say what to send; checking it, choosing the device, and reporting the result
// are the same for all of them.
protocol TargetCommand: ParsableCommand {
    var target: TargetOptions { get }

    // Completes the sentence "Accepted: ...".
    var action: String { get }

    func request(for device: String) throws -> ClientRequest
}

extension TargetCommand {
    // Runs before anything is sent, so a wrong argument is reported as one, with
    // this command's usage line, even when TrailMate is not running. The
    // stand-in device is never sent.
    func validate() throws {
        try ConnectionOptions.check(request(for: target.device ?? "any"))
    }

    func run() throws {
        let connection = target.connection
        let request = try connection.attempt { try request(for: target.resolveDevice()) }
        try connection.run(request) { _ in
            "Accepted: \(action). Run 'trailmate status' to see the result."
        }
    }
}
