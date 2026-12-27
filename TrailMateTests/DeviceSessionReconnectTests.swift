import CoreLocation
import Foundation
import Testing
import UserNotifications
@testable import TrailMate

// Epic 043 acceptance: the auto-reconnect state machine driven by a manual
// clock and a scripted attempt seam. No tunnel, daemon, admin prompt, or
// real-time wait is involved — every "5 seconds" below is a clock advance, and
// every attempt settles when the test says so.
@MainActor
struct DeviceSessionReconnectTests {
    private static let maxAttempts = DeviceSession.autoReconnectMaxAttempts
    private static let delay = DeviceSession.autoReconnectDelay

    // MARK: - Harness

    @MainActor
    final class Harness {
        let runtime: IsolatedTestRuntime
        let clock = ManualMonotonicClock()
        let simulationClock = ManualMonotonicClock()
        let attempter = FakeDeviceConnectionAttempter()
        let center = FakeNotificationCenter()
        let app: AppState
        let a: DeviceSession

        init() throws {
            runtime = try IsolatedTestRuntime()
            SimulatedPositionPersistence.setRestoreOnLaunch(false, in: runtime.defaults)
            app = AppState(
                defaults: runtime.defaults,
                runtimePaths: runtime.runtimePaths,
                monotonicTime: clock.timeSource,
                simulationMonotonicTime: simulationClock.timeSource,
                connectionAttempter: attempter,
                notifications: SessionNotifications(defaults: runtime.defaults, center: center,
                                                    viewingMainWindow: { false })
            )
            a = app.selectedSession
            a.selectedDeviceUDID = "DEVICE-A"
        }

        // Explicit Connect through the real path (the one that arms recovery),
        // scripted to succeed on its first startup try.
        @discardableResult
        func connectExplicitly(_ session: DeviceSession? = nil) async -> FakeSimulationBackend {
            let target = session ?? a
            let backend = FakeSimulationBackend()
            attempter.script(.succeed(backend))
            await target.connect()
            return backend
        }

        // Wait until the recovery loop is parked on the manual clock, prove
        // nothing fires a millisecond early, then release exactly one
        // post-failure delay.
        func elapseDelay() async {
            let parked = await eventually { self.clock.pendingSleepCount == 1 }
            #expect(parked, "recovery loop should be waiting on the manual clock")
            let callsBefore = attempter.calls.count
            clock.advance(by: DeviceSessionReconnectTests.delay - .milliseconds(1))
            await settle()
            #expect(attempter.calls.count == callsBefore, "attempt must not start before the full delay")
            clock.advance(by: .milliseconds(1))
        }

        // Wait for the `count`th attempt overall to be in flight (the explicit
        // Connect is call 1, so recovery attempt n is call n + 1).
        func waitForAttempts(_ count: Int) async {
            let reached = await eventually {
                self.attempter.calls.count == count && self.attempter.inFlightCount == 1
            }
            #expect(reached, "expected call \(count) in flight; calls=\(attempter.calls.count) inFlight=\(attempter.inFlightCount)")
        }

        func waitForStatus(_ status: ConnectionStatus, of session: DeviceSession? = nil) async {
            let target = session ?? a
            let reached = await eventually { target.connectionStatus == status }
            #expect(reached, "expected \(status), got \(target.connectionStatus)")
        }

        // Prove that no retry is scheduled: an hour of clock time changes nothing.
        func expectNoFurtherAttempts() async {
            let callsBefore = attempter.calls.count
            let statusBefore = a.connectionStatus
            clock.advance(by: .seconds(3_600))
            await settle()
            #expect(attempter.calls.count == callsBefore)
            #expect(a.connectionStatus == statusBefore)
        }

        func events() async -> [SessionNotice] {
            await app.notifications.waitForDelivery()
            return center.messages.map(\.event)
        }

        func finish() async {
            await app.prepareForQuit()
            runtime.cleanup()
        }
    }

    @Test func successfulExplicitConnectIsTheFirstPromptEvenAcrossReconnects() async throws {
        let h = try Harness()
        h.center.status = .notDetermined
        h.attempter.script(.fail(ConnectionAttemptFailure.authorizationRequired))
        await h.a.connect()
        #expect(await h.events().isEmpty)
        #expect(h.center.requests == 0)
        await h.connectExplicitly()
        await h.a.disconnect()
        await h.connectExplicitly()
        #expect(await h.events().isEmpty)
        #expect(h.center.requests == 1)
        await h.finish()
    }

    @Test func onlyTheTerminalExplicitFailureNotifies() async throws {
        let h = try Harness()
        h.app.notifications.set(.failed, enabled: true)
        let failure = ConnectionAttemptFailure.daemonStartFailed(
            underlying: FakeDeviceConnectionAttempter.AttemptError(message: "no READY")
        )
        h.attempter.script(.fail(failure), .fail(failure), .fail(failure))
        let connect = Task { await h.a.connect() }
        for _ in 0..<2 {
            #expect(await eventually { h.clock.pendingSleepCount == 1 })
            #expect(await h.events().isEmpty)
            h.clock.advance(by: .seconds(3))
        }
        await connect.value
        #expect(await h.events() == [.failed])
        await h.finish()
    }

    @Test(arguments: [SessionNotice.reconnected, .gaveUp, .needsAuthorization])
    func allWakeOutcomesStaySilent(outcome: SessionNotice) async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        await h.connectExplicitly()
        await h.a.handleSystemSleep()
        h.a.handleSystemWake()
        for attempt in 1...Self.maxAttempts {
            await h.elapseDelay()
            await h.waitForAttempts(attempt + 1)
            if outcome == .reconnected {
                h.attempter.succeedInFlight(with: FakeSimulationBackend())
                break
            } else if outcome == .needsAuthorization {
                h.attempter.failInFlight(ConnectionAttemptFailure.authorizationRequired)
                break
            } else {
                h.attempter.failInFlight()
            }
        }
        #expect(await eventually { !h.a.connectionStatus.isRecovering })
        #expect(await h.events().isEmpty)
        await h.finish()
    }

    // MARK: - Drop → recovery

    @Test func armedDropReconnectsAfterFiveSecondsWithoutPromptOnTheSameActorAndCapture() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        #expect(h.a.autoReconnectArmed)
        #expect(h.attempter.calls == [.init(udid: "DEVICE-A", promptPolicy: .allowPrompt)])
        let actorBefore = h.a.sim
        await h.a.sim.startRecording()
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 25, longitude: 121))

        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        #expect(h.a.connectedUDID == nil)
        #expect(h.a.autoReconnectArmed)
        #expect(h.attempter.calls.count == 1, "no attempt before the post-failure delay")
        #expect(await eventually { backend.stopCount == 1 })

        await h.elapseDelay()
        await h.waitForAttempts(2)
        #expect(h.attempter.calls[1] == .init(udid: "DEVICE-A", promptPolicy: .neverPrompt))
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))

        let replacement = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: replacement)
        await h.waitForStatus(.connected)
        #expect(h.a.connectedUDID == "DEVICE-A")
        #expect(h.a.sim === actorBefore)
        // Same capture, still running: the pre-drop point is retained and the
        // reconnect's device re-sync emit is recorded on top of it (the actor
        // records every mirrored emit), never a second capture.
        let capture = await h.a.sim.recordingStatus()
        #expect(capture.isActive)
        #expect(capture.pointCount >= 1)
        #expect(await eventually { replacement.quietLocationCount == 1 }, "the replacement mirrors the red dot once on attach")
        #expect(h.a.autoReconnectArmed, "a successful reconnect keeps the window armed")
        #expect(h.clock.pendingSleepCount == 0)
        // The log line lands after the commit's actor hops, so wait for it.
        #expect(await eventually { h.app.logMessages.contains { $0.contains("Reconnected on attempt 1/\(Self.maxAttempts)") } })

        // Quit still discards the retained capture without persisting it.
        #expect(await h.events() == [.lost, .reconnected])
        await h.app.prepareForQuit()
        #expect(await h.a.sim.recordingStatus() == .init(isActive: false, pointCount: 0))
        #expect(h.app.recordingsLibrary.recordings.isEmpty)
        h.runtime.cleanup()
    }

    @Test func successOnAttemptNResetsTheCounterForTheNextDrop() async throws {
        let h = try Harness()
        let backend = await h.connectExplicitly()
        backend.fail(.brokenPipe)
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))

        for attempt in 1...2 {
            await h.elapseDelay()
            await h.waitForAttempts(attempt + 1)
            h.attempter.failInFlight()
            await h.waitForStatus(.reconnecting(attempt: attempt + 1, maxAttempts: Self.maxAttempts))
        }
        await h.elapseDelay()
        await h.waitForAttempts(4)
        let second = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: second)
        await h.waitForStatus(.connected)
        #expect(await eventually { h.app.logMessages.contains { $0.contains("Reconnected on attempt 3/\(Self.maxAttempts)") } })

        // The next drop gets a fresh ten.
        second.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(5)
        h.attempter.succeedInFlight(with: FakeSimulationBackend())
        await h.waitForStatus(.connected)
        await h.finish()
    }

    @Test func unreachableDeviceMakesExactlyTenNonOverlappingAttemptsThenSettles() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        backend.fail(.unexpectedExit(status: 7, reason: .normal))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))

        for attempt in 1...Self.maxAttempts {
            #expect(h.a.connectionStatus == .reconnecting(attempt: attempt, maxAttempts: Self.maxAttempts))
            #expect(h.attempter.inFlightCount == 0, "attempts never overlap: nothing runs during a delay")
            await h.elapseDelay()
            await h.waitForAttempts(attempt + 1)
            #expect(h.attempter.calls[attempt].promptPolicy == .neverPrompt)
            #expect(h.a.connectionStatus == .reconnecting(attempt: attempt, maxAttempts: Self.maxAttempts))
            // Attempt runtime is not part of the delay: no timer runs while an
            // attempt is in flight, so the next delay starts at its failure.
            #expect(h.clock.pendingSleepCount == 0)
            h.attempter.failInFlight(FakeDeviceConnectionAttempter.AttemptError(message: "attempt \(attempt) refused"))
            await settle()
        }

        // Attempt 10 settles straight into the ordinary disconnected state.
        await h.waitForStatus(.error("attempt \(Self.maxAttempts) refused"))
        #expect(h.clock.pendingSleepCount == 0, "no final delay")
        #expect(!h.a.autoReconnectArmed)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == Self.maxAttempts + 1, "no eleventh attempt")
        #expect(h.app.logMessages.contains { $0.contains("gave up after \(Self.maxAttempts) attempts") })

        // Connect works out of it by hand and re-arms.
        await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        #expect(h.a.autoReconnectArmed)
        #expect(await h.events() == [.lost, .gaveUp])
        await h.finish()
    }

    // MARK: - Explicit actions

    @Test func explicitDisconnectNeverReconnects() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        await h.a.disconnect()
        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.a.connectedUDID == nil)
        #expect(!h.a.autoReconnectArmed)
        #expect(backend.stopCount == 1)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 1)
        #expect(await h.events() == [])
        await h.finish()
    }

    @Test func unarmedLossStaysInTheManualState() async throws {
        // The test-only bind seam stands in for a session that never went
        // through an explicit Connect: a loss there is plain manual territory.
        let h = try Harness()
        let backend = FakeSimulationBackend()
        await h.a.bindConnectedForTesting(udid: "DEVICE-A", backend: backend)
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.error("Tunnel down"))
        #expect(h.clock.outstandingSleepCount == 0)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.isEmpty)
        await h.finish()
    }

    @Test func policyOffReproducesManualBehaviorAndPersists() async throws {
        let h = try Harness()
        #expect(h.app.autoReconnectEnabled, "auto-reconnect is on by default")
        h.app.autoReconnectEnabled = false
        #expect(h.runtime.defaults.object(forKey: AppState.autoReconnectEnabledKey) != nil)
        #expect(!h.runtime.defaults.bool(forKey: AppState.autoReconnectEnabledKey))

        let backend = await h.connectExplicitly()
        #expect(h.a.autoReconnectArmed, "Connect still arms; the policy gates recovery")
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.error("Tunnel down"))
        #expect(h.clock.outstandingSleepCount == 0)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 1)

        // The persisted choice survives a fresh app graph.
        let reloaded = AppState(
            defaults: h.runtime.defaults,
            runtimePaths: h.runtime.runtimePaths,
            monotonicTime: h.clock.timeSource,
            simulationMonotonicTime: h.simulationClock.timeSource,
            connectionAttempter: h.attempter
        )
        #expect(!reloaded.autoReconnectEnabled)
        await reloaded.prepareForQuit()
        await h.finish()
    }

    // MARK: - Cancel retry

    @Test func cancelDuringDelaySettlesImmediatelyAndPreventsThePendingAttempt() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        #expect(await eventually { h.clock.pendingSleepCount == 1 })

        h.a.cancelRetry()
        // Settles synchronously: no Cancelling… phase during a delay.
        #expect(h.a.connectionStatus == .error("Tunnel down"))
        #expect(!h.a.autoReconnectArmed)
        #expect(await eventually { h.clock.outstandingSleepCount == 0 })
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 1)
        #expect(h.app.logMessages.contains { $0.contains("Reconnect cancelled.") })

        // Nothing reconnects on its own until Connect, which re-arms.
        await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        #expect(h.a.autoReconnectArmed)
        #expect(await h.events() == [.lost])
        await h.finish()
    }

    @Test func cancelDuringInFlightAttemptShowsCancellingThenSettlesWithoutScheduling() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)

        h.a.cancelRetry()
        #expect(h.a.connectionStatus == .cancellingRetry)
        #expect(h.a.connectionStatus.recoveryText == String(localized: "Cancelling…"))
        #expect(!h.a.autoReconnectArmed)
        #expect(h.attempter.inFlightCount == 1, "the running attempt is not force-killed")
        // A second press while winding down changes nothing.
        h.a.cancelRetry()
        #expect(h.a.connectionStatus == .cancellingRetry)

        h.attempter.failInFlight(FakeDeviceConnectionAttempter.AttemptError(message: "timed out"))
        await h.waitForStatus(.error("timed out"))
        #expect(h.clock.outstandingSleepCount == 0, "neither a delay nor another attempt is scheduled")
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 2)
        #expect(await h.events() == [.lost])
        await h.finish()
    }

    @Test func cancelledInFlightAttemptThatSucceedsConnectsButStaysDisarmed() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)
        h.a.cancelRetry()
        #expect(h.a.connectionStatus == .cancellingRetry)

        let landed = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: landed)
        await h.waitForStatus(.connected)
        #expect(h.a.connectedUDID == "DEVICE-A")
        #expect(!h.a.autoReconnectArmed, "Cancel was a deliberate disarm")
        #expect(await eventually { h.app.logMessages.contains { $0.contains("retry was cancelled") } })

        // The next loss is manual territory until an explicit Connect.
        landed.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.error("Tunnel down"))
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 2)
        #expect(await h.events() == [.lost, .lost])
        await h.finish()
    }

    // MARK: - No prompt

    @Test func recoveryThatWouldNeedAuthorizationSettlesWithoutPrompting() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)

        h.attempter.failInFlight(ConnectionAttemptFailure.authorizationRequired)
        await h.waitForStatus(.error("Authentication required"))
        #expect(h.attempter.calls.dropFirst().allSatisfy { $0.promptPolicy == .neverPrompt })
        #expect(h.clock.outstandingSleepCount == 0)
        #expect(!h.a.autoReconnectArmed)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 2, "authorization ends the window; it is not one of ten")
        #expect(h.app.logMessages.contains { $0.contains("press Connect to authorize") })
        #expect(await h.events() == [.lost, .needsAuthorization])
        await h.finish()
    }

    // MARK: - Sleep / wake

    @Test func sleepThenWakeRunsTheSamePolicyWithTheSameControls() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        let backend = await h.connectExplicitly()
        await h.a.sim.startRecording()

        await h.a.handleSystemSleep()
        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.a.connectedUDID == nil)
        #expect(backend.stopCount == 1)
        #expect(h.a.autoReconnectArmed, "sleep is not an explicit Disconnect")
        #expect(h.attempter.calls.count == 1)

        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)
        #expect(h.attempter.calls[1] == .init(udid: "DEVICE-A", promptPolicy: .neverPrompt))
        h.attempter.failInFlight()
        await h.waitForStatus(.reconnecting(attempt: 2, maxAttempts: Self.maxAttempts))

        // Same Cancel retry, same settle; the capture survived sleep and wake.
        h.a.cancelRetry()
        #expect(h.a.connectionStatus == .error("device unreachable"))
        #expect(await h.a.sim.recordingStatus().isActive)
        await h.expectNoFurtherAttempts()
        #expect(await h.events() == [])
        await h.finish()
    }

    @Test func wakeDoesNothingWithoutAnArmedSessionOrWithThePolicyOff() async throws {
        let h = try Harness()
        // Never connected: wake is a no-op.
        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .disconnected)

        // Policy off: sleep disconnects like today and wake stays put.
        h.app.autoReconnectEnabled = false
        await h.connectExplicitly()
        await h.a.handleSystemSleep()
        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .disconnected)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 1)

        // Explicit Disconnect before sleep: wake must not reconnect either.
        h.app.autoReconnectEnabled = true
        await h.connectExplicitly()
        await h.a.disconnect()
        await h.a.handleSystemSleep()
        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .disconnected)
        await h.expectNoFurtherAttempts()
        #expect(h.attempter.calls.count == 2)
        await h.finish()
    }

    @Test func sleepDuringRecoveryStartsAFreshWindowOnWakeAndDiscardsTheStaleAttempt() async throws {
        let h = try Harness()
        let backend = await h.connectExplicitly()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)
        h.attempter.failInFlight()
        await h.waitForStatus(.reconnecting(attempt: 2, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(3)   // attempt 2 in flight

        await h.a.handleSystemSleep()
        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.attempter.inFlightCount == 1, "an in-flight attempt is never cancelled")
        #expect(h.a.autoReconnectArmed)

        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts), "wake starts a fresh ten")

        // The stale attempt lands a backend after its window was abandoned: it
        // is stopped, never committed, and the fresh window is unaffected.
        let stale = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: stale)
        #expect(await eventually { stale.stopCount == 1 })
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        #expect(h.a.connectedUDID == nil)

        await h.elapseDelay()
        await h.waitForAttempts(4)
        h.attempter.succeedInFlight(with: FakeSimulationBackend())
        await h.waitForStatus(.connected)
        await h.finish()
    }

    // MARK: - Per-session isolation

    @Test func retryStateIsSessionScopedAndSelectionDoesNotLeakOrMutateIt() async throws {
        let h = try Harness()
        let a = h.a
        let backendA = await h.connectExplicitly(a)
        h.app.addSession()
        let b = h.app.selectedSession
        b.selectedDeviceUDID = "DEVICE-B"
        let backendB = await h.connectExplicitly(b)
        #expect(h.attempter.calls.map(\.udid) == ["DEVICE-A", "DEVICE-B"])

        backendA.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts), of: a)
        #expect(b.connectionStatus == .connected)
        #expect(b.connectedUDID == "DEVICE-B")

        // B is selected: the control surface shows B, not A's retry.
        #expect(h.app.selectedSessionID == b.id)
        #expect(h.app.connectionStatus == .connected)
        h.app.selectedSessionID = a.id
        #expect(h.app.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        h.app.selectedSessionID = b.id
        #expect(a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts), "selecting B does not mutate A's retry")

        await h.elapseDelay()
        await h.waitForAttempts(3)
        #expect(h.attempter.calls[2].udid == "DEVICE-A", "only the dropped session retries")

        // Cancelling A through the manager touches A alone.
        h.app.selectedSessionID = a.id
        h.app.cancelRetry()
        #expect(a.connectionStatus == .cancellingRetry)
        #expect(b.connectionStatus == .connected)
        h.attempter.failInFlight()
        await h.waitForStatus(.error("device unreachable"), of: a)
        #expect(b.connectionStatus == .connected)
        #expect(b.autoReconnectArmed)
        #expect(backendB.stopCount == 0)
        await h.finish()
    }

    @Test func sessionRemovalAbandonsRecoveryAndDiscardsItsRecording() async throws {
        let h = try Harness()
        h.app.notifications.set(.reconnected, enabled: true)
        h.app.addSession()
        let b = h.app.selectedSession
        b.selectedDeviceUDID = "DEVICE-B"
        let backend = await h.connectExplicitly(b)
        await b.sim.startRecording()
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts), of: b)
        #expect(await eventually { h.clock.pendingSleepCount == 1 })

        #expect(await h.events() == [.lost])
        h.app.removeSession(b)
        #expect(await eventually { b.connectionStatus == .disconnected })
        #expect(await eventually { h.clock.outstandingSleepCount == 0 })
        #expect(await eventuallyAsync { await !b.sim.recordingStatus().isActive })
        h.clock.advance(by: .seconds(3_600))
        await settle()
        #expect(h.attempter.calls.count == 1)
        #expect(h.app.recordingsLibrary.recordings.isEmpty)
        #expect(await h.events() == [.lost])
        await h.finish()
    }

    // MARK: - Explicit Connect keeps its startup policy

    @Test func explicitConnectRetriesOnlyDaemonStartOnTheSharedClockAndMayPrompt() async throws {
        let h = try Harness()
        h.app.notifications.set(.failed, enabled: true)
        let backend = FakeSimulationBackend()
        h.attempter.script(
            .fail(ConnectionAttemptFailure.daemonStartFailed(
                underlying: FakeDeviceConnectionAttempter.AttemptError(message: "no READY")
            )),
            .succeed(backend)
        )
        let connect = Task { await h.a.connect() }
        // The startup retry pause runs on the shared clock, not real time.
        #expect(await eventually { h.clock.pendingSleepCount == 1 })
        #expect(h.a.connectionStatus == .connecting)
        h.clock.advance(by: .seconds(3))
        await connect.value
        #expect(h.a.connectionStatus == .connected)
        #expect(h.attempter.calls.count == 2)
        #expect(h.attempter.calls.allSatisfy { $0.promptPolicy == .allowPrompt })
        #expect(h.a.autoReconnectArmed)

        // A tunnel-level failure is not transient: no startup retry, not armed.
        await h.a.disconnect()
        h.attempter.script(.fail(ConnectionAttemptFailure.tunnelUnavailable(underlying: TunnelError.authCancelled)))
        await h.a.connect()
        #expect(h.a.connectionStatus == .error("Authentication required"))
        #expect(h.attempter.calls.count == 3)
        #expect(!h.a.autoReconnectArmed)
        #expect(h.clock.outstandingSleepCount == 0)
        #expect(await h.events() == [.failed])
        await h.finish()
    }

    // MARK: - Lifecycle races (review findings, 2026-09-25)

    @Test func wakeDuringTheSleepTeardownStillReconnectsAfterTheTeardownFinishes() async throws {
        let h = try Harness()
        let backend = await h.connectExplicitly()
        backend.holdStops()
        let sleeping = Task { await h.a.handleSystemSleep() }
        // The daemon is still quitting, but the session's state already settled.
        #expect(await eventually { backend.stopCount == 1 })
        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.a.connectedUDID == nil)
        #expect(h.a.autoReconnectArmed)

        // Wake lands mid-teardown: it must still find its target.
        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        // The delay elapses, but attempt 1 waits for the old daemon to finish quitting.
        await h.elapseDelay()
        await settle()
        #expect(h.attempter.calls.count == 1, "no attempt while the old daemon is still quitting")

        backend.releaseHeldStops()
        await sleeping.value
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts),
                "the sleep tail must not overwrite the window wake started")
        await h.waitForAttempts(2)
        h.attempter.succeedInFlight(with: FakeSimulationBackend())
        await h.waitForStatus(.connected)
        await h.finish()
    }

    @Test func disconnectWhileAReconnectCommitIsWiringTheMirrorNeverPublishesTheStaleBackend() async throws {
        let h = try Harness()
        let backend = await h.connectExplicitly()
        // A red dot, so attach() emits — that emit is the deterministic hook below.
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 25, longitude: 121))
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)

        // Park the commit inside sim.attach: the replacement blocks on its first
        // mirrored emit, so the mirror is wired but nothing is published yet.
        let replacement = FakeSimulationBackend()
        replacement.holdStops()
        replacement.blockNextQuietLocation()
        defer {
            replacement.releaseQuietLocation()
            replacement.releaseHeldStops()
        }   // never leave the actor or daemon stop parked on a failed expectation
        h.attempter.succeedInFlight(with: replacement)
        #expect(await eventually { replacement.isBlockedInQuietLocation })
        #expect(h.a.connectionStatus == .reconnecting(attempt: 1, maxAttempts: Self.maxAttempts),
                "nothing is published while the mirror is being wired")
        #expect(h.a.connectedUDID == nil)

        var disconnectFinished = false
        let disconnecting = Task { @MainActor in
            await h.a.disconnect()
            disconnectFinished = true
        }
        #expect(await eventually { h.a.connectionStatus == .disconnected })
        replacement.releaseQuietLocation()
        #expect(await eventually { replacement.stopCount == 1 }, "the teardown owns the unpublished backend's stop")
        await settle()
        #expect(!disconnectFinished, "Disconnect must wait for the unpublished daemon to finish quitting")
        replacement.releaseHeldStops()
        await disconnecting.value
        #expect(disconnectFinished)

        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.a.connectedUDID == nil)
        #expect(!h.a.autoReconnectArmed)
        #expect(replacement.stopCount == 1, "the stale backend is stopped exactly once, not published")
        #expect(!h.app.logMessages.contains { $0.contains("Reconnected on attempt") })
        // The mirror is detached: a later move reaches the stale backend no more.
        let emitsBefore = replacement.quietLocationCount
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 26, longitude: 122))
        #expect(replacement.quietLocationCount == emitsBefore)
        await h.expectNoFurtherAttempts()

        // And a fresh Connect afterwards is ordinary.
        let fresh = await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 27, longitude: 123))
        #expect(await eventually { fresh.quietLocationCount >= 1 })
        #expect(replacement.quietLocationCount == emitsBefore)
        await h.finish()
    }

    @Test func sleepWhileAnExplicitConnectIsInFlightDiscardsItsBackend() async throws {
        let h = try Harness()
        let connecting = Task { await h.a.connect() }
        #expect(await eventually { h.attempter.inFlightCount == 1 })
        #expect(h.a.connectionStatus == .connecting)

        await h.a.handleSystemSleep()
        #expect(h.a.connectionStatus == .disconnected)

        let late = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: late)
        await connecting.value
        #expect(h.a.connectionStatus == .disconnected, "a late daemon start must not resurrect the connection")
        #expect(h.a.connectedUDID == nil)
        #expect(!h.a.autoReconnectArmed)
        #expect(late.stopCount == 1)
        #expect(!h.app.logMessages.contains { $0.contains("Connected — ready") })
        // Never armed, so wake does nothing; Connect works by hand.
        h.a.handleSystemWake()
        #expect(h.a.connectionStatus == .disconnected)
        await h.expectNoFurtherAttempts()
        await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        await h.finish()
    }

    @Test func sleepDuringTheStartupRetryPauseAbandonsTheConnect() async throws {
        let h = try Harness()
        h.attempter.script(.fail(ConnectionAttemptFailure.daemonStartFailed(
            underlying: FakeDeviceConnectionAttempter.AttemptError(message: "no READY")
        )))
        let connecting = Task { await h.a.connect() }
        #expect(await eventually { h.clock.pendingSleepCount == 1 })
        #expect(h.a.connectionStatus == .connecting)

        await h.a.handleSystemSleep()
        #expect(h.a.connectionStatus == .disconnected)
        h.clock.advance(by: .seconds(3))
        await connecting.value
        #expect(h.attempter.calls.count == 1, "no second startup try after the connect was abandoned")
        #expect(h.a.connectionStatus == .disconnected)
        await h.finish()
    }

    @Test func disconnectWhileACommitAwaitsTheActorBeforeAttachNeverAttachesTheStaleBackend() async throws {
        let h = try Harness()
        let backend = await h.connectExplicitly()
        let gate = PreAttachGate()
        h.a.beforeMirrorAttachForTesting = { await gate.pause() }
        defer {
            gate.release()
            h.a.beforeMirrorAttachForTesting = nil
        }
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 25, longitude: 121))
        backend.fail(.tunnelDown(line: "TUNNEL_DOWN"))
        await h.waitForStatus(.reconnecting(attempt: 1, maxAttempts: Self.maxAttempts))
        await h.elapseDelay()
        await h.waitForAttempts(2)

        // Park after the actor hop but before the epoch recheck and attach.
        // A yield is not an ordering guarantee under a loaded full suite.
        let replacement = FakeSimulationBackend()
        h.attempter.succeedInFlight(with: replacement)
        #expect(await eventually { gate.isEntered })
        await h.a.disconnect()
        gate.release()
        h.a.beforeMirrorAttachForTesting = nil

        #expect(h.a.connectionStatus == .disconnected)
        #expect(h.a.connectedUDID == nil)
        #expect(await eventually { replacement.stopCount == 1 }, "the stale backend is stopped")
        #expect(replacement.quietLocationCount == 0, "and was never attached: no re-sync emit reached it")
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 26, longitude: 122))
        #expect(replacement.quietLocationCount == 0)
        #expect(!h.app.logMessages.contains { $0.contains("Reconnected on attempt") })
        await h.expectNoFurtherAttempts()

        let fresh = await h.connectExplicitly()
        #expect(h.a.connectionStatus == .connected)
        await h.a.sim.teleport(to: CLLocationCoordinate2D(latitude: 27, longitude: 123))
        #expect(await eventually { fresh.quietLocationCount >= 1 })
        #expect(replacement.quietLocationCount == 0)
        await h.finish()
    }

    @Test func sleepWhileConnectWaitsForThePriorTeardownAbandonsIt() async throws {
        let h = try Harness()
        let old = await h.connectExplicitly()
        old.holdStops()
        let disconnecting = Task { await h.a.disconnect() }
        #expect(await eventually { old.stopCount == 1 }, "the teardown is parked in the chain")
        #expect(h.a.connectionStatus == .disconnected)

        let connecting = Task { await h.a.connect() }
        #expect(await eventually { h.a.connectionStatus == .connecting }, "Connect claims its state before waiting")
        #expect(h.attempter.calls.count == 1, "no attempt until the prior teardown finishes")

        await h.a.handleSystemSleep()
        #expect(h.a.connectionStatus == .disconnected)

        old.releaseHeldStops()
        await disconnecting.value
        await connecting.value
        #expect(h.attempter.calls.count == 1, "the abandoned Connect never attempted")
        #expect(h.a.connectionStatus == .disconnected)
        #expect(!h.a.autoReconnectArmed)
        await h.expectNoFurtherAttempts()
        await h.finish()
    }

    @Test func aSecondConnectWhileOneIsWaitingIsRefused() async throws {
        let h = try Harness()
        let old = await h.connectExplicitly()
        old.holdStops()
        let disconnecting = Task { await h.a.disconnect() }
        #expect(await eventually { old.stopCount == 1 })

        let first = Task { await h.a.connect() }
        #expect(await eventually { h.a.connectionStatus == .connecting })
        let second = Task { await h.a.connect() }
        await second.value   // refused at once: the state is already claimed
        #expect(h.a.connectionStatus == .connecting)

        old.releaseHeldStops()
        await disconnecting.value
        #expect(await eventually { h.attempter.inFlightCount == 1 })
        #expect(h.attempter.calls.count == 2, "exactly one new attempt for two Connect presses")
        h.attempter.succeedInFlight(with: FakeSimulationBackend())
        await first.value
        #expect(h.a.connectionStatus == .connected)
        #expect(h.attempter.calls.count == 2)
        await h.finish()
    }

    // MARK: - Projection

    @Test func recoveryStatesProjectTheAttemptForEverySurface() {
        let reconnecting = ConnectionStatus.reconnecting(attempt: 3, maxAttempts: 10)
        #expect(reconnecting.isRecovering)
        #expect(reconnecting.recoveryText?.contains("3/10") == true)
        #expect(ConnectionStatus.cancellingRetry.isRecovering)
        #expect(ConnectionStatus.cancellingRetry.recoveryText == String(localized: "Cancelling…"))
        for plain in [ConnectionStatus.disconnected, .connecting, .connected, .error("x")] {
            #expect(!plain.isRecovering)
            #expect(plain.recoveryText == nil)
        }
        #expect(!reconnecting.isConnected)
    }
}

// MARK: - Yield helpers (no real-time waits on the success path)

@MainActor
private func settle() async {
    for _ in 0..<100 { await Task.yield() }
}

@MainActor
private final class PreAttachGate {
    private var parked: CheckedContinuation<Void, Never>?
    private(set) var isEntered = false

    func pause() async {
        await withCheckedContinuation { continuation in
            parked = continuation
            isEntered = true
        }
    }

    func release() {
        parked?.resume()
        parked = nil
    }
}

@MainActor
private func eventually(_ predicate: @MainActor () -> Bool) async -> Bool {
    for i in 0..<3_000 {
        if predicate() { return true }
        if i < 500 {
            await Task.yield()
        } else {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    return predicate()
}

@MainActor
private func eventuallyAsync(_ predicate: @MainActor () async -> Bool) async -> Bool {
    for i in 0..<3_000 {
        if await predicate() { return true }
        if i < 500 {
            await Task.yield()
        } else {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
    return await predicate()
}
