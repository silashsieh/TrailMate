import ArgumentParser

struct ConnectCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "connect",
        abstract: "Connect TrailMate to a device so it can take commands.",
        discussion: """
        Without --wait, this returns as soon as TrailMate starts connecting;
        poll 'trailmate status' for the outcome. With --wait, it returns once
        the device is connected, the attempt fails, or the time runs out, and
        prints TrailMate's last status reply instead of the reply to connect.

        The first connection after TrailMate opens shows an administrator
        password prompt on the Mac. A person has to answer it; this tool cannot.
        """
    )

    @Option(name: .shortAndLong, help: ArgumentHelp(
        "The device's UDID, from 'trailmate devices'.", valueName: "udid"))
    var device: String

    @Flag(help: "Wait until the device is connected.")
    var wait = false

    @Option(help: ArgumentHelp("With --wait, give up after this many seconds (1...3600).", valueName: "seconds"))
    var timeout = 120

    @OptionGroup var connection: ConnectionOptions

    func validate() throws {
        guard (1...3600).contains(timeout) else {
            throw ValidationError("--timeout must be between 1 and 3600 seconds.")
        }
        try ConnectionOptions.check(.connect(device: device))
    }

    func run() throws {
        guard wait else {
            return try connection.run(.connect(device: device)) { reply in
                reply.data?.state == "connected"
                    ? "\(device) is already connected."
                    : "Accepted: connecting to \(device). Run 'trailmate status' to see the result."
            }
        }
        var lastStatus: ClientReply?
        let settled: ClientReply
        do {
            settled = try connection.attempt {
                try ConnectionWait(limit: .seconds(timeout))
                    .connect(device, using: connection.client) { lastStatus = $0 }
            }
        } catch {
            // The status that explains the failure is still an answer.
            if connection.json, let lastStatus { print(lastStatus.rawLine) }
            throw error
        }
        try connection.show(settled) { reply in
            reply.data?.devices?.first { $0.udid == device }.map(ReplyText.status) ?? "\(device) is connected."
        }
    }
}
