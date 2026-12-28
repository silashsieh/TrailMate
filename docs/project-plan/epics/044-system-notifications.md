---
type: epic
id: 044
title: macOS system notifications for background-relevant events
status: done
milestone: v2.5.0
issue: 71
opened: 2026-08-18
shipped: 2026-12-29
tags: [ux, notifications, lifecycle]
---

# Epic 044: macOS system notifications for background-relevant events

> Scheduled for v2.5.0 on 2026-12-28; build plan: [[v2.5.0-design]]. Pairs with [[021-menu-bar-background]] — the value
> exists precisely because TrailMate now keeps running with its window closed. Also the delivery
> channel [[043-auto-reconnect]] needs when it gives up, and it only works if the process
> survives the event at all ([[042-survive-closed-daemon-pipe]]).

## Why

The app uses no notification framework today — `UserNotifications` has zero hits in the repo.
Events like a device dropping off show up only in the sidebar status, the menu-bar summary, and
the log, so in menu-bar/background mode (or when the user has walked away) a drop goes unnoticed
until they come back to the app. The simulation is silently dead in the meantime.

## Goal

Important events reach the user through a macOS notification even when the main window is
closed and TrailMate is in the background, with abnormal disconnect as the driving case — and
without becoming noisy when the app is right there in front of them.

## Out of scope

- In-app presentation of the same events (sidebar, menu-bar summary, log) — already shipped.
- Recovering from the events being reported — [[043-auto-reconnect]].
- Any remote/push delivery; local notifications only (no cloud — [[scope]]).

## Stories

- [x] Notification plumbing: authorization request, graceful handling of a denied/undetermined
      state (fall back to today's in-app surfaces, never nag).
- [x] ⭐ Abnormal disconnect (`TUNNEL_DOWN` / daemon failure) — the primary case; names the
      device when more than one session exists.
- [x] Connect failure after retries.
- [x] Route playback finished (only when loop is off).
- [x] Route-deviation auto-stop (>200 m for over 10 s).
- [x] Auto-reconnect outcome — success / gave up ([[043-auto-reconnect]] shipped in v2.3.0).
- [x] Suppress sleep-caused disconnects: frequent, expected, and pure noise.
- [x] Suppress (or route to an in-app presentation) while the app is frontmost.
- [x] Per-category toggles in Settings.

## Open questions

- ~~Where do the toggles live in the existing Settings window ([[017-settings-window]])?~~
  **Resolved:** their own section. The window is a single form without panes.
- ~~Does a notification carry actions?~~ **Resolved: no.** Clicking it opens the window and selects
  the device.
- ~~Which categories default to on?~~ **Resolved:** "Connection lost" on, the rest off.

## Decisions made along the way

- **Shipped in v2.5.0 and accepted by the owner (2026-12-29).** On 2026-12-28 the owner tested a build,
  reported that all feature tests pass, and approved the release.
- A click follows the phone if it has moved to another slot. Offline routes use the session ID. When the target is gone, reopen the window and preserve the current selection.
- Use a stable connection identifier per phone and serialize delivery. Route events remain separate. A finite repeat finishes once on the final leg, as specified in [[v2.5.0-design]].

- **Giving up counts as "Connection lost", not as a separate reconnect result** (2026-12-28). It means
  the device is no longer simulated, so it belongs to the category that is on by default.
- **Recovery after sleep stays silent to the end** (2026-12-28), including when it gives up.
- **Permission is asked for in context** (2026-12-28). A successful Connect can prompt only
  with at least one category enabled. Turning a category on later can still trigger the first prompt.

- With the main window closed, a mock tunnel loss reached macOS Notification Center. Clicking the
  notification reopened the window and switched from the second slot to the affected phone.
  A disconnect with a real iPhone remains a manual check.

## Bugs / follow-ups found while building

## Acceptance criteria

- [x] With the main window closed, an abnormal disconnect produces a system notification naming
      the affected device.
- [x] Nothing is delivered twice: frontmost-app events do not fire both a notification and the
      in-app surface.
- [x] Sleep-induced disconnects produce no notification.
- [x] Denying notification permission degrades to today's behavior with no repeated prompts.
- [x] Every category can be turned off in Settings and stays off across launches.
