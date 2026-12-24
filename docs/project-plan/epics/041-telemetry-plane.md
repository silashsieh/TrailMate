---
type: epic
id: 041
title: Telemetry plane — frequency-partitioned simulation state
status: done
milestone: v2.4.0
issue:
opened: 2026-07-10
shipped: 2026-12-24
tags: [performance, architecture, simulation]
---

# Epic 041: Telemetry plane — frequency-partitioned simulation state

> The data-flow substrate for [[037-mkmapview-idle-cpu]], split out as its own epic so the
> simulation-side work and the map-surface work can proceed in parallel (different agents,
> different files). Purely additive: the existing snapshot path keeps working until 037 swaps
> the map onto the new plane. From the 2026-07-10 idle-CPU investigation.

## Why

Today one channel carries everything: `SimulationActor` pushes a full `SimSnapshot` to the
`@Observable` `SimulationStateBridge`, mixing 10 Hz-class telemetry (coordinate, progress,
deviation, recording counter) with rare structural state (playback state, joystick/recording
flags). Two consequences:

- The 2 Hz playback throttle (`SimulationActor.swift`, `pushSnapshotThrottled`) exists only to
  keep SwiftUI from rebuilding map content per tick — a workaround that also caps dot
  smoothness at 2 Hz.
- Observation does not dedupe same-value writes, so every push re-invalidates every observing
  view even when nothing it reads has changed.

[[037-mkmapview-idle-cpu]]'s map surface needs a way to consume position updates **without
evaluating any SwiftUI body**. That path is this epic.

## Goal

> Built differently in December 2026: see Decisions. The July goal follows for the record.

`SimulationActor` publishes two planes: a latest-wins `AsyncStream<TelemetryFrame>` for
high-frequency values (consumed by non-SwiftUI code), and change-guarded, edge-triggered writes
to the existing bridge for structural state (consumed by SwiftUI). `DeviceSession` exposes a
`routeVersion` counter so consumers can diff route identity in O(1). User-visible behavior is
unchanged; the old snapshot path continues to feed the current SwiftUI `Map` until 037 lands.

## Out of scope

- Any UI change — the map swap and the 10 Hz cadence raise belong to [[037-mkmapview-idle-cpu]]
  (the cadence raise only makes sense once nothing rebuilds SwiftUI content per frame).
- The events plane (route-abort, tunnel-down) — already a separate lossless stream; unchanged.
- Backend/`LocationSink` narrowing and `SimulationKernel` extraction — v2.3.0 architecture work.

## Stories

- [x] `SimulationStateBridge.mapCoordinate`: a position for the map only. The actor moves it on
      every joystick tick and on every second playback tick.
- [x] Skip equal coordinate writes on the bridge.
- [x] Add `routeVersion` to `DeviceSession`, raised by `routeCoordinates`' `didSet`.
- [x] Publish a playback state that changed inside a tick, and the last position when motion stops.
- [x] Refuse to play a route with nothing to traverse.
- [x] Unit tests on a manual clock, and the concurrency part of [[architecture]].

Dropped with the July design: `TelemetryFrame`, the `AsyncStream` per session, and the split write
path with a guard for every field.

## Decisions made along the way

- **One observed property instead of a stream (December 2026).** The map needs one value, the
  position. An `@Observable` property that no view reads gives it that, always with the latest
  value, and survives closing and reopening the window. A stream needed renewing, seeding and a rule
  that it has one consumer.
- **The dot is paced by counting ticks.** A 200 ms threshold against a 100 ms loop drifts between
  every second and every third tick.
- **Only coordinates are guarded by hand.** The `@Observable` macro already skips equal writes to
  the other fields. `CLLocationCoordinate2D` is not `Equatable`, so it needs a helper, `isSame`.
- **5 Hz stays (2026-12-23).** Measured in [[../v2.4.0-baseline|v2.4.0-baseline]].
- *Superseded by the entries above; kept as history from here on.*
- **Re-scheduled to v2.4.0 (2026-08-18, owner's call).** Moved out of v2.2.0 together with
  [[037-mkmapview-idle-cpu]], its only consumer, after PR #69 closed unmerged; v2.2.0 is now
  "Area serpentine and auto-update". This epic still lands first within v2.4.0 — it is the
  substrate.
- **Frequency partition over a full-state stream.** A full-state latest-wins stream applied to
  the `@Observable` bridge at 10 Hz would re-invalidate observing views at 10 Hz (Observation
  does not dedupe same-value writes); hence the telemetry/structural split with change-guarded
  bridge writes. (Decision shared with [[037-mkmapview-idle-cpu]].)
- **Additive, dual-publish migration.** The old snapshot path stays until 037 consumes the new
  plane — this epic must be mergeable with zero visible change, so the two epics can be built
  by independent agents and integrated last.
- **Renewable subscription, not a stored stream (2026-07-10 branch-review correction).** A
  single stored `AsyncStream` dies permanently when its consumer task is cancelled — and
  sessions outlive the window (menu-bar background mode), so telemetry would freeze after the
  first window reopen. The actor exposes a factory (`telemetryStream()`) that finishes any
  prior subscription, returns a fresh stream, and seeds it with the latest frame. Also from
  the same review: playback telemetry must be yielded from the aggregator tick path, not
  inside the 5 Hz-guarded deviation check, or 10 Hz is unreachable regardless of throttle
  constants.
- **Single consumer per stream; fan-out lives at integration (2026-07-10 review correction).**
  `AsyncStream` is a queue, not a broadcast bus — multiple iterators *divide* frames between
  them. Each per-session telemetry stream therefore has exactly one documented consumer (the
  037 integration layer), which fans out internally to the dot and the camera. If a second
  independent subscriber ever appears, give each subscriber its own `bufferingNewest(1)`
  channel; never attach two iterators to one stream. Consumer tasks are stored and cancelled
  by session ID and map-surface lifetime.
- **Closed as done by the owner (2026-12-25),** together with [[037-mkmapview-idle-cpu]]. The CPU of
  this epic alone was never measured, and no longer can be told apart from the map's.

## Bugs / follow-ups found while building

## Acceptance criteria

- [ ] App behavior and CPU profile are unchanged with this epic alone. *The existing tests passed.
      CPU was measured only together with [[037-mkmapview-idle-cpu]].*
- [x] The map can follow the position without a SwiftUI view being evaluated. *Replaces "an
      `AsyncStream<TelemetryFrame>` is available". `SimulationStateBridgeTests` and, in the real app,
      the signposts in [[../v2.4.0-baseline|v2.4.0-baseline]].*
- [x] Applying the same snapshot twice notifies nobody. *`SimulationStateBridgeTests`.*
- [x] `routeVersion` rises on every route change and at no other time. *`DeviceSessionRouteTests`.
      Every route source writes `routeCoordinates`.*
