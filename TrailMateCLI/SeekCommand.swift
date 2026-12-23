import ArgumentParser

struct SeekCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "seek",
        abstract: "Jump to a point along the loaded route.",
        discussion: "For example, 'trailmate seek 0.5' jumps to halfway. This does not start or pause playback, and has no effect without a loaded route."
    )

    @Argument(help: "How far along the route, from 0 (start) to 1 (end).", transform: NegativeNumbers.restore)
    var progress: String

    @OptionGroup var target: TargetOptions

    var action: String { "jump to \(progress) of the route" }

    func request(for device: String) throws -> ClientRequest {
        .seek(device: device, progress: try ClientCoordinate.number(progress))
    }
}
