// The tools, one per CLI command and named after it. Descriptions are written
// for a model that has nothing else to go on.
extension MCPTool {
    static let instructions = """
        TrailMate is a Mac app that simulates GPS locations on connected iPhones. It has to be open, with \
        Settings > AI Control > Enable AI control turned on; these tools cannot open it. The usual order is \
        devices, connect, status until the iPhone is connected, and then teleport, or route followed by play. \
        Success means TrailMate accepted a command, not that it finished: status shows what actually happened. \
        The first connection after TrailMate opens shows an administrator password prompt on the Mac, which \
        only a person can answer, so tell the user to expect it.
        """

    static let all: [MCPTool] = [
        report("devices", title: "List iPhones", .devices, description: """
            List the iPhones TrailMate can see, as JSON: udid, name, connection (USB or WiFi), and connected. \
            TrailMate scans again on every call, which can take a few seconds.
            """),
        report("status", title: "Show status", .status, description: """
            Show what TrailMate is doing on every iPhone, as JSON. The results of the other tools appear here, \
            in the entry of data.devices with the iPhone's udid. state is disconnected, connecting, connected, \
            reconnecting, cancelling, or error, and error says why. latitude and longitude are the simulated \
            location; they are absent when there is none, and after stop. playback is idle, playing, or paused, \
            and progress goes from 0 to 1 along the route.
            """),
        command("connect", title: "Connect an iPhone", .reversible, needsDevice: true, description: """
            Connect TrailMate to an iPhone so it can take commands. Afterwards, call status until its state is \
            connected or error. The first connection after TrailMate opens waits for a person to approve an \
            administrator prompt on the Mac.
            """) { _, device in .connect(device: device) },
        command("disconnect", title: "Disconnect an iPhone", .destructive, description: """
            Disconnect an iPhone, which returns it to its real GPS location. Connecting it again may need a \
            person at the Mac.
            """) { _, device in .disconnect(device: device) },
        command("teleport", title: "Teleport", .reversible, description: """
            Move the iPhone's simulated location straight to a coordinate. If a route is playing, this stops it.
            """, parameters: ["latitude": latitude, "longitude": longitude]) { arguments, device in
            .teleport(device: device, to: try arguments.coordinate())
        },
        command("route", title: "Load a route", .destructive, description: """
            Load a route and move the iPhone to its first point; play then starts moving along it. TrailMate \
            moves in straight lines between the points and does not look up roads, so include a point at every \
            turn. The speed is the one set in TrailMate's window. This replaces any route already loaded.
            """, parameters: ["points": [
                "type": "array", "minItems": 2,
                "description": "The points in travel order. More than a thousand fit in one route.",
                "items": ["type": "object", "properties": ["latitude": latitude, "longitude": longitude],
                          "required": ["latitude", "longitude"], "additionalProperties": false],
            ]]) { arguments, device in
            .route(device: device, through: try arguments.coordinates("points"))
        },
        command("play", title: "Play the route", .reversible, isIdempotent: false, description: """
            Start moving along the loaded route, or resume after pause.
            """) { _, device in .play(device: device) },
        command("pause", title: "Pause the route", .reversible, description: """
            Hold the current position on the route; play resumes from there.
            """) { _, device in .pause(device: device) },
        command("stop", title: "Stop the route", .reversible, description: """
            Stop playing the route. The iPhone stays where it is and the route stays loaded, but the next play \
            starts from the beginning. To keep the place on the route, use pause.
            """) { _, device in .stop(device: device) },
        command("seek", title: "Jump along the route", .reversible, description: """
            Jump to a point along the loaded route, without starting or pausing playback. This has no effect \
            when no route is loaded.
            """, parameters: ["progress": [
                "type": "number", "minimum": 0, "maximum": 1,
                "description": "How far along the route: 0 is the start, 0.5 is halfway, 1 is the end.",
            ]]) { arguments, device in
            .seek(device: device, progress: try arguments.number("progress"))
        },
        command("clear", title: "Clear the location", .destructive, description: """
            Stop simulating a location, so the iPhone returns to its real GPS location. This also stops route \
            playback. The iPhone stays connected and the route stays loaded.
            """) { _, device in .clear(device: device) },
    ]

    // A tool whose result is the app's own JSON reply.
    private static func report(_ name: String, title: String, _ request: ClientRequest, description: String) -> MCPTool {
        MCPTool(name: name, title: title, description: description, parameters: [:], required: [],
                effect: .readOnly, isIdempotent: true) { _, client in
            try accepted(request, by: client, for: name).rawLine
        }
    }

    // A tool that acts on one iPhone. Everything in `parameters` is required;
    // `device` is added, and as in the CLI only `connect` cannot do without it.
    private static func command(
        _ name: String, title: String, _ effect: Effect, isIdempotent: Bool = true, needsDevice: Bool = false,
        description: String, parameters: [String: JSON] = [:],
        request: @escaping @Sendable (MCPArguments, String) throws -> ClientRequest
    ) -> MCPTool {
        var all = parameters
        // The pattern is ClientRequest's own rule: visible ASCII characters.
        all["device"] = ["type": "string", "pattern": "^[!-~]{1,128}$", "description": .string("The iPhone's UDID, from devices."
            + (needsDevice ? "" : " Leave it out only when exactly one iPhone is connected."))]
        return MCPTool(
            name: name, title: title,
            description: description + " This returns when TrailMate accepts the command, which may be before it takes effect; call status to see the result.",
            parameters: all, required: (needsDevice ? ["device"] : []) + parameters.keys.sorted(),
            effect: effect, isIdempotent: isIdempotent
        ) { arguments, client in
            let named = try arguments.optionalString("device")
            if needsDevice, named == nil { throw MCPToolError("device is missing.") }
            // Checked first, so that a wrong argument is reported as one even
            // when TrailMate is not running. The stand-in is never sent.
            _ = try request(arguments, named ?? "any").line()
            let target = try named.map { ClientDevice(udid: $0, connected: true) }
                ?? DeviceChoice.onlyConnected(using: client)
            _ = try accepted(request(arguments, target.udid), by: client, for: name)
            return "TrailMate accepted \(name) for \(target.label). It may not have taken effect yet; call status to see the result."
        }
    }

    private static func accepted(_ request: ClientRequest, by client: AppClient, for name: String) throws -> ClientReply {
        let reply = try client.perform(request)
        guard reply.ok else { throw MCPToolError(refusal: reply, of: name) }
        return reply
    }

    private static let latitude: JSON = [
        "type": "number", "minimum": -90, "maximum": 90, "description": "Decimal degrees; south is negative.",
    ]
    private static let longitude: JSON = [
        "type": "number", "minimum": -180, "maximum": 180, "description": "Decimal degrees; west is negative.",
    ]
}
