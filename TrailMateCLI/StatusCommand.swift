import ArgumentParser

struct StatusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show every device's connection, simulated location, and route playback.",
        discussion: """
        This is where the result of every other command shows up. With --json,
        look in data.devices for the entry with your udid:
          connected            true once the device takes commands
          state                disconnected, connecting, connected, reconnecting,
                               cancelling, or error (then "error" says why)
          latitude, longitude  the simulated location; absent when there is none,
                               and after 'stop'
          hasRoute, playback   playback is idle, playing, or paused
          progress             0...1 along the route
        """
    )

    @OptionGroup var connection: ConnectionOptions

    func run() throws {
        try connection.run(.status, text: ReplyText.status)
    }
}
