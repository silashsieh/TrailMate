# Command-line tool and MCP server

`trailmate` controls a running TrailMate from Terminal, a script, or an AI agent
such as Claude Code. Run as `trailmate mcp`, it is a Model Context Protocol (MCP)
server for AI apps such as Claude Desktop. It ships inside the app. `trailmate --help`
and `trailmate <command> --help` are the full reference; this page covers setup, the
rules that scripts depend on, and the [MCP server](#mcp-server).

## Set up

1. In TrailMate, open **Settings → AI Control** and turn on **Enable AI control**.
2. Next to **Command-line tool**, click **Install**. This creates
   `/usr/local/bin/trailmate`, a link to the tool inside the app, so app updates
   update the tool too. macOS asks for an administrator password only if that
   folder is protected. **Uninstall** in the same place removes the link.

TrailMate must run from a permanent place such as the Applications folder. It
does not install the link while it runs from a disk image, and it never replaces
a file at that path that is not its own link. If you move or rename the app, the
command stops working; **Use This Copy** in the same place repairs it.

The tool also runs without the link, as
`/Applications/TrailMate.app/Contents/Helpers/trailmate`.

## Use

```sh
trailmate devices
trailmate connect --device <udid> --wait
trailmate teleport 37.7749 -122.4194
trailmate route 25.0330,121.5654 25.0421,121.5649 25.0478,121.5170
trailmate play
trailmate status
```

| Command | What it does |
|---|---|
| `devices` | Lists the iPhones TrailMate can see, with their UDIDs |
| `status` | Shows each device's connection, simulated location, and playback |
| `connect --device <udid> [--wait] [--timeout <seconds>]` | Connects a device; `--wait` returns once it is connected (120 seconds at most by default) |
| `disconnect` | Disconnects a device, which returns it to its real location |
| `teleport <lat> <lon>` | Moves straight to a coordinate |
| `route <lat,lon> <lat,lon> ...` | Loads a route of straight lines and jumps to its first point, without starting it |
| `play`, `pause`, `stop` | Control playback of the loaded route |
| `seek <0...1>` | Jumps to a point along the route |
| `clear` | Stops simulating a location |
| `mcp` | Runs the [MCP server](#mcp-server); an AI app starts it, not a person |

- **Accepted is not done.** Success means TrailMate accepted the command. Moving,
  loading, and connecting happen afterwards; `status` shows the result.
- **`--device` may be left out** when exactly one device is connected and no other
  is connecting or reconnecting. The tool names the device it used on stderr.
  `connect` always needs it.
- **The first connection needs a person.** macOS shows an administrator prompt on
  the Mac. The tool cannot answer it, never opens TrailMate, and never uses `sudo`.
- **Negative coordinates** need no quoting or `--`.

## Output and exit codes

Results go to stdout; errors and notes go to stderr. With `--json`, stdout is
TrailMate's own one-line reply and nothing else, or empty if there was no reply.
Its shape is described under
[Command Protocol](technical/architecture.md#command-protocol-ai-integration).

| Code | Meaning |
|---|---|
| 0 | TrailMate accepted the command |
| 1 | TrailMate refused it; the message and the JSON `code` say why |
| 2 | TrailMate is not running, or AI control is off |
| 3 | The socket belongs to something else, or to an incompatible TrailMate version |
| 4 | No complete answer in time; the command may still take effect |
| 5 | `--device` was left out and no device could be chosen; nothing was sent |
| 6 | `connect --wait` ended without a connection |
| 64 | The command line is wrong; nothing was sent |

`--socket <path>`, or the `TRAILMATE_SOCKET` environment variable, points the
tool at a different socket. It is meant for testing. An empty variable is ignored,
but an empty `--socket` is an error, so that a script with an unset variable does
not reach the real TrailMate.

## MCP server

`trailmate mcp` is a stdio MCP server. The AI app starts it and stops it. First do
both steps under [Set up](#set-up), then register it once:

**Claude Desktop.** Open **Settings → Developer → Edit Config** and add this to
`claude_desktop_config.json`, then quit and reopen Claude Desktop. TrailMate's
**Settings → AI Control** shows the same text with a **Copy** button.

```json
{
  "mcpServers": {
    "trailmate": {
      "command": "/usr/local/bin/trailmate",
      "args": ["mcp"]
    }
  }
}
```

If the file already has an `mcpServers` section, add only the `trailmate` entry to it.

**Claude Code.** `--scope user` makes it available in every project:

```sh
claude mcp add --scope user trailmate -- /usr/local/bin/trailmate mcp
```

Claude Code can also run the commands above directly, without the MCP server.

**Other MCP clients.** Use the command `/usr/local/bin/trailmate` with the single
argument `mcp`.

### Tools

There is one tool for each command, with the same name and the same rules: success
means accepted, `status` shows the result, and `device` may be left out only when
exactly one iPhone is connected and no other is connecting or reconnecting.

| Tool | Arguments (optional ones in brackets) | Hint to the client |
|---|---|---|
| `devices`, `status` | none | Read-only |
| `connect` | `device` | |
| `disconnect` | [`device`] | Destructive |
| `teleport` | `latitude`, `longitude`, [`device`] | |
| `route` | `points`, a list of `{latitude, longitude}`; [`device`] | Destructive: replaces the loaded route |
| `play`, `pause`, `stop` | [`device`] | |
| `seek` | `progress`, from 0 to 1; [`device`] | |
| `clear` | [`device`] | Destructive |

- **`connect` does not wait.** The first connection needs a person to answer the
  administrator prompt, so the tool returns at once and the assistant can say so.
- **Problems come back as tool results** marked as errors, with the next step to
  take. That includes TrailMate being closed or AI control being off: the server
  still starts and lists its tools, and works once TrailMate is ready.
- **Calls run one at a time, in order,** so `route` followed by `play` is safe to send
  together. A call cancelled before its turn never reaches TrailMate, in a batch too.

### Protocol

The server supports MCP revision 2026-07-28, which has no handshake, and the
handshake revisions 2025-11-25, 2025-06-18, 2025-03-26, and 2024-11-05. It offers
tools only. Stdout carries nothing but protocol messages. Diagnostics go to stderr,
which a client may ignore: the server drops them when nobody reads them. It exits
when its input closes, after answering what it has received.
