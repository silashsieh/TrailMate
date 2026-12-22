import ArgumentParser

struct RouteCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "route",
        abstract: "Load a route through two or more coordinates. Does not start it.",
        discussion: """
        Give the points in order, each as latitude,longitude:
          trailmate route 25.0330,121.5654 25.0421,121.5649 25.0478,121.5170
          trailmate play
        TrailMate moves in straight lines between the points and does not look
        up roads, so include a point at every turn. The speed is the one set in
        TrailMate's window. A new route replaces the loaded one and stops it.
        A route can hold well over a thousand points (64 KiB of text).
        """
    )

    @Argument(help: ArgumentHelp("Two or more points.", valueName: "lat,lon"), transform: NegativeNumbers.restore)
    var points: [String]

    @OptionGroup var target: TargetOptions

    var action: String { "load the route; 'trailmate play' starts it" }

    func request(for device: String) throws -> ClientRequest {
        .route(device: device, through: try ClientCoordinate.parse(points.joined(separator: " ")))
    }
}
