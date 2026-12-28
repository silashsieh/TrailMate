---
type: epic
id: 050
title: TrailMate for iPhone, controlling the phone it runs on
status: open
milestone: v3.0.0
issue:
opened: 2026-12-29
shipped:
tags: [ios, scope]
---

# Epic 050: TrailMate for iPhone, controlling the phone it runs on

> **Gate:** the experiment below decides whether this epic goes on. Nothing else in it starts before
> its findings are written. Scope decision made 2026-12-29: see [[scope]].

## Why

TrailMate needs a Mac within reach. StikDebug shows that an iPhone can open Apple's developer services
on itself, through a loopback VPN and a pairing file, and it includes a location simulator. The owner
tried that simulator on their own iPhone on 2026-12-29 and it works.

## Goal

The owner and a few invited people install TrailMate from TestFlight and use teleport, routes and the
joystick on the iPhone itself, without a Mac, with the same saved library as on the Mac.

## Out of scope

- The App Store, sideloading guides and jailbreaks.
- Hiding the simulation from other apps. `isSimulatedBySoftware` stays true.
- Controlling other iPhones from the iPhone, the `trailmate` command and MCP.
- JIT and the other features of StikDebug.

## Stories

- [ ] **Experiment** (below), with its findings in `spikes/050-iphone-findings.md`.
- [ ] Decide on the basis of the findings: go on, change course, or drop the epic. Then split the app
      into its own epics.

### The experiment

A bare app on the branch `spike/050-iphone`, never merged, with its own bundle ID. It needs the owner's
iPhone, Developer Mode, a loopback VPN app and a pairing file.

| # | Question | Passes when |
|---|---|---|
| 1 | Can our own app connect to the phone it runs on? | It lists the location service, using `idevice` |
| 2 | Can it set and clear the location? | Apple Maps on the phone follows, and returns after Clear |
| 3 | Does it hold in the background? | 60 minutes with the screen locked and another app in front |
| 4 | Can it play a route? | A 10-minute walk at one update a second arrives without gaps of over 3 s |
| 5 | **Does it work when it comes from TestFlight?** | Questions 1 to 4 pass with an internal TestFlight build, not only from Xcode |
| 6 | What does a new user have to do? | Every step from a clean phone is written down, with the time it took |
| 7 | What breaks it? | Restart, VPN off, no Wi-Fi, app closed: each with what the user sees and how it recovers |
| 8 | Do the Mac app and the iPhone app disturb each other? | Both are connected to one phone and the result is written down |

Question 5 matters most. A build from Xcode carries a debugging permission that a TestFlight build does
not have, and everybody but the owner gets the TestFlight build.

Limit: stop after three working sessions and write down what is known.

## Open questions

- Oldest supported iOS version. The technique needs 17.4; pairing on the phone itself needs 27.
- Start with a separate VPN app, or build the VPN into TrailMate?
- One repository or two? One is assumed, because the library code is shared.

## Decisions made along the way

- **`idevice`, not StikDebug's code** (2026-12-29). `idevice` is MIT and includes location simulation.
  StikDebug is AGPL-3.0: nothing is copied from it, including its VPN profile. Its documentation may
  be read.
- **The pairing file is a key to the phone.** It stays in the Keychain of that phone. It is never
  synced, shared, exported, logged or committed.
- **TestFlight with internal testers.** They need no App Review. See the risk in [[risks]].

## Bugs / follow-ups found while building

## Acceptance criteria

To be written after the experiment. For the experiment itself:

- [ ] Each of the eight questions has an answer with evidence, or a reason why it has none.
- [ ] The findings end with a recommendation.
