import SwiftUI
import MapKit
import UniformTypeIdentifiers

enum ConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected
    // Automatic recovery window (epic 043): `attempt` is the numbered attempt
    // being waited for or run, so "Reconnecting… 3/10" reads straight off it.
    case reconnecting(attempt: Int, maxAttempts: Int)
    // Cancel retry pressed while an attempt was in flight; settles once that
    // attempt finishes on its own.
    case cancellingRetry
    case error(String)

    var isConnected: Bool { self == .connected }

    // True while automatic recovery owns the session's connection controls.
    var isRecovering: Bool {
        switch self {
        case .reconnecting, .cancellingRetry: true
        default: false
        }
    }

    // Localized wording for the recovery states, shared by the sidebar row,
    // the action surface, the map hint, and the menu bar so every surface
    // agrees on the attempt number. Nil for every other state.
    var recoveryText: String? {
        switch self {
        case .reconnecting(let attempt, let maxAttempts):
            String(localized: "Reconnecting… \(attempt)/\(maxAttempts)")
        case .cancellingRetry:
            String(localized: "Cancelling…")
        default:
            nil
        }
    }
}

enum TransportMode: String, CaseIterable {
    case walk = "Walk"
    case cycle = "Cycle"
    case drive = "Drive"
    case custom = "Custom"

    var directionsTransportType: MKDirectionsTransportType {
        switch self {
        case .walk, .cycle: .walking
        case .drive, .custom: .automobile
        }
    }

    // nil for .custom — AppState supplies the user-entered km/h.
    var fixedSpeedKmh: Double? {
        switch self {
        case .walk: 5.0
        case .cycle: 15.0
        case .drive: 50.0
        case .custom: nil
        }
    }

    // Localized label for the UI. rawValue stays English — it's persisted in
    // UserDefaults ("transportMode") and SavedRoute.transportModeRaw, so it
    // must not change with the system language.
    var displayName: String {
        switch self {
        case .walk: String(localized: "Walk")
        case .cycle: String(localized: "Cycle")
        case .drive: String(localized: "Drive")
        case .custom: String(localized: "Custom")
        }
    }
}

// A one-shot request for the map to pan/zoom so a selected library item is
// framed (#53). MapArea hands `AppState.mapFocus` to the map, which shows `region`; a
// fresh `id` per request means re-selecting the same item pans again. The
// region is computed in AppState (it owns the coordinates) so MapArea just
// applies it — keeping camera-math in one place.
struct MapFocusRequest: Identifiable {
    let id = UUID()
    let region: MKCoordinateRegion
}

// The device manager. Owns app-global concerns — discovery, the device
// selection, shared libraries (saved routes/waypoints/recordings), the routing
// kernel, the tuning the control surface edits, and the log — plus the device
// session(s). Today it owns exactly one `session` (built eagerly at launch so
// the UI can read its red dot and plan routes before any device connects); at
// multi-device this becomes a UDID-keyed collection. The UI binds to AppState
// and reaches per-device state through forwarding accessors that resolve to the
// active session, so views never need to know the session exists.
@Observable
@MainActor
final class AppState {
    let defaults: UserDefaults
    let runtimePaths: AppRuntimePaths
    let notifications: SessionNotifications
    @ObservationIgnored var showMainWindow: (() -> Void)?
    let monotonicTime: MonotonicTimeSource
    // Defaults to the same live ContinuousClock-backed source. Tests can keep
    // the simulation loops parked on a separate manual clock while advancing
    // reconnect delays, without a large jump replaying thousands of sim ticks.
    let simulationMonotonicTime: MonotonicTimeSource

    // The device sessions — one per connectable slot. Always ≥ 1: launch creates
    // a single unbound session (it holds the restored red dot + pre-connect route
    // planning, like the old eager `session`), and removeSession() never empties
    // the collection. Command routing keys on each session's connectedUDID, never
    // on a position in this array.
    private(set) var sessions: [DeviceSession] = []

    // The session the control surface (route panel, playback, joystick, map
    // planning markers) targets and the map highlights. A stable session id, not
    // a UDID — an unbound slot has no UDID yet. Changing it re-homes the single
    // physical joystick to the newly selected device (syncActiveJoystick).
    // Placeholder default so `self` is fully initialized before init() builds the
    // first session (whose id then overwrites this); never observed before then.
    var selectedSessionID: DeviceSession.ID = UUID() {
        didSet {
            guard selectedSessionID != oldValue else { return }
            syncActiveJoystick()
        }
    }

    // The resolved selected session. Falls back to the first session, which
    // always exists, so it is never nil.
    var selectedSession: DeviceSession {
        sessions.first { $0.id == selectedSessionID } ?? sessions[0]
    }

    // AI command server. Implicitly-unwrapped because it back-references self.
    // Holds the AF_UNIX listener; only running while aiControlEnabled is on.
    private var commandServer: CommandServer!

    // MARK: App-global tuning (the control surface edits these; bound in the UI)

    var transportMode: TransportMode = .walk {
        didSet { Task { await syncEngineSpeeds() } }
    }
    var customSpeedKmh: Double = 15.0 {
        didSet { Task { await syncEngineSpeeds() } }
    }
    var speedMultiplier: Double = 1.0
    // Loop playback. Session-scoped like speedMultiplier; count 0 = infinite.
    // Engine-wide config, so it applies to every play entry point (planned
    // routes, direct travel, wander, recording replays).
    var loopMode: NavigationEngine.LoopMode = .off {
        didSet { pushLoopConfig() }
    }
    var loopCount: Int = 0 {
        didSet { pushLoopConfig() }
    }

    var preventsIdleSleep: Bool {
        sessions.contains { $0.simState.preventsIdleSleep }
    }

    var keepMacAwake: Bool {
        didSet {
            guard oldValue != keepMacAwake else { return }
            defaults.set(keepMacAwake, forKey: "keepMacAwake")
            for session in sessions {
                Task { await session.sim.setKeepMacAwake(keepMacAwake) }
            }
        }
    }

    // Realism
    var noiseSigmaMeters: Double = 5.0 {
        didSet {
            let sigma = noiseSigmaMeters
            for s in sessions {
                Task { await s.sim.updateNoiseSigma(sigma) }
            }
        }
    }

    // Launch behavior (epic 005). The position is always saved; this only
    // gates whether the next launch restores it or starts empty.
    var restoreLastSimulatedLocation: Bool {
        didSet { SimulatedPositionPersistence.setRestoreOnLaunch(restoreLastSimulatedLocation, in: defaults) }
    }

    // AI control (epic 019). Off by default — gates the Unix-socket command
    // server entirely, so there's no attack surface until the user opts in.
    // Persisted so the choice survives relaunch; the didSet starts/stops the
    // server live when toggled in Settings.
    var aiControlEnabled: Bool {
        didSet {
            guard aiControlEnabled != oldValue else { return }
            defaults.set(aiControlEnabled, forKey: "aiControlEnabled")
            if aiControlEnabled {
                commandServer.start()
                addLog("AI control enabled.")
            } else {
                commandServer.stop()
                addLog("AI control disabled.")
            }
        }
    }

    // Auto-reconnect (epic 043). On by default; off reproduces the manual
    // reconnect behavior for users who prefer to press Connect themselves. Each
    // session reads it at the moment a loss or wake would start recovery.
    var autoReconnectEnabled: Bool {
        didSet {
            guard autoReconnectEnabled != oldValue else { return }
            defaults.set(autoReconnectEnabled, forKey: Self.autoReconnectEnabledKey)
        }
    }
    nonisolated static let autoReconnectEnabledKey = "autoReconnectEnabled"

    // MARK: App-global services & libraries

    let discovery: DeviceDiscoveryService
    // App-global tunnel broker (epic 012): one privileged `tunneld` for all
    // devices, one auth prompt per session. Sessions resolve their RSD endpoint
    // through it on connect; torn down only at app quit.
    let tunnelBroker: TunnelBroker
    // One tunnel/daemon attempt at a time, for every session (epic 043). The
    // live one wraps the shared broker + a DaemonBridge; tests inject a fake so
    // retry timing is provable with no tunnel, daemon, or admin prompt.
    let connectionAttempter: any DeviceConnectionAttempter
    let recordingsLibrary: RecordingsLibrary
    let savedRoutes: SavedRoutesStore
    let savedWaypointsStore: SavedWaypointsStore

    var savedWaypoints: [SavedWaypoint] {
        savedWaypointsStore.waypoints
    }

    // Set when a saved location/route is selected; consumed by MapArea to pan
    // and frame the map on it (#53). See MapFocusRequest.
    var mapFocus: MapFocusRequest?

    // Standalone place search for direct location entry (epic 027, #42),
    // independent of the route From/To searches. Selecting a result teleports
    // the red dot rather than filling a route slot. App-global because it
    // targets the selected session's position, like teleport.
    let placeSearch = LocationSearch()
    private let searchResultResolver: @MainActor (LocationSearch, MKLocalSearchCompletion) async -> CLLocationCoordinate2D?
    private let coordinateWriter: @MainActor (String) -> Void

    // Routing kernel (D4). Swappable behind the protocol; MapKit today. Stateless
    // and shared across sessions (the MapKit throttle is per-process, not
    // per-route).
    let router: any RoutingService

    // Log
    var logMessages: [String] = []
    var showLogSheet = false

    // Wander sheet
    var showWanderSheet = false
    var pendingWanderCenter: CLLocationCoordinate2D?

    private var didSweepStaleDaemons = false
    private let shouldSweepStaleDaemons: Bool

    var effectiveBaseSpeedMPS: Double {
        let kmh = transportMode.fixedSpeedKmh ?? max(0.1, customSpeedKmh)
        return kmh / 3.6
    }

    var effectiveDirectionsTransportType: MKDirectionsTransportType {
        if transportMode == .custom {
            return customSpeedKmh >= 20 ? .automobile : .walking
        }
        return transportMode.directionsTransportType
    }

    init(
        defaults: UserDefaults = AppProcessConfiguration.current.defaults,
        runtimePaths: AppRuntimePaths = AppProcessConfiguration.current.runtimePaths,
        monotonicTime: MonotonicTimeSource = .continuous,
        simulationMonotonicTime: MonotonicTimeSource? = nil,
        connectionAttempter: (any DeviceConnectionAttempter)? = nil,
        notifications: SessionNotifications? = nil,
        discovery: DeviceDiscoveryService = DeviceDiscoveryService(),
        router: any RoutingService = MapKitRoutingService(),
        searchResultResolver: @escaping @MainActor (LocationSearch, MKLocalSearchCompletion) async -> CLLocationCoordinate2D? = { search, completion in
            await search.resolve(completion)
        },
        coordinateWriter: @escaping @MainActor (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    ) {
        self.defaults = defaults
        self.runtimePaths = runtimePaths
        self.notifications = notifications ?? SessionNotifications(defaults: defaults)
        #if DEBUG
        self.monotonicTime = UITestSupport.reconnecting
            ? UITestSupport.parkedRecoveryTime : monotonicTime
        #else
        self.monotonicTime = monotonicTime
        #endif
        self.simulationMonotonicTime = simulationMonotonicTime ?? monotonicTime
        self.discovery = discovery
        self.router = router
        self.searchResultResolver = searchResultResolver
        self.coordinateWriter = coordinateWriter
        let tunnelBroker = TunnelBroker(controlDirectory: runtimePaths.tunnelControlDirectory)
        self.tunnelBroker = tunnelBroker
        self.connectionAttempter = connectionAttempter
            ?? (LiveDeviceConnectionAttempter(tunnelBroker: tunnelBroker) as any DeviceConnectionAttempter)
        self.shouldSweepStaleDaemons = connectionAttempter == nil
        self.recordingsLibrary = RecordingsLibrary(baseURL: runtimePaths.recordingsDirectory)
        self.savedRoutes = SavedRoutesStore(baseURL: runtimePaths.savedRoutesDirectory)
        self.savedWaypointsStore = SavedWaypointsStore(defaults: defaults)
        self.restoreLastSimulatedLocation = SimulatedPositionPersistence.restoreOnLaunch(in: defaults)
        self.keepMacAwake = defaults.object(forKey: "keepMacAwake") as? Bool ?? true
        self.aiControlEnabled = defaults.bool(forKey: "aiControlEnabled")
        // Absent key = on: the policy is the default, and a never-written
        // UserDefaults.bool would silently read as off.
        self.autoReconnectEnabled = defaults.object(forKey: Self.autoReconnectEnabledKey) == nil
            ? true
            : defaults.bool(forKey: Self.autoReconnectEnabledKey)

        // Build the first (unbound) session before anything reads selectedSession
        // or the tuning didSets fan out. selectedSessionID isn't Optional, so it
        // must be seeded here from the session we just made.
        let first = DeviceSession(manager: self)
        self.notifications.app = self
        self.sessions = [first]
        self.selectedSessionID = first.id
        self.commandServer = CommandServer(appState: self, socketURL: runtimePaths.aiSocketURL)

        let storedCustom = defaults.double(forKey: "customSpeedKmh")
        self.customSpeedKmh = storedCustom > 0 ? storedCustom : 15.0

        if defaults.object(forKey: "noiseSigmaMeters") != nil {
            self.noiseSigmaMeters = defaults.double(forKey: "noiseSigmaMeters")
        }

        if let raw = defaults.string(forKey: "transportMode"),
           let mode = TransportMode(rawValue: raw) {
            self.transportMode = mode
        }
        // didSets don't fire for in-init assignments, so seed the engine
        // explicitly (base speed is also re-pushed on connect).
        let initialSigma = noiseSigmaMeters
        Task { await first.sim.updateNoiseSigma(initialSigma) }

        // System sleep tears down the DVT session unconditionally (Apple's
        // design). Release every connection cleanly so the UI doesn't claim any
        // device is still connected after wake; an armed session then recovers
        // on wake under the same auto-reconnect policy as any other drop
        // (epic 043).
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.notifications.sleeping = true
                for s in self.sessions {
                    await s.handleSystemSleep()
                }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.notifications.sleeping = false
                for s in self.sessions {
                    s.handleSystemWake()
                }
            }
        }

        do {
            try savedWaypointsStore.load()
        } catch {
            addLog("Could not load saved locations: \(error.localizedDescription)")
        }
        recordingsLibrary.loadIndex()
        savedRoutes.load()

        // The aiControlEnabled didSet doesn't fire for the in-init default, so
        // start the server explicitly when the persisted choice is on. start()
        // unlink()s any stale socket from a prior crash before binding.
        if aiControlEnabled {
            commandServer.start()
        }

        // Seed the red dot from the last session (display only — emit()
        // reaches no backend until connect; attach() broadcasts it then).
        // Bypasses the UI teleport's isConnected guard deliberately.
        if restoreLastSimulatedLocation {
            let restored = SimulatedPositionPersistence.load(from: defaults)
                ?? SimulatedPositionPersistence.defaultCoordinate
            Task { await first.sim.teleport(to: restored) }
        }

        // Arm the selected session's joystick now (the selectedSessionID didSet
        // doesn't fire for the in-init assignment above). Joystick steers the
        // local red dot whether or not a device is connected, so it's armed from
        // launch rather than waiting for the first connect.
        syncActiveJoystick()

        #if DEBUG
        if UITestSupport.openWander {
            pendingWanderCenter = CLLocationCoordinate2D(latitude: 25.0339, longitude: 121.5645)
            showWanderSheet = true
        }
        UITestSupport.configureFixture(self)
        #endif
    }

    // MARK: - Tuning relays

    func persistTuning() {
        defaults.set(customSpeedKmh, forKey: "customSpeedKmh")
        defaults.set(noiseSigmaMeters, forKey: "noiseSigmaMeters")
        defaults.set(transportMode.rawValue, forKey: "transportMode")
    }

    func persistSelectedSimulatedPositionNow() {
        selectedSession.simState.persistPositionNow()
    }

    // App-global tuning fans out to every session's engine — the $-bound controls
    // are shared, so a change applies to all connected devices, not just the
    // selected one.
    private func syncEngineSpeeds() async {
        let speed = effectiveBaseSpeedMPS
        for s in sessions {
            await s.sim.updateBaseSpeed(speed)
        }
    }

    private func pushLoopConfig() {
        let mode = loopMode
        let count = loopCount
        for s in sessions {
            Task { await s.sim.updateLoop(mode: mode, count: count) }
        }
    }

    // MARK: - Session collection management

    // Colors map the markers/routes/swatches of each session on the shared map
    // and in the switcher. Indexed by the session's position; wraps past the
    // palette (the practical ceiling is a few devices, well within it).
    static let sessionPalette: [Color] = [.red, .blue, .green, .orange, .purple, .teal, .pink, .indigo]

    func color(for session: DeviceSession) -> Color {
        guard let idx = sessions.firstIndex(where: { $0.id == session.id }) else { return .red }
        return Self.sessionPalette[idx % Self.sessionPalette.count]
    }

    // Append a fresh unbound slot and select it, so the sidebar shows its device
    // picker.
    func addSession() {
        let s = DeviceSession(manager: self)
        sessions.append(s)
        seedTuning(into: s)
        selectedSessionID = s.id
    }

    // Seed a freshly created session's engine with the current app-global tuning,
    // so it behaves identically to the existing sessions before its first connect.
    // (Base speed is also re-pushed on connect; noise σ and loop have no
    // connect-time hook, so without this a session added after the user changed
    // them would diverge.)
    private func seedTuning(into s: DeviceSession) {
        let sigma = noiseSigmaMeters
        let speed = effectiveBaseSpeedMPS
        let mode = loopMode
        let count = loopCount
        Task {
            await s.sim.updateNoiseSigma(sigma)
            await s.sim.updateBaseSpeed(speed)
            await s.sim.updateLoop(mode: mode, count: count)
        }
    }

    // Remove a slot (disconnecting it first). The collection never empties: if
    // this was the last session, leave a fresh unbound one in its place. If the
    // removed session was selected, fall back to the first remaining session.
    func removeSession(_ session: DeviceSession) {
        // shutdown(), not disconnect(): the sim engine now runs for the session's
        // whole life, so a removed slot must stop its loops or they leak.
        Task { await session.shutdown() }
        sessions.removeAll { $0.id == session.id }
        if sessions.isEmpty {
            sessions = [DeviceSession(manager: self)]
        }
        if !sessions.contains(where: { $0.id == selectedSessionID }) {
            selectedSessionID = sessions[0].id
        }
        syncActiveJoystick()
    }

    // Keep exactly the selected session's joystick armed, so the one physical
    // controller / WASD / virtual stick drives one red dot. Armed regardless of
    // connection — the joystick steers the local position whether or not a device
    // is mirroring it. Called on selection change and after every connect/disconnect.
    // A disarmed engine still reads the controller in its tick but contributes no
    // velocity, so non-selected devices never move from joystick input.
    func syncActiveJoystick() {
        for s in sessions {
            s.setJoystickArmed(s.id == selectedSessionID)
        }
    }

    // MARK: - Per-device forwards (UI reads/calls AppState; we resolve the selected session)

    var simState: SimulationStateBridge { selectedSession.simState }
    var connectionStatus: ConnectionStatus { selectedSession.connectionStatus }
    // The selected session's friendly name, but only while it is actually
    // connected — nil otherwise so status surfaces never show a stale name
    // (epic 026). Single source of truth for the connected name shown in the
    // menu bar and sidebar; tracks the active session under multi-device.
    var connectedDeviceName: String? {
        selectedSession.connectionStatus.isConnected ? selectedSession.deviceName : nil
    }
    var isCalculatingRoute: Bool { selectedSession.isCalculatingRoute }
    var routeCoordinates: [CLLocationCoordinate2D] {
        get { selectedSession.routeCoordinates }
        set { selectedSession.routeCoordinates = newValue }
    }
    var fromSearch: LocationSearch { selectedSession.fromSearch }
    var toSearch: LocationSearch { selectedSession.toSearch }
    var fromCoordinate: CLLocationCoordinate2D? {
        get { selectedSession.fromCoordinate }
        set { selectedSession.fromCoordinate = newValue }
    }
    var toCoordinate: CLLocationCoordinate2D? {
        get { selectedSession.toCoordinate }
        set { selectedSession.toCoordinate = newValue }
    }
    var stops: [RouteStop] {
        get { selectedSession.stops }
        set { selectedSession.stops = newValue }
    }
    var canCalculateRoute: Bool { selectedSession.canCalculateRoute }

    func connect() async {
        await selectedSession.connect()
        syncActiveJoystick()
    }
    func disconnect() async {
        await selectedSession.disconnect()
        syncActiveJoystick()
    }
    // Cancel retry on the selected session's recovery window (epic 043).
    func cancelRetry() { selectedSession.cancelRetry() }

    // Quit cleanup: stop the AI command socket (unlinks ai.sock) before the
    // device disconnects, so a leftover socket node isn't left behind at quit.
    // stop() is idempotent, so this is safe whether or not AI control was on.
    // Every connected session is disconnected (sleep/quit tears down all DVT
    // sessions), then the shared broker is torn down last — the daemons'
    // QUIT/CLEAR need the tunnel still alive.
    func prepareForQuit() async {
        notifications.stop()
        commandServer.stop()
        for s in sessions {
            await s.shutdown()
        }
        tunnelBroker.stop()
    }
    func teleport(to coordinate: CLLocationCoordinate2D) { selectedSession.teleport(to: coordinate) }
    func clearLocation() async { await selectedSession.clearLocation() }

    // MARK: - Direct location entry (epic 027)

    // Resolve a searched place and teleport the red dot there (#42), framing it
    // on the map like a selected saved location. Independent of the route From/To
    // fields — it consumes no route slot. Not connection-gated: teleport moves
    // the local dot and a connected device mirrors it (epic 028).
    func goToSearchResult(_ completion: MKLocalSearchCompletion) async {
        placeSearch.select(completion)
        guard let coord = await resolveSearchResult(completion, in: placeSearch) else {
            addLog("Couldn't resolve “\(completion.title)”.")
            return
        }
        mapFocus = MapFocusRequest(region: MapRegionMath.region(around: coord))
        selectedSession.teleport(to: coord)
    }

    // Teleport the red dot to a typed decimal-degree coordinate (#52); frames it
    // on the map. The caller parses via CoordinateFormat, so this takes a
    // resolved coordinate.
    func goToCoordinate(_ coordinate: CLLocationCoordinate2D) {
        mapFocus = MapFocusRequest(region: MapRegionMath.region(around: coordinate))
        selectedSession.teleport(to: coordinate)
    }

    // Copy a coordinate to the clipboard as a paste-able "lat, lon" string (#52).
    func copyCoordinate(_ coordinate: CLLocationCoordinate2D) {
        let text = CoordinateFormat.string(from: coordinate)
        coordinateWriter(text)
        addLog("Copied coordinate: \(text)")
    }

    func resolveSearchResult(
        _ completion: MKLocalSearchCompletion,
        in search: LocationSearch
    ) async -> CLLocationCoordinate2D? {
        await searchResultResolver(search, completion)
    }
    func selectFrom(_ completion: MKLocalSearchCompletion) async { await selectedSession.selectFrom(completion) }
    func useCurrentLocationAsFrom() { selectedSession.useCurrentLocationAsFrom() }
    func selectTo(_ completion: MKLocalSearchCompletion) async { await selectedSession.selectTo(completion) }
    func addStop() { selectedSession.addStop() }
    func removeStop(id: UUID) { selectedSession.removeStop(id: id) }
    func selectStop(id: UUID, completion: MKLocalSearchCompletion) async { await selectedSession.selectStop(id: id, completion: completion) }
    func moveStop(fromOffsets: IndexSet, toOffset: Int) { selectedSession.moveStop(fromOffsets: fromOffsets, toOffset: toOffset) }
    func calculateRoute() async { await selectedSession.calculateRoute() }
    func travelDirectly(to dest: CLLocationCoordinate2D) { selectedSession.travelDirectly(to: dest) }
    func appendDirectly(to dest: CLLocationCoordinate2D) async { await selectedSession.appendDirectly(to: dest) }
    func appendRoute(to dest: CLLocationCoordinate2D) async { await selectedSession.appendRoute(to: dest) }
    func routeFromCurrent(to dest: CLLocationCoordinate2D) async { await selectedSession.routeFromCurrent(to: dest) }
    func wanderNearby(center: CLLocationCoordinate2D, radius: Double, duration: TimeInterval) async {
        await selectedSession.wanderNearby(center: center, radius: radius, duration: duration)
    }
    func sweepArea(center: CLLocationCoordinate2D, halfSideMeters: Double, laneSpacingMeters: Double) async {
        await selectedSession.sweepArea(
            center: center, halfSideMeters: halfSideMeters, laneSpacingMeters: laneSpacingMeters
        )
    }
    func loadDrawnRoute(_ coords: [CLLocationCoordinate2D]) async { await selectedSession.loadDrawnRoute(coords) }
    func startPlayback() { selectedSession.startPlayback() }
    func pausePlayback() { selectedSession.pausePlayback() }
    func resumePlayback() { selectedSession.resumePlayback() }
    func stopPlayback() { selectedSession.stopPlayback() }
    func beginPlaybackScrub() { selectedSession.beginPlaybackScrub() }
    func scrubPlayback(toProgress progress: Double) { selectedSession.scrubPlayback(toProgress: progress) }
    func seekPlayback(toProgress progress: Double) { selectedSession.seekPlayback(toProgress: progress) }
    func endPlaybackScrub() { selectedSession.endPlaybackScrub() }
    func rejoinRoute() { selectedSession.rejoinRoute() }
    func updateStickInput(x: Float, y: Float) { selectedSession.updateStickInput(x: x, y: y) }
    func pressDirection(_ direction: JoystickEngine.Direction) { selectedSession.pressDirection(direction) }
    func releaseDirection(_ direction: JoystickEngine.Direction) { selectedSession.releaseDirection(direction) }
    func importGPX() { selectedSession.importGPX() }
    func exportGPX() { selectedSession.exportGPX() }
    func toggleRecording() { selectedSession.toggleRecording() }
    func replayRecording(_ recording: RecordingsLibrary.Session) { selectedSession.replayRecording(recording) }

    // MARK: - AI command dispatch (epic 019)

    // The single entry point the AI command server calls for every command. It
    // is the *same* facade the GUI uses — it forwards to the session/AppState
    // methods the buttons call, so every coordinate still passes the
    // SimulationActor.emit() chokepoint (noise + recording). It never reads
    // selectedDeviceUDID: device-scoped commands resolve their target by the
    // UDID they carry, matched against the connected session.
    //
    // Returns a CommandResponse rather than throwing — a bad UDID or a
    // not-connected device is an expected, machine-readable outcome the agent
    // must be able to branch on, not an exception that drops the connection.
    func dispatch(_ command: Command) async -> CommandResponse {
        // Ensure discovery has run so DEVICES isn't empty and the unknown-vs-not-
        // connected labeling is accurate even in windowless mode, where the GUI
        // device picker may never have triggered a scan. DEVICES forces a fresh
        // scan (hot-plug); other verbs only need a one-time populate.
        if case .devices = command {
            await discovery.scan()
        } else if !discovery.hasScanned {
            await discovery.scan()
        }
        switch command {
        case .devices:
            return CommandResponse.success(devicesDocument())
        case .status:
            return CommandResponse.success(statusDocument())

        case .teleport(let udid, let lat, let lon):
            return resolvingConnected(udid) { session in
                let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                session.teleport(to: coord)
                return CommandResponse.success()
            }

        case .route(let udid, let coordinates):
            return await resolvingConnectedAsync(udid) { session in
                guard coordinates.count >= 2 else {
                    return CommandResponse.failure(code: "bad_route", message: "route needs at least two coordinates")
                }
                let coords = coordinates.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                }
                // loadDrawnRoute is the existing "load these coords, no autoplay"
                // path; PLAY is a separate command. It already logs and pushes
                // through the same loadRoute the GUI uses.
                await session.loadDrawnRoute(coords)
                return CommandResponse.success()
            }

        case .play(let udid):
            return resolvingConnected(udid) { session in
                guard !session.routeCoordinates.isEmpty else {
                    return CommandResponse.failure(code: "no_route", message: "no route loaded to play")
                }
                guard session.canPlayRoute else {
                    return CommandResponse.failure(code: "no_route", message: "the loaded route has no length to play")
                }
                session.startPlayback()
                return CommandResponse.success()
            }

        case .pause(let udid):
            return resolvingConnected(udid) { session in
                session.pausePlayback()
                return CommandResponse.success()
            }

        case .stop(let udid):
            return resolvingConnected(udid) { session in
                session.stopPlayback()
                return CommandResponse.success()
            }

        case .seek(let udid, let progress):
            return resolvingConnected(udid) { session in
                let clamped = min(max(progress, 0), 1)
                session.seekPlayback(toProgress: clamped)
                return CommandResponse.success()
            }

        case .clear(let udid):
            return await resolvingConnectedAsync(udid) { session in
                await session.clearLocation()
                return CommandResponse.success()
            }

        case .connect(let udid):
            guard discovery.devices.contains(where: { $0.udid == udid }) else {
                return CommandResponse.failure(code: "unknown_device",
                    message: "no discovered device with UDID \(udid) (try DEVICES)")
            }
            if connectedSession(udid) != nil {
                return CommandResponse.success(.object(["state": .string("connected"), "udid": .string(udid)]))
            }
            // Connecting triggers the admin (sudo) prompt + tunnel + daemon —
            // human-gated and slower than the socket's dispatch timeout — so kick
            // it off and acknowledge immediately; the agent polls STATUS for the
            // realized state (this device's entry: state connecting → connected/
            // error). Find-or-make a slot for the device; never touch the GUI's
            // selected session (AI is a command source, not a focus owner).
            let target = sessionForConnecting(udid: udid)
            target.selectedDeviceUDID = udid
            Task { await connectSession(target) }
            return CommandResponse.success(.object(["state": .string("connecting"), "udid": .string(udid)]))

        case .disconnect(let udid):
            guard let session = connectedSession(udid) else {
                return CommandResponse.failure(code: "not_connected",
                    message: "device \(udid) is not connected")
            }
            await session.disconnect()
            syncActiveJoystick()
            return CommandResponse.success(.object(["state": .string("disconnected"), "udid": .string(udid)]))
        }
    }

    // The connected session bound to this UDID, or nil. This is the structural
    // routing key: a UDID-scoped command reaches exactly the session that owns
    // the UDID, and each session forwards only to its own private DaemonBridge —
    // so a command for device A can never move device B. Liveness comes from the
    // status, not connectedUDID alone (an unexpected drop flips the status before
    // the disconnect() forwarder nils connectedUDID).
    private func connectedSession(_ udid: String) -> DeviceSession? {
        sessions.first { $0.connectedUDID == udid && $0.connectionStatus.isConnected }
    }

    // Resolves the target for a device-scoped command and runs `body` with that
    // session only if the UDID names a connected session. Distinguishes "unknown
    // device" from "known but not connected" so the agent gets an actionable
    // error — and so a command for device A can never fall through onto device B.
    private func resolvingConnected(_ udid: String, _ body: (DeviceSession) -> CommandResponse) -> CommandResponse {
        if let session = connectedSession(udid) {
            return body(session)
        }
        return notConnectedOrUnknown(udid)
    }

    private func resolvingConnectedAsync(_ udid: String, _ body: (DeviceSession) async -> CommandResponse) async -> CommandResponse {
        if let session = connectedSession(udid) {
            return await body(session)
        }
        return notConnectedOrUnknown(udid)
    }

    private func notConnectedOrUnknown(_ udid: String) -> CommandResponse {
        let known = discovery.devices.contains { $0.udid == udid }
            || sessions.contains { $0.connectedUDID == udid || $0.selectedDeviceUDID == udid }
        return known
            ? CommandResponse.failure(code: "not_connected", message: "device \(udid) is not connected")
            : CommandResponse.failure(code: "unknown_device", message: "no device with UDID \(udid)")
    }

    // Find a slot to connect this UDID through: reuse one already targeting or
    // bound to it, else a spare idle/unbound slot, else append a fresh one.
    // Never changes selectedSessionID — AI connect must not steal GUI focus.
    private func sessionForConnecting(udid: String) -> DeviceSession {
        if let s = sessions.first(where: { $0.selectedDeviceUDID == udid || $0.connectedUDID == udid }) {
            return s
        }
        if let spare = sessions.first(where: { !$0.connectionStatus.isConnected && $0.selectedDeviceUDID == nil }) {
            return spare
        }
        let s = DeviceSession(manager: self)
        sessions.append(s)
        seedTuning(into: s)
        return s
    }

    private func connectSession(_ session: DeviceSession) async {
        await session.connect()
        syncActiveJoystick()
    }

    // One all-devices document with explicit per-device connection state, so a
    // "running-but-not-connected" condition is unambiguous and machine-readable
    // (epic 019). Built from discovery plus every connected session; each
    // device's simulation read-state comes from its session's MainActor bridge.
    private func statusDocument() -> JSONValue {
        var entries: [JSONValue] = []
        var seen = Set<String>()

        for device in discovery.devices {
            seen.insert(device.udid)
            entries.append(deviceStatusEntry(udid: device.udid, name: device.name))
        }
        // A connected device may be absent from the last discovery snapshot;
        // surface every session's device regardless so live state is never hidden.
        for s in sessions {
            if let udid = s.connectedUDID, !seen.contains(udid) {
                seen.insert(udid)
                entries.append(deviceStatusEntry(udid: udid, name: s.deviceName))
            }
        }

        return .object([
            "protocol": .int(AIProtocol.version),
            "connection": connectionStateObject(),
            "devices": .array(entries)
        ])
    }

    // The selected session's connection lifecycle (back-compat top-level view).
    // Per-device lifecycle lives in each device entry's `state`, so an agent that
    // CONNECTed a non-selected device polls that device's entry, not this.
    private func connectionStateObject() -> JSONValue {
        let session = selectedSession
        var fields: [String: JSONValue] = ["state": .string(connectionStateString(session.connectionStatus))]
        if let udid = session.connectedUDID ?? session.selectedDeviceUDID { fields["udid"] = .string(udid) }
        if case .error(let message) = session.connectionStatus { fields["error"] = .string(message) }
        addRecoveryFields(&fields, for: session.connectionStatus)
        return .object(fields)
    }

    private func connectionStateString(_ status: ConnectionStatus) -> String {
        switch status {
        case .disconnected: return "disconnected"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .reconnecting: return "reconnecting"
        case .cancellingRetry: return "cancelling"
        case .error: return "error"
        }
    }

    // While auto-reconnect is running, an agent polling STATUS can see which
    // numbered attempt is pending, mirroring the sidebar's "n/10".
    private func addRecoveryFields(_ fields: inout [String: JSONValue], for status: ConnectionStatus) {
        if case .reconnecting(let attempt, let maxAttempts) = status {
            fields["attempt"] = .int(attempt)
            fields["maxAttempts"] = .int(maxAttempts)
        }
    }

    private func deviceStatusEntry(udid: String, name: String?) -> JSONValue {
        // The slot handling this device: the one connected to it, else one
        // targeting it (e.g. mid-connect). Lets the entry report a per-device
        // connection lifecycle the agent can poll after CONNECT <udid>.
        let slot = sessions.first { $0.connectedUDID == udid }
            ?? sessions.first { $0.selectedDeviceUDID == udid }
        let isConnected = slot?.connectedUDID == udid && (slot?.connectionStatus.isConnected ?? false)

        var fields: [String: JSONValue] = [
            "udid": .string(udid),
            "connected": .bool(isConnected)
        ]
        if let name {
            fields["name"] = .string(name)
        } else if let n = slot?.deviceName {
            fields["name"] = .string(n)
        }
        if let slot {
            fields["state"] = .string(connectionStateString(slot.connectionStatus))
            if case .error(let message) = slot.connectionStatus { fields["error"] = .string(message) }
            addRecoveryFields(&fields, for: slot.connectionStatus)
        }
        if isConnected, let slot {
            let s = slot.simState
            fields["playback"] = .string(playbackStateString(s.navigationPlaybackState))
            fields["progress"] = .double(s.navigationProgress)
            fields["recording"] = .bool(s.isRecording)
            fields["hasRoute"] = .bool(!slot.routeCoordinates.isEmpty)
            if let coord = s.simulatedCoordinate {
                fields["latitude"] = .double(coord.latitude)
                fields["longitude"] = .double(coord.longitude)
            }
        }
        return .object(fields)
    }

    private func devicesDocument() -> JSONValue {
        var entries: [JSONValue] = []
        var seen = Set<String>()
        for device in discovery.devices {
            seen.insert(device.udid)
            entries.append(.object([
                "udid": .string(device.udid),
                "name": .string(device.name),
                "connection": .string(device.connectionType.rawValue),
                "connected": .bool(connectedSession(device.udid) != nil)
            ]))
        }
        // Surface any connected device absent from the discovery snapshot,
        // mirroring statusDocument so DEVICES never hides it.
        for s in sessions {
            if let udid = s.connectedUDID, !seen.contains(udid) {
                seen.insert(udid)
                var fields: [String: JSONValue] = [
                    "udid": .string(udid),
                    "connected": .bool(s.connectionStatus.isConnected)
                ]
                if let n = s.deviceName { fields["name"] = .string(n) }
                entries.append(.object(fields))
            }
        }
        return .object([
            "protocol": .int(AIProtocol.version),
            "devices": .array(entries)
        ])
    }

    private func playbackStateString(_ state: NavigationEngine.PlaybackState) -> String {
        switch state {
        case .idle: return "idle"
        case .playing: return "playing"
        case .paused: return "paused"
        }
    }

    // MARK: - Saved Locations (app-global library; reaches into the active session)

    func saveCurrentLocation(name: String) {
        guard let coord = selectedSession.simState.simulatedCoordinate else { return }
        let waypoint = SavedWaypoint(name: name, latitude: coord.latitude, longitude: coord.longitude)
        do {
            try savedWaypointsStore.save(waypoint)
            addLog("Saved location: \(name)")
        } catch {
            addLog("Save failed: \(error.localizedDescription)")
        }
    }

    func deleteWaypoint(_ waypoint: SavedWaypoint) {
        do {
            try savedWaypointsStore.delete(waypoint)
        } catch {
            addLog("Delete failed: \(error.localizedDescription)")
        }
    }

    func renameWaypoint(_ waypoint: SavedWaypoint, to newName: String) {
        do {
            try savedWaypointsStore.rename(waypoint, to: newName)
        } catch {
            addLog("Rename failed: \(error.localizedDescription)")
        }
    }

    // Selecting a saved location frames it on the map (#53) and, when connected,
    // teleports the device to it — the pre-029 tap behavior, kept additive so the
    // map also moves even while disconnected (saved sections render disconnected).
    func teleportToWaypoint(_ waypoint: SavedWaypoint) {
        mapFocus = MapFocusRequest(region: MapRegionMath.region(around: waypoint.coordinate))
        selectedSession.teleport(to: waypoint.coordinate)
    }

    // MARK: - Saved-location grouping & ordering (epic 029)

    // Folder names in use, alphabetized. Derived from the items themselves —
    // an empty folder doesn't persist on its own (start-simple; see epic 029).
    var savedLocationCategories: [String] {
        Set(savedWaypoints.compactMap(\.category)).sorted()
    }

    func setWaypointCategory(_ category: String?, for waypoint: SavedWaypoint) {
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try savedWaypointsStore.setCategory((trimmed?.isEmpty ?? true) ? nil : trimmed, for: waypoint)
        } catch {
            addLog("Category update failed: \(error.localizedDescription)")
        }
    }

    // Reorder differences carry stable item IDs, so periodic parent-view updates
    // cannot invalidate section-relative offsets while a drag is in flight.
    func moveWaypoints(
        inCategory category: String?,
        movingIDs: [SavedWaypoint.ID],
        before destinationID: SavedWaypoint.ID?
    ) {
        do {
            try savedWaypointsStore.move(
                inCategory: category,
                movingIDs: movingIDs,
                before: destinationID
            )
        } catch {
            addLog("Reorder failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Recording library

    func exportRecording(_ recording: RecordingsLibrary.Session) {
        guard let src = recording.fileURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gpx") ?? .xml]
        panel.nameFieldStringValue = src.lastPathComponent

        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: src, to: dest)
            addLog("Exported recording to \(dest.lastPathComponent)")
        } catch {
            addLog("Export failed: \(error.localizedDescription)")
        }
    }

    func deleteRecording(_ recording: RecordingsLibrary.Session) {
        recordingsLibrary.delete(recording)
    }

    // MARK: - Saved Routes (app-global library; reaches into the active session)

    func saveCurrentRoute(name: String, source: String = "calculated", sourceDetail: String? = nil) {
        let session = selectedSession
        guard !session.routeCoordinates.isEmpty else {
            addLog("No route to save.")
            return
        }
        // Capture the planner inputs only when this route came from the planner;
        // direct/recorded/imported sources have no editable inputs to round-trip.
        let plannerFrom: SavedRoute.NamedCoord? = source == "calculated"
            ? session.fromCoordinate.map { SavedRoute.NamedCoord(lat: $0.latitude, lon: $0.longitude, label: session.fromSearch.query) }
            : nil
        let plannerTo: SavedRoute.NamedCoord? = source == "calculated"
            ? session.toCoordinate.map { SavedRoute.NamedCoord(lat: $0.latitude, lon: $0.longitude, label: session.toSearch.query) }
            : nil
        let plannerStops: [SavedRoute.NamedCoord]? = source == "calculated"
            ? session.stops.compactMap { stop in
                stop.coordinate.map { SavedRoute.NamedCoord(lat: $0.latitude, lon: $0.longitude, label: stop.search.query) }
            }
            : nil
        let route = SavedRoute(
            id: UUID(),
            name: name,
            createdAt: Date(),
            transportModeRaw: transportMode.rawValue,
            customSpeedKmh: transportMode == .custom ? customSpeedKmh : nil,
            coordinates: session.routeCoordinates.map { .init(lat: $0.latitude, lon: $0.longitude) },
            source: source,
            sourceDetail: sourceDetail,
            fromWaypoint: plannerFrom,
            toWaypoint: plannerTo,
            stopWaypoints: plannerStops
        )
        do {
            try savedRoutes.save(route)
            addLog("Saved route: \(name)")
        } catch {
            addLog("Save failed: \(error.localizedDescription)")
        }
    }

    func loadSavedRoute(_ route: SavedRoute, autoPlay: Bool = false) {
        let session = selectedSession
        let coords = route.clCoordinates
        guard !coords.isEmpty else { return }

        // Frame the whole route on the map when it's selected (#53).
        if let region = MapRegionMath.boundingRegion(coords) {
            mapFocus = MapFocusRequest(region: region)
        }

        transportMode = route.transportMode
        if let custom = route.customSpeedKmh {
            customSpeedKmh = custom
        }

        // Restore planner inputs so the loaded route is re-editable. Older
        // saved routes (and non-"calculated" sources) have nil here; in that
        // case clear the planner so stale fields don't linger from whatever
        // the user was planning before.
        if let f = route.fromWaypoint {
            session.fromCoordinate = CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon)
            session.fromSearch.setQuery(f.label ?? "")
        } else {
            session.fromCoordinate = nil
            session.fromSearch.setQuery("")
        }
        if let t = route.toWaypoint {
            session.toCoordinate = CLLocationCoordinate2D(latitude: t.lat, longitude: t.lon)
            session.toSearch.setQuery(t.label ?? "")
        } else {
            session.toCoordinate = nil
            session.toSearch.setQuery("")
        }
        session.stops = (route.stopWaypoints ?? []).map { saved in
            let s = RouteStop()
            s.coordinate = CLLocationCoordinate2D(latitude: saved.lat, longitude: saved.lon)
            s.search.setQuery(saved.label ?? "")
            return s
        }

        session.routeCoordinates = coords
        let speed = effectiveBaseSpeedMPS
        let mult = speedMultiplier
        let shouldPlay = autoPlay && session.connectionStatus.isConnected
        addLog("Loaded route: \(route.name)")
        Task {
            await session.sim.loadRoute(coordinates: coords, baseSpeed: speed, resetStart: true)
            if shouldPlay {
                await session.sim.play(multiplier: mult)
            }
        }
    }

    func deleteSavedRoute(_ route: SavedRoute) {
        savedRoutes.delete(route)
    }

    // MARK: - Saved-route grouping & ordering (epic 029)

    // Folder names in use across saved routes, alphabetized (see the
    // savedLocationCategories note — folders are derived, not free-standing).
    var savedRouteCategories: [String] {
        Set(savedRoutes.routes.compactMap(\.category)).sorted()
    }

    func setRouteCategory(_ category: String?, for route: SavedRoute) {
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        savedRoutes.setCategory((trimmed?.isEmpty ?? true) ? nil : trimmed, for: route)
    }

    func moveRoutes(
        inCategory category: String?,
        movingIDs: [SavedRoute.ID],
        before destinationID: SavedRoute.ID?
    ) {
        savedRoutes.move(inCategory: category, movingIDs: movingIDs, before: destinationID)
    }

    func renameSavedRoute(_ route: SavedRoute, to newName: String) {
        var renamed = route
        renamed.name = newName
        do {
            // save() overwrites the same <id>.json, so this is an in-place rename.
            try savedRoutes.save(renamed)
        } catch {
            addLog("Rename failed: \(error.localizedDescription)")
        }
    }

    func saveRecordingAsRoute(_ recording: RecordingsLibrary.Session, name: String) {
        let coords = recording.points.map { SavedRoute.Coord(lat: $0.latitude, lon: $0.longitude) }
        let route = SavedRoute(
            id: UUID(),
            name: name,
            createdAt: Date(),
            transportModeRaw: transportMode.rawValue,
            customSpeedKmh: transportMode == .custom ? customSpeedKmh : nil,
            coordinates: coords,
            source: "recorded",
            sourceDetail: recording.id.uuidString,
            fromWaypoint: nil,
            toWaypoint: nil,
            stopWaypoints: nil
        )
        do {
            try savedRoutes.save(route)
            addLog("Saved recording as route: \(name)")
        } catch {
            addLog("Save failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Daemon orphan sweep

    // First connect per session sweeps any orphan tm_daemon.py left over from
    // a prior host-app crash (parent watcher catches most, but isn't instant).
    func sweepStaleDaemonsIfNeeded() {
        // An injected attempt never starts a real daemon. Its tests must not
        // inspect or terminate a daemon owned by the user's live app.
        guard shouldSweepStaleDaemons else { return }
        guard !didSweepStaleDaemons else { return }
        didSweepStaleDaemons = true
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        task.arguments = ["-f", "tm_daemon.py"]
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            // pkill missing is harmless; log and continue.
            addLog("Stale-daemon sweep skipped: \(error.localizedDescription)")
        }
    }

    // MARK: - Private

    // MARK: - Internal

    var transportLabel: String {
        if transportMode == .custom {
            return String(format: "Custom %.0f km/h", customSpeedKmh)
        }
        return transportMode.rawValue
    }

    func addLog(_ message: String) {
        let ts = Date().formatted(date: .omitted, time: .standard)
        logMessages.append("[\(ts)] \(message)")
    }
}
