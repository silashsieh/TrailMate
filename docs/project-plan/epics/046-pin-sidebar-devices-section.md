---
type: epic
id: 046
title: Pin the sidebar Devices section to the top while scrolling
status: done
milestone: v2.5.0
issue: 70
opened: 2026-08-18
shipped: 2026-12-29
tags: [ui, sidebar, connection]
---

# Epic 046: Pin the sidebar Devices section to the top while scrolling

> Scheduled for v2.5.0 on 2026-12-28; build plan: [[v2.5.0-design]].
> Small sidebar ergonomics fix (#70). Related surfaces already exist —
> [[026-device-name-status-bar]] and [[021-menu-bar-background]]'s menu-bar summary — but
> neither helps while the user is scrolling inside the sidebar with the window open.

## Why

The sidebar is one `List` (`ContentView.swift:44`): `Section("Devices")` at the top — the
device switcher plus connection status (`:45`) — followed by Go to Location, Route, Joystick,
Saved Locations, Saved Routes, and Recordings (`:72`–`:89`). Because the Devices section shares
the scroll container with everything under it, scrolling down to pick a saved location or route
carries the device switcher and its connection status out of view. The user loses sight of which
device they are driving, and whether it is still connected, exactly while they are acting on it.

## Goal

The Devices section stays frozen at the top of the sidebar while the sections below it scroll,
so which device is selected and how its connection is doing is always visible.

## Out of scope

- Redesigning the device switcher rows themselves.
- Any change to the other sidebar sections' contents or order.
- The floating-panel / full-bleed sidebar experiment rejected during epic 037 — the sidebar
  stays a `NavigationSplitView` sidebar.

## Stories

- [x] Lift the Devices section out of the scrolling `List` into a pinned header above it (or an
      equivalent pinned-header construct), keeping its current rows and behavior.
- [x] Preserve today's interactions: row selection binds the control surface, context menus,
      Add Device, and the collapsed-log default ([[025-collapse-log-default]]).
- [x] Keep it sane at small window heights — the pinned header must not crowd out the scrollable
      area.

## Open questions

- ~~Pinned `Section` header inside the `List`, or a separate view above it?~~ **Resolved:** a separate
  area above the `List`. How it gets the native sidebar look is up to the implementation.
- ~~Should the pinned area collapse to one compact row with several devices?~~ **Resolved: no.** Its
  height is limited and it scrolls by itself.

## Decisions made along the way

- **Shipped in v2.5.0 and accepted by the owner (2026-12-29).** On 2026-12-28 the owner tested a build,
  reported that all feature tests pass, and approved the release.
- Use two native sidebar lists with a divider. Measure the upper list without counting the toolbar twice, and limit it to 46% of available height. At the observed 272-point window minimum, eight slots and the lower controls both scroll independently.
- The UI fixture restores ordinary test launches to 700 points because AppKit saves window geometry outside the injected defaults suite.

## Bugs / follow-ups found while building

- The native list kept the previous height when Connect removed the picker. Measure the last control, excluding the toolbar inset, so the pane can shrink again after connection, recovery or removal.

## Acceptance criteria

- [x] Scrolling the sidebar to the bottom keeps the Devices section and connection status
      visible.
- [x] Selecting a device, Add Device, and the per-row context menus behave as before.
- [x] The pinned area does not overlap or clip the sections below at the minimum window height.
- [x] Existing sidebar UI tests still pass (log collapsed by default, saved-item selection).
