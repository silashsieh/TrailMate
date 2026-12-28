# Scope: Vision, Goals & Non-Goals

The bounds of what TrailMate is trying to be — and, more importantly, what it isn't. Scope creep gets checked against this document. For *how* work is planned and tracked against this scope, see [process.md](process.md).

## Vision

TrailMate exists to give a single developer **live, real-time control of their own iPhones'
GPS from their Mac** — teleport, route playback, and joystick steering over the iOS 17+ RSD
tunnel — without any anti-detection trickery. An iPhone app that does the same for the phone it runs
on, without a Mac, is the next large step ([epic 050](epics/050-iphone-app.md)).
It's the tool the owner wanted for testing location-aware apps against a *real* device (not the
Simulator), built to a quality worth showing as a portfolio piece.

The long-horizon direction: keep deepening *fidelity* — better positioning awareness, smoother
and more flexible routes, more natural movement — and grow toward *dependability*: several
iPhones driven at once, hardened enough for long unattended sessions (see Long-term goals).
TrailMate stays a personal tool — not a service. Each user controls their own devices and keeps
their own library; there is no server and no account of ours. The Non-Goals below are the
load-bearing edges of that vision; new ideas get checked against them before they become work.

## Goals

- Real-time GPS simulation on a paired iOS 17+ device (validated on iOS 26.4).
- Three coexisting controls: teleport, route, joystick.
- Native macOS look-and-feel: SwiftUI, MapKit, standard NSWindow chrome.
- Single Mac, single user, multi iPhone — buildable locally and distributed as
  a Developer ID-signed, notarized GitHub release.
- Saved places and routes that can be passed on as a copy
  ([epic 049](epics/049-share-saved-items.md)).
- Codebase suitable as a portfolio reference (clean architecture, documented decisions).

## Long-term goals

Directions we're committed to but not scheduled against a near release. They become epics when
concrete work is picked up at triage.

- **Production hardening** (promoted from non-goal, 2026-06-01). Make long, unattended,
  multi-device sessions dependable: tunnel-drop recovery / auto-reconnect, automated tests + CI
  ([epic 016](epics/016-test-ci-unit-tests.md) is the first concrete step), and the deferred
  rough edges — SMAppService privileged helper, DDI auto-mounting (see
  [features.md § Deferred](../technical/features.md#deferred--dropped)) — as signing
  constraints allow.
- **TrailMate for iPhone** (promoted from non-goal, 2026-12-29). Teleport, route and joystick on the
  iPhone itself, for the owner and a few invited people through TestFlight
  ([epic 050](epics/050-iphone-app.md)). An experiment decides first whether it is feasible.
- **One library on a user's own devices** (promoted from non-goal, 2026-12-29). Saved locations and
  routes sync through the user's own iCloud account, if they turn it on
  ([epic 051](epics/051-icloud-library-sync.md)).

## Non-Goals

- **Nothing to install on the iPhone for the Mac app.** The Mac app controls an iPhone without any app
  on it, and keeps doing so. The iPhone app is a separate way to use TrailMate, not a requirement.
- **No sideloading guides, no jailbreak.** The iPhone app comes from TestFlight.
- **No service of our own.** No server, accounts, telemetry or public link sharing. iCloud carries a
  user's saved library between that user's own devices and nothing else: no current position, no
  recordings, no pairing data.
- **No anti-detection.** The device reports `CLLocation.sourceInformation.isSimulatedBySoftware == true`. Apps that check for this (e.g. Pokémon GO) will see through us. Not a goal to defeat.
- **No App Store distribution.** The Mac app is distributed through GitHub Releases with
  Developer ID signing and notarization. The iPhone app goes to invited TestFlight testers only.
- **No platforms other than Apple's.** Windows users have LocWarp; Linux users have raw pymobiledevice3.
- **No legacy iOS support.** iOS 17 introduced the personalized DDI + RSD tunnel; that's the minimum target. Users on iOS ≤16 should use Schlaubischlump's LocationSimulator.
