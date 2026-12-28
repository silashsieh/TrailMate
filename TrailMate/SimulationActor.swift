import CoreLocation
import Foundation
import GameController

// Sendable snapshot the actor pushes to SimulationStateBridge after each tick
// that changes UI-visible state. Built on the actor; applied on MainActor.
struct SimSnapshot: Sendable {
    var simulatedCoordinate: CLLocationCoordinate2D?
    var navigationPlaybackState: NavigationEngine.PlaybackState
    var navigationProgress: Double
    var navigationElapsedDistance: Double
    var navigationTotalDistance: Double
    var navigationCompletedLoops: Int
    var joystickIsActive: Bool
    var joystickControllerName: String?
    var routeDeviationMeters: Double
    var recordingPointCount: Int
    var isRecording: Bool
}

// Events the actor emits back to MainActor for side effects it can't perform
// itself. Only the tick that reaches the final endpoint emits a finish.
enum SimulationEvent: Equatable, Sendable {
    case routeFinished
    case routeAborted(distanceMeters: Double, durationSeconds: Double)
}

nonisolated struct SimulationTiming: Sendable {
    let aggregatorDeltaTime: TimeInterval
    let aggregatorInterval: Duration
    let scrubEmitInterval: Duration
    let playbackSnapshotInterval: Duration
    let activeSnapshotInterval: Duration

    static let production = SimulationTiming(
        aggregatorDeltaTime: 0.1,
        aggregatorInterval: .milliseconds(100),
        scrubEmitInterval: .milliseconds(100),
        playbackSnapshotInterval: .milliseconds(500),
        activeSnapshotInterval: .milliseconds(100)
    )
}

// Owns the simulation engines, the 10 Hz aggregator loop, the idle-jitter
// task, the deviation check, the UI throttles, and the App Nap activity
// token. Decoupled from MainActor so SwiftUI hitches don't stall SETQ
// delivery. Engines are nonisolated stored properties — no per-tick await
// hop into separate isolation domains.
actor SimulationActor {
    private let bridge: SimulationStateBridge
    private let timing: SimulationTiming
    // One monotonic source paces both loops, the UI throttles, the deviation
    // timer, and the recording capture, so a manual test clock advances all of
    // them together. Live sessions inject the ContinuousClock-backed source.
    private let monotonicTime: MonotonicTimeSource
    // Sees every snapshot the actor pushes, synchronously on the actor before
    // the MainActor hop. nil in production; tests count display pushes here.
    private let snapshotObserver: (@Sendable (SimSnapshot) -> Void)?
    private var recordingCapture: RecordingCapture

    private let nav = NavigationEngine()
    private let joy = JoystickEngine()
    private let integrator = PositionIntegrator()
    private let noise = LocationNoise()

    private var backend: (any SimulationBackend)?
    private var engineRunning = false
    private var aggregatorTask: Task<Void, Never>?
    private var idleJitterTask: Task<Void, Never>?
    private var controllerObservers: [NSObjectProtocol] = []
    private let activity: SimulationActivity
    private var keepMacAwake: Bool
    private var activityRevision = 0
    private var heldOptions: ProcessInfo.ActivityOptions?
    private var endActivity: (() -> Void)?
    private var lastStickMovement: MonotonicTimeSource.Instant?

    private var lastDisplayPush: MonotonicTimeSource.Instant?
    // A tick can change state no user action announces: the route ends inside
    // nav.tick, or motion stops while the display throttle holds back the last
    // position. These two say what the bridge still has to hear about.
    private var lastPublishedPlaybackState: NavigationEngine.PlaybackState = .idle
    private var movedLastTick = false
    // The map dot is paced by counting ticks, not by comparing times: a 200 ms
    // threshold against a 100 ms loop drifts between every second and every
    // third tick. Two ticks is 5 Hz.
    private static let playbackTicksPerMapMove = 2
    private var playbackTick = 0
    private var lastDeviationCheck: MonotonicTimeSource.Instant?
    private var deviationStartedAt: MonotonicTimeSource.Instant?

    private var lastEmittedCoordinate: CLLocationCoordinate2D?

    private static let deviationAbortMeters: Double = 200
    private static let deviationAbortSeconds: TimeInterval = 10

    // Events stream out to AppState (route abort log line).
    nonisolated let events: AsyncStream<SimulationEvent>
    nonisolated private let eventsContinuation: AsyncStream<SimulationEvent>.Continuation

    init(
        bridge: SimulationStateBridge,
        monotonicTime: MonotonicTimeSource = .continuous,
        wallNow: @escaping @Sendable () -> Date = { Date() },
        timing: SimulationTiming = .production,
        keepMacAwake: Bool = true,
        activity: SimulationActivity = .current,
        snapshotObserver: (@Sendable (SimSnapshot) -> Void)? = nil
    ) {
        self.bridge = bridge
        self.keepMacAwake = keepMacAwake
        self.activity = activity
        self.timing = timing
        self.monotonicTime = monotonicTime
        self.snapshotObserver = snapshotObserver
        self.recordingCapture = RecordingCapture(monotonicTime: monotonicTime, wallNow: wallNow)
        var continuation: AsyncStream<SimulationEvent>.Continuation!
        self.events = AsyncStream(bufferingPolicy: .unbounded) { continuation = $0 }
        self.eventsContinuation = continuation
    }

    deinit {
        eventsContinuation.finish()
    }

    // MARK: - Lifecycle

    // Starts the local simulation engine: the GCController observers and the
    // aggregator + idle-jitter loops. The simulated position is a live local
    // state that exists with or without a device — these loops run for the
    // session's whole lifetime so teleport / route playback / joystick drive the
    // red dot even while disconnected. A backend, once attached, just mirrors it.
    // Idempotent; torn down by stopEngine() (session removal / quit), not detach().
    func startEngine() async {
        guard !engineRunning else { return }
        engineRunning = true
        // GCController observers — when a hardware controller (dis)connects we
        // update joy.connectedControllerName on the actor and refresh the bridge.
        await setupControllerObservers()
        startAggregator()
        startIdleJitter()
    }

    // Full teardown for session removal / app quit. Unlike detach(), which only
    // drops the device mirror, this stops the loops and clears the local position.
    func stopEngine() async {
        engineRunning = false
        aggregatorTask?.cancel(); aggregatorTask = nil
        idleJitterTask?.cancel(); idleJitterTask = nil
        for obs in controllerObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        controllerObservers.removeAll()
        nav.stop()
        joy.stop()
        integrator.clear()
        lastEmittedCoordinate = nil
        lastDisplayPush = nil
        movedLastTick = false
        deviationStartedAt = nil
        isScrubbing = false
        recordingCapture.discard()
        backend = nil
        lastStickMovement = nil
        await pushSnapshotNow()
    }

    // Attach a device backend — the output sink the loops mirror to. Snaps the
    // device to the current red dot immediately: this is "the device follows the
    // red dot on connect", whether that dot came from a launch restore or from
    // offline control. The loops already run independently.
    func attach(backend: any SimulationBackend) async {
        self.backend = backend
        if let current = lastEmittedCoordinate {
            emit(current)
        }
        await pushSnapshotNow()
    }

    func detach() async {
        backend = nil
        await pushSnapshotNow()
    }

    func setKeepMacAwake(_ enabled: Bool) {
        keepMacAwake = enabled
        reconcileActivity()
    }

    // Reconcile only at transitions. Playback snapshots and repeated stick
    // motion never acquire a token or publish an extra observation.
    private func reconcileActivity() {
        let working = backend != nil || nav.playbackState == .playing
            || lastStickMovement != nil || recordingCapture.isActive
        let options: ProcessInfo.ActivityOptions? = working
            ? (keepMacAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep)
            : nil
        guard options != heldOptions else { return }

        // Keep App Nap disabled continuously across a change of sleep policy.
        let replacement = options.map(activity.begin)
        endActivity?()
        endActivity = replacement
        let preventsSleep = options == .userInitiated
        if preventsSleep != (heldOptions == .userInitiated) {
            activityRevision += 1
            Task { @MainActor [bridge, activityRevision] in
                bridge.applySleepProtection(preventsSleep, revision: activityRevision)
            }
        }
        heldOptions = options
    }

    // MARK: - Configuration

    func updateBaseSpeed(_ mps: Double) {
        nav.updateBaseSpeed(mps)
        joy.updateBaseSpeed(mps)
    }

    func updateNoiseSigma(_ sigma: Double) {
        noise.sigmaMeters = sigma
    }

    func updateLoop(mode: NavigationEngine.LoopMode, count: Int) {
        nav.updateLoop(mode: mode, count: count)
    }

    // MARK: - Route

    func loadRoute(coordinates: [CLLocationCoordinate2D], baseSpeed: Double, resetStart: Bool) async {
        isScrubbing = false
        nav.loadRoute(coordinates: coordinates, baseSpeed: baseSpeed)
        if resetStart, let first = coordinates.first {
            integrator.reset(to: first)
            lastEmittedCoordinate = first
        }
        await pushSnapshotNow()
    }

    func play(multiplier: Double) async {
        // Starting fresh (idle, not resuming a pause) snaps the integrator to
        // the engine's start point — the route start on a re-arm, or the
        // sought point when a scrub on the idle route armed a pending seek.
        // After a completed pass the integrator is parked at the far end, and
        // ticking segment-0 velocity from there would trace a route-shaped
        // ghost path offset from the polyline. Covers the unseeded (nil
        // position) case too.
        // A refused play (nothing to traverse) must not move it either.
        let startingFresh = nav.playbackState == .idle
        nav.play(multiplier: multiplier)
        if startingFresh, nav.playbackState == .playing, let startPoint = nav.expectedPosition {
            integrator.reset(to: startPoint)
        }
        await pushSnapshotNow()
    }

    func pause() async {
        nav.pause()
        await pushSnapshotNow()
    }

    func resume(multiplier: Double) async {
        nav.resume(multiplier: multiplier)
        await pushSnapshotNow()
    }

    func stopPlayback() async {
        nav.stop()
        lastEmittedCoordinate = nil
        deviationStartedAt = nil
        isScrubbing = false
        await pushSnapshotNow()
    }

    func rejoinRoute() async {
        guard let expected = nav.expectedPosition else { return }
        integrator.reset(to: expected)
        deviationStartedAt = nil
        emit(expected)
        await pushSnapshotNow()
    }

    // MARK: - Timeline scrub

    // True while the user is dragging the playback scrubber. Gates nav.tick in
    // the aggregator so the route doesn't slide under the thumb — without
    // touching playbackState, so release resumes exactly the prior state.
    // Transport actions (stop/load/teleport/clear) clear it so a lost release
    // event can't freeze playback.
    private var isScrubbing = false
    private var lastScrubEmit: MonotonicTimeSource.Instant?

    func beginScrub() {
        isScrubbing = true
        lastScrubEmit = nil
    }

    // Live-follow scrub (epic 011 decision): the device receives scrub
    // positions as the user drags, not just the release point. Drag events
    // arrive at display rate, so emits + UI pushes are throttled to the 10 Hz
    // hot-path cadence; the playhead itself moves on every call. The
    // release-time seek(toProgress:) is authoritative, so dropping a stale
    // in-flight scrub here is harmless.
    func scrub(toProgress progress: Double) async {
        guard isScrubbing else { return }   // stale task landing after release
        guard let coord = applySeek(progress: progress) else { return }
        let now = monotonicTime.now
        if let last = lastScrubEmit, now - last < timing.scrubEmitInterval { return }
        lastScrubEmit = now
        emit(coord)
        await pushSnapshotNow(routeDeviationMeters: 0)
    }

    // Final, authoritative seek — scrub release and discrete jumps (track
    // click, keyboard arrows). Leaves playbackState as-is: a playing route
    // continues from the sought point on the next tick; paused/idle stay put
    // until Play/Resume, which both pick up from the moved playhead.
    func seek(toProgress progress: Double) async {
        isScrubbing = false
        guard let coord = applySeek(progress: progress) else { return }
        emit(coord)
        await pushSnapshotNow(routeDeviationMeters: 0)
    }

    // Releases a scrub whose value never changed (plain click, no drag).
    func endScrub() {
        isScrubbing = false
    }

    private func applySeek(progress: Double) -> CLLocationCoordinate2D? {
        guard let coord = nav.seek(toProgress: progress) else { return nil }
        integrator.reset(to: coord)
        deviationStartedAt = nil
        return coord
    }

    // MARK: - Joystick

    func startJoystick(baseSpeed: Double) async {
        // With no position yet, the engine is armed but inert — the aggregator's
        // `guard let pos = integrator.position` short-circuits until the first
        // teleport seeds it. Nothing is sent to the device.
        joy.start(baseSpeed: baseSpeed)
        await pushSnapshotNow()
    }

    func stopJoystick() async {
        joy.stop()
        await pushSnapshotNow()
    }

    func updateStickInput(x: Float, y: Float) {
        joy.updateStickInput(x: x, y: y)
    }

    func pressDirection(_ direction: JoystickEngine.Direction) {
        joy.pressDirection(direction)
    }

    func releaseDirection(_ direction: JoystickEngine.Direction) {
        joy.releaseDirection(direction)
    }

    var isJoystickActive: Bool { joy.isActive }
    var isPlaybackIdle: Bool { nav.playbackState == .idle }

    #if DEBUG
    var tuningForTesting: (baseSpeed: Double, noiseSigma: Double, loopMode: NavigationEngine.LoopMode, loopCount: Int) {
        (nav.baseSpeedForTesting, noise.sigmaMeters, nav.loopMode, nav.loopCount)
    }
    #endif

    // The integrator's authoritative position. The bridge's simulatedCoordinate
    // lags until the next emit, so tests asserting on play()'s integrator
    // reset need the direct read.
    var integratorPosition: CLLocationCoordinate2D? { integrator.position }

    // MARK: - Teleport / clear

    func teleport(to coordinate: CLLocationCoordinate2D) async {
        // A teleport is an explicit jump — preempt route playback so the marker
        // doesn't snap back on the next tick.
        if nav.playbackState != .idle {
            nav.stop()
        }
        integrator.reset(to: coordinate)
        isScrubbing = false
        emit(coordinate)
        await pushSnapshotNow()
    }

    // Sets the displayed coordinate to nil and stops nav. Used after clearLocation
    // (the daemon-side CLEAR command lives in AppState because the backend
    // sendCommand belongs to it).
    func clearForLocationCleared() async {
        nav.stop()
        lastEmittedCoordinate = nil
        deviationStartedAt = nil
        isScrubbing = false
        await pushSnapshotNow()
    }

    // MARK: - Recording

    func startRecording() async {
        recordingCapture.start()
        await pushSnapshotNow()
    }

    func stopRecording() async -> RecordingCapture.Draft? {
        let draft = recordingCapture.stop()
        await pushSnapshotNow()
        return draft
    }

    func discardRecording() async {
        recordingCapture.discard()
        await pushSnapshotNow()
    }

    // Read-only projection used by lifecycle/reconnect code and tests. The
    // capture remains the sole owner of the active flag, buffer, and count.
    func recordingStatus() -> RecordingCapture.Status {
        recordingCapture.status
    }

    // MARK: - Loops

    private func startAggregator() {
        aggregatorTask?.cancel()
        let timing = self.timing
        let clock = self.monotonicTime
        aggregatorTask = Task { [weak self, timing, clock] in
            let dt = timing.aggregatorDeltaTime
            let interval = timing.aggregatorInterval
            // Deadlines accumulate from the loop start rather than from each
            // wake, so one late tick doesn't push every later tick back with it.
            var nextTick = clock.now
            while !Task.isCancelled {
                nextTick += interval
                try? await clock.sleep(for: nextTick - clock.now)
                await self?.aggregatorTick(dt: dt)
            }
        }
    }

    private func startIdleJitter() {
        idleJitterTask?.cancel()
        let clock = self.monotonicTime
        idleJitterTask = Task { [weak self, clock] in
            while !Task.isCancelled {
                try? await clock.sleep(for: .seconds(1))
                await self?.idleJitterTick()
            }
        }
    }

    private func idleJitterTick() {
        // Only jitter while mirroring a real device — the 1 Hz re-emit exists to
        // keep fresh noisy points flowing to the device while idle. With no
        // backend it would just drift the displayed (and persisted) red dot for
        // no one, so the offline preview stays perfectly still until driven.
        guard backend != nil,
              nav.playbackState != .playing,
              !joy.isActive,
              let coord = lastEmittedCoordinate else { return }
        emit(coord)
    }

    private func aggregatorTick(dt: TimeInterval) async {
        var vx = 0.0, vy = 0.0
        var anyContribution = false

        if !isScrubbing, let nv = nav.tick(dt: dt) {
            if nav.playbackState == .idle { eventsContinuation.yield(.routeFinished) }
            // A restart-loop wrap is a deliberate teleport back to the route
            // start; the engine returns zero velocity on that tick.
            if let jump = nv.jump {
                integrator.reset(to: jump)
            }
            vx += nv.vx; vy += nv.vy
            anyContribution = true
        }
        if let jv = joy.tick() {
            vx += jv.vx; vy += jv.vy
            anyContribution = true
            if integrator.position != nil, (jv.vx != 0 || jv.vy != 0), (vx != 0 || vy != 0) {
                let starting = lastStickMovement == nil
                lastStickMovement = monotonicTime.now
                if starting { reconcileActivity() }
            }
        }
        if let lastStickMovement, monotonicTime.elapsed(since: lastStickMovement) >= .seconds(5) {
            self.lastStickMovement = nil
            reconcileActivity()
        }

        guard anyContribution else {
            // Engines inactive — reset deviation tracking and push state only
            // if it just changed (caller doesn't need 10 Hz no-op snapshots).
            // The first tick after motion always pushes: the throttle may have
            // dropped the last position, and "Route here" starts from it.
            if movedLastTick
                || nav.playbackState != lastPublishedPlaybackState
                || bridge_routeDeviationMeters != 0 || deviationStartedAt != nil {
                movedLastTick = false
                deviationStartedAt = nil
                await pushSnapshotNow(routeDeviationMeters: 0)
            }
            return
        }

        integrator.step(vx: vx, vy: vy, dt: dt)
        guard let pos = integrator.position else { return }
        emit(pos)
        movedLastTick = true

        if nav.playbackState == .playing {
            playbackTick &+= 1
            if playbackTick.isMultiple(of: Self.playbackTicksPerMapMove) { pushMapCoordinate(pos) }
            await maybeCheckDeviation(pos: pos)
        } else if nav.playbackState != lastPublishedPlaybackState {
            // The route ended inside this tick. Unthrottled: a dropped push
            // would leave the controls on "playing" with nothing to retry it.
            deviationStartedAt = nil
            await pushSnapshotNow(routeDeviationMeters: 0)
        } else {
            // Joystick-only (no route playing) still needs the bridge updated
            // so SwiftUI sees the moving coordinate. Without this push, emit()
            // keeps streaming SETQ to the device but simulatedCoordinate on
            // the bridge stays frozen on whatever startJoystick last pushed.
            pushMapCoordinate(pos)
            deviationStartedAt = nil
            await pushSnapshot(routeDeviationMeters: 0)
        }
    }

    private func maybeCheckDeviation(pos: CLLocationCoordinate2D) async {
        let now = monotonicTime.now
        if let last = lastDeviationCheck, now - last < .milliseconds(200) {
            return
        }
        lastDeviationCheck = now
        let dev = nav.distanceFromRoute(pos)
        if dev > Self.deviationAbortMeters {
            if deviationStartedAt == nil {
                deviationStartedAt = now
            }
            if let started = deviationStartedAt,
               now - started > .seconds(Self.deviationAbortSeconds) {
                nav.stop()
                reconcileActivity()
                deviationStartedAt = nil
                eventsContinuation.yield(.routeAborted(
                    distanceMeters: Self.deviationAbortMeters,
                    durationSeconds: Self.deviationAbortSeconds
                ))
            }
        } else {
            deviationStartedAt = nil
        }
        await pushSnapshot(routeDeviationMeters: dev)
    }

    // MARK: - Emit + bridge

    // Snapshot writes the engines' state at the time of push, but
    // routeDeviationMeters is only updated by maybeCheckDeviation. Cache the
    // last-known value here so the snapshot push can carry it without
    // re-reading.
    private var bridge_routeDeviationMeters: Double = 0

    private func emit(_ clean: CLLocationCoordinate2D) {
        lastEmittedCoordinate = clean
        let noisy = noise.apply(to: clean)
        backend?.setLocationQuiet(latitude: noisy.latitude, longitude: noisy.longitude)
        recordingCapture.append(clean)
    }

    private func makeSnapshot(routeDeviationMeters: Double) -> SimSnapshot {
        SimSnapshot(
            simulatedCoordinate: lastEmittedCoordinate,
            navigationPlaybackState: nav.playbackState,
            navigationProgress: nav.progress,
            navigationElapsedDistance: nav.elapsedDistance,
            navigationTotalDistance: nav.totalDistance,
            navigationCompletedLoops: nav.completedLoops,
            joystickIsActive: joy.isActive,
            joystickControllerName: joy.connectedControllerName,
            routeDeviationMeters: routeDeviationMeters,
            recordingPointCount: recordingCapture.pointCount,
            isRecording: recordingCapture.isActive
        )
    }

    // Moves the map dot and nothing else, so it can run faster than the
    // snapshots SwiftUI observes. Not reported to snapshotObserver, which
    // counts those.
    private func pushMapCoordinate(_ coordinate: CLLocationCoordinate2D) {
        let bridge = self.bridge
        Task { @MainActor in bridge.moveMapDot(to: coordinate) }
    }

    // Throttled push for the hot path. Every push re-evaluates the views that
    // show the position or the progress, so playback stays at 2 Hz and active
    // non-playing motion is capped at 10 Hz; the map dot has its own feed
    // (pushMapCoordinate). The backend still gets every SETQ
    // tick because backend.setLocationQuiet is called from `emit`, not here.
    private func pushSnapshotThrottled(routeDeviationMeters: Double) async {
        let now = monotonicTime.now
        let interval = nav.playbackState == .playing
            ? timing.playbackSnapshotInterval
            : timing.activeSnapshotInterval
        let shouldPush = lastDisplayPush.map { now - $0 >= interval } ?? true
        guard shouldPush else { return }
        lastDisplayPush = now
        bridge_routeDeviationMeters = routeDeviationMeters
        let snap = makeSnapshot(routeDeviationMeters: routeDeviationMeters)
        lastPublishedPlaybackState = snap.navigationPlaybackState
        snapshotObserver?(snap)
        // During playback the tick count paces the map dot. These pushes fall
        // between its moves and would add their own: 6.5 Hz instead of 5.
        let movesMapDot = snap.navigationPlaybackState != .playing
        let bridge = self.bridge
        Task { @MainActor in bridge.apply(snap, movesMapDot: movesMapDot) }
    }

    // Unthrottled push for state transitions (start/stop/pause/teleport/etc.).
    private func pushSnapshotNow(routeDeviationMeters: Double? = nil) async {
        reconcileActivity()
        let dev = routeDeviationMeters ?? bridge_routeDeviationMeters
        bridge_routeDeviationMeters = dev
        lastDisplayPush = monotonicTime.now
        let snap = makeSnapshot(routeDeviationMeters: dev)
        lastPublishedPlaybackState = snap.navigationPlaybackState
        snapshotObserver?(snap)
        let bridge = self.bridge
        Task { @MainActor in bridge.apply(snap) }
    }

    // Throttled push variant used inside the aggregator loop.
    private func pushSnapshot(routeDeviationMeters: Double) async {
        await pushSnapshotThrottled(routeDeviationMeters: routeDeviationMeters)
    }

    // MARK: - GCController observers

    private func setupControllerObservers() async {
        // Initial value: GCController.controllers() is MainActor-isolated in
        // recent SDKs, so fetch it once via a hop.
        let initialName = await MainActor.run {
            GCController.controllers().first?.vendorName
        }
        joy.connectedControllerName = initialName

        let connectObs = NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            let name = controller.vendorName ?? "Controller"
            Task { await self?.didChangeController(name: name) }
        }
        let disconnectObs = NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Fetch the remaining controller's name on main, then hop in.
            Task {
                let name = await MainActor.run {
                    GCController.controllers().first?.vendorName
                }
                await self?.didChangeController(name: name)
            }
        }
        controllerObservers.append(connectObs)
        controllerObservers.append(disconnectObs)
        await pushSnapshotNow()
    }

    private func didChangeController(name: String?) async {
        joy.connectedControllerName = name
        await pushSnapshotNow()
    }
}

// MARK: - MainActor side: snapshot apply

@MainActor extension SimulationStateBridge {
    // Only the coordinate needs a guard: the @Observable macro skips equal
    // writes for Equatable fields, and CLLocationCoordinate2D isn't one. Moving
    // the map dot here is what makes teleport, stop, clear and seek reach it at
    // once.
    func apply(_ snap: SimSnapshot, movesMapDot: Bool = true) {
        if !CLLocationCoordinate2D.isSame(simulatedCoordinate, snap.simulatedCoordinate) {
            simulatedCoordinate = snap.simulatedCoordinate
        }
        if movesMapDot { moveMapDot(to: snap.simulatedCoordinate) }
        persistPositionThrottled()
        navigationPlaybackState = snap.navigationPlaybackState
        navigationProgress = snap.navigationProgress
        navigationElapsedDistance = snap.navigationElapsedDistance
        navigationTotalDistance = snap.navigationTotalDistance
        navigationCompletedLoops = snap.navigationCompletedLoops
        joystickIsActive = snap.joystickIsActive
        joystickControllerName = snap.joystickControllerName
        routeDeviationMeters = snap.routeDeviationMeters
        recordingPointCount = snap.recordingPointCount
        isRecording = snap.isRecording
    }
}
