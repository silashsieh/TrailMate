---
type: epic
id: 048
title: Keep the Mac awake during offline simulation, with an off switch
status: done
milestone: v2.5.0
issue: 74
opened: 2026-12-28
shipped: 2026-12-29
tags: [power, simulation, settings]
---

# Epic 048: Keep the Mac awake during offline simulation, with an off switch

> Changes *when* TrailMate holds off idle sleep. Showing it is [[045-keep-awake-indicator]], which
> reads the state this epic publishes. Build plan: [[v2.5.0-design]].

## Why

The wake assertion is tied to a connected device: `SimulationActor.attach()` takes it and
`detach()` releases it. Two gaps follow (#74):

- **Offline simulation is not covered.** Since [[028-map-while-disconnected]], playback, joystick
  and recording work with no device, but nothing holds the assertion then. Idle sleep can cut a
  long offline playback or recording short.
- **There is no choice.** While a device is connected the Mac never idle-sleeps, and a user who
  prefers that it does has no setting for it.

## Goal

The Mac stays awake for as long as TrailMate has work running, with or without a device, and goes
back to its normal sleep behavior when the work stops. One Settings toggle, on by default, turns
this off.

## Out of scope

- The visible indicator — [[045-keep-awake-indicator]].
- Display sleep. It does not affect the connection.
- Lid close and Sleep chosen by hand. No power assertion stops them.
- Recovery after sleep — [[043-auto-reconnect]].

## Stories

- [x] Hold the assertion while any of these is true for a session: a device is attached, a route is
      playing, the joystick is moving the dot, or a recording is running.
- [x] Release it when none is true: paused, finished or stopped route, stick at rest, recording
      stopped, session removed, app quitting.
- [x] Settings toggle "Keep Mac awake while simulating", on by default, persisted, effective at once
      on every session.
- [x] Publish whether the app is holding off idle sleep, for the indicator in 045.
- [x] Unit tests through an injected assertion provider; no test takes a real one.

## Open questions

## Decisions made along the way

- **Shipped in v2.5.0 and accepted by the owner (2026-12-29).** On 2026-12-28 the owner tested a build,
  reported that all feature tests pass, and approved the release. The boxes still
  open below were not checked against `pmset` with a real device.
- The existing aggregator checks the five-second deadline only after movement. The bridge receives a separate idle sleep flag on changes, independent of throttled position snapshots.
- Automated hosts substitute an inert provider. A separate manual mock launch exercises the system assertion without a physical connection.

- **An armed joystick does not count, a moving one does.** The selected session's joystick is armed
  all the time, so "armed" would keep the Mac awake forever.
- **Off allows idle sleep but still prevents App Nap.** With the toggle off, running work switches to
  `.userInitiatedAllowingIdleSystemSleep`. Dropping the activity altogether would let App Nap slow
  the 10 Hz loop while the window is hidden.
- **Each session keeps its own token** (from #74). They are independent, so one session stopping
  cannot release another's.
- **A short grace after the last offline movement.** Steering in taps would otherwise take and
  release the assertion, and flicker the indicator, several times a second.

## Bugs / follow-ups found while building

## Acceptance criteria

- [x] With no device, `pmset -g assertions` lists TrailMate's `PreventUserIdleSystemSleep` during
      route playback, joystick movement and recording, and no longer lists it once each has stopped.
- [x] With no device and nothing running, it is absent although the joystick is armed.
- [ ] With a device connected it is present, as before.
- [ ] Turning the toggle off removes it at once in every case above, and simulation continues at its
      normal pace with the window hidden. The choice survives a relaunch.
- [x] Two sessions: stopping one does not release the other's.
