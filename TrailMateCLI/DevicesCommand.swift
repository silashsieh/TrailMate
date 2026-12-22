import ArgumentParser

struct DevicesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "devices",
        abstract: "List the iPhones TrailMate can see, with their UDIDs.",
        discussion: """
        TrailMate scans again on every call, which can take a few seconds.
        Each line is: UDID, name, usb or wifi, and whether it is connected.
        """
    )

    @OptionGroup var connection: ConnectionOptions

    func run() throws {
        try connection.run(.devices, text: ReplyText.devices)
    }
}
