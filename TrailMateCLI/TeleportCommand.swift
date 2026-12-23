import ArgumentParser

struct TeleportCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "teleport",
        abstract: "Move the simulated location straight to a coordinate.",
        discussion: """
        Latitude comes first, then longitude, in decimal degrees. South and west
        are negative and need no quoting or special syntax:
          trailmate teleport 25.0330 121.5654
          trailmate teleport 37.7749,-122.4194
          trailmate teleport -33.8568 151.2153 --json
        This also stops route playback, if a route is playing. TrailMate adds
        its GPS noise setting to what the phone receives.
        """
    )

    @Argument(help: ArgumentHelp("Latitude and longitude, separated by a space or a comma.", valueName: "lat lon"),
              transform: NegativeNumbers.restore)
    var coordinate: [String]

    @OptionGroup var target: TargetOptions

    var action: String { "teleport to \(coordinate.joined(separator: " "))" }

    func request(for device: String) throws -> ClientRequest {
        let parsed = try ClientCoordinate.parse(coordinate.joined(separator: " "))
        guard parsed.count == 1 else { throw ClientInputError.expectedOneCoordinate(count: parsed.count) }
        return .teleport(device: device, to: parsed[0])
    }
}
