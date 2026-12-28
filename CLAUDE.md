# TrailMate — Notes for Claude

TrailMate is a native macOS app that simulates real-time GPS on a paired iOS 17+ device. SwiftUI on top of a bundled Python daemon that talks DVT over the pymobiledevice3 RSD tunnel. The Mac is the controller; nothing is installed on the iPhone.

## Project context

- **Owner:** Harry, solo developer. Personal Mac (Apple Silicon, macOS 26.4) + personal iPhone (iOS 26.4).
- **Apple Developer Program:** paid membership, team `M8M8MCWC7X`. Public GitHub releases use Developer ID signing and notarization; local/PR builds may use the explicit ad-hoc path. There is no App Store distribution.
- **Reference implementations to consult, in priority order:**
  1. [`pymobiledevice3`](https://github.com/doronz88/pymobiledevice3) source — authoritative for transport behavior.
  2. [`nexron171/SimVirtualLocation`](https://github.com/nexron171/SimVirtualLocation) — closest working OSS architecture (Swift + pymobiledevice3).
  3. [`keezxc1223/locwarp`](https://github.com/keezxc1223/locwarp) README — best documentation of iOS 26.4-specific quirks.
  4. `Schlaubischlump/LocationSimulator` — UI/UX inspiration only; its transport is obsolete on iOS 17+.

## Always read the docs first

Before changing code or proposing a design, read these. They are short, current, and answer "what is this", "why did we choose X", and "what's in scope".

1. [docs/project-plan/scope.md](docs/project-plan/scope.md) — vision, goals and non-goals. Check this before adding a feature.
2. [docs/project-plan/process.md](docs/project-plan/process.md) — how work is planned, tracked, and triaged (epics, roadmap, triage policy). See "Project management" below.
3. [docs/project-plan/roadmap.md](docs/project-plan/roadmap.md) — what's scheduled by milestone + recently shipped; a Dataview view over `epics/`.
4. [docs/technical/features.md](docs/technical/features.md) — what ships today, plus dropped/deferred items.
5. [docs/technical/architecture.md](docs/technical/architecture.md) — project layout, layer diagram, daemon protocol, concurrency topology, coordinate math.
6. [docs/technical/decisions.md](docs/technical/decisions.md) — load-bearing decisions and rationale.
7. [docs/technical/tech-stack.md](docs/technical/tech-stack.md) — frameworks, target versions, underlying-library references.
8. [docs/project-plan/phases.md](docs/project-plan/phases.md) — **frozen** historical implementation log (Phases 0–13). New work is tracked as epics, not appended here.
9. [docs/project-plan/testing.md](docs/project-plan/testing.md) — implemented test suites, how to run them, and the remaining test plan.
10. [docs/project-plan/risks.md](docs/project-plan/risks.md) — risk register.

If a task touches the daemon protocol, coordinate math, or the concurrency split, re-read the relevant section of `architecture.md` before editing.

## Standing constraints

- **Personal tool, no service of our own — multi-iPhone is in scope.** Each user controls their own devices; simultaneous multi-device simulation is a goal since the 2026-06-01 [scope.md](docs/project-plan/scope.md) revision (epic 012). Still no servers, accounts, multi-tenant features or telemetry. The one cloud exception, planned since 2026-12-29, is a user's own iCloud account carrying their saved library between their own devices ([epic 051](docs/project-plan/epics/051-icloud-library-sync.md)).
- **The iPhone app is a separate product and starts with an experiment.** Since the 2026-12-29 [scope.md](docs/project-plan/scope.md) revision an iPhone app is a long-term goal ([epic 050](docs/project-plan/epics/050-iphone-app.md)), for invited TestFlight testers only. Do not build it before the experiment's findings are written. The Mac app must keep working with nothing installed on the iPhone. Copy no code from StikDebug (AGPL-3.0). A pairing file is a key to someone's phone: never sync, export, log or commit one.
- **iOS 17+ minimum.** No fallback paths for older iOS.
- **One auth dialog per session is acceptable.** A packaged privileged helper is separate work; do not expand a task into that migration unless explicitly asked.
- **No anti-detection.** `CLLocationSourceInformation.isSimulatedBySoftware` is true and stays true.

## Project management

Full rules in [docs/project-plan/process.md](docs/project-plan/process.md); step-by-step
recipes (triage, ship, drop, scope-change ripple checklist) in
[docs/project-plan/playbook.md](docs/project-plan/playbook.md). The essentials:

- **GitHub Issues are an inbox, not the plan.** User bug/feature reports (zh-Hant) live there.
  The plan lives in `docs/project-plan/` as plain text.
- **New work = an epic file**, not a `phases.md` entry. `phases.md` is frozen. Create
  `docs/project-plan/epics/NNN-slug.md` from `_template.md`; link the GitHub issue via the
  `issue:` frontmatter field. Never reuse or renumber an id.
- **`roadmap.md` / `backlog.md` are generated Dataview views.** Never hand-edit them to add an
  item — edit the epic's frontmatter (`status`, `milestone`) and the view updates. (The static
  prose snapshot at the bottom of each is the only hand-maintained part, for GitHub readers.)
- **Never reopen a shipped (`done`) epic.** A bug or improvement in shipped work is *new* work:
  a new epic that links back. Reopening breaks the meaning of "done" and the shipped history.
- **Requests that conflict with a [scope.md](docs/project-plan/scope.md) non-goal** are parked
  `deferred` (no milestone) pending an explicit scope decision — not silently scheduled.
- **These docs are an Obsidian vault** (vault root = `docs/`, not the repo root — the Dataview
  query paths depend on it); the roadmap/backlog views need the Dataview plugin. `.obsidian/`
  is gitignored.

## Keep docs and user preferences current

- When a code change alters behavior, update the relevant doc(s) in the same change. `features.md`, `architecture.md`, `decisions.md`, `tech-stack.md`, and `risks.md` must describe the software as it is *now*, not as it was once planned.
- **No historical artifacts in non-phases docs.** Version labels (V1, V2, v3…), original-spec numbers (F1–F7), and "originally Phase X did Y" references belong only in [docs/project-plan/phases.md](docs/project-plan/phases.md) — that file is the implementation log. Everywhere else, describe current behavior factually.
- When the user expresses a new coding or doc preference — framing, terminology, what to omit, commit style, anything — append it to the "User-expressed preferences" list below in the same session, so future agents inherit it. Be specific about *what* and *why*.

### User-expressed preferences captured so far

- **Teleport / route / joystick are three *coexisting controls*, not mutually exclusive "modes."** Don't frame them as standalone modes in UI copy, README, or docs. (Stated 2026-05-26.)
- **MIT LICENSE author is `Silas Hsieh`, year is the current calendar year.** Don't carry over template author lines. (Stated 2026-05-26.)
- **Single source of truth per topic.** Prefer merging related docs (e.g. features inventory in one file, not split V1/V2) over scattered partial coverage. (Stated 2026-05-26.)
- **README is for end users.** Detailed project info — goals, structure, references for underlying libs — belongs under `docs/`, not on the front page. (Stated 2026-05-26.)
- **Attribute Claude Code in everything you generate that ends up posted externally.** PR titles/descriptions, issue bodies, PR/issue comments and replies, release notes, GitHub Discussions — any user-visible text you author should include a "generated by Claude Code" line (or equivalent in the target language, e.g. Chinese issue → Chinese attribution). Co-author trailers on commits don't satisfy this; the attribution must be in the visible body so readers know an agent wrote it. (Stated 2026-05-28.)
- **PR body format follows the repo convention (PRs #4–#7).** Body is `## Summary` followed by bullet-only narrative — no separate "Test plan" / "How to verify" section. Close issues with a `Closes #N` keyword line in the body; title pattern is `<type>: <subject> (closes #N)` when applicable. Footer is the standard `🤖 Generated with [Claude Code](https://claude.com/claude-code)` line — that IS the canonical attribution form for PRs on this repo, even when the closing issue is in Chinese; don't substitute a localized attribution on the PR body (that rule applies to issue/comment bodies, not the PR footer convention already in use here). (Stated 2026-05-28.)
- **Interaction design follows Apple's conventions, not Google Maps'.** TrailMate is MapKit-based and macOS-native; default to HIG and MapKit built-in behaviors (user-tracking/follow, Settings scene, context menus) when designing interactions. Google Maps may be cited as a comparison, never as the design baseline. Canonical rationale: [decisions.md D9](docs/technical/decisions.md); origin: issue #19, declined. (Stated 2026-06-06.) Amended same day (epic 005): conventions set *defaults*; an explicit user preference may opt out of a convention-derived default.
- **Project management is plain-text-in-git, single-collection model.** Every feature/idea is one epic file under `docs/project-plan/epics/`; `roadmap.md`/`backlog.md` are Dataview *projections* over them, never hand-maintained lists — so the views can't drift from reality. `phases.md` is frozen as a historical log (no new per-issue phases — continues commits `50b4557`/`2f72b4c`). GitHub Issues stay a ticket inbox only. Docs are Obsidian-flavored (frontmatter + `[[wikilinks]]` + Dataview); the GitHub-render degradation is accepted. *Why:* the project shifted from "build v1" to "maintain + iterate," and an overview/roadmap was missing (issue #8). Full rules in [process.md](docs/project-plan/process.md). (Stated 2026-05-29.)
- **Validate Developer ID signing before adding Sparkle.** Public binaries should be Developer ID signed and notarized but remain distributed through GitHub Releases, not the App Store. Sparkle auto-update work waits until the signing pipeline is proven. (Stated 2026-09-01.)
- **Use only GitHub-managed runners for GitHub Actions.** Do not add or retain self-hosted worker routing; macOS workflows target the managed `macos-26` arm64 image. (Stated 2026-09-01.)
- **Merge documentation-only PRs directly, without waiting for CI.** The checks build and test the app, which such a PR cannot change, and GitHub's macOS runners can take a long time to become available. Only for PRs that touch nothing but Markdown files and `docs/`, which the Swift workflow skips by the same rule; anything else (Swift, Python, the Xcode project, scripts, workflows, the app icon) still waits for green checks. (Stated 2026-12-24.)

## Coding conventions

- **Swift:** strict concurrency, async/await over completion handlers, `@Observable` over `ObservableObject`, value types where possible.
- **Error handling:** throwing functions over `Result`; one app-wide `TrailMateError` enum with descriptive cases. No silent swallowing — surface in the Log sheet at minimum.
- **Logging:** `os.Logger` with subsystem `com.harry.trailmate`, categories per service.
- **Files:** one type per file; file name matches type name.
- **Tests:** prefer Swift Testing (`@Test`, `#expect`) over XCTest for new code.
- **Comments:** explain *why*, not *what*. The code should explain the what.
- **Commits:** Conventional Commits (`feat:`, `fix:`, `refactor:`, `docs:`, `chore:`, `ci:`, `perf:`). Match recent history (`git log --oneline`).

## Always do

- When adding a new daemon command, update the Swift `DaemonBridge`, `tm_daemon.py`, and the Daemon Protocol section in [docs/technical/architecture.md](docs/technical/architecture.md) in the same change.
- When adding a new AI command verb, update `CommandProtocol.swift` (parser + response), `AppState.dispatch(_:)`, and the Command Protocol section in [docs/technical/architecture.md](docs/technical/architecture.md) in the same change, plus the `trailmate` client: `ClientRequest` and the MCP tool in `MCPTool+Catalog.swift` (both in `TrailMateClient/`), a command in `TrailMateCLI/`, and [docs/command-line.md](docs/command-line.md). Device-scoped verbs resolve their target by the UDID they carry — `dispatch` must never read the GUI's selected session.
- When changing a privileged-helper protocol (once one exists), bump the protocol version constant and handle backwards compat.
- When touching coordinate math, add a unit test with a known-good reference value.
- Before any "this should work on iOS 26.4" claim, point to a verified source (pymobiledevice3 release notes, LocWarp tested-on note, or a personal test against the real device).

## Never do

- **Never** call `pymobiledevice3` as a one-shot subprocess in a hot path. Always go through the persistent daemon.
- **Never** put location-spoofing logic inside the privileged helper. The helper only manages the tunnel.
- **Never** bundle `Resources/DeveloperDiskImages/` in git. Those are device-specific and large.
- **Never** invent a pymobiledevice3 API that hasn't been verified against the pinned version. If unsure, run the CLI first to confirm flags and output.
- **Never** swallow `TUNNEL_DOWN` silently. The user must see it.

## Decision-making heuristics for ambiguous tasks

- "Should I add this feature?" — If it's not in [features.md](docs/technical/features.md) or [scope.md](docs/project-plan/scope.md), defer. Don't scope-creep.
- "Should I refactor X while I'm here?" — Only if the refactor is in the immediate path of the task. Otherwise file as a TODO.
- "Should I add a dependency?" — Default to no. Swift stdlib + Apple frameworks + pymobiledevice3 should cover ~99% of needs.
- "Should I rewrite this in Swift?" — Probably not. The Python daemon line is small and stable; reimplementation is multi-week.
- **Latency floor: 100 ms.** CoreLocation coalesces updates at ~1 Hz on the consumer side, so sub-100 ms wire latency is invisible to the apps we're testing. Don't write caveats, benchmarks, or mitigations for latency below that threshold — it's noise. Real concerns start at ~300 ms (perceptible to the human driving the joystick) and at ~1 s (visible stalls in route playback).

## Quick-reference commands

```bash
# Build & run debug
xcodebuild -project TrailMate.xcodeproj -scheme TrailMate -configuration Debug build

# Run tests (see docs/project-plan/testing.md for current coverage)
xcodebuild test -project TrailMate.xcodeproj -scheme TrailMate -destination 'platform=macOS'

# Verify the Python daemon standalone (uses the bundled interpreter)
./PythonResources/python/bin/python3 PythonDaemon/tm_daemon.py < test_commands.txt

# Smoke test the CLI path (bypass the app, for debugging)
sudo pymobiledevice3 lockdown start-tunnel                                                  # terminal 1
pymobiledevice3 developer dvt simulate-location set --rsd <addr> <port> -- 25.0330 121.5654 # terminal 2

# Rebuild the bundled Python runtime (only after a Python or pmd3 bump)
./packaging/build.sh

# Build a release DMG locally → build/TrailMate-<MARKETING_VERSION>.dmg
./packaging/release.sh                       # full build (rebuilds PythonResources first)
SKIP_PYTHON=1 ./packaging/release.sh         # reuse existing PythonResources/ (faster)
VERSION=1.2 ./packaging/release.sh           # override the stamped version
CERTIFICATE_P12_PATH=/path/to/cert.p12 NOTARIZE=0 ./packaging/release.sh  # Developer ID; prompts for password

# Dry-run a release via GitHub Actions (build, sign, notarize, no GitHub Release).
gh workflow run release.yml --ref main -f dry_run=true

# Publish a release after the dry run passes. Reads MARKETING_VERSION from the
# xcodeproj and uploads the notarized DMG to a new `v<version>` GitHub release.
gh workflow run release.yml --ref main -f dry_run=false
```

## When the docs and code disagree

Trust the code. The docs are kept reasonably up to date but lag behind a fresh change. If you spot drift, update the doc in the same change.
