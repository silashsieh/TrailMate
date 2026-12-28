---
type: view
---
# Roadmap

> **This page is generated.** The source of truth is the `epics/` folder — edit epic files,
> not this page. Open in Obsidian with the **Dataview** plugin to see live tables; on GitHub
> the blocks below render as code (that's expected — see
> [process.md § Obsidian usage](process.md#obsidian-usage)).
>
> Long-term direction and boundaries live in [scope.md](scope.md) (Vision + Goals / Non-Goals).
> Unscheduled ideas live in [backlog.md](backlog.md). How work flows: [process.md](process.md).

## In progress & scheduled

Epics with a milestone, grouped by the release they're targeting.

```dataview
TABLE rows.file.link AS Epic, rows.status AS Status, rows.issue AS Issue
FROM "project-plan/epics"
WHERE type = "epic" AND file.name != "_template" AND status != "done" AND status != "idea" AND milestone
SORT milestone ASC, id ASC
GROUP BY milestone AS Milestone
```

## Recently shipped

```dataview
TABLE WITHOUT ID file.link AS Epic, milestone AS Release, shipped AS Shipped, issue AS Issue
FROM "project-plan/epics"
WHERE type = "epic" AND file.name != "_template" AND status = "done"
SORT shipped DESC
LIMIT 10
```

## Static snapshot (for the GitHub reader)

Dataview can't render on GitHub, so here's the current picture in prose. Keep it loosely in
sync at release cuts; the epic files remain authoritative.

- **Scheduled (v2.6.0) — Pass it on:**
  [049 — Share saved locations and routes as files](epics/049-share-saved-items.md) (#41).
  Build plan: [v2.6.0-design](v2.6.0-design.md).
- **Scheduled (v3.0.0) — TrailMate for iPhone:**
  [050 — TrailMate for iPhone](epics/050-iphone-app.md), which starts with an experiment beside v2.6.0,
  and [051 — One library through iCloud](epics/051-icloud-library-sync.md). The experiment decides
  whether they go on. Both follow the scope change of 2026-12-29 ([scope](scope.md)).
- **Published stable (v2.5.0 — 2026-12-29) — Long sessions you can leave alone:**
  [048 — Keep the Mac awake during offline simulation, with an off switch](epics/048-wake-assertion-coverage.md) (#74),
  [046 — Pin the sidebar Devices section](epics/046-pin-sidebar-devices-section.md) (#70),
  [045 — "Keeping Mac awake" indicator](epics/045-keep-awake-indicator.md) (#73) and
  [044 — macOS system notifications](epics/044-system-notifications.md) (#71) are done
  (build plan: [v2.5.0-design](v2.5.0-design.md)). The
  [release](https://github.com/silashsieh/TrailMate/releases/tag/v2.5.0) also gives each command
  connection its own thread, so `trailmate` and MCP clients get an answer on a busy Mac, and updates
  pymobiledevice3 to 11.84.0.
- **Published stable (v2.4.1 — 2026-12-24) — Bundled Python runtime:**
  pymobiledevice3 11.83.0 and Python 3.15.3, with every library locked, so a release contains what was
  tested ([release](https://github.com/silashsieh/TrailMate/releases/tag/v2.4.1)). The owner updated on
  2026-12-25 and reported that all functions work.
- **Published stable (v2.4.0 — 2026-12-24) — New map surface, CLI and MCP server:**
  [014 — README screenshots & GIF demo](epics/014-readme-screenshots.md),
  [041 — Telemetry plane](epics/041-telemetry-plane.md),
  [037 — Map-surface re-architecture on MKMapView](epics/037-mkmapview-idle-cpu.md) and
  [023 — `trailmate` CLI + MCP server](epics/023-cli-mcp-shim.md) are done
  (build plan: [v2.4.0-design](v2.4.0-design.md); measurements: [v2.4.0-baseline](v2.4.0-baseline.md)).
  The [release](https://github.com/silashsieh/TrailMate/releases/tag/v2.4.0) closed #54 and #87. Its
  signature, notarization and update feed were verified on the public download. The owner
  accepted all of it on 2026-12-25 after using v2.4.1; each epic lists what was not confirmed one by
  one. Playback CPU went from 14.5% to 5.7% against a limit of 5%; the owner accepted that as resolved
  on 2026-12-28. PR #69 was replaced by a smaller design.
- **Shipped (v2.1.3 — 2026-09-03) — Sparkle bootstrap hotfix:**
  [047 — Repair the Sparkle bootstrap and DMG integrity checks](epics/047-repair-sparkle-bootstrap.md).
- **Published stable (v2.3.0 — 2026-10-29) — Correctness, connection robustness & test coverage:**
  [033 — Refresh test & UI coverage for features shipped since v2.0.0](epics/033-refresh-test-coverage.md),
  [039 — Fix saved-items drag-reorder](epics/039-fix-saved-items-reorder.md),
  [040 — Isolate recording per session (fix shared-recorder mixed traces)](epics/040-per-session-recording.md),
  [042 — Survive a closed daemon pipe (SIGPIPE kills the whole app)](epics/042-survive-closed-daemon-pipe.md),
  [043 — Auto-reconnect after an abnormal disconnect](epics/043-auto-reconnect.md)
  are done (build and release plan: [v2.3.0 design](v2.3.0-design.md)). The
  [release](https://github.com/silashsieh/TrailMate/releases/tag/v2.3.0) went out with part of the
  manual matrix outstanding, as [release readiness](v2.3.0-release-readiness.md) records. The owner
  confirmed the original reports in #68, #72, and #75 resolved, and accepted the epics on 2026-12-28
  while using v2.4.1. Each epic lists what was not confirmed one by one.
  (023 and 014 moved out to v2.4.0 on 2026-09-03; 042 and 043 moved in from the backlog the same
  day. 043's "reverse the click-Connect design" gate was answered: auto-reconnect is armed by an
  explicit Connect and disarmed by Disconnect or Cancel retry, with ten attempts each beginning
  after a five-second post-failure delay.)
- **Published stable (v2.2.0 — 2026-09-03) — Area serpentine and auto-update:**
  [030 — Area serpentine coverage routing](epics/030-area-coverage-routing.md) is done;
  [038 — In-app auto-update (Sparkle)](epics/038-in-app-auto-update.md) is done,
  including the validated v2.1.3 → v2.2.0 update and relaunch path.
  CPU-profiling wins already landed this cycle:
  [034 — Eliminate idle & playback CPU spikes](epics/034-cpu-idle-playback-spikes.md),
  [035 — Cap simulation-loop CPU during motion](epics/035-throttle-simulation-loop.md)
  ([036 — Reduce SwiftUI invalidation](epics/036-reduce-swiftui-invalidation.md) dropped — superseded by 037).
- **Shipped (v2.1.0 — 2026-06-20) — UI polish, offline use & direct location entry:**
  [024 — Fix joystick/map-control overlap](epics/024-joystick-map-control-overlap.md),
  [025 — Collapse the sidebar log by default](epics/025-collapse-log-default.md),
  [026 — Connected device name in the status bar](epics/026-device-name-status-bar.md),
  [027 — Direct location entry (search-to-go + coordinates)](epics/027-direct-location-entry.md),
  [028 — Map & simulated position usable while disconnected](epics/028-map-while-disconnected.md),
  [029 — Saved-items library UX (reorder, categorize, auto-pan)](epics/029-saved-items-library-ux.md),
  [031 — Reclaim a stale tunneld before launching](epics/031-reclaim-stale-tunneld.md),
  [032 — Harden tunnel teardown (force-kill a wedged tunneld)](epics/032-harden-tunnel-teardown.md).
- **Shipped (v2.0.0 — 2026-06-14) — Multi-device & AI control:**
  [012 — Simultaneous multi-device](epics/012-multi-device.md),
  [019 — AI tool integration (command socket layer; CLI & MCP deferred)](epics/019-ai-integration.md),
  [020 — Single admin prompt per session (once-ever declined; satisfied by 012's broker)](epics/020-single-auth-prompt.md),
  [021 — Menu bar presence & background mode](epics/021-menu-bar-background.md).
  Cross-epic build plan: [v2.0.0-design.md](v2.0.0-design.md).
- **Shipped (v1.6.0 — 2026-06-11) — Localization, testing & Wi-Fi fix:**
  [015 — Localization (en + zh-Hant)](epics/015-localization.md),
  [016 — Unit tests + test CI](epics/016-test-ci-unit-tests.md),
  [022 — Wi-Fi device discovery fix](epics/022-wifi-device-discovery.md).
- **Shipped (v1.5.0 — 2026-06-08) — Advanced routing & settings:**
  [007 — Hand-drawn routes](epics/007-hand-drawn-routes.md),
  [017 — Standalone Settings window](epics/017-settings-window.md).
- **Shipped (v1.4.0 — 2026-06-07) — Playback, library & wander UX:**
  [009 — Route loop playback](epics/009-route-loop-playback.md),
  [010 — Rename saved items](epics/010-rename-saved-items.md),
  [011 — Timeline seek](epics/011-timeline-seek.md),
  [018 — Wander Nearby presets & persistence](epics/018-wander-nearby-presets.md).
- **Shipped (v1.3.0 — 2026-06-06) — Positioning & map ergonomics:**
  [005 — Restore last simulated location](epics/005-restore-sim-location.md),
  [006 — Follow / center current position](epics/006-follow-current-position.md),
  [008 — Right-click map menu](epics/008-right-click-map-menu.md),
  [013 — Project-management docs](epics/013-project-management-docs.md).
- **Shipped (v1.2.0):**
  [001 — Multi-stop routes](epics/001-multi-stop-routes.md),
  [002 — Wander Nearby](epics/002-wander-nearby.md),
  [003 — Friendly device name](epics/003-friendly-device-name.md).
- **Backlog / deferred:** see [backlog.md](backlog.md).
