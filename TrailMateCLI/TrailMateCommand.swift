import ArgumentParser

// The root command. Its help text is the only documentation an agent can count
// on having, so it covers setup, a full session, and the exit codes.
struct TrailMateCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "trailmate",
        abstract: "Control the TrailMate app: simulate GPS locations on a connected iPhone.",
        discussion: """
        BEFORE YOU START
          TrailMate must be open, with Settings > AI Control > Enable AI control
          turned on. This tool never opens the app, never asks for a password,
          and must not be run with sudo.

        A TYPICAL SESSION
          trailmate devices
          trailmate connect --device <udid> --wait
          trailmate teleport 25.0330 121.5654
          trailmate route 25.0330,121.5654 25.0421,121.5649 25.0478,121.5170
          trailmate play
          trailmate status --json
          trailmate stop
          trailmate clear

        ACCEPTED IS NOT DONE
          Exit code 0 ("ok":true) means TrailMate accepted the command. Moving
          the phone, loading a route, and connecting happen afterwards. Run
          'trailmate status' to see what actually happened.

        CHOOSING A DEVICE
          Leave --device out only when exactly one device is connected; the
          tool then names the device it used on stderr. 'connect' always needs
          --device.

        OUTPUT
          Results go to stdout, and errors and notes go to stderr. With --json,
          stdout is TrailMate's own reply, one line of JSON, and nothing else:
            {"ok":true,"data":{...}}
            {"ok":false,"code":"not_connected","error":"..."}
          When TrailMate sent no reply, stdout is empty.

        EXIT CODES
        \(ExitStatus.allCases.map { status in
            let code = String(status.rawValue)
            return "  " + code + String(repeating: " ", count: 4 - code.count) + status.summary
        }.joined(separator: "\n"))
        """,
        version: ToolVersion.current,
        // To add a front end such as `trailmate mcp`, list its command here
        // and have it call AppClient; nothing else in this target changes.
        subcommands: [
            DevicesCommand.self, StatusCommand.self, ConnectCommand.self, DisconnectCommand.self,
            TeleportCommand.self, RouteCommand.self, PlayCommand.self, PauseCommand.self,
            StopCommand.self, SeekCommand.self, ClearCommand.self,
        ]
    )
}
