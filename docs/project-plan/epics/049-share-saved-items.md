---
type: epic
id: 049
title: Share saved locations and routes as files
status: in-progress
milestone: v2.6.0
issue: 41
opened: 2026-12-29
shipped:
tags: [library, sharing, import]
---

# Epic 049: Share saved locations and routes as files

> Sends someone a **copy**. Keeping one library the same on a user's own devices is
> [[051-icloud-library-sync]]. Build plan: [[v2.6.0-design]].

## Why

A saved location cannot leave the app at all, and a route only as GPX, which drops its name, speed
and stops (#41). People who use TrailMate want to pass a place or a route on. The iPhone app
([[050-iphone-app]]) needs the same exchange with the Mac.

## Goal

Right-click a saved location, route or folder, choose Share, and send it by AirDrop, Messages, Mail
or as a file. The other person opens it, sees what is inside, and adds their own copy.

## Out of scope

- Live sharing: later edits do not reach the other person.
- Links, a server, or anything that needs an account.
- Sync between a user's own devices — [[051-icloud-library-sync]].
- Recordings. They already export as GPX, and a recording can be saved as a route.
- The iPhone side of the exchange — [[050-iphone-app]].

## Stories

- [x] A versioned `.trailmate` file that holds one or more locations and routes.
- [x] The saved-item models, the file format and GPX live in code without AppKit, so that the iPhone
      app can compile the same files.
- [x] Share… in the menu of a location, a route and a folder, through the system share menu.
- [x] Export as GPX… for a location and a route, with their names, for other apps.
- [x] Open a `.trailmate` file by double-click, by dropping it on the sidebar, or with
      File > Import…. It also works while the window is closed.
- [x] A preview before anything is added: what is in the file, with a checkbox per item.
- [x] Reject damaged, oversized and newer files with a message that says what to do.
- [x] English and zh-Hant.

## Decisions made along the way

- **System share menu.** A SwiftUI `ShareLink` with a local file URL in the saved route's
  context menu opens the system picker on macOS. The row stays in place and the route stays
  unloaded. The finished menus use `NSSharingServicePicker` to surface file creation errors
  before offering the same services. The menu builds the file only on click, so sidebar
  updates during playback do not convert every folder's items.
- **GPX compatibility.** With the same start time, speed and points, a saved route's GPX
  matches the v2.5.0 export byte for byte apart from its metadata name. The timed
  `<wpt>` elements match [Xcode's waypoint format](https://developer.apple.com/library/archive/documentation/IDEs/Conceptual/iOS_Simulator_Guide/CustomizingYourExperienceThroughXcodeSchemes/CustomizingYourExperienceThroughXcodeSchemes.html).
  Playback in Xcode still needs a hands-on check.
- **A file, not an iCloud share link** (2026-12-29). A CloudKit share gives access to the live
  record, so the other person would see later edits, and both sides need iCloud. A copy is a file.
- **Own format next to GPX.** GPX cannot carry the speed, the planner's stops or several named items
  together. GPX stays for other apps.
- **A shared item gets a new identity on import.** Editing or deleting it never touches the sender's.

## Bugs / follow-ups found while building

- Sections with the same folder name used to show the same rows twice. Locations and routes
  have distinct section identities so that both remain visible after a mixed import.
- The preview matches by kind, name and point sequence. An import stages writes away from
  the library and merges with concurrent edits at commit time.

## Acceptance criteria

- [ ] A location, a route with stops and a folder sent by AirDrop to another Mac arrive with the same
      names, points, transport mode and speed, and the route can be calculated again from its stops.
- [x] Opening a file adds nothing until the user confirms, and never moves a device.
- [x] An item that is already in the library is marked, and is not added unless the user picks it.
- [x] A truncated file, a file with invalid coordinates and a file from a newer version each show a
      clear message and change nothing.
- [x] The file contains only what the build plan lists.
- [ ] A GPX file exported from a route opens in Xcode's location simulator.
