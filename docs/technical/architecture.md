# Technical Architecture

## Project Structure

```
TrailMate/
├── README.md
├── CLAUDE.md                          # entry point for Claude Code sessions
├── LICENSE.md
├── Info.plist                         # Sparkle feed URL and public trust key
├── .gitignore
│
├── TrailMate/                         # Swift sources (flat layout)
│   ├── TrailMateApp.swift             # @main entry point; Window + Settings + MenuBarExtra scenes, AppDelegate
│   ├── AppState.swift                 # device MANAGER (@Observable): owns N DeviceSessions + selected one, app-global tuning/libraries, AI dispatch
│   ├── SessionNotifications.swift     # notification policy, preferences and ordered local delivery
│   ├── SessionNotice.swift            # session events, categories and localized message text
│   ├── LocalNotificationCenter.swift  # injectable interface and UserNotifications delegate
│   ├── DeviceSession.swift            # per-device unit: connection lifecycle, its SimulationActor + bridge + DaemonBridge, route/playback state
│   ├── ContentView.swift             # NavigationSplitView: device switcher sidebar + MapArea
│   ├── MapArea.swift                  # the map with its joystick, keys and draw mode; builds the MapScene
│   ├── MapControlsOverlay.swift       # chips above the map: status, Record, Follow, Draw, destination bar
│   ├── DestinationMenu.swift          # right-click menu items (also: DestinationActionBar, RecordButton)
│   ├── MapScene.swift                 # value types: what the map draws, and each session's position
│   ├── MapSurface.swift               # NSViewRepresentable around the MKMapView
│   ├── MapHostView.swift              # sizes the map and hands SwiftUI's safe area on to MapKit
│   ├── ContextMenuMapView.swift       # MKMapView subclass: menu(for:), leaves the keyboard to SwiftUI
│   ├── MapCoordinator.swift           # map delegate, position feed, long-press and draw recognizers
│   ├── MapCamera.swift                # the only code that moves the camera; Follow (with CameraPose)
│   ├── MapContentRenderer.swift       # routes, stroke, markers and dots, updated by difference
│   ├── MapCameraPersistence.swift     # saved map region
│   ├── MapPerf.swift                  # signposts for Instruments
│   ├── DaemonBridge.swift             # Process wrapper, stdin/stdout IPC with one daemon (event-driven stdout reader)
│   ├── DeviceDiscoveryService.swift   # USB/Wi-Fi device enumeration via tm_list_devices.py
│   ├── CommandProtocol.swift          # AI command layer: verb parser + JSON response envelope (pure value types)
│   ├── CommandServer.swift            # AF_UNIX command socket (off by default; inverse of DaemonBridge)
│   ├── SocketPath.swift               # ai.sock path + permission/length guards
│   ├── AISettingsSection.swift        # Settings "AI control" toggle subview
│   ├── CommandLineToolSettings.swift  # Settings rows: install the trailmate command, MCP registration entry
│   ├── CommandLineToolInstaller.swift # /usr/local/bin/trailmate symlink: status, install, uninstall
│   ├── ScriptProcess.swift            # runs a short sh script as the user or the administrator
│   ├── MCPRegistration.swift          # MCP client configuration entry
│   ├── UpdaterController.swift        # Sparkle lifecycle + observable update preferences
│   ├── CheckForUpdatesView.swift      # application-menu update command
│   ├── MenuBarStatusView.swift        # MenuBarExtra content: live status + quick actions
│   ├── RoutingService.swift           # routing kernel protocol + MapKitRoutingService (D4 seam)
│   ├── JoystickEngine.swift           # 10 Hz control loop (controller/virtual stick/WASD)
│   ├── LocationNoise.swift            # Box-Muller Gaussian jitter on every emission
│   ├── LocationSearch.swift           # MKLocalSearchCompleter wrapper
│   ├── NavigationEngine.swift         # route playback: polyline interpolation + loop modes (10 Hz tick)
│   ├── PositionIntegrator.swift       # sums engine velocity vectors; owns authoritative position
│   ├── PythonBundle.swift             # resolves bundled interpreter + script paths
│   ├── RecorderService.swift          # session recording: GPX files + index
│   ├── RouteMath.swift                # polyline helpers (segment joining, distances)
│   ├── RouteStop.swift                # intermediate-stop model for the route planner
│   ├── LibraryImport.swift            # queues files for read-only previews
│   ├── LibraryPreview.swift           # duplicate and distance snapshot
│   ├── LibraryPreviewView.swift       # keyboard-accessible selection and confirmation
│   ├── LibraryExportMenu.swift        # system sharing and GPX save panel
│   ├── LibraryShareFiles.swift        # temporary names, files and expiry
│   ├── SavedRoutesStore.swift         # per-route JSON persistence under Application Support
│   ├── SettingsView.swift             # Settings window (⌘,): set-and-forget preferences
│   ├── SimulatedPositionPersistence.swift  # red-dot persistence + launch-restore preference
│   ├── SimulationActor.swift          # off-MainActor core: 10 Hz aggregator, engines, snapshot push (one per session)
│   ├── SimulationBackend.swift        # backend protocol + events (DaemonBridge / MockSimulationBackend implement it)
│   ├── StrokeGeometry.swift           # hand-drawn stroke smoothing + uniform resampling
│   ├── TunnelBroker.swift             # one privileged `remote tunneld` for all devices; resolves per-UDID RSD endpoint
│   ├── VirtualJoystickView.swift      # on-screen circular pad with DragGesture
│   ├── WanderPresetPersistence.swift  # wander sheet radius/duration recall
│   ├── WanderRouteBuilder.swift       # chained MKDirections hops for Wander nearby
│   └── Assets.xcassets                # (also: LanguagePreference, MockSimulationBackend, UITestSupport)
│
├── TrailMateLibrary/                  # Swift sources shared with iOS, compiled directly into the Mac app
│   ├── SavedWaypoint.swift            # location and optional folder
│   ├── SavedRoute.swift               # polyline and optional planner inputs
│   ├── TransportMode.swift            # stable persisted values and fixed speeds
│   ├── LibraryOrder.swift             # sorting and group-local moves
│   ├── LibraryFile.swift              # versioned exchange document, bounded file reader
│   ├── LibraryItem.swift              # allowed item fields and validation
│   ├── GPXLibraryReader.swift         # strict GPX library import
│   └── GPXService.swift               # GPX import, export and timestamped points
├── TrailMateClient/                   # command-socket client + MCP server (Foundation only; compiled into TrailMateCLI and TrailMateTests)
├── TrailMateCLI/                      # the `trailmate` command-line tool, including `trailmate mcp` (swift-argument-parser)
│
├── TrailMate.xcodeproj                # Xcode project (hand-managed, no XcodeGen)
├── TrailMate.entitlements
├── TrailMate.icon
├── TrailMateTests/                    # unit tests (see docs/project-plan/testing.md)
├── TrailMateUITests/
│
├── PythonDaemon/
│   ├── tm_daemon.py                   # persistent daemon: SET/SETQ/CLEAR/HEARTBEAT/QUIT (one per device)
│   ├── tm_list_devices.py             # one-shot USB + Wi-Fi device lister
│   └── tm_tunneld.sh                  # root-only `remote tunneld` launcher (parent-watches the host, N tunnels)
│
├── PythonResources/                   # bundled CPython runtime (gitignored; built by packaging/build.sh)
├── packaging/                         # Python bundle, DMG, and signed-appcast scripts
│
└── docs/                              # all detailed documentation
    ├── README.md                      # table of contents
    ├── quick-start.md                 # install / build / first teleport
    ├── project-plan/
    │   ├── scope.md                   # vision, goals and non-goals
    │   ├── process.md                 # how work is planned, tracked, and triaged
    │   ├── playbook.md                # step-by-step PM recipes
    │   ├── roadmap.md                 # generated Dataview view: scheduled by milestone
    │   ├── backlog.md                 # generated Dataview view: unscheduled work
    │   ├── epics/                     # one file per accepted feature/idea (the plan's source of truth)
    │   ├── phases.md                  # frozen historical implementation log
    │   ├── risks.md                   # risk register
    │   └── testing.md                 # test coverage + strategy
    └── technical/
        ├── architecture.md            # this file — structure, layers, processes, protocol
        ├── tech-stack.md              # framework choices and target versions
        ├── features.md                # what ships today, plus dropped/deferred items
        └── decisions.md               # key technical decisions and why
```

`UpdaterController` is an app-global `@MainActor @Observable` service owned by
`TrailMateApp`. It owns the single `SPUStandardUpdaterController`, projects
Sparkle's KVO preferences into Swift Observation for Settings, and backs the
application-menu update command. Its trust configuration lives in
`Info.plist`: a fixed HTTPS feed URL, a pinned EdDSA public key, a required
signed feed, and verification before archive extraction. Sparkle requires the
last setting whenever a signed feed is mandatory. The private key exists only
outside the app in release operations.

The release data flow is deliberately ordered: `release.sh` exports and verifies
the app, stages it with `ditto` so bundle metadata survives, verifies the staged
copy, produces and notarizes the Developer ID DMG, then mounts that finished DMG
and verifies the exact packaged app; `generate-appcast.sh` signs its Sparkle entry;
the workflow uploads all assets to a draft release; it publishes that release;
and only then does the reusable Pages workflow deploy the immutable appcast.
The appcast points at GitHub Release assets, so Pages contains no executables.

## Layer Diagram

```
┌──────────────────────────────────────────────────────────┐
│  SwiftUI Views                                           │  Presentation
│  (ContentView: Sidebar, MapArea, PlaybackProgress,       │
│   VirtualJoystickView, log sheet, SettingsView)          │
│  MapArea → MapSurface → MapCoordinator → MKMapView       │
├──────────────────────────────────────────────────────────┤
│  AppState — the device MANAGER (@MainActor @Observable)  │  Coordinator
│  Owns N DeviceSessions + the selected one, app-global    │  (MainActor)
│  tuning/libraries/discovery/tunnel broker/AI command     │
│  server. Forwarding accessors resolve to the selected    │
│  session; dispatch resolves the target by connectedUDID. │
├──────────────────────────────────────────────────────────┤
│  DeviceSession (@MainActor @Observable) — one per device │  Per-device unit
│  Its connection lifecycle + bound UDID, its own          │  (MainActor)
│  SimulationActor + SimulationStateBridge + private        │
│  DaemonBridge, and its route/playback state.             │
├──────────────────────────────────────────────────────────┤
│  SimulationStateBridge (@MainActor @Observable)          │  UI projection
│  One per session. Snapshot fields views observe:         │  (MainActor)
│  simulatedCoordinate, nav playback state/progress,       │
│  joystick active flag, route deviation, recording state. │
│  mapCoordinate is for the map only, never for a view.    │
│  Populated by its session's SimulationActor snapshot push.│
├──────────────────────────────────────────────────────────┤
│  SimulationActor                                         │  Simulation core
│  • Owns the engines as nonisolated stored properties.    │  (off MainActor)
│  • 10 Hz aggregator loop, 1 Hz idle jitter, 5 Hz         │
│    deviation check, throttled UI snapshot push, map dot. │
│  • Holds the active SimulationBackend; calls             │
│    setLocationQuiet synchronously on the hot path.       │
│  • Owns each session's live RecordingCapture and the     │
│    activity token for active work.                        │
│  ├── NavigationEngine (nonisolated)                      │
│  ├── JoystickEngine (nonisolated)                        │
│  ├── PositionIntegrator (nonisolated)                    │
│  └── LocationNoise (nonisolated)                         │
├──────────────────────────────────────────────────────────┤
│  SimulationBackend (protocol)                            │  Abstraction
│  start / stop / sendCommand / setLocationQuiet           │  boundary
│  + events: AsyncStream<SimulationBackendEvent>           │
│  Implemented today by DaemonBridge; future ADB /         │
│  jailbreak-SSH backends slot in here.                    │
├──────────────────────────────────────────────────────────┤
│  DaemonBridge (actor)                                    │  IPC
│  Process mgmt, stdin/stdout protocol. setLocationQuiet   │
│  is nonisolated (cached FileHandle + serial queue) so    │
│  the actor's hot path doesn't cross executors.           │
├──────────────────────────────────────────────────────────┤
│  TunnelBroker + tm_tunneld.sh                            │  Privilege
│  Sudo escalation via osascript-with-admin-privileges to  │
│  run one pymobiledevice3 remote tunneld (N tunnels, one  │
│  prompt). Per-UDID RSD endpoint queried over its HTTP API.│
├──────────────────────────────────────────────────────────┤
│  tm_daemon.py (long-lived Python process)                │  Transport
│  ├── pymobiledevice3 tunnel client                       │
│  ├── DVT LocationSimulation handle                       │
│  └── stdin command loop                                  │
├──────────────────────────────────────────────────────────┤
│  RSD tunnel → iPhone DVT service → CoreLocation          │  Device
└──────────────────────────────────────────────────────────┘
```

## Process Topology

Processes cooperating at runtime (multi-device: one tunneld, N daemons):

|Process        |Privilege         |Lifetime  |Responsibility                                                                       |
|---------------|------------------|----------|-------------------------------------------------------------------------------------|
|`TrailMate.app`|user              |session   |UI, state, all simulation logic                                                      |
|`tm_tunneld.sh`|root (via sudo)   |session   |Run one `pymobiledevice3 remote tunneld` opening every device's RSD TUN tunnel; nothing else|
|`tm_daemon.py` |user              |per device|Persistent pymobiledevice3 + DVT connection — **one per connected device**           |

`tm_tunneld.sh` exists *only* because creating TUN interfaces requires root. It does the absolute minimum: launches one `pymobiledevice3 remote tunneld` (which auto-tunnels all connected devices, with hot-plug), and parent-watches the host PID. On quit or host-death its `cleanup` tears the tunnel down by escalating SIGTERM → short grace → SIGKILL, so even a tunneld wedged on an active TUN tunnel (which acks but ignores SIGINT/SIGTERM) can't leak on the port (epic 032). It's brought up by `TunnelBroker.swift` via `osascript … with administrator privileges` — **one auth dialog per session for all devices**. Before launching, the broker probes tunneld's localhost HTTP `/hello`; if a stale tunneld from a dead prior run is still squatting on the port (the watchdog can leak one on a hard kill), it reclaims it via that tunneld's own `/shutdown` — unprivileged, so no extra prompt (epic 031). That reclaim is best-effort (a tunneld wedged on an active tunnel won't honour `/shutdown`); the durable guarantee is the force-killed teardown above. The broker resolves each device's *current* RSD endpoint by querying tunneld's HTTP API at connect time, because the RSD address+port are **ephemeral** — tunneld reassigns them on every (re)establishment, so nothing caches them; the UDID is the only stable key. All location logic stays in the unprivileged app.

The Python daemon is a *long-lived* subprocess. Spawning `pymobiledevice3` per command costs ~500ms–1s in interpreter cold-start, which would kill the joystick experience. Instead, we spawn it once, keep the DVT connection open, and stream `SETQ lat lon\n` lines into its stdin at 10 Hz from the simulation actor.

## Concurrency Topology

The app uses Swift 6 strict concurrency. The socket server protects its shared state with a lock.

|Domain                |Contents                                                                                                                      |
|----------------------|------------------------------------------------------------------------------------------------------------------------------|
|MainActor             |`AppState` (the device manager), `DeviceSession` (per device) + its `SimulationStateBridge`, `RecordingsLibrary`, `TunnelBroker`, `DeviceDiscoveryService`, `SavedRoutesStore`, views|
|`CommandServer` (lock-protected) |A dedicated thread accepts connections. Each client gets its own thread for the greeting, blocking reads and the wait for command dispatch on MainActor.|
|`SimulationActor`     |Engines (nav/joystick/integrator/noise), aggregator + idle-jitter loops, deviation check, snapshot push, App Nap token. **One per session** — independent actors, no shared mutable state.|
|`DaemonBridge` (actor)|Process lifecycle, stdin/stdout state, pending-line continuations. **One per connected session**, held private to it.          |

Multi-device (epic 012) replicates the actor/bridge/daemon per `DeviceSession` rather than sharing them; `AppState` owns the collection and a `selectedSessionID`. The control surface (route panel, playback, joystick) binds to the selected session via `AppState`'s forwarding accessors; the map iterates all sessions for color-coded markers + routes. Device-routing is structural: a `DeviceSession` holds its `DaemonBridge` privately and a `SimulationActor` only ever talks to the backend injected at its own `attach()`, so a command resolved to session A by `connectedUDID` can never reach B's daemon. The single physical joystick is armed on exactly the selected session (`AppState.syncActiveJoystick`), connected or not — the joystick steers that session's local red dot whether or not a device is mirroring it; other sessions' engines read the controller but stay inactive, contributing no velocity.

The simulated position is a live *local* state, not a device side effect (epic 028). Each session's `SimulationActor` runs its loops for the session's whole lifetime — `startEngine()` at session creation, `stopEngine()` at removal/quit — so teleport, route playback, and joystick drive the red dot with or without a device. `attach()`/`detach()` only swap the device *mirror* in and out: attach injects the backend, immediately re-emits the current position (so the device snaps to the red dot on connect) and starts mirroring it. Detach drops the backend but leaves the loops running and the position intact. `emit()` writes the position to the bridge (the red dot) unconditionally and to `backend?` only when one is attached, so a disconnected session simulates locally and emits nothing to any device.

Each simulation actor holds one activity while attached, playing, recording or within five seconds of a tick that moved the dot with the joystick. It reconciles these conditions on transitions and checks the joystick deadline on the existing monotonic loop. `SimulationActivity` returns the end operation for each token. Changing `keepMacAwake` acquires the replacement first. Only changes to idle sleep protection reach `SimulationStateBridge.preventsIdleSleep`. `AppState` checks that flag across all sessions independently of selection.

Each actor also owns one `RecordingCapture`. It appends clean positions at the emit chokepoint before location noise is applied to the backend. An unexpected backend loss detaches the mirror and leaves the capture in that actor; explicit Stop returns a draft for `RecordingsLibrary` to persist under the injected runtime root. Session removal and app quit discard unfinished drafts. The selected session controls which recording state the shared UI displays.

`DeviceSession` owns its connection epoch and recovery window. A successful explicit Connect arms promptless recovery; an unexpected daemon/tunnel loss affects only that session and starts a 5-second delay before the first of at most 10 attempts when the preference allows it. Every later failure gets another 5-second delay, with no delay after the tenth. Recovery resolves the current per-UDID endpoint on each attempt and never requests administrator access. Cancel retry and explicit Disconnect disarm it; sleep invalidates the old backend/endpoint and wake starts a fresh window for an armed session. Tests drive these transitions through a fake connection attempter and manual monotonic clock.

`DaemonBridge` reads its daemon's stdout with an event-driven `readabilityHandler` (feeding an ordered `AsyncStream` drained by one Task into the actor), **not** `FileHandle.bytes.lines`. This is load-bearing for multi-device: `bytes.lines` does a blocking read that holds Foundation's shared file-handle async-read queue, so once one device connects and its daemon goes idle, that bridge's blocked reader starves every *other* bridge's reader — a second device's daemon connects and prints `READY` but the bridge never reads it, hanging on "Connecting…" forever. The readabilityHandler never blocks, so concurrent bridges read independently. (Connecting one device at a time always worked, which is what made this look like a stack/tunnel limit rather than a reader bug.)

Daemon stdin writes go through a serialized, failure-aware path with SIGPIPE protection. EPIPE, EOF, process exit, and `TUNNEL_DOWN` converge on one idempotent loss event for the owning session, so a broken pipe cannot terminate TrailMate or detach another device. The fake-pipe tests exercise those cases without starting Python or contacting tunneld.

The engines are marked `nonisolated final class` so the simulation actor can call them synchronously inside a tick — no per-tick `await` hop. The UI throttle lives in the actor's snapshot-push path: route playback snapshots stay capped at 2 Hz, and active non-playing motion is capped at 10 Hz, because each one re-evaluates the SwiftUI views that show the position or the progress. A playback state that changed inside a tick, and the last position when motion stops, are published without the throttle. The map dot has its own path (see [Map surface](#map-surface)). The backend still receives every SETQ tick at 10 Hz because `setLocationQuiet` is `nonisolated` on `DaemonBridge` (cached pipe handle + serial queue). A `Thread.sleep(forTimeInterval:)` on MainActor will *not* delay SETQ delivery — that was the failure mode the actor split eliminated.

## Local notifications

`AppState` owns `SessionNotifications` on the main actor. A connection event comes from the live backend identity check or a final outcome in `DeviceSession`. Each retry window knows whether it began after wake. `SimulationActor` emits a finish only on a tick that plays the final leg. The separate drift event also writes to the log. No observer derives notifications from playback progress or disconnected state.

Delivery through `LocalNotificationCenter` is serialized so the most recent outcome wins. A connection request uses the phone UDID as its replacement key. Route events have unique request IDs. A notification carries the session UUID and, when attached, the phone UDID. Clicks reopen the single main scene and follow the phone across slots. An offline event selects its original session. A stale alert leaves the selection alone if its target is gone. The delegate rechecks foreground visibility at presentation. Settings reads permission on appearance and activation without requesting it. Automated hosts substitute a center that cannot prompt.

## Saved library

`TrailMateLibrary/` uses Foundation and Core Location. The Mac app adds directions and localized labels to
`TransportMode` and supplies the two stores. `SavedWaypointsStore` keeps a JSON array in the
`savedWaypoints` preference. `SavedRoutesStore` reads one JSON file per UUID and the optional
`order.json` sidecar in the runtime's routes directory. Opening a library requires no migration.

### Exchange format

A `.trailmate` file is JSON. The root carries `format` (`com.shihlien.trailmate.library`),
integer `version` (1), an optional `folder` for a shared folder and an `items` array in display order.
Each item has a `name` and `kind`. A `location` has a `coordinate` with numeric `lat` and `lon`.
A `route` has `coordinates`, `transportMode` (Walk, Cycle, Drive or Custom), `customSpeedKmh`
(positive, at most 1,000 km/h for Custom only), and optional `from`, `to` and `stops`. Each planner point
can also have a `label`. Unknown fields are ignored. No source, ID, date or local order metadata
crosses this boundary. Names and labels stay on one line. Exports shorten them to 200 characters,
use Walk for an unknown local mode and limit custom speeds to 0.1–1,000 km/h. The stores keep their
original values.

The reader checks the open file descriptor for a regular file of at most 20,000,000 bytes,
then caps the read in case the file grows. Decoding checks the version before the items,
bounds the array sizes before building them (1–1,000 items, 2–100,000 route points and at most
100,000 stops), checks names and labels up to 200 characters, and validates finite latitude
and longitude ranges at every point. A single error rejects the document. Only a fixed error
category leaves the reader so diagnostics cannot disclose a path or a coordinate.

The app declares ownership of the document type in `Info.plist`. The main scene handles
open-document events, and the sidebar accepts dropped file URLs. Both feed the same
`LibraryImport` queue as File → Import. Each preview waits for the previous sheet to close.
`LibraryPreview` computes distances and matches items against a snapshot by kind, name and
ordered coordinates off the main actor. It has no dependency on a session. Add stages the new route files in a private
subdirectory off the main actor. It then merges with both current lists, prepares the locations
preference, moves the route files, writes the order sidecar last and publishes the changes
without another suspension. A write error removes the new route files and
leaves the preference alone.

`LibraryExportMenu` prepares the shared file on demand off the main actor. An explicit
`NSSharingServicePicker` takes the resulting file URL so a validation or disk error can be shown
before a service is chosen. Each share uses a private temporary subdirectory and a sanitized
name. A 24-hour delay lets services finish reading the URL. The next launch also collects expired
directories. Saved-item GPX export uses the same waypoint and time generation as planner export.

## Sidebar

The `NavigationSplitView` sidebar stacks two native lists. `PinnedDevices` adds the scroll offset to the bottom of the last control to measure its position in the content, since the native list reports at least its viewport height even after rows disappear. While scrolled it holds its maximum height. The cap is set at 46% of the space below the toolbar. The remaining list owns Go to Location through Log. This preserves native selection, hover, row sizing and context menus. The device pane observes connection and selection independently of playback progress. A fixed footer within that cap and a disabled menu line observe the same app-wide sleep flag. Only the device rows scroll above the footer.

## Map surface

The map is an `MKMapView` that SwiftUI updates only when something the user can edit has changed (epics 037 and 041). Two paths lead to it:

- **Structure.** `MapArea.body` builds a `MapScene` with the routes, markers and stroke. `updateNSView` hands it to `MapCoordinator`, and `MapContentRenderer` changes only what differs. Routes are compared by `DeviceSession.routeVersion`, never by coordinates.
- **Position.** `SimulationActor` moves `SimulationStateBridge.mapCoordinate` on every second playback tick (5 Hz), on every joystick tick (10 Hz), and at once for teleport, stop, clear, scrub and seek. One task in `MapCoordinator` observes it for all sessions and assigns the annotation's `coordinate`. No SwiftUI view is evaluated.

**Rules.** They keep an idle map at 0.4% CPU and a moving dot cheap.

1. A position tick evaluates no `MapArea` body and touches no overlay. The body must not read `simulatedCoordinate`, `mapCoordinate`, `navigationProgress` or `recordingPointCount`. Reading them in an event handler is fine. Views that show them live in `MapControlsOverlay` or the sidebar.
2. `MapCamera` is the only code that moves the camera.
3. `MapArea.isFollowing` is the only Follow state the UI sees.
4. **Never make room for a floating control by shrinking the map or its hit area. Reserve it with `additionalSafeAreaInsets`.** `MapHostView` gives the map its whole bounds and passes on the part of SwiftUI's safe area that AppKit does not already reserve. That moves only MapKit's controls and its centre. The joystick used to leave a strip across the whole width that took no input (#87).
5. The simulation actor does not know that a map exists.

**Follow** is on exactly as long as the camera is still where Follow put it. `MapCamera` remembers the pose (centre, scale, heading, pitch) after each of its own moves and compares it when MapKit reports a change, so it never has to ask which gesture moved the map. The dot may drift 12% of the smaller visible side before the map glides back in 0.3 s. During a glide the dot is not tracked, and it is checked again on landing. Reports from before the latest move of our own are dropped by a counter. The saved region is held the same way, and refitted at every size until the user moves the map.

**Input.** The long-press and draw recognizers sit on the map and take points with `location(in: map)`. `MKMapView` is flipped, so its origin is top-left and y is never flipped by hand. Right-click and Control-click arrive through `menu(for:)`, which returns an `NSHostingMenu` of the SwiftUI `DestinationMenu`. The map refuses first responder and the recognizers do not delay events, so steering keys and Esc always reach SwiftUI.

**Lifetime.** Closing the window stops the position task. The simulation keeps running, and a reopened window starts with the saved region, the current dots and Follow off. MapKit does not animate in a hidden or covered window, so camera moves there are immediate.

**Measuring.** The `MapPerf` signposts (`dot-move`, `scene-apply`, `camera-glide`) show in Instruments what a tick costs. A tick must never show `scene-apply`. Results: [v2.4.0-baseline](../project-plan/v2.4.0-baseline.md).

## Daemon Protocol

Line-delimited text over stdin/stdout. Simple, debuggable with `cat`.

**Mac → Daemon (commands):**

```
SET 25.033 121.5654              # teleport (responds OK)
SETQ 25.033 121.5654             # teleport, fire-and-forget (no response; for high-freq playback)
CLEAR                            # stop simulating
HEARTBEAT                        # check the daemon is alive
QUIT                             # graceful shutdown
```

**Daemon → Mac (events):**

```
READY                            # boot complete, DVT connected
OK                               # last command succeeded
ERR <code> <message>             # last command failed
TUNNEL_DOWN                      # RSD tunnel dropped
EXIT                             # graceful shutdown ack
```

No JSON, no length prefixes. If it ever grows, swap to length-prefixed JSON.

## Command Protocol (AI integration)

A second, *separate* line protocol — the AI command socket (epic 019). `CommandServer` listens on an `AF_UNIX` socket (`ai.sock`, off by default; the inverse of `DaemonBridge`), parses one command per line via `CommandProtocol`, hops to MainActor, and calls `AppState.dispatch(_:)` — the *same* facade the GUI buttons use, so every move still passes the `SimulationActor.emit()` chokepoint (noise + recording). Dispatch is a command *source*, never a parallel state owner.

**Mac → socket (requests):** one verb per line.

```
DEVICES                          # list discovered devices
STATUS                           # all-devices state document
CONNECT <udid>                   # find-or-make a session, connect (async; poll STATUS)
DISCONNECT <udid>
TELEPORT <udid> <lat> <lon>
ROUTE <udid> <lat0> <lon0> <lat1> <lon1> …
PLAY <udid> | PAUSE <udid> | STOP <udid> | SEEK <udid> <0…1> | CLEAR <udid>
```

**socket → Mac (responses):** one JSON line per command, optionals omitted.

```
{"ok":true,"data":{…}}
{"ok":false,"code":"not_connected","error":"device … is not connected"}
```

`ok` means *accepted*, not completed (most moves are fire-and-forget; read `STATUS` for realized state). Device-scoped verbs carry the target UDID; dispatch resolves the connected session by `connectedUDID` and **never** reads the GUI's `selectedSessionID`, so a command for device A can never reach device B. A greeting line on connect advertises the protocol version. Adding a verb means updating `CommandProtocol.swift`, `AppState.dispatch(_:)`, and this section together (see CLAUDE.md), and then the client below.

**Clients.** `trailmate` is the first-party client. Its Xcode target and Swift module are named `TrailMateCLI`, because `trailmate` and the app's `TrailMate` would share build folders on a case-insensitive volume; only the product is named `trailmate`. The app target copies it to `Contents/Helpers/` and signs it on copy. Two folders make up the tool:

- `TrailMateClient/` implements the sending side of the protocol. `ClientRequest` validates and renders a line, `AppClient.perform(_:)` opens a connection, checks the greeting, sends the line, and returns a `ClientReply`, and `ExitStatus` classifies the outcome. It shares no source with the app: `ClientRequestTests` holds it to the app's own `Command.parse`, protocol version, and line limit.
- `TrailMateCLI/` holds the swift-argument-parser commands on top. The app target does not link that package.

`AppClient` uses one connection per request, so it has no session to restore when the app restarts. It waits 20 s for a reply, longer than the server's own 15 s dispatch timeout, so the app's `timeout` answer reaches the caller.

**MCP server.** `trailmate mcp` is a second front end on the same client: hand-written JSON-RPC 2.0 over stdin and stdout, one message per line, without an MCP SDK.

- `MCPServer` (in `TrailMateClient/`) handles one line at a time and has no I/O of its own; `MCPCommand` (in `TrailMateCLI/`) connects it to stdin and stdout. Only tool calls open the command socket.
- It serves both eras of MCP. A request whose `_meta` names a protocol version follows revision 2026-07-28: no handshake, `server/discover`, and result fields such as `resultType`. Any other request follows the `initialize` handshake revisions, 2024-11-05 to 2025-11-25. The choice is made per request.
- Tool calls run on one serial queue, so commands sent together reach the app in order. Everything else, such as `ping` or a cancellation, is handled at once. A call cancelled while queued is never sent. The calls of a 2025-03-26 batch follow the same rules; only their replies wait for each other.
- `MCPTool+Catalog.swift` lists the tools: description, argument schema, annotations, and the `ClientRequest` each one sends. `MCPArguments` refuses unknown argument names, because ignoring a misspelt `device` could move the wrong iPhone.
- A malformed message or unknown tool is a JSON-RPC error. Anything the model can act on, including TrailMate being closed, is a tool result with `isError`, worded by `MCPToolError` for the tool that was called. Only a tool that needs a connection advises the model to connect; `disconnect`, `pause`, `stop`, and `clear` do not.

**Choosing the device.** When no device is named, `DeviceChoice` sends `STATUS` first and accepts only a single device in use. One that is `connecting` or `reconnecting` counts as in use, so a moment's lost connection cannot redirect a command to the other iPhone. If `STATUS` fails, the client reports that the command was not sent.

**Standard streams.** `StandardStreams.prepare()` runs before anything else. It opens `/dev/null` on any of descriptors 0 to 2 that was closed at launch, because the socket would otherwise get that number and printed text would reach the app as commands. It also ignores `SIGPIPE`. Writing to stderr can fail but never ends the tool, and in the MCP server it never waits either: a message for which there is no room is dropped.

The client finds the socket at the same Application Support path as `AppRuntimePaths.live`. `--socket` or `TRAILMATE_SOCKET` overrides it, which is how tests stay away from the live socket. An empty `--socket` is a usage error rather than a fallback to that path.

## Coordinate Math

All coordinate work is in **EPSG:4326** (lat/lon in degrees, WGS84). For joystick movement and route interpolation, we use the local-flat approximation at the current latitude:

```
meters_per_deg_lat = 111_320
meters_per_deg_lon = 111_320 * cos(lat_in_radians)
```

This is accurate to <0.1% over distances <10km, which covers every realistic single-tick movement. For long routes (>50km), MKDirections gives us a polyline of fine-grained coordinates, so we never need to integrate over long stretches.

Route-deviation checks use the same local-flat assumption but cache the route vertices as
route-local `(x, y)` meters once in `NavigationEngine.loadRoute`. Each 5 Hz off-route scan
projects only the current probe point and then uses pure `Double` segment-distance math over
the cached vertices. The scan still covers the whole route, rather than only the current
playhead neighborhood, because teleport and joystick drift can move the local position far
from the active segment and the nearest-route distance must remain behaviorally unchanged.

Hand-drawn strokes pass through `StrokeGeometry` before reaching the engine: Chaikin corner-cutting (two passes) takes hand jitter out of the path shape, then uniform arc-length resampling emits one vertex per `clamp(baseSpeed × 1 s, 2 m, 15 m)`. The resampler's contract is what `NavigationEngine` relies on — at least two distinct vertices and no near-zero segments (its velocity tangent normalizes by segment length); click-sized strokes and jitter blobs resample to nil and never load. Chaikin's linear blends run on raw degrees (local-flat error at stroke scale is far below GPS noise), while all spacing decisions are meters-based via `CLLocation.distance`, the same rationale as `joinSegments`.

For multi-stop routes, the planner issues one `MKDirections.calculate()` call per `[From, …stops, To]` pair sequentially (Apple Maps throttles parallel requests). Each segment's polyline is appended via `RouteMath.joinSegments`, which drops a duplicate vertex at the join when `CLLocation.distance` between the last point of the prior segment and the first point of the next is under 2 m. The threshold is meters-based, not degree-based, because MKDirections returns endpoints quantized at meter scale and a degree-based comparison would over-dedupe near the equator and under-dedupe near the poles. On any segment failure the whole route is aborted with a labeled log line (e.g. `Route failed: Stop 1 → Stop 2: …`); no partial polyline is rendered.
