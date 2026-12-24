---
type: epic
id: 023
title: trailmate CLI + stdio MCP shim (AI integration follow-up)
status: done
milestone: v2.4.0
issue: 54
opened: 2026-06-19
shipped: 2026-12-24
tags: [ai, cli, mcp]
---

# Epic 023: trailmate CLI + stdio MCP shim (AI integration follow-up)

> Follow-up to [[019-ai-integration]]. v2.0.0 shipped the AI command surface as a raw
> `AF_UNIX` command socket; the two planned *client* conveniences — a `trailmate` CLI and a
> stdio MCP shim — were deferred. This epic is their home so they live on the [[backlog]]
> instead of as struck-through lines in a shipped epic. GitHub issue #54 (支援 MCP) is the
> user-facing ask for the MCP half.

## Why

The command socket works today, but an agent must drive it directly over `nc -U`. That's
serviceable for Claude Code (Bash can talk to the socket), but:

- There's no ergonomic CLI — every "via the CLI" acceptance criterion in [[019-ai-integration]]
  is currently met only over the raw socket.
- Stdio-only MCP clients (Claude Desktop and most other MCP hosts) cannot reach TrailMate at
  all — there is no installable server to register. This is issue #54.

Both are *additive thin clients* of the existing socket; nothing in the app's dispatch core
changes.

## Goal

Two clients of the existing command socket:

- A **`trailmate` CLI**: ergonomic verbs over the socket, `--json` to stdout / human messages
  to stderr, distinct exit codes, agent-quality `--help`, installable on PATH.
- A **stdio MCP shim**: hand-rolled JSON-RPC 2.0 (initialize / tools-list / tools-call) that
  relays to the same socket, registerable into Claude Desktop and other MCP hosts.

Both reach the same `AppState.dispatch(_:)` facade through the socket, so the
`SimulationActor.emit()` chokepoint (noise + recording) still applies unchanged.

## Out of scope

- **Any change to the command-socket protocol or the app's dispatch core.** These are
  additive clients only.
- **New command verbs** (`WANDER`, saved/hand-drawn playback-by-name) — a separate follow-up
  already noted in [[019-ai-integration]].
- **The headless-daemon split.** The brain stays in the app (see [[019-ai-integration]]
  Decisions and [[scope]] long-term goals).

## Stories
<!-- Carried forward from 019's deferred stories. -->
- [x] `trailmate` CLI: separate `swift-argument-parser` executable target, embedded in
      `Contents/Helpers/`, `--json`/stderr split, distinct exit codes, agent-quality `--help`.
- [ ] PATH symlink installer (VS Code pattern). Built and tested in temporary directories; the
      real administrator prompt has not been tried by hand.
- [x] CLI packaging, signed under the host identity (ad-hoc when no Developer ID). Done by the
      app target's embed phase rather than `packaging/build.sh`, and checked by `release.sh`.
      The ad-hoc and Developer ID builds both pass; the published v2.4.0 carries the signed tool.
- [x] stdio MCP shim: hand-rolled JSON-RPC 2.0 (initialize / tools-list / tools-call,
      < 500 lines, zero deps), spawned by the AI client, relaying to the same socket;
      registered via a stable symlink, not a bundle path. 499 lines of code, not counting
      comments, blank lines, and the stderr helper that every command uses.
- [x] Docs: CLI command reference + MCP registration steps in README/docs; drop the
      "not yet built" caveats from [[features]] (Deferred / dropped), the [[architecture]]
      Command Protocol section, and CLAUDE.md's "Adding a verb" rule once they ship.

## Open questions

None open. The three questions this epic started with (where the symlink goes, how the MCP
server finds the socket, and the ship order) are answered under Decisions.

## Decisions made along the way
<!-- Pre-seeded from [[019-ai-integration]]; the full rationale lives there. -->

- **CLI first, MCP shim second.** Claude Code drives CLIs natively via Bash with zero client
  config; MCP only buys reach (Claude Desktop is stdio-only for local servers). The shim is
  additive: another thin client of the same socket.
- **Hand-rolled stdio MCP over the SDKs.** The official Swift SDK is pre-1.0 / Tier 3; the
  Python SDK drags 29 packages with compiled extensions into the bundle re-sign. The stdio
  core (JSON-RPC + 4 handlers) has been stable since 2024-11.
- **Both are thin clients of the existing socket** — the brain stays in the app.
- **Re-scheduled to v2.4.0 (2026-09-03, owner's call).** Moved out of v2.3.0 together with
  [[014-readme-screenshots]], leaving v2.3.0 as the correctness/coverage release (033, 039,
  040). GitHub issue #54 re-milestoned to match.

Decided at the start of the build (2026-12-22):

- **One executable, `trailmate`; the MCP server is its `trailmate mcp` subcommand.** One
  binary, one signature, one symlink. Both halves ship in v2.4.0, CLI first. The MCP code is
  still hand-rolled JSON-RPC without an MCP SDK, in under 500 lines.
- **The Xcode target and module are named `TrailMateCLI`, with `PRODUCT_NAME = trailmate`.**
  macOS volumes are case-insensitive by default, so a target named `trailmate` would share its
  `.build` folder and `.swiftmodule` with the app target `TrailMate`.
- **swift-argument-parser for the CLI target only, pinned to an exact version** as Sparkle is.
  The app target does not link it.
- **Embedded at `TrailMate.app/Contents/Helpers/trailmate`**, signed on copy with the app's
  identity and hardened runtime.
- **Installed by an explicit button in Settings > AI Control**, which links
  `/usr/local/bin/trailmate` to the embedded tool (the VS Code pattern). Administrator rights
  are requested only when that folder is not writable, and only on that click. The installer
  refuses when the app runs translocated or from a mounted disk image, never overwrites
  anything that is not its own symlink, and offers uninstall. The same place shows the MCP
  registration entry. A build-from-source user gets the same button; the link does not depend
  on how the app is signed.
- **The clients stay clients.** They never open the app, start pymobiledevice3, or use sudo,
  and they change neither the socket protocol nor `AppState.dispatch`.
- **The socket path resolves the same way as the app's**, with `--socket` and
  `TRAILMATE_SOCKET` as overrides so tests never touch the real socket.
- **`ok` means accepted, not completed.** Help text and MCP tool descriptions say so and point
  to status.

Decided while building the CLI:

- **The client shares no source with the app.** `TrailMateClient/` renders the protocol itself
  and compiles into both the tool and the unit tests, where the app's own parser, protocol
  version, line limit, and socket path check it. Sharing `CommandProtocol.swift` would have
  let a protocol change reach the client unnoticed.
- **One connection per request.** Nothing has to be resumed when the app restarts or AI control
  is toggled, which matters most for a long-lived MCP server.
- **Negative numbers are protected before argument parsing.** swift-argument-parser reads
  `-122.4` as an option, and its `--` escape would turn a later `--json` into a coordinate.
- **`connect` always needs `--device`.** Leaving it out is only unambiguous with exactly one
  connected device, and there is none yet when connecting.
- **The app's `timeout` reply counts as "outcome unknown" (exit code 4), not as a refusal**,
  because the command may still complete.
- **The installer's checks run inside the script that makes the link**, for the plain and the
  administrator path alike, because the path can change while the password prompt is open.
- **The tool has no version of its own.** `--version` reads the enclosing app's, so a release
  still bumps one place.

Decided while building the MCP server (specification checked 2026-12-22):

- **The server supports both eras of MCP.** Revision 2026-07-28, the current one, removed the
  `initialize` handshake and `ping`: each request carries its version in `_meta`, and servers
  must offer `server/discover`. Many clients still open with the handshake, so the server
  also supports 2025-11-25, 2025-06-18, 2025-03-26, and 2024-11-05. The presence of a version
  in `_meta` decides, per request. The earlier decision above called the stdio core stable
  since 2024-11; that is no longer so.
- **`server/discover` lists only 2026-07-28**, as the official TypeScript SDK does, because the
  older revisions cannot be used without the handshake.
- **2025-03-26 clients may send batches.** That revision requires servers to accept them, and no
  other revision allows them.
- **Tool calls run one at a time, in order.** Clients send several at once, and `route` has to
  reach the app before `play`. `ping`, listing, and cancellation do not wait for them.
- **`connect` returns at once instead of offering `--wait`.** The first connection needs a person
  at the Mac, and an assistant that is still waiting for its tool cannot tell them so.
- **Unknown arguments are refused, not ignored.** A misspelt `device` would otherwise let the
  command go to whichever iPhone is connected.
- **"Destructive" marks what no other tool can restore:** `disconnect` (may need a person),
  `route` (replaces a loaded route that cannot be read back), and `clear`. `play` is the only
  action not marked idempotent, because it starts over once a route has ended.
- **Results are text only.** `devices` and `status` return the app's JSON reply unchanged. An
  output schema would promise a shape that belongs to the app's protocol.
- **Problems the model can act on are tool results, in words that fit a model.** The client's own
  messages point to commands and `--device`, which an MCP client may not have.
- **An iPhone that is connecting or reconnecting counts when no device is named.** Otherwise a
  connection lost for a few seconds would send its commands to the other iPhone instead of
  asking which one was meant.
- **A failed `STATUS` before the command has exit code 5, not 4,** because the command itself was
  never sent and can simply be repeated.
- **Tools that end something never advise connecting.** For `disconnect`, `pause`, `stop`, and
  `clear`, a model that followed that advice would start a connection nobody asked for. While
  TrailMate is reconnecting, its route still runs, so the advice is to repeat the call afterwards.
- **An empty `--socket` is an error, an empty `TRAILMATE_SOCKET` is not.** Someone who names a
  socket must not end up at the real one because a variable was unset.
- **Stderr is allowed to fail.** MCP lets a client ignore it, so the server drops messages rather
  than wait. It does not use `O_NONBLOCK`, which would also change stdout or the terminal when
  they share a file description with stderr.
- **The tool is signed with the app's empty entitlements file.** Xcode otherwise adds an app
  identity (`com.apple.application-identifier`) that a bare executable has no profile for.
- **The help for `route` and `stop` was corrected on the way:** loading a route moves the iPhone
  to its first point, and `status` has no coordinate after `stop`.
- **Closed as done by the owner (2026-12-25).** After updating to v2.4.1 the owner reported that all
  functions work, and accepted the epic on that basis. The boxes still open below were not confirmed
  one by one: cancelling the administrator prompt, uninstalling, `connect --wait`, and a teleport from
  Claude Desktop and from Claude Code. A problem there is a new epic.

## Bugs / follow-ups found while building

Needs a person, a device, or signing credentials before the epic can close:

- [ ] Install and uninstall from Settings on a Mac where `/usr/local/bin` is protected: approve
      the administrator prompt once, and cancel it once.
- [ ] Drive a real iPhone with the installed tool: `connect --wait`, `teleport`, `route`,
      `play`, `status`. *On 2026-12-23 `status`, `teleport`, `route`, `play` and `stop` moved a real
      iPhone 18 Pro through the embedded tool. Still open: `connect --wait` and the installed link.*
- [x] A Developer ID build of `release.sh`, so its check of the tool's signature, timestamp, and
      entitlements runs for real.
- [ ] Register `trailmate mcp` in Claude Desktop and in Claude Code through the installed link,
      and teleport a real iPhone from each. So far its replies were checked against the official
      JSON Schemas of 2025-11-25 and 2026-07-28, and the official Python SDK (2.4.0) completed a
      handshake session with a stand-in for the app. No client that uses 2026-07-28 has been
      tried yet.

## Acceptance criteria

- [ ] `trailmate <verb>` drives a connected device end-to-end (list / teleport / route /
      play / pause / stop / seek / status) with `--json` output and distinct exit codes;
      `--help` is agent-usable.
- [x] CLI errors cleanly when AI control is off or the app isn't running (no hang, no second
      pymobiledevice3 stack, no sudo prompt).
- [ ] The MCP shim registers into Claude Desktop, advertises TrailMate tools via tools-list,
      and a tools-call teleports a connected device through the socket.
- [x] Docs updated; the "not yet built / deferred" caveats in features.md, architecture.md,
      and CLAUDE.md are removed; GitHub issue #54 closed via `Closes #54`.
