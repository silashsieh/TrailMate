# TrailMate

> *A native macOS companion for simulating real-time GPS location on iOS devices.*

![Teleporting a simulated location, playing a route, and steering with the joystick](docs/images/demo.gif)

-----

## Project Description

TrailMate is a personal-use SwiftUI macOS application that controls an iPhone's GPS location in real time. It is designed for iOS developers and testers who need to exercise location-dependent code paths without physically moving — testing a ride-share pickup flow, a weather widget in another timezone, an AR walking experience, or a store-locator from across the world.

TrailMate offers three ways to control the device's location, all available at the same time:

- **Teleport** — right-click (or long-press) anywhere on the map → Teleport to instantly set the device's location.
- **Route** — enter From/To, calculate a walking/cycling/driving route, and play it back at configurable speed.
- **Joystick** — drive the device's location in real time with a game controller or on-screen virtual stick.

| Playing a route, with a second iPhone in red | Steering with the joystick |
|---|---|
| ![A route across Taipei at 53 percent, with the playback controls in the sidebar](docs/images/route.png) | ![The on-screen joystick pushed right, moving the blue dot along a street near Taipei 101](docs/images/joystick.png) |

These coexist rather than being mutually exclusive: teleport to a starting point, play a route, then grab the joystick to deviate from it — no mode switch required.

Right-click a saved location, route or folder and choose **Share…** to send a `.trailmate` copy. Open the file to choose what to add to your library. For other apps, right-click a location or route and choose **Export as GPX…**.

TrailMate can drive **several paired iPhones at once**: a sidebar switcher picks the active device, the map shows every device's route and position color-coded, and the joystick controls whichever device is selected. One admin prompt covers all of them. (Designed for a few devices, not dozens.)

The Mac acts as a controller; the iPhone reports the simulated coordinates to every app on the device through standard CoreLocation. No app is installed on the iPhone, and no jailbreak is required. The Python runtime ships bundled inside the app, so there's nothing to install on the Mac side either.

The interface is available in English and Traditional Chinese (繁體中文); it follows your system language by default, with a Language picker in Settings (⌘,) to override it.

-----

## Quick Start

See [docs/quick-start.md](docs/quick-start.md) for the install-the-DMG path and the build-from-source path, plus iPhone pairing and common first-run issues.

-----

## Use TrailMate from Claude and other AI tools

AI assistants and scripts can move the iPhone for you: "teleport my iPhone to Taipei 101", "walk this route".

1. In TrailMate, open **Settings → AI Control**, turn on **Enable AI control**, and click **Install** next to **Command-line tool**.
2. Register TrailMate with your AI app:
   - **Claude Desktop** — in TrailMate's **AI Control** settings, click **Copy** next to **MCP server**. In Claude Desktop, open **Settings → Developer → Edit Config**, paste the text into the file (if it already lists other servers, add only the `trailmate` entry), then quit and reopen Claude Desktop.
   - **Claude Code** — run `claude mcp add --scope user trailmate -- /usr/local/bin/trailmate mcp`

TrailMate has to be open, and the first connection still asks you for an administrator password on the Mac. The same `trailmate` command works in Terminal and scripts. See [docs/command-line.md](docs/command-line.md) for every command and tool.

-----

## Target Users & Use Cases

Representative use cases:

- *"I need to test that my app's geofencing fires correctly when the user enters Da'an district."*
- *"My app behaves weirdly when the user is moving at driving speed in a tunnel. I need to simulate that without a car."*
- *"I want to step through a 5km walking route to verify my distance tracker stays accurate."*
- *"I'm reviewing a CoreLocation bug report from a user in Osaka — I need to put my dev device there."*

-----

## Documentation

See [docs/README.md](docs/README.md) for the full documentation index — architecture, features, tech stack, decisions, project plan, and development notes.

-----

## Built with Claude

TrailMate was developed in collaboration with [Claude Code](https://claude.com/claude-code) (Anthropic). Architecture decisions, design discussions, and a substantial share of the code and documentation were produced through iterative pair-programming sessions. See [`CLAUDE.md`](CLAUDE.md) for the standing instructions given to Claude agents working in this repo, and the git log for per-commit co-authorship trailers.

-----

## License

TrailMate is licensed in two parts:

- The **macOS application** (Swift source) is under the **MIT License**.
- The bundled **Python daemon** and the third-party Python runtime and libraries
  it relies on include **GPL-3.0-or-later** components (notably
  [`pymobiledevice3`](https://github.com/doronz88/pymobiledevice3)). As a result,
  a **binary distribution (the `.dmg`) as a whole is conveyed under
  GPL-3.0-or-later**.

If you reuse only the Swift code, MIT applies. If you redistribute a built app,
GPLv3 governs the whole. See [`LICENSING.md`](LICENSING.md) for the full
breakdown and [`THIRD-PARTY-LICENSES.md`](THIRD-PARTY-LICENSES.md) for the
bundled-component inventory.

-----

## Related Projects

Other tools that do roughly the same thing — Mac/desktop apps that simulate GPS on a real iPhone over the lockdown/DVT channel. Worth a look if TrailMate doesn't fit your setup.

- [LocWarp](https://github.com/keezxc1223/locwarp) — closest sibling; documented the iOS 26.4 quirks we hit
- [SimVirtualLocation](https://github.com/nexron171/SimVirtualLocation) — reference architecture we cribbed from

For underlying libraries, frameworks, and Apple platform docs, see [docs/technical/tech-stack.md](docs/technical/tech-stack.md#references).
