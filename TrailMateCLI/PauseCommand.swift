import ArgumentParser

struct PauseCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "pause",
        abstract: "Hold the current position on the route. 'play' resumes from there."
    )

    @OptionGroup var target: TargetOptions

    var action: String { "pause the route" }

    func request(for device: String) -> ClientRequest { .pause(device: device) }
}
