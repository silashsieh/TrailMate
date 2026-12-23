import ArgumentParser

struct ClearCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "clear",
        abstract: "Stop simulating a location, so the device returns to its real GPS location.",
        discussion: "This also stops route playback. The device stays connected and the route stays loaded."
    )

    @OptionGroup var target: TargetOptions

    var action: String { "clear the simulated location" }

    func request(for device: String) -> ClientRequest { .clear(device: device) }
}
