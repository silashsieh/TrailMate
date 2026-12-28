---
type: epic
id: 051
title: Keep the saved library the same on a user's own devices with iCloud
status: open
milestone: v3.0.0
issue:
opened: 2026-12-29
shipped:
tags: [library, sync, icloud, scope]
---

# Epic 051: Keep the saved library the same on a user's own devices with iCloud

> **Waits for the experiment in [[050-iphone-app]].** Without the iPhone app there is little to sync
> with. Scope decision made 2026-12-29: see [[scope]].

## Why

The owner wants the Mac and the iPhone to show the same saved locations and routes.

## Goal

A user who turns on sync sees the same locations, routes, folders and order on their Mac and iPhone,
through their own iCloud account. Without iCloud everything works as before, on one device.

## Out of scope

- Sharing with other people — [[049-share-saved-items]].
- Syncing recordings, settings, the current position, notifications or the pairing file.
- Any server or account of our own.

## Stories

- [ ] Move saved locations out of the preferences into the same kind of store as routes, without
      losing an existing library.
- [ ] Give every item what sync needs: a change date, a deletion mark and its own position in the order.
- [ ] Sync through the user's private CloudKit database.
- [ ] A switch, off by default, with the last result and any error shown.
- [ ] The Mac release is signed with the iCloud entitlement; ad-hoc and CI builds still work without it.

## Open questions

- What happens when the same item was changed on two devices while offline? Proposed: the later change
  wins, per item, and a deletion never beats a later edit.
- What does turning sync off do with the local copy? Proposed: keep it.

## Decisions made along the way

- **CloudKit with `CKSyncEngine`** (2026-12-29, to be confirmed in the design). iCloud's key-value
  store is too small for routes: it holds 1 MB in total, and one real route is already 64 KB.
- **It works only in builds signed by the owner's team.** Apple offers CloudKit to Developer ID apps
  and to paid iOS teams, not to free accounts. Someone who builds TrailMate themselves has no sync.

## Bugs / follow-ups found while building

## Acceptance criteria

To be written with the v3.0.0 design.
