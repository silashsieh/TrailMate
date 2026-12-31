# Testing Strategy

**Status (2026-12-29):** v2.5.0/build 17 is published from `033ebc3`. The build, 442 unit tests and all
26 active UI tests passed on that commit in
[CI run 52331199225](https://github.com/silashsieh/TrailMate/actions/runs/52331199225); one older drag test
stays skipped. That run finished after the merge: GitHub had no runner for the PR's unit and UI jobs twice,
and the owner decided to merge. The public DMG's signature and notarization were verified, it contains
exactly the 96 locked libraries, and the live update feed offers it. The owner tested a build and reported
that all feature tests pass. That is a general confirmation, not a row-by-row pass of L01 to L08 in the
[manual smoke plan](../../TrailMateTests/ManualSmokeTestPlan.md).

**Earlier (2026-12-24, evening):** v2.4.1/build 16 is published from `5c54cb3`. It changes only the
bundled Python runtime. The PR's build, unit and UI checks passed on the same code, and a real iPhone
18 Pro followed teleport, playback, steering, a reconnect and the `trailmate` command. The public app
contains exactly the 96 libraries locked in `packaging/requirements.txt`. Not tested with this build:
connecting over Wi-Fi. During the iPhone test the first teleport ended once in `TUNNEL_DOWN` ("The DTX
service channel is closed"); the app reconnected by itself, and the cause was not found.
On 2026-12-25 the owner updated their own Mac and reported that all functions work. That is a general
confirmation, not a row-by-row pass of the manual plan.

**Earlier (2026-12-24):** v2.4.0/build 15 is published from `3a5f11f`. On the release code, 425 unit
tests and all 18 active UI tests passed in [CI run 51368537447](https://github.com/silashsieh/TrailMate/actions/runs/51368537447);
one older drag test stays skipped. The commits after that run changed only the README, images and an
epic. A real iPhone 18 Pro followed teleport, playback, keyboard steering and the `trailmate` command,
each checked on the phone's own Apple Maps screen. The CPU gate is in
[v2.4.0-baseline](v2.4.0-baseline.md). The owner's hand checks M01 to M10 in the
[manual smoke plan](../../TrailMateTests/ManualSmokeTestPlan.md) are open.

**Earlier (2026-10-29):** v2.3.0/build 13 is published. The release-branch PR and main push passed
build, unit, and UI CI; the signed DMG and deployed appcast were verified. The earlier local
integrated unit run passed 241 tests, and its isolated UI run passed 16 tests with one explicit
saved-route drag skip. The signed-app F01–F20 matrix, including the real F08 drag, and the
production Sparkle upgrade remain unverified after the owner's decision to publish. See
[release readiness](v2.3.0-release-readiness.md) for the exact runs and accepted gap.

## Running the tests

```bash
xcodebuild test -project TrailMate.xcodeproj -scheme TrailMate -destination 'platform=macOS'
```

- The test target is hosted in TrailMate.app (`TEST_HOST`), so `xcodebuild test` builds and
  launches the app bundle. **Don't run it while a live TrailMate session is open.** Test
  launches use isolated defaults and runtime paths; build-only verification
  (`xcodebuild build-for-testing`) is safe alongside a live session.
- Because the app bundle embeds `PythonResources/` (gitignored), a fresh checkout or worktree
  needs it present before any test build: run `./packaging/build.sh`, or in a worktree symlink
  it from the main checkout (`ln -s ../TrailMate/PythonResources PythonResources`).
- Headless runs (CI, agents) should add ad-hoc signing overrides to avoid keychain prompts:
  `CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO`.
- The plain command above runs unit **and** UI suites; the UI tests launch the app and drive it
  via accessibility, so the Mac must have a GUI session (and the terminal may need an
  Automation/Accessibility grant on first run). Unit-only:
  `-skip-testing:TrailMateUITests`; UI-only: `-only-testing:TrailMateUITests`.
- Tests take their preference domains from a fixed set of names (`TestDefaults`, and one name each
  for the unit-test host and the UI tests), so repeated runs reuse them. macOS's `cfprefsd` keeps a
  file open for every domain it has seen and never lets go: a new random name per test once used up
  its limit and stopped every app on the Mac from saving settings. Never make a domain name from a
  UUID. If `defaults write x.y z 1` says "Could not write domain", log out or run `killall cfprefsd`.
- The UI-test runner is sandboxed and cannot clear the app's preferences. The app does it: a test
  host whose runtime root differs from the one recorded in the domain starts with an empty domain,
  while a relaunch inside one test keeps its settings.
- With `-test-iterations`, the first round is far slower than an ordinary run (many tests take
  several seconds, up to 13) for a reason not yet found, and the 3-second waits in
  `CommandServerSocketTests` can expire in it. Judge flakiness by the later rounds and by
  separate ordinary runs.
- Local app-hosted UI runs should build with a unique test-only `PRODUCT_BUNDLE_IDENTIFIER`
  override and unique DerivedData, then use the same DerivedData for `test-without-building`.
  On the first WP10 UI run, macOS wrote to the personal
  `com.shihlien.TrailMate.plist` despite the injected defaults suite. AppKit window/status-item
  state follows the bundle ID; `com.sh.TrailMate.WP10.Isolated` wrote to its own plist and
  left the personal plist unchanged in later comparisons. The project and release bundle ID
  remain unchanged. Hold the test-run lease and close the personal instance first.

## CI

`.github/workflows/swift.yml` runs three parallel jobs on every push/PR to `main`, except when it
changes only Markdown files or files under `docs/`:

- **build** — `packaging/release.sh` (full DMG build), unchanged.
- **test** — type-checks all of `TrailMateLibrary/` against the iOS 17 deployment target with the iPhoneOS SDK, rebuilds `PythonResources/` (the app's Resources phase needs it; the
  python-build-standalone download is cached on `packaging/.cache`), then runs the
  `xcodebuild test` command above with ad-hoc signing and `-skip-testing:TrailMateUITests`.
  The `.xcresult` bundle is uploaded as an artifact when the job fails.
- **ui-test** — same setup, `-only-testing:TrailMateUITests`. Separate job so an
  XCUITest/TCC flake never taints the unit-test signal.

## Unit Tests (implemented)

| Suite | Covers |
|---|---|
| `CoordinateMathTests` | Flat-ENU math vs known references: Taipei 101 → Taipei Main Station distance within 1% (per the CLAUDE.md "Always do" rule), integrator steps cross-checked against CoreLocation geodesics incl. high-latitude cos scaling, NavigationEngine tick tangent direction/magnitude, and deviation distance against the prior CoreLocation segment reference. |
| `JoystickEngineTests` | Dead-zone input returns nil so an armed idle joystick contributes no aggregator activity; above-dead-zone input still returns velocity. |
| `PositionIntegratorTests` | reset/clear/no-op guards; closed-form 1 s straight line at walking speed; multi-step accumulation. |
| `LocationNoiseTests` | σ=0 identity; mean ≈ 0 and sample σ ≈ configured σ over 10 000 samples (tolerances ≥10 standard errors — the RNG isn't seedable, so tests are statistical but unflakeable in practice). |
| `GPXServiceTests` | Generate→parse round-trips (plain and timestamped), speed-derived timestamp spacing, `trkpt`/`rtept` acceptance, malformed-point skipping. |
| `RouteMathTests` | Segment joining/dedup tolerance behavior. |
| `NavigationEngineLoopTests` | Loop playback boundary math (restart / ping-pong / counts). |
| `NavigationEngineSeekTests` | Scrubber/seek interpolation math. |
| `SimulationActorReplayTests` | Integrator reset on re-play through the actor seam. |
| `SimulationActorAttachTests` | Device-mirror-on-connect (epic 028): attaching a backend immediately pushes the current red dot, and re-attaching after an offline move mirrors the new position. Uses a recording backend at the actor seam — the UI mock backend swallows locations, so this is the only place the mirror is observable. |
| `StrokeGeometryTests` | Hand-drawn stroke smoothing (Chaikin) + resampling. |
| `CommandProtocolTests` | AI command-layer value types: verb parsing (case, whitespace, missing/invalid args), JSON response encoding (optionals omitted), greeting line. |
| `CommandDispatchTests` | Every AI verb's positive/failure path, per-device STATUS, CONNECT idempotency and GUI focus, A-never-moves-B, and clean recording versus noisy backend coordinates. Fake discovery, backend, connection attempter, clock, and temporary runtime avoid live services. |
| `CommandServerSocketTests` | Real Unix-socket lifecycle and framing with a fake dispatcher: owner-only directory, greeting, fragmented/multiple/oversized lines, client close, stale node, toggle, and stop/start epochs under a private temporary root. |
| `ClientRequestTests`, `SocketLocationTests` | The `trailmate` client's request lines read back through the app's own `Command.parse`, exact number round-trips, matching protocol version and line limit, input refused before sending, and the socket path and its overrides compared with `AppRuntimePaths.live`. |
| `AppClientTests`, `ConnectionWaitTests` | The client against a real `CommandServer` with a fake dispatcher (verbatim replies, long lines, many clients at once, the app's timeout) and against scripted peers (wrong service, other version, silence, hang-ups before and during a reply). Also `connect --wait` and choosing the only connected device while another is in each connection state. |
| `CommandLineToolTests` | End to end: the `trailmate` binary embedded in the test host, run as a subprocess against that server, checking stdout, stderr, and exit code for every command and failure kind, plus `--help` and `--version`. Also commands run with stdin, stdout, or stderr closed, and with nobody reading stderr. |
| `MCPServerTests` | The MCP protocol, message by message, without an app: version negotiation and result fields for the handshake revisions and for 2026-07-28, parse errors, ids, notifications, malformed requests, and 2025-03-26 batches. |
| `MCPToolTests` | The MCP tools against a real `CommandServer` with a fake dispatcher: descriptions, schemas, and annotations; arguments refused before connecting; the command each tool sends; choosing the only connected device; explanations of failures and which of them advise connecting; and call order, cancellation (in a batch too), and `ping` while a call is held. |
| `MCPCommandTests` | End to end over pipes: the embedded `trailmate mcp` run as an MCP client runs it. Initialize, list tools, teleport, and check that the dispatcher received it; a session without a handshake; TrailMate opening and closing during a session; input ending early; a client that goes away; and clients that close stderr, stop reading it, or never read it. |
| `CommandLineToolInstallerTests` | The Settings installer in temporary directories: install, replace, uninstall, an app that was moved, files and links that are not TrailMate's, the absence of an app identity in the tool's entitlements, translocation and disk images, when administrator rights are requested, and argument quoting through the real AppleScript without its privileges clause. |
| `AppRuntimePathsTests`, `MonotonicTimeSourceTests` | Hosted-process and explicit runtime/defaults isolation, live-path compatibility without writes, and controllable monotonic time. |
| `AppStateSessionTests`, `DeviceSessionRouteTests` | Session add/remove/selection, joystick and tuning ownership, connected-name tracking, independent routes, offline build/play/stop/save, search success/failure, coordinate copy, and disconnect/re-attach mirroring. Uses fake routing/search/backends and an isolated clipboard writer. |
| `DeviceDiscoveryServiceTests`, `TunnelBrokerMapTests` | USB/Wi-Fi/malformed/missing discovery rows, fake UDID maps, usbmux preference/fallback, endpoint stability as `device-info` arrives, endpoint changes, errors, and controllable timeout. No real lister or localhost tunneld. |
| `SessionNotificationsTests` | Fake-center permission timing, denial, preference persistence, foreground and teardown suppression, per-phone replacement, click selection and logging errors. |
| `DaemonPipeTests`, `DeviceSessionLossTests`, `DeviceSessionReconnectTests` | Fake pipe READY/reply/timeout/EPIPE/EOF/exit, loss isolation, explicit disconnect and sleep/wake, exact retry/cancel/exhaustion transitions on a manual clock, notifications for explicit failures and automatic recovery, and silent wake outcomes. No real daemon, tunnel, or admin dialog. |
| `CoordinateFormatTests` | Direct location entry (epic 027): decimal-degrees `lat, lon` parsing (whitespace/signs accepted, out-of-range and garbage rejected) and the paste-able clipboard formatting round-trip. |
| `SavedItemsLibraryTests` | Saved-items library (epic 029): `LibraryOrder` drag-reorder/sort + category-assignment persistence, and `MapRegionMath` auto-pan framing for a selected saved location/route. Pure, nonisolated helpers. |
| `LibraryExportTests` | Named GPX, XML escaping and time spacing, safe filenames, collision isolation, expiry and rejected shares. |
| `LibraryImportTests` | Duplicate selection, opt-in copies and folder order after reload, edits during staging, failed writes, clean planner and zero emissions to a fake device, named GPX imports. |
| `LibraryFileTests` | Exchange round trip and field allowlist, future versions and unknown fields, invalid points and speeds, malformed items and file, item, point and name limits. |
| `LibraryCompatibilityTests` | Literal current and older route files, sidecar order and locations in preferences load without rewriting any bytes. |
| `SavedItemsPersistenceTests` | Temporary-root route files/order sidecar and isolated-defaults waypoint round-trips, rename/category/delete, and legacy JSON compatibility. |
| `RecordingCaptureTests`, `RecordingsLibraryTests`, `RecordingLifecycleTests` | Per-session clean-point capture and monotonic timestamps, temporary-root GPX/index lifecycle, two-device isolation, selected-only visibility, explicit Stop persistence, and quit/removal discard. |
| `SimulationLoopTests`, `AppStateSessionTests` | Activity acquisition and release order, overlapping work, actual movement and five seconds of grace, preference fan-out, session removal and quit. A fake provider replaces system activities in both automated suites. Manual-clock idle suppression/re-emission, active/playback UI cadence caps, Rejoin reset, and single timed route abort. Only a natural final leg emits a finish event, including finite loops. Also: a route that ends within its first tick, unplayable routes, the last position after the stick is released, and the map dot's pace (every 2nd playback tick, every joystick tick, at once for jumps). |
| `SimulationStateBridgeTests` | Out-of-order sleep protection updates are ignored. Applying the same snapshot twice notifies nobody; moving the map dot wakes only readers of `mapCoordinate`. |
| `NavigationEngineDegenerateRouteTests` | Empty, one-point and zero-length routes load safely and never play. |
| `MapCameraTests`, `MapCoordinatorTests` | Follow, on a real map in a window nobody sees: it survives resizing, insets and movement; ends on pan, zoom, rotation and pitch; drift band, glides that land or miss, overlapping moves, session switches, and the region saved for the next launch. |
| `MapContentRendererTests` | The map's content is updated by difference: nothing is rebuilt for an equal scene, a new `routeVersion` replaces one line, selection restyles in place, later stops are relabelled. |
| `MapAreaLayoutTests` | The real `MapArea` with the joystick armed, at two window heights: every probed point takes input except on the stick (#87), and MapKit's controls stay clear of it (#57). |
| `MapAreaInteractionTests` | The real `MapArea` with synthetic events: a position tick updates no scene, long-press, right-click menu, Follow button, steering keys, drawing and Esc. No test pans the map, because MapKit stops moving it in a window out of sight. |
| `MenuBarStatusFormatterTests`, `ActivationPolicyDecisionTests` | Pure menu status and Dock/menu-bar reachability decisions across session, activity, and preference combinations. |
| `TunnelBrokerReclaimTests` | Stale-tunneld reclaim loop (epic 031) via an injected probe/shutdown: skips when nothing's listening, reclaims then confirms the port frees, and reports failure when a tunneld won't die. No networking. |
| `CoverageRouteBuilderTests` | Sweeping-mode serpentine geometry (epic 030): alternating lane order, a square centered on the selected point with side exactly `2 × radius`, containment plus a first point on the west edge, 70 m lane spacing against a CoreLocation reference, byte-identical output for identical inputs, the narrow-square single-lane case, invalid-input and point-cap failures, and `length ÷ speed` estimates. Distances are checked with `CLLocation.distance`, not the builder's own projection, so the suite is an independent oracle. Also covers `WanderMode(persisted:)`'s fallback to Random. Pure, nonisolated helper — no router, no map. |
| `SweepAreaHandoffTests` | The other half of epic 030, in the same file: `AppState.sweepArea` reaches the selected session's `routeCoordinates`, and reset-start leaves the marker on the square's first edge point rather than the selected center (asserted as "within a tick of the edge point, ~a half-side away from the center"). An invalid sweep leaves the loaded route untouched and logs the failure. Device-free — the sweep drives the local red dot like any other route source. |
| `UpdaterConfigurationTests` | Sparkle's required signed-feed policy remains paired with verification before archive extraction, preventing the fatal updater startup configuration shipped in v2.1.2. |

## UI Tests (implemented)

`TrailMateUITests` is a smoke suite. Launch shows the main window with the Connection
section and (untouched against a real device — it raises an admin dialog) Connect button.
Coverage:

- **Library preview.** `--uitest-library-preview` with the saved-route fixture writes an isolated document, opens the preview and checks keyboard selection, duplicate state, confirmation and that the route stays unloaded.
- **Pinned Devices.** The switcher stays in place when selecting a saved route and expanding Log. Add Device, context-menu removal and two independently scrolling lists at minimum height are exercised in the app. The height shrinks on Connect and removal, then grows again on Disconnect.
- **Sidebar log (epic 025).** The Log section exists; forced open via `--uitest-expand-log`
  it shows the View Full Log button. A separate test drives the real disclosure (the
  sidebar's only disclosure triangle — the label text isn't the toggle) to expand/collapse
  and asserts the choice survives a full relaunch, ending collapsed to restore the default.
- **Offline control model (epic 028).** At a plain launch, before any Connect, the core
  sections — Go to Location, Route, Joystick — and the coordinate field all render, and no
  Disconnect is shown: the control surface is usable with no device. The device-mirrors-the-
  red-dot-on-connect half is a unit test (`SimulationActorAttachTests`), not here, because
  the mock backend swallows locations.
- **Connected device identity (epic 026).** Connecting the mock device (`--uitest-mock-
  connection`) shows Disconnect and a switcher row whose label carries the device name
  ("Mock iPhone") and "Connected" status — the sidebar status pill. (The menu-bar device-name
  mirror isn't UI-tested — MenuBarExtra content isn't reliably queryable; it's on the manual
  checklist.)
- **Direct location entry (epic 027).** The coordinate field keeps "Go" disabled until the
  text parses; a valid `lat, lon` enables it, and committing reveals "Copy Current
  Coordinate" — all with no device (also an offline-model assertion). Place search → Go isn't
  UI-tested (MapKit local search needs network and returns nondeterministic results); the
  `lat, lon` parser is covered by `CoordinateFormatTests`.
- **Settings & preferences.** ⌘, opens Settings with the GPS-noise and restore-on-launch
  controls, and ⌘W closes it; settings persistence is real — the restore-on-launch toggle is
  flipped, the app fully relaunched, the value asserted, then flipped back; the language
  picker and Wander presets get the same relaunch round-trip.
- **Notifications.** Verify all five defaults and opt-outs after relaunch, the denied hint and link, and continued mock connection. Both suites use a substitute notification center. Only a separate hands-on launch with a mock phone and `--manual-system-services` can exercise real system services in a test fixture.
- **Power.** Keep Mac awake defaults on and retains the off choice after relaunch. Offline Play and Stop show and hide the indicator. Two mock attachments share a single line through a toggle change and the first disconnect.
- **Wander modes (epic 030).** Opened via `--uitest-open-wander`: Random (the factory
  default) shows the duration presets and no spacing field; selecting Sweeping hides duration,
  reveals lane spacing at its 70 m default, keeps the shared radius, and leaves Start enabled
  — which is itself the assertion that the geometry built, since Sweeping only enables Start
  on a successful build. A typed spacing plus the mode survive a full relaunch, and the test
  parks the sheet back on Random / 70 m. The segmented mode picker exposes its segments as
  `radioButtons` (`sheet.radioButtons["Sweeping"]`); the sweep math itself is
  `CoverageRouteBuilderTests`, not here.
- **Integrated v2.3.0 UI flows.** Isolated fixtures drive offline route Play/Stop/Save Route,
  two-device selection and recording visibility, retry cancellation, updater toggle round-trips
  and command presence, and menu/Dock reachability settings. The saved-route XCUITest is skipped:
  repeated text and full-row synthetic drags did not produce the order sidecar. A direct drag of
  the isolated fixture did reach the indexed drop handler and persist the reordered routes, but
  the complete drag matrix and MenuBarExtra interaction remain in the manual plan.

- **Joystick and the map beside it.** A real mouse drag on the stick moves the dot until release, and
  the strip beside the stick takes drags and right-clicks (#87). Hosted unit tests cannot do this:
  events handed to a window never reach the stick's SwiftUI gesture. In UI tests, drag with
  `click(forDuration:thenDragTo:…)`; `press(forDuration:thenDragTo:…)` compiles on macOS and moves
  nothing.

Every UI test starts with an empty `UserDefaults` domain and its own temporary runtime root, which it
removes after the app terminates. Hosted unit tests use a separate process-level domain/root
and explicit temporary roots for AppState fixtures. Sparkle's test controller does not construct
the live updater, read its app-domain preferences, or contact the feed. The UI app still needs the
test-only bundle ID override above to isolate AppKit's own preference writes. Tests must not run
beside a personal TrailMate instance.

**Test-only launch hooks (DEBUG builds only; `UITestSupport.swift`).**

- `--uitest` (passed on every UI-test launch) skips the real device lister, so its
  Bonjour/usbmux scan never raises the macOS Local Network permission dialog — that
  `UserNotificationCenter` prompt sits on top of the UI and blocks automation on a clean CI
  user (it doesn't appear locally once the permission has been answered).
- `--uitest-mock-connection` makes device discovery return a fake "Mock iPhone" and
  `connect()` attach a `MockSimulationBackend` — no tunnel, no admin prompt, no daemon;
  commands are accepted and location updates swallowed. This is the "record-only mock"
  backend the `SimulationBackend` protocol was shaped for, and it unlocks any
  connected-gated UI (`testMockConnectionShowsConnectedDeviceNameAndStatus` exercises the connect
  flow).
- `--uitest-open-wander` opens the Wander sheet at launch with a synthetic center, so the
  preset-persistence test (epic 018's contract — selection saved on every change, not just
  Start) can verify a full relaunch round-trip without driving the map long-press, which
  trips XCUITest's alert-interruption handling on CI. The epic 030 mode test reuses it — the
  mode is persisted on the same terms, so it needs the same round-trip.
- `--uitest-expand-log` forces the sidebar Log disclosure open at launch. Epic 025 made the
  log collapsed by default and persists the choice, so "View Full Log" only renders when
  expanded; the hook makes it deterministically present without mutating the persisted
  `sidebarLogExpanded` preference.
- `--uitest-notifications-denied` supplies a denied permission state without calling macOS.
- `--uitest-minimum-window` sizes the main window to its AppKit minimum for sidebar checks.
- `--uitest-two-devices`, `--uitest-offline-route`, `--uitest-reconnecting`, and
  `--uitest-saved-route-drag` seed only the isolated test runtime. The recovery clock is parked
  so cancellation needs no real five-second polling delay.

Query gotcha for future tests: SwiftUI exposes sidebar headers/buttons as accessibility
*labels* but Form/row `Text`s as *values* — match the latter with a `value ==` predicate.

For hands-on power and notification checks only, add `--manual-system-services` to an isolated DEBUG launch with `--uitest --uitest-mock-connection`, the two explicit test environment variables and a dedicated fixed suite. This opts into real system activities and local notifications. Connecting the mock phone or enabling an alert can trigger macOS notification permission. Filter `pmset -g assertions` by the isolated app PID. Keep this flag out of XCTest.

## CPU gate (map work)

CPU is measured in the real app, because a hidden or covered window makes MapKit pause and reads a
false 0%. The figures and limits for v2.4.0 are in [v2.4.0-baseline](v2.4.0-baseline.md). To repeat:

1. Export both commits with `git archive` and build each with `-configuration Release`,
   `SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG $(inherited)'`, its own bundle ID and its own
   DerivedData. The added condition compiles in the hooks above and leaves the optimizer on.
2. Launch with `--uitest --uitest-mock-connection` and the two `TRAILMATE_TEST_…` variables, never
   without them: only they keep the copy away from the real preferences, Application Support and
   daemons. Without the mock flag, Connect also runs `pkill -f tm_daemon.py`.
3. Drive it through the isolated `ai.sock`. Follow and the stick have no socket command. The 2026
   run added a small hook for them to both scratch copies.
4. Sample once a second, log whether the window is visible and active, and discard samples where it
   is not. Alternate the builds.

## Coverage status and release gates

The acceptance-level matrix remains in [[033-refresh-test-coverage]]. Its deterministic cases now
have dedicated unit or UI suites for multi-session ownership, AI dispatch and socket framing,
connection/discovery failure, offline routing, saved-item persistence, recording isolation,
simulation cadence, updater preferences, and menu/Dock decisions. The full integrated unit suite
passed. The isolated UI run completed with 16 passes, one documented drag skip, and no failures.
After the Save Route dialog fix, release-branch PR and main CI both passed build, unit, and UI jobs.
The real F08 drag remains unverified; publication did not turn a skipped test into a manual pass.
Earlier failed `.xcresult` bundles and release results are recorded in
[v2.3.0-release-readiness](v2.3.0-release-readiness.md).

Real USB/Wi-Fi discovery, tunneld authorization, device location delivery, live MapKit search and
routing, sleep/wake, saved-item drag across every section, MenuBarExtra interaction, and the signed
Sparkle update are environment-bound checks. They are tracked in the permanent
[ManualSmokeTestPlan.md](../../TrailMateTests/ManualSmokeTestPlan.md), with an owner, expected
result, status, and evidence field for each row. A debug app with ad-hoc signing is not the release
artifact and cannot pass the signing or production-update rows.

## Later integration candidates

- A daemon round-trip against a controlled pymobiledevice3 mock without a device.
- An XPC handshake for a privileged SMAppService helper if that separate deferred feature ships.
