import ArgumentParser

struct PlayCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "play",
        abstract: "Start moving along the loaded route, or resume after 'pause'."
    )

    @OptionGroup var target: TargetOptions

    var action: String { "play the route" }

    func request(for device: String) -> ClientRequest { .play(device: device) }
}
