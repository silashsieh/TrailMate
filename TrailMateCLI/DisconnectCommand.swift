import ArgumentParser

struct DisconnectCommand: TargetCommand {
    static let configuration = CommandConfiguration(
        commandName: "disconnect",
        abstract: "Disconnect a device, which returns it to its real GPS location."
    )

    @OptionGroup var target: TargetOptions

    var action: String { "disconnect" }

    func request(for device: String) -> ClientRequest { .disconnect(device: device) }
}
