import ArgumentParser

struct StopCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "stop",
        abstract: "Stop playing the route. The simulated location stays where it is.",
        discussion: "The route stays loaded, and the next 'play' starts it from the beginning. 'status' shows no coordinate until the location changes again. To hold the place on the route, use 'pause'."
    )

    @OptionGroup var target: TargetOptions

    var action: String { "stop the route" }

    func request(for device: String) -> ClientRequest { .stop(device: device) }
}
