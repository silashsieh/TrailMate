---
type: epic
id: 045
title: Show a "keeping Mac awake" indicator while connected
status: done
milestone: v2.5.0
issue: 73
opened: 2026-08-18
shipped: 2026-12-29
tags: [ui, power, connection]
---

# Epic 045: Show a "keeping Mac awake" indicator while connected

> Pure visibility work. The *coverage* of the wake assertion (offline simulation) and the opt-out
> switch are [[048-wake-assertion-coverage]] (#74), built first. Scheduled for v2.5.0 on 2026-12-28;
> build plan: [[v2.5.0-design]].

## Why

TrailMate already keeps the Mac awake while a device is connected: `SimulationActor.attach()`
takes `beginActivity(.userInitiated)` with `idleSystemSleepDisabled`
and `detach()` releases it. It is observable from
outside — with a device connected, `pmset -g assertions` lists
`pid …(TrailMate): PreventUserIdleSystemSleep named: "TrailMate simulation loop"`.

But nothing in the UI says so, so a user who doesn't know runs `caffeinate` by hand as
insurance — redundant for idle sleep for the whole time they are connected.

## Goal

Whenever TrailMate is holding off idle sleep, the UI visibly states it —
one app-wide indicator, not one per device — so the user can
stop running `caffeinate` themselves.

## Out of scope

- Extending the assertion to offline simulation (playback / joystick / recording with no device)
  or adding a switch to disable it — [[048-wake-assertion-coverage]].
- Anything about *why* a device dropped; recovery is [[043-auto-reconnect]]'s territory.
- Clamshell close and manually chosen Sleep: `.userInitiated` blocks **idle system sleep** only;
  those paths are stopped by neither a power assertion nor `caffeinate`, so they are outside what
  the app can claim.

## Stories

- [x] One app-wide indicator, driven by the state [[048-wake-assertion-coverage]] publishes: a line in
      the pinned Devices area ([[046-pin-sidebar-devices-section]]) with a tooltip.
- [x] The same words in the menu bar menu, for when the window is closed.
- [x] Copy that states the boundary honestly: idle sleep is held off; lid-close and manual sleep
      are not.
- [x] Localize it (en + zh-Hant, per [[015-localization]]).

## Open questions

- ~~Status bar, sidebar or both?~~ **Resolved:** the pinned Devices area of the sidebar.
- ~~Does it belong in the menu bar too?~~ **Resolved: yes**, as a disabled line in the menu.

## Decisions made along the way

- **Shipped in v2.5.0 and accepted by the owner (2026-12-29).** On 2026-12-28 the owner tested a build,
  reported that all feature tests pass, and approved the release. The box still
  open below was not checked against `pmset` with a real device.
- The footer stays outside the device list and within its height limit, so it remains visible while either pane scrolls. The contents of the device rows reserve the same nine-point disclosure gutter as the lower list. The selection background still spans the row.
- Mock attachments and offline simulation matched PID-filtered assertions. With the main window closed, the menu showed the disabled line in English and Traditional Chinese. Open TrailMate brought the window back in both languages. A real phone and VoiceOver remain manual checks.

- One indicator for the app, not per device: the assertion's effect is global, so a per-session
  badge would imply a distinction that doesn't exist (from #73).

## Bugs / follow-ups found while building

## Acceptance criteria

- [ ] With a device connected, the indicator is visible and its state matches
      `pmset -g assertions`.
- [x] It disappears when nothing holds the assertion any more, and while the toggle from 048 is off.
- [x] Multi-device: one indicator, not one per session.
- [x] Localized in en + zh-Hant; wording does not over-claim (no "prevents sleep" absolutes).
