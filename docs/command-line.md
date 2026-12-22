# Command-line tool

`trailmate` controls a running TrailMate from Terminal, a script, or an AI agent
such as Claude Code. It ships inside the app. `trailmate --help` and
`trailmate <command> --help` are the full reference; this page covers setup and
the rules that scripts depend on.

## Set up

1. In TrailMate, open **Settings → AI Control** and turn on **Enable AI control**.
2. Next to **Command-line tool**, click **Install**. This creates
   `/usr/local/bin/trailmate`, a link to the tool inside the app, so app updates
   update the tool too. macOS asks for an administrator password only if that
   folder is protected. **Uninstall** in the same place removes the link.

TrailMate must run from a permanent place such as the Applications folder. It
does not install the link while it runs from a disk image, and it never replaces
a file at that path that is not its own link.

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
| `route <lat,lon> <lat,lon> ...` | Loads a route of straight lines, without starting it |
| `play`, `pause`, `stop` | Control playback of the loaded route |
| `seek <0...1>` | Jumps to a point along the route |
| `clear` | Stops simulating a location |

- **Accepted is not done.** Success means TrailMate accepted the command. Moving,
  loading, and connecting happen afterwards; `status` shows the result.
- **`--device` may be left out** when exactly one device is connected. The tool
  names the device it used on stderr. `connect` always needs it.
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
| 5 | `--device` was left out and not exactly one device is connected |
| 6 | `connect --wait` ended without a connection |
| 64 | The command line is wrong; nothing was sent |

`--socket <path>`, or the `TRAILMATE_SOCKET` environment variable, points the
tool at a different socket. It is meant for testing.
