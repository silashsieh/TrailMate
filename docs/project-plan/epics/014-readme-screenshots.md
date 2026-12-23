---
type: epic
id: 014
title: README screenshots & GIF demo
status: done
milestone: v2.4.0
issue:
opened: 2026-05-29
shipped: 2026-12-24
tags: [docs]
---

# Epic 014: README screenshots & GIF demo

## Why
Carried over from [[phases]] Phase 5 "Pending": the README is text-only. A portfolio-quality
README wants screenshots and a short GIF demo of teleport / route / joystick.

## Goal
Add screenshots and a GIF demo to the top-level README (end-user facing).

## Stories
- [x] Capture screenshots (map, route playback, joystick)
- [x] Record a short GIF demo
- [x] Embed in README

## Decisions made along the way

- **Re-scheduled to v2.4.0 (2026-09-03, owner's call).** Moved out of v2.3.0 together with
  [[023-cli-mcp-shim]]. The screenshots are worth more once the v2.4.0 map-surface work
  ([[037-mkmapview-idle-cpu]]) has landed, so they capture the final map UI rather than a
  surface about to be replaced.

- **Recorded from a DEBUG build in UI-test mode (2026-12-23).** A temporary UI test drove two fake
  iPhones with `--uitest-two-devices` in English while `screencapture -v` recorded the window, so no
  personal route, device name or location can appear. ffmpeg cut the recording into the GIF and the
  stills in `docs/images/`. Take new ones the same way.

## Acceptance criteria
- [x] README shows current UI with at least one motion demo
