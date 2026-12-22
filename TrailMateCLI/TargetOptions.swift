import ArgumentParser

// ConnectionOptions plus the connected device a command acts on.
struct TargetOptions: ParsableArguments {
    @Option(name: .shortAndLong, help: ArgumentHelp(
        "The device's UDID, from 'trailmate devices'. Optional when exactly one device is connected.",
        valueName: "udid"))
    var device: String?

    @OptionGroup var connection: ConnectionOptions

    func resolveDevice() throws -> String {
        if let device { return device }
        let chosen = try DeviceChoice.onlyConnected(using: connection.client)
        StandardError.write("Using \(chosen.label), the only connected device.")
        return chosen.udid
    }
}
