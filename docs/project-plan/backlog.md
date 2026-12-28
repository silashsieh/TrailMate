# Backlog

> Triaged but **unscheduled** work — accepted ideas with no milestone yet, plus anything parked
> (`deferred`). Promote an item by setting its `milestone:` in the epic file; it then moves to
> [roadmap.md](roadmap.md). Generated from `epics/` — see [process.md](process.md) for the
> routing rule.

## Unscheduled & deferred

```dataview
TABLE WITHOUT ID file.link AS Epic, status AS Status, issue AS Issue, tags AS Tags
FROM "project-plan/epics"
WHERE type = "epic" AND file.name != "_template" AND status != "done" AND status != "dropped" AND (status = "idea" OR status = "deferred" OR !milestone)
SORT status ASC, id ASC
```

## Static snapshot (for the GitHub reader)

- **Accepted, unscheduled:** none.
- **Scheduled out of this list on 2026-12-28:** 044 (#71), 045 (#73) and 046 (#70) moved into v2.5.0,
  together with the new 048 (#74) — see [roadmap](roadmap.md).
- **Scheduled out of this list on 2026-09-03:** 042 (#75) and 043 (#72) moved into v2.3.0 — see
  [roadmap](roadmap.md). 043's gating question (reverse the "the user clicks Connect" design) was
  answered: retry is armed between an explicit Connect and an explicit Disconnect, with ten attempts
  each beginning after a five-second post-failure delay.
- **Scheduled on 2026-12-29:** #41 became [049](epics/049-share-saved-items.md) in v2.6.0. The scope
  question was answered: a copy goes out as a file, and iCloud only syncs a user's own library
  ([051](epics/051-icloud-library-sync.md)).
- **Open inbox items with no epic yet:** none.
- **Ideas not triaged yet:** mounting the developer disk image from the app, and commands for wandering
  and for playing a saved route by name.
