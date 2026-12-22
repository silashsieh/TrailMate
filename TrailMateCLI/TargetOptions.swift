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
        let status = try connection.client.perform(.status)
        guard status.ok else { throw connection.refusal(status) }
        let chosen = try DeviceChoice.onlyConnected(in: status)
        ConnectionOptions.note("Using \(chosen.label), the only connected device.")
        return chosen.udid
    }
}
