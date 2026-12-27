---
type: epic
id: 037
title: Map-surface re-architecture — MKMapView + frequency-partitioned data flow (idle CPU)
status: done
milestone: v2.4.0
issue: 87
opened: 2026-06-24
shipped: 2026-12-24
tags: [performance, ui, map, architecture]
---

# Epic 037: Map-surface re-architecture — MKMapView + frequency-partitioned data flow (idle CPU)

> The real fix for the map idle-CPU problem found during the 2026-06-23/24 profiling session.
> Supersedes the map-rendering concern that [[036-reduce-swiftui-invalidation]] was gated on
> (036 is dropped — see its note). Independent of the simulation-loop wins in
> [[034-cpu-idle-playback-spikes]] / [[035-throttle-simulation-loop]], which are shipped.
>
> **Scope refreshed 2026-07-10** after a follow-up investigation of the 15–30% playback CPU:
> widened from a like-for-like `MKMapView` re-host to the full map *data-flow* re-architecture
> (telemetry plane + imperative map surface), because the re-host alone would leave the 2 Hz
> whole-map-content rebuild and the follow-mode animation churn in place. The telemetry-plane
> substrate is filed separately as [[041-telemetry-plane]] so both can be built in parallel;
> this epic consumes it. The broader presentation rework (view decomposition, SPM packages,
> simulation-kernel extraction) is **not** in this epic — it is planned separately for v2.3.0.
> Build plan + agent work packages: [[../v2.4.0-design|v2.4.0-design]].

## Why

> **Read with care.** This section and *Design* were written in June and July 2026. Cause 1 below
> blames the camera binding, and that was wrong: a SwiftUI `Map` idles at 9% with or without it, as
> soon as it holds one annotation. The design that was built is in
> [[../v2.4.0-design|v2.4.0-design]], with all four corrections.

With the app idle and visible (disconnected, no playback, untouched), TrailMate burns ~12% CPU;
during route playback Activity Monitor reads **15–30%**. Three causes, one root:

1. **The ~12% floor: SwiftUI `Map` never sleeps.** Profiling traced idle burn to MapKit's
   renderer (`VectorKit` — `md::MapEngine::render`, `ggl::MetalRenderItem`) repainting the map
   continuously while its window is visible. Our features (follow, recenter, focus-on-saved-route)
   need *programmatic* camera control, which in SwiftUI `Map` requires the two-way `position:`
   binding — and that binding is the render driver. The owner's control test is decisive:
   closing the window drops CPU to near-zero, and Apple's own Maps.app (raw AppKit `MKMapView`,
   imperative `setRegion`/`setCamera`) idles at ~0% on the same machine with the same VectorKit
   underneath. Matches Apple DTS forum thread 705203. Framework-level; not tunable from app code
   (elevation, camera-frequency, and AttributeGraph-cycle experiments each moved it only
   marginally).
2. **Playback adds a 2 Hz whole-map-content rebuild.** `MapArea`'s `Map` content builder reads
   `session.simState.simulatedCoordinate`, so every snapshot push re-evaluates the entire
   builder — re-declaring every session's `MapPolyline` (routes can be thousands of vertices)
   and every marker, and re-syncing the overlay set into VectorKit. The 2 Hz playback snapshot
   throttle in `SimulationActor` exists *only* to bound this; it is a workaround, not a fix — in
   SwiftUI `Map` there is no way to move the dot without re-declaring the polylines.
3. **Follow mode keeps the camera permanently animating (the ~30% end).** With Follow on,
   `.onChange(of: simulatedCoordinate)` runs `withAnimation { cameraPosition = .region(…) }`
   every 500 ms — a camera animation is always in flight, forcing sustained rendering plus
   continuous `.onMapCameraChange(frequency: .continuous)` callbacks.

A secondary, real-but-minor finding: an **AttributeGraph dependency cycle** in `MapArea` (the
`.onMapCameraChange` handlers reading/writing camera state synchronously, entangled with the
`position: $cameraPosition` binding) produced continuous `AttributeGraph: cycle detected` spam.
Deferring those side effects shaved only ~5%, so that experiment was reverted in favour of the
migration here, which deletes the code outright.

## Goal

Idle, visible TrailMate sits at ~1% CPU (Apple-Maps-like), route displayed or not; route
playback stays in the low single digits, with Follow no longer a separate cost tier — and the
dot gets *smoother* (10 Hz instead of 2 Hz). No loss of current map features.

The load-bearing architectural property: **a coordinate-only tick never re-evaluates map
content** — no `MapSurface` update pass, no overlay reconciliation; the dot moves by in-place
annotation mutation fed directly from the telemetry stream. Small, explicitly isolated SwiftUI
readouts (playback progress, recording count) keep updating at a throttled, equality-guarded
rate — "zero SwiftUI updates during playback" would be both unnecessary and false.

## Design (July 2026, not built this way)

Two planes replace today's single `@Observable` snapshot channel:

- **Telemetry plane (2–10 Hz):** `SimulationActor` yields `TelemetryFrame` (coordinate,
  progress, elapsed distance, deviation) into a per-session `AsyncStream`
  (`bufferingNewest(1)`, latest-wins). Consumed by non-SwiftUI code — primarily the map
  surface controller.
- **Structural plane (rare, edge-triggered):** `StateChange` (playback state, joystick /
  recording flags, controller name, completed loops) continues through the `@Observable`
  bridge for SwiftUI. Split from today's `SimSnapshot`; same-value re-writes guarded so
  Observation fan-out only fires on real changes.

The map itself becomes `MapSurface` (an `NSViewRepresentable` creating one `MKMapView`) whose
coordinator `MapSurfaceController` (MainActor) owns:

- **OverlayStore** — `MKPolyline` per session keyed by `(sessionID, routeVersion)`; a new
  `routeVersion: Int` on `DeviceSession` bumps wherever `routeCoordinates` is set, so
  `updateNSView` diffs an `Int`, never coordinate arrays. Includes the hand-drawn stroke
  polyline and start/stop/end/destination markers.
- **AnnotationStore** — one stable dot annotation per session (color-coded, selected emphasis),
  moved by mutating `coordinate` in place from the telemetry stream; annotation objects are
  never rebuilt as an array.
- **CameraDirector** — imperative `setRegion`/`setCamera`/`setCenter(_:animated:)`: persisted
  region (`MapCameraPersistence`), follow mode + follow-span, follow-disengage on user gesture
  (gesture recognizers / `regionWillChange` — there is no `positionedByUser` equivalent in
  AppKit MapKit), and focus-on-saved-item (`mapFocus`).
- **GestureBridge** — right-click / long-press context menu and the freehand draw-route
  gesture (zoom-only while drawing). Per the gesture spike: all points are **captured in
  AppKit recognizers** (`location(in:)` — no coordinate-space flip needed), never in SwiftUI
  gestures. (This text used to say that `MKMapView` has a bottom-left origin. It is flipped, so
  its origin is top-left like SwiftUI's.) Stroke
  *rendering* may stay an overlay. The hover tracker is dropped — it existed only because
  SwiftUI `.contextMenu` hides the click point; `NSClickGestureRecognizer` hands it over
  directly.

## Out of scope

- The simulation-loop costs — already handled by [[034-cpu-idle-playback-spikes]] /
  [[035-throttle-simulation-loop]].
- The multi-device recording-isolation defect found in the same investigation (shared
  `RecorderService` injected into every session's actor) — a correctness bug, its own epic.
- The broader presentation/architecture program: ContentView decomposition into feature
  folders, SPM package extraction, `SimulationKernel` extraction, `LocationSink` narrowing,
  ControllerHub. Planned as separate v2.3.0 epics.
- Any new map features. Feature set is a like-for-like re-host of current `MapArea` behavior.

## Stories

- [x] **Depends on [[041-telemetry-plane]]:** the map's own position feed and `routeVersion`.
- [x] **Gesture spike.** Findings in
      [037-gesture-spike-findings](../spikes/037-gesture-spike-findings.md).
- [x] Wrap `MKMapView` in `MapSurface`, with `MapCoordinator`, `MapCamera` and
      `MapContentRenderer`. No SwiftUI camera binding.
- [x] Draw the content: one dot per session, moved in place; routes compared by `routeVersion`;
      stroke; start, stop, end and destination markers.
- [x] Camera: saved region, Follow with drift and glide, focus on a saved item.
- [x] Interactions: draw, right-click and Control-click menu, long-press.
- [x] Swap `MapArea`'s `Map` for `MapSurface`. The camera binding, both camera-change handlers,
      `followSpan` and the hover tracker are gone.
- [x] Remove the dead strip beside the joystick
      ([#87](https://github.com/silashsieh/TrailMate/issues/87)).
- [x] Choose the dot's rate by measurement: 5 Hz (see Decisions).
- [x] Measure CPU in the real app with the window visible, against v2.3.1:
      [[../v2.4.0-baseline|v2.4.0-baseline]].
- [ ] Owner's hand checks: rows M01 to M10 of the
      [manual smoke plan](../../../TrailMateTests/ManualSmokeTestPlan.md). All automated input was
      synthetic.
- [x] Run the UI suite. All 18 active tests passed in CI on the release code, including real mouse
      drags on the joystick and on the map beside it.

## Open questions

- ~~Playback misses its limit by 0.7 points and Follow by 0.1. Ship v2.4.0 as it is, or first reduce
  the sidebar's share (see Bugs / follow-ups)?~~ **Resolved: shipped as it is.** The owner counts
  playback CPU as resolved in v2.4.0 (2026-12-28).
- Is 12% drift right for Follow? To be judged by eye (row M02).
- Only macOS 27.3 was tested. The app supports 26.4 and later.
- VoiceOver on the markers and the context menu is untested.

## Decisions made along the way

- **Rebuilt instead of merging PR #69 (December 2026).**
  [#69](https://github.com/silashsieh/TrailMate/pull/69) is closed and stays closed. To end Follow
  it counted its own camera moves and watched for user input, which took five fixes and still
  failed: resizing the window, a click with a little jitter, or fingers resting on the trackpad
  ended Follow. It relied on private MapKit class names, sent a stream of which the map used one
  field in five, and wrote the saved region to the real preferences even in tests. The parts that
  held up were reused. Design and full list: [[../v2.4.0-design|v2.4.0-design]].
- **Follow drifts and glides (owner decision, 2026-12-22).** The dot moves up to 12% of the smaller
  visible side away from the centre, then the map glides back. It is not pinned to the centre.
  Recentring on every update is what made Follow cost 25% in v2.3.1.
- **Follow is on exactly as long as the camera is still where Follow put it.** Nothing asks which
  gesture moved the map, so a new way of moving it needs no new code.
- **#87 ships fixed in v2.4.0 (owner decision, 2026-12-22)**, not in a separate 2.3.2.
- **The dot runs at 5 Hz during playback (2026-12-23).** 10 Hz cost 2.0 points more in the
  release gate, and the rule was to ship it at 1 point or less. The joystick runs at 10 Hz.
- **A floating control never shrinks the map.** It reserves safe area with
  `additionalSafeAreaInsets`. The joystick's inset had left a strip 168 pt high that took no input
  (#87).
- *Superseded by the entries above; kept as history from here on.*
- **Re-scheduled to v2.4.0 (2026-08-18, owner's call).** Planned as v2.2.0 and fully built +
  validated on `feat/037-integration` in July 2026, but PR
  [#69](https://github.com/silashsieh/TrailMate/pull/69) closed unmerged (branch deleted;
  commits recoverable via `git fetch origin pull/69/head`, tip `9835159`). v2.2.0 is now
  "Area serpentine and auto-update" ([[030-area-coverage-routing]] + [[038-in-app-auto-update]]);
  this epic and [[041-telemetry-plane]] move together to v2.4.0 so the substrate still lands
  first. Nothing about the design changed — only when it ships.
- **Playback map telemetry is capped at 5 Hz, not 10 Hz (2026-07-13 A/B result).** The 10 Hz
  dot's per-move MapKit render passes *regressed* playback CPU; variant C at 5 Hz took
  scenario 3 from 21% → 15% and scenario 4 from 22% → 14%.
  `SimulationTiming.mapTelemetryInterval` = 200 ms for playback only; joystick stays at the
  10 Hz active cadence. `.realistic` elevation was exonerated in the same A/B and stays.
  The "10 Hz dot" wording in Goal/Stories/Acceptance below predates this and is superseded.
- **MKMapView over SwiftUI `Map`.** Apple Maps proves a VectorKit map idles at ~0% when driven
  imperatively via AppKit; SwiftUI `Map`'s visible-window render is framework-level and not
  tunable from app code (confirmed by elevation, camera-frequency, and AttributeGraph-cycle
  experiments that each moved the needle only marginally).
- **Measure with the window visible.** `top`/sampling a background-launched instance reads ~0%
  because the occluded window pauses MapKit; trust on-screen Instruments runs only.
- **Widened to the data-flow re-architecture (2026-07-10).** A pure re-host would still
  re-declare overlays from SwiftUI state at snapshot rate; the telemetry plane is the substrate
  that makes the re-host actually event-driven, and is what allows raising the dot to 10 Hz.
- **Frequency partition over full-state stream.** A full-state latest-wins stream applied to
  the `@Observable` bridge at 10 Hz would re-invalidate observing views at 10 Hz (Observation
  does not dedupe same-value writes); hence the `TelemetryFrame` / `StateChange` split with
  change-guarded bridge writes.
- **Steady follow is unanimated and coalesced (2026-07-10 review correction).** Driving an
  animated `setCenter` on every 100 ms frame would recreate the permanently-in-flight camera
  animation this epic removes. Camera commands get their own cadence, decoupled from the dot;
  animation only on discrete engage/focus; disengage detection uses an origin token/counter
  (not a boolean) so animated programmatic changes spanning multiple will/did callbacks never
  read as user gestures.
- **Gesture arbitration settled by the spike (2026-07-10, verdict green).** Draw:
  `NSPanGestureRecognizer` (buttonMask 0x1) enabled only in draw mode, with
  `mapView.isScrollEnabled = false` while drawing (one documented line — cleaner than
  force-failing MKMapView's unlabelled internal pan recognizer); `isZoomEnabled` stays true so
  pinch/controls zoom stay live. Long-press: `NSPressGestureRecognizer` (0.5 s) → coordinate
  on `.ended`; `allowableMovement` auto-fails it into pan. Right-click:
  `NSClickGestureRecognizer` (buttonMask 0x2) → `NSMenu.popUp(at:in:)`, coordinate converted
  at menu time. Delegate: only `shouldRecognizeSimultaneouslyWith → true`; no
  `require(toFail:)` chains. Points are captured in AppKit recognizers to avoid the
  SwiftUI↔AppKit y-flip trap. Confidence: long-press/right-click high; draw+zoom and numeric
  conversion medium-high — five interactive checks remain for the owner (conversion
  correctness, scroll-wheel zoom under `isScrollEnabled = false`, map stillness under a
  stroke, click/pan latency, menu placement) — hand-test script in the spike findings doc.
- **Closed as done by the owner (2026-12-25).** After updating to v2.4.1 the owner reported that all
  functions work, and accepted the epic on that basis. Rows M01 to M10 were not run one by one, and
  playback stays at 5.7% CPU against the limit of 5%.
- **Playback CPU closed as resolved by the owner (2026-12-28).** v2.4.0 brought it from 14.5% to 5.7%,
  and the owner accepts that result. No further epic is planned for the remaining 0.7 points.

## Bugs / follow-ups found while building

- **The rest of playback's cost is in the sidebar and the other SwiftUI readouts, not the map.**
  About 4.4 of 5.9 points fall into the bursts that show a new position and progress, against 0.4
  for the map. The sidebar `List` walks its rows whenever the progress changes. v2.3.1 has the same
  code. Closed: the owner accepts playback CPU as resolved in v2.4.0 (2026-12-28).
- Fixed on the way, live in v2.3.1: a route that ended within its first tick left the controls on
  "playing".
- Fixed on the way: a steering key released during a long-press left the dot walking, and Esc
  during a stroke did nothing. AppKit's recognizers held the keys back.
- Fixed on the way: the right-click menu was in English whatever the app's language. A hosting menu
  starts with an empty locale and has to be given one.
- Repeated test runs exhausted the Mac's preferences daemon. Fixed; see [[../testing|testing]].

## Acceptance criteria

- [x] Idle + visible + route loaded: ~1% CPU. *0.4%, against 9.1% in v2.3.1.*
- [x] Route playback + visible: low single digits, and Follow no longer a distinct cost tier. *5.7%
      against a limit of 5%, and 2.1 points for Follow against a limit of 2. In v2.3.1: 14.5% and
      25.0%. Slightly over the limits set for the gate; accepted by the owner as resolved
      (2026-12-28).*
- [x] The dot moves faster than v2.3.1's 2 Hz during playback. *5.0 moves a second. The original
      target of 10 Hz was measured and not shipped.*
- [x] A position tick re-evaluates no map content. *No `scene-apply` signpost during playback,
      joystick or Follow in the real app, and a test on the real `MapArea`.*
- [ ] All map features behave as before, except Follow, which changed on purpose. *Tested with
      synthetic input. Waits for the hand checks.*
- [x] No `AttributeGraph: cycle detected`. *None in the system log at idle, in playback, with
      Follow or with the joystick.*
- [x] The map takes input everywhere except on the joystick circle (#87). *`MapAreaLayoutTests` on
      the real `MapArea`, at two window heights.*
