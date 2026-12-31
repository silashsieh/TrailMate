import SwiftUI
import MapKit

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        @Bindable var importer = appState.libraryImport

        NavigationSplitView {
            SidebarView()
                .dropDestination(for: URL.self) { urls, _ in
                    let files = urls.filter { $0.isFileURL && ["trailmate", "gpx"].contains($0.pathExtension.lowercased()) }
                    guard !files.isEmpty else { return false }
                    importer.open(files)
                    return true
                }
        } detail: {
            MapArea()
        }
        .navigationTitle("TrailMate")
        .sheet(item: $importer.preview, onDismiss: importer.openNext) { preview in
            LibraryPreviewView(preview: preview, importer: importer)
        }
        .alert("Can’t Open File", isPresented: Binding(
            get: { importer.errorMessage != nil },
            set: { if !$0 { importer.errorMessage = nil; importer.openNext() } }
        )) {
            Button("OK") {}
        } message: {
            Text(verbatim: importer.errorMessage ?? "")
        }
        .sheet(isPresented: $appState.showLogSheet) {
            LogSheet()
        }
        .sheet(isPresented: $appState.showWanderSheet) {
            WanderSheet()
        }
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    @Environment(AppState.self) private var appState
    @State private var showSaveRouteAlert = false
    @State private var routeName = ""
    // The live log occupies space it rarely earns; start collapsed and remember
    // the user's choice across launches. (The full-log sheet stays the deep view.)
    @AppStorage("sidebarLogExpanded") private var logExpanded = false

    // Normally the persisted choice; under the --uitest-expand-log hook, forced
    // open so the smoke suite can assert the section's contents without
    // depending on the persisted (collapsed-by-default) state.
    private var logExpansion: Binding<Bool> {
        #if DEBUG
        if UITestSupport.expandLog { return .constant(true) }
        #endif
        return $logExpanded
    }

    var body: some View {
        GeometryReader { space in
            VStack(spacing: 0) {
                PinnedDevices(maxHeight: space.size.height * 0.46)
                Divider()
                controls
            }
        }
        .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        .alert("Save Route", isPresented: $showSaveRouteAlert) {
            TextField("Name", text: $routeName)
            Button("Save") {
                let name = routeName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                appState.saveCurrentRoute(name: name)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var controls: some View {
        List {
            // Direct location entry (epic 027): search a place or type a
            // coordinate to teleport the red dot, independent of route endpoints.
            DirectLocationSection()

            // Both sections drive the local red dot, with or without a device
            // attached (the device mirrors it once connected), so neither is
            // gated on connection.
            RouteSection {
                routeName = ""
                showSaveRouteAlert = true
            }
            JoystickSection()

            if !appState.savedWaypoints.isEmpty || appState.simState.simulatedCoordinate != nil {
                SavedLocationsSection()
            }

            if !appState.savedRoutes.routes.isEmpty {
                SavedRoutesSection()
            }

            if !appState.recordingsLibrary.recordings.isEmpty {
                RecordingsSection()
            }

            // Live log, collapsed by default (epic 025). A DisclosureGroup keeps
            // an always-visible disclosure triangle next to the "Log" label, so
            // it's obvious the section opens (a collapsed `Section` only reveals
            // its control on hover). The @AppStorage binding persists the choice.
            DisclosureGroup("Log", isExpanded: logExpansion) {
                if appState.logMessages.isEmpty {
                    Text("No activity yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(appState.logMessages.suffix(20).enumerated()), id: \.offset) { _, msg in
                        Text(msg)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                }
                Button("View Full Log") {
                    appState.showLogSheet = true
                }
                .disabled(appState.logMessages.isEmpty)
            }
        }
    }
}

// Use the same native sidebar rows in both panes. Only the device pane
// sizes to content, leaving the majority of a short window to the controls.
private struct PinnedDevices: View {
    @Environment(AppState.self) private var appState
    let maxHeight: CGFloat
    @State private var lastRowBottom: CGFloat = 0
    @State private var scrollOffset: CGFloat = 0

    private let indicatorHeight: CGFloat = 26
    private let sleepHint: LocalizedStringKey =
        "Only idle sleep is prevented. Closing the lid or choosing Sleep still puts your Mac to sleep."

    var body: some View {
        let awake = appState.preventsIdleSleep
        // A native list reports at least its viewport height, even when
        // Connect has just replaced a tall picker with a single button.
        // Measure the last control plus its bottom inset. Convert to content
        // coordinates so the toolbar, scrolling and rubber-band motion cancel.
        let height = lastRowBottom + scrollOffset + 12 + (awake ? indicatorHeight : 0)
        VStack(spacing: 0) {
            deviceList
            if awake {
                Label("Keeping Mac awake", systemImage: "cup.and.saucer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 25)
                    .frame(height: indicatorHeight)
                    .help(sleepHint)
                    .accessibilityHint(sleepHint)
                    .accessibilityIdentifier("devices.awake")
            }
        }
        .coordinateSpace(name: "devicePane")
        .frame(height: lastRowBottom <= 0 ? maxHeight : min(height, maxHeight))
    }

    private var deviceList: some View {
        List {
            Section("Devices") {
                deviceRows
                    // Match the disclosure gutter reserved by Log below.
                    // Inset only the contents, leaving selection full width.
                    .padding(.leading, 9)
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            scrollOffset = offset
        }
    }

    @ViewBuilder
    private var deviceRows: some View {
        // The switcher: one compact row per session, tap to select which
        // device the control surface (route/playback/joystick) + map
        // planning target. Add Device appends a slot.
        ForEach(appState.sessions) { session in
            DeviceSwitcherRow(session: session)
        }
        Button {
            appState.addSession()
        } label: {
            Label("Add Device", systemImage: "plus")
        }

        // Connection controls for the *selected* session. The row above
        // shows its status; this is the action surface.
        if !appState.connectionStatus.isConnected && !appState.connectionStatus.isRecovering {
            DevicePickerArea()
        }
        lastControl
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named("devicePane")).maxY
            } action: { bottom in
                lastRowBottom = bottom
            }
    }

    @ViewBuilder
    private var lastControl: some View {
        if appState.connectionStatus.isConnected {
            Button("Disconnect") {
                Task { await appState.disconnect() }
            }
        } else if appState.connectionStatus.isRecovering {
            // Auto-reconnect (epic 043): the same action surface, now
            // reading Cancel retry with the attempt shown beside it.
            ReconnectControls()
        } else {
            ConnectionButton()
        }
    }
}

// MARK: - Route Controls

private struct RouteSection: View {
    @Environment(AppState.self) private var appState
    let onSaveRoute: () -> Void

    var body: some View {
        @Bindable var appState = appState

        Section("Route") {
            HStack(alignment: .top, spacing: 8) {
                SearchField(
                    label: "From",
                    search: appState.fromSearch,
                    onSelect: { completion in
                        Task { await appState.selectFrom(completion) }
                    }
                )
                .frame(maxWidth: .infinity)

                Button {
                    appState.useCurrentLocationAsFrom()
                } label: {
                    Image(systemName: "location.fill")
                }
                .buttonStyle(.borderless)
                .padding(.top, 6)
                .help("Use current location")
                .disabled(appState.simState.simulatedCoordinate == nil)
            }

            ForEach(Array(appState.stops.enumerated()), id: \.element.id) { index, stop in
                StopRow(index: index, stop: stop)
            }

            if appState.fromCoordinate != nil && appState.toCoordinate != nil {
                Button {
                    appState.addStop()
                } label: {
                    Label("Add Stop", systemImage: "plus.circle")
                }
            }

            SearchField(
                label: "To",
                search: appState.toSearch,
                onSelect: { completion in
                    Task { await appState.selectTo(completion) }
                }
            )

            if appState.stops.count > 10 {
                Text("Apple Maps may throttle routes with this many stops.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            TransportSpeedPicker()

            Button {
                Task { await appState.calculateRoute() }
            } label: {
                HStack {
                    if appState.isCalculatingRoute {
                        ProgressView().controlSize(.small)
                    }
                    Text("Calculate Route")
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(!appState.canCalculateRoute)

            Divider()

            HStack {
                Button("Import GPX") {
                    appState.importGPX()
                }
                if !appState.routeCoordinates.isEmpty {
                    Button("Export GPX") {
                        appState.exportGPX()
                    }
                }
            }
        }

        if !appState.routeCoordinates.isEmpty {
            Section("Playback") {
                SpeedPicker(speedMultiplier: $appState.speedMultiplier)
                LoopPicker()
                PlaybackControls()
                PlaybackProgress()
                Button("Save Route…", action: onSaveRoute)
                    .buttonStyle(.borderless)
            }
        }
    }
}

private struct TransportSpeedPicker: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        VStack(alignment: .leading, spacing: 6) {
            Picker("Transport", selection: $appState.transportMode) {
                ForEach(TransportMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: appState.transportMode) { _, _ in
                appState.persistTuning()
            }

            if appState.transportMode == .custom {
                HStack {
                    Text("km/h")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        "km/h",
                        value: $appState.customSpeedKmh,
                        format: .number.precision(.fractionLength(0...1))
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 80)
                    .onSubmit { appState.persistTuning() }
                    Stepper("", value: $appState.customSpeedKmh, in: 1...300, step: 1)
                        .labelsHidden()
                        .onChange(of: appState.customSpeedKmh) { _, _ in
                            appState.persistTuning()
                        }
                    Spacer()
                }
            }
        }
    }
}

private struct SearchField: View {
    let label: LocalizedStringKey
    let search: LocationSearch
    let onSelect: (MKLocalSearchCompletion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(label, text: Binding(
                get: { search.query },
                set: { search.updateQuery($0) }
            ))
            .textFieldStyle(.roundedBorder)

            if !search.suggestions.isEmpty {
                ForEach(Array(search.suggestions.prefix(4).enumerated()), id: \.offset) { _, suggestion in
                    Button {
                        onSelect(suggestion)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.title)
                                .font(.callout)
                            if !suggestion.subtitle.isEmpty {
                                Text(suggestion.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Direct location entry (epic 027)

// Search a place or type a coordinate to teleport the red dot, independent of
// the route From/To fields (#42, #52). Selecting a search result or submitting
// a coordinate teleports directly — it consumes no route slot — and a copy
// affordance puts the current position on the clipboard. Nothing here gates on
// a connection: teleport drives the local dot, mirrored by a device when one is
// attached (epic 028).
private struct DirectLocationSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Section("Go to Location") {
            // Tapping a result goes straight there (it is the "Go here"
            // affordance), unlike the route fields where selection just fills
            // the slot.
            SearchField(
                label: "Search for a place",
                search: appState.placeSearch,
                onSelect: { completion in
                    Task { await appState.goToSearchResult(completion) }
                }
            )

            CoordinateEntryField()

            if let coord = appState.simState.simulatedCoordinate {
                Button {
                    appState.copyCoordinate(coord)
                } label: {
                    Label("Copy Current Coordinate", systemImage: "doc.on.doc")
                }
            }
        }
    }
}

// Decimal-degree "lat, lon" entry that teleports on submit (#52). The Go button
// and Return both commit; the button disables until the text parses, and a
// short hint appears after a failed parse.
private struct CoordinateEntryField: View {
    @Environment(AppState.self) private var appState
    @State private var text = ""
    @State private var showHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                TextField("lat, lon", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { go() }

                Button("Go") { go() }
                    .disabled(CoordinateFormat.parse(text) == nil)
            }

            if showHint {
                Text("Enter decimal degrees, e.g. 25.0330, 121.5654")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func go() {
        guard let coord = CoordinateFormat.parse(text) else {
            showHint = true
            return
        }
        showHint = false
        appState.goToCoordinate(coord)
    }
}

private struct StopRow: View {
    let index: Int
    let stop: RouteStop
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            SearchField(
                label: "Stop \(index + 1)",
                search: stop.search,
                onSelect: { completion in
                    Task { await appState.selectStop(id: stop.id, completion: completion) }
                }
            )
            .frame(maxWidth: .infinity)

            Button(role: .destructive) {
                appState.removeStop(id: stop.id)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .padding(.top, 6)
        }
    }
}

private struct SpeedPicker: View {
    @Binding var speedMultiplier: Double

    private let speeds: [(String, Double)] = [
        ("1×", 1), ("5×", 5), ("10×", 10), ("100×", 100)
    ]

    var body: some View {
        HStack {
            Text("Speed")
            Spacer()
            ForEach(speeds, id: \.1) { label, value in
                Button(label) { speedMultiplier = value }
                    .buttonStyle(.bordered)
                    .tint(speedMultiplier == value ? .accentColor : .secondary)
                    .controlSize(.small)
            }
        }
    }
}

private struct LoopPicker: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        VStack(alignment: .leading, spacing: 6) {
            Picker("Loop", selection: $appState.loopMode) {
                Text("Off").tag(NavigationEngine.LoopMode.off)
                Text("Restart").tag(NavigationEngine.LoopMode.restart)
                Text("Ping-Pong").tag(NavigationEngine.LoopMode.pingPong)
            }
            .pickerStyle(.segmented)

            if appState.loopMode != .off {
                Stepper(value: $appState.loopCount, in: 0...99) {
                    HStack {
                        Text(appState.loopMode == .pingPong ? "Round trips" : "Passes")
                        Spacer()
                        Text(appState.loopCount == 0 ? "∞" : "\(appState.loopCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct PlaybackControls: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack {
            switch appState.simState.navigationPlaybackState {
            case .idle:
                Button {
                    appState.startPlayback()
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
            case .playing:
                Button {
                    appState.pausePlayback()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .frame(maxWidth: .infinity)
                }
            case .paused:
                Button {
                    appState.resumePlayback()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
            }

            Button(role: .destructive) {
                appState.stopPlayback()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .disabled(appState.simState.navigationPlaybackState == .idle)
        }
    }
}

private struct PlaybackProgress: View {
    @Environment(AppState.self) private var appState
    // Non-nil while a scrub gesture is in flight: the thumb tracks the pointer
    // locally instead of fighting the actor's snapshot pushes. The released
    // value is what gets applied, so it must survive until onEditingChanged
    // reports the drag ended.
    @State private var scrubValue: Double?
    @State private var isDragging = false

    var body: some View {
        let sim = appState.simState
        VStack(alignment: .leading, spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubValue ?? sim.navigationProgress },
                    set: { newValue in
                        if isDragging {
                            scrubValue = newValue
                            appState.scrubPlayback(toProgress: newValue)
                        } else {
                            // Value change outside a drag (keyboard arrows, or
                            // a track click that outran onEditingChanged) —
                            // apply as a one-shot seek.
                            appState.seekPlayback(toProgress: newValue)
                        }
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    isDragging = editing
                    if editing {
                        appState.beginPlaybackScrub()
                    } else {
                        if let released = scrubValue {
                            appState.seekPlayback(toProgress: released)
                        } else {
                            // Click with no value change — just release the hold.
                            appState.endPlaybackScrub()
                        }
                        scrubValue = nil
                    }
                }
            )
            .accessibilityLabel("Playback position")
            HStack {
                Text(formatDistance(sim.navigationElapsedDistance))
                Spacer()
                Text(remainingTimeLabel)
                    .monospacedDigit()
                Spacer()
                Text(formatDistance(sim.navigationTotalDistance))
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if appState.loopMode != .off && sim.navigationPlaybackState != .idle {
                Text("Loop \(sim.navigationCompletedLoops + 1) of \(appState.loopCount == 0 ? "∞" : "\(appState.loopCount)")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.simState.routeDeviationMeters > 5 {
                HStack {
                    Label("Off-route: \(appState.simState.routeDeviationMeters, specifier: "%.0f") m",
                          systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Rejoin") {
                        appState.rejoinRoute()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters >= 1000 {
            return String(format: String(localized: "%.1f km"), meters / 1000)
        }
        return String(format: String(localized: "%.0f m"), meters)
    }

    private var remainingTimeLabel: String {
        let sim = appState.simState
        let remainingMeters = max(0, sim.navigationTotalDistance - sim.navigationElapsedDistance)
        let effectiveSpeed = appState.effectiveBaseSpeedMPS * appState.speedMultiplier
        guard effectiveSpeed > 0 else { return "--:--:--" }
        let total = Int((remainingMeters / effectiveSpeed).rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return String(format: String(localized: "%02d:%02d:%02d left"), hours, minutes, secs)
    }
}

// MARK: - Joystick Controls

private struct JoystickSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Section("Joystick") {
            HStack {
                if let name = appState.simState.joystickControllerName {
                    Label(name, systemImage: "gamecontroller.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("No controller — use WASD or virtual stick", systemImage: "gamecontroller")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }
}

// MARK: - Saved Locations

// List flattens both sets of sections. A matching folder name must not
// let it reuse the rows from the other library.
private enum SavedFolder: Hashable {
    case locations(String)
    case routes(String)

    var name: String {
        switch self {
        case .locations(let name), .routes(let name): name
        }
    }
}

private struct SavedLocationsSection: View {
    @Environment(AppState.self) private var appState
    @State private var showSaveAlert = false
    @State private var waypointName = ""

    var body: some View {
        // Ungrouped waypoints sit under the main header, next to Save Current
        // Location; each user-defined folder gets its own section below. A
        // stable-ID drop commits directly to the store; the row context menu
        // remains the only way to move an item between folders. (epic 039)
        let ungrouped = appState.savedWaypoints.filter { $0.category == nil }
        let canSave = appState.simState.simulatedCoordinate != nil
        if !ungrouped.isEmpty || canSave {
            Section("Saved Locations") {
                ForEach(ungrouped) { waypoint in
                    SavedLocationRow(waypoint: waypoint)
                        .draggable(SavedItemDragPayload.waypoint(waypoint.id))
                        .accessibilityIdentifier("saved-waypoint-\(waypoint.id.uuidString)")
                }
                .dropDestination(for: String.self) { payloads, destination in
                    moveWaypoints(payloads, to: destination, in: ungrouped, category: nil)
                }

                if canSave {
                    Button("Save Current Location") {
                        waypointName = ""
                        showSaveAlert = true
                    }
                    .alert("Save Location", isPresented: $showSaveAlert) {
                        TextField("Name", text: $waypointName)
                        Button("Save") {
                            guard !waypointName.isEmpty else { return }
                            appState.saveCurrentLocation(name: waypointName)
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                }
            }
        }

        ForEach(appState.savedLocationCategories.map(SavedFolder.locations), id: \.self) { folder in
            let category = folder.name
            let members = appState.savedWaypoints.filter { $0.category == category }
            Section {
                ForEach(members) { waypoint in
                    SavedLocationRow(waypoint: waypoint)
                        .draggable(SavedItemDragPayload.waypoint(waypoint.id))
                        .accessibilityIdentifier("saved-waypoint-\(waypoint.id.uuidString)")
                }
                .dropDestination(for: String.self) { payloads, destination in
                    let waypoints = appState.savedWaypoints.filter { $0.category == category }
                    moveWaypoints(payloads, to: destination, in: waypoints, category: category)
                }
            } header: {
                Text(verbatim: category)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .contextMenu {
                        LibraryExportMenu(file: LibraryFile(folder: category, items: members.map(LibraryItem.location)))
                    }
            }
        }
    }

    private func moveWaypoints(
        _ payloads: [String],
        to destination: Int,
        in waypoints: [SavedWaypoint],
        category: String?
    ) {
        let movingIDs = payloads.compactMap(SavedItemDragPayload.waypointID)
        guard movingIDs.count == payloads.count else { return }
        let destinationID = waypoints.indices.contains(destination) ? waypoints[destination].id : nil
        appState.moveWaypoints(inCategory: category, movingIDs: movingIDs, before: destinationID)
    }
}

private struct SavedLocationRow: View {
    let waypoint: SavedWaypoint
    @Environment(AppState.self) private var appState
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""
    @FocusState private var nameFieldIsFocused: Bool

    var body: some View {
        Group {
            if isRenaming {
                VStack(alignment: .leading) {
                    TextField("Name", text: $draftName)
                        .font(.callout)
                        .focused($nameFieldIsFocused)
                        .onSubmit { commitRename() }
                        .onExitCommand { isRenaming = false }
                        .onAppear { nameFieldIsFocused = true }
                    Text(coordinateText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button {
                    appState.teleportToWaypoint(waypoint)
                } label: {
                    VStack(alignment: .leading) {
                        Text(waypoint.name)
                            .font(.callout)
                        Text(coordinateText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        // Click-away commits, like Finder. onSubmit clears isRenaming before the
        // field resigns focus, so an Enter-commit doesn't also commit here.
        .onChange(of: nameFieldIsFocused) { _, focused in
            if !focused && isRenaming { commitRename() }
        }
        .contextMenu {
            LibraryExportMenu(file: LibraryFile(items: [.location(waypoint)]))
            Divider()
            Button("Rename") { beginRename() }
            CategoryMenu(
                categories: appState.savedLocationCategories,
                current: waypoint.category,
                assign: { appState.setWaypointCategory($0, for: waypoint) },
                newCategory: { newCategoryName = ""; showNewCategoryAlert = true }
            )
            Button("Delete", role: .destructive) {
                appState.deleteWaypoint(waypoint)
            }
        }
        .alert("New Category", isPresented: $showNewCategoryAlert) {
            TextField("Category", text: $newCategoryName)
            Button("Create") {
                appState.setWaypointCategory(newCategoryName, for: waypoint)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var coordinateText: String {
        String(format: "%.4f, %.4f", waypoint.latitude, waypoint.longitude)
    }

    private func beginRename() {
        draftName = waypoint.name
        isRenaming = true
    }

    private func commitRename() {
        isRenaming = false
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name cancels the rename, like Finder.
        guard !trimmed.isEmpty, trimmed != waypoint.name else { return }
        appState.renameWaypoint(waypoint, to: trimmed)
    }
}

// Shared "Category" submenu for saved-item context menus (epic 029): assign the
// item to an existing folder (the current one checkmarked), spin up a new
// folder, or clear the assignment.
private struct CategoryMenu: View {
    let categories: [String]
    let current: String?
    let assign: (String?) -> Void
    let newCategory: () -> Void

    var body: some View {
        Menu("Category") {
            ForEach(categories, id: \.self) { category in
                Button {
                    assign(category)
                } label: {
                    if category == current {
                        Label(category, systemImage: "checkmark")
                    } else {
                        Text(category)
                    }
                }
            }
            if !categories.isEmpty {
                Divider()
            }
            Button("New Category…") { newCategory() }
            if current != nil {
                Button("Remove from Category") { assign(nil) }
            }
        }
    }
}

// MARK: - Saved Routes

private struct SavedRoutesSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        // Ungrouped routes under the main header; one section per folder below.
        // No Save button here (routes are saved from the Route section), so skip
        // the header entirely when everything is filed away. (epic 029)
        let ungrouped = appState.savedRoutes.routes.filter { $0.category == nil }
        if !ungrouped.isEmpty {
            Section("Saved Routes") {
                ForEach(ungrouped) { route in
                    SavedRouteRow(route: route)
                        .draggable(SavedItemDragPayload.route(route.id))
                        .accessibilityIdentifier("saved-route-\(route.id.uuidString)")
                }
                .dropDestination(for: String.self) { payloads, destination in
                    moveRoutes(payloads, to: destination, in: ungrouped, category: nil)
                }
            }
        }

        ForEach(appState.savedRouteCategories.map(SavedFolder.routes), id: \.self) { folder in
            let category = folder.name
            let members = appState.savedRoutes.routes.filter { $0.category == category }
            Section {
                ForEach(members) { route in
                    SavedRouteRow(route: route)
                        .draggable(SavedItemDragPayload.route(route.id))
                        .accessibilityIdentifier("saved-route-\(route.id.uuidString)")
                }
                .dropDestination(for: String.self) { payloads, destination in
                    let routes = appState.savedRoutes.routes.filter { $0.category == category }
                    moveRoutes(payloads, to: destination, in: routes, category: category)
                }
            } header: {
                Text(verbatim: category)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .contextMenu {
                        LibraryExportMenu(file: LibraryFile(folder: category, items: members.map(LibraryItem.route)))
                    }
            }
        }
    }

    private func moveRoutes(
        _ payloads: [String],
        to destination: Int,
        in routes: [SavedRoute],
        category: String?
    ) {
        let movingIDs = payloads.compactMap(SavedItemDragPayload.routeID)
        guard movingIDs.count == payloads.count else { return }
        let destinationID = routes.indices.contains(destination) ? routes[destination].id : nil
        appState.moveRoutes(inCategory: category, movingIDs: movingIDs, before: destinationID)
    }
}

private struct SavedRouteRow: View {
    let route: SavedRoute
    @Environment(AppState.self) private var appState
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""
    @FocusState private var nameFieldIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRenaming {
                TextField("Name", text: $draftName)
                    .font(.callout)
                    .focused($nameFieldIsFocused)
                    .onSubmit { commitRename() }
                    .onExitCommand { isRenaming = false }
                    .onAppear { nameFieldIsFocused = true }
            } else {
                Text(route.name)
                    .font(.callout)
            }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isRenaming else { return }
            appState.loadSavedRoute(route, autoPlay: false)
        }
        // Click-away commits, like Finder. onSubmit clears isRenaming before the
        // field resigns focus, so an Enter-commit doesn't also commit here.
        .onChange(of: nameFieldIsFocused) { _, focused in
            if !focused && isRenaming { commitRename() }
        }
        .contextMenu {
            Button("Load") { appState.loadSavedRoute(route, autoPlay: false) }
            Button("Replay") { appState.loadSavedRoute(route, autoPlay: true) }
            LibraryExportMenu(file: LibraryFile(items: [.route(route)]))
            Divider()
            Button("Rename") { beginRename() }
            CategoryMenu(
                categories: appState.savedRouteCategories,
                current: route.category,
                assign: { appState.setRouteCategory($0, for: route) },
                newCategory: { newCategoryName = ""; showNewCategoryAlert = true }
            )
            Button("Delete", role: .destructive) { appState.deleteSavedRoute(route) }
        }
        .alert("New Category", isPresented: $showNewCategoryAlert) {
            TextField("Category", text: $newCategoryName)
            Button("Create") {
                appState.setRouteCategory(newCategoryName, for: route)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func beginRename() {
        draftName = route.name
        isRenaming = true
    }

    private func commitRename() {
        isRenaming = false
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name cancels the rename, like Finder.
        guard !trimmed.isEmpty, trimmed != route.name else { return }
        appState.renameSavedRoute(route, to: trimmed)
    }

    private var detail: String {
        let dist = route.distanceMeters
        let distStr = dist >= 1000
            ? String(format: String(localized: "%.2f km"), dist / 1000)
            : String(format: String(localized: "%.0f m"), dist)
        return String(localized: "\(route.transportMode.displayName) · \(distStr) · \(route.coordinates.count) pts")
    }
}

// MARK: - Recordings

private struct RecordingsSection: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Section("Recordings") {
            ForEach(appState.recordingsLibrary.recordings) { session in
                RecordingRow(session: session)
            }
        }
    }
}

private struct RecordingRow: View {
    let session: RecordingsLibrary.Session
    @Environment(AppState.self) private var appState
    @State private var showSaveRoutePrompt = false
    @State private var routeName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.callout)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.replayRecording(session)
        }
        .contextMenu {
            Button("Replay") { appState.replayRecording(session) }
            Button("Save as Route…") {
                routeName = session.startedAt.formatted(date: .abbreviated, time: .shortened)
                showSaveRoutePrompt = true
            }
            Button("Export…") { appState.exportRecording(session) }
            Button("Delete", role: .destructive) { appState.deleteRecording(session) }
        }
        .alert("Save as Route", isPresented: $showSaveRoutePrompt) {
            TextField("Name", text: $routeName)
            Button("Save") {
                guard !routeName.isEmpty else { return }
                appState.saveRecordingAsRoute(session, name: routeName)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var detail: String {
        let dist = session.distanceMeters
        let distStr = dist >= 1000
            ? String(format: String(localized: "%.2f km"), dist / 1000)
            : String(format: String(localized: "%.0f m"), dist)
        let totalSec = Int(session.duration.rounded())
        let minutes = totalSec / 60
        let seconds = totalSec % 60
        return String(localized: "\(session.points.count) pts · \(distStr) · \(minutes)m \(seconds)s")
    }
}

// MARK: - Log Sheet

private struct LogSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Log")
                    .font(.headline)
                Spacer()
                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(appState.logMessages.joined(separator: "\n"), forType: .string)
                }
                Button("Clear") {
                    appState.logMessages.removeAll()
                }
                Button("Close") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(appState.logMessages.enumerated()), id: \.offset) { _, msg in
                        Text(msg)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
        .frame(minWidth: 500, minHeight: 300)
    }
}

// MARK: - Wander Sheet

private struct WanderSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    enum RadiusChoice: Hashable { case fixed(Double), custom }
    enum DurationChoice: Hashable { case fixed(TimeInterval), custom }

    @State private var mode: WanderMode
    @State private var radiusChoice: RadiusChoice
    @State private var customRadiusText: String
    @State private var durationChoice: DurationChoice
    @State private var customDurationText: String
    @State private var laneSpacingText: String

    // Numeric so the unit suffix can be a localizable label ("%lld m" /
    // "%lld min") rendered inline, rather than a baked-in English string.
    private static let radiusOptions: [Double] = [250, 500, 750]
    private static let durationOptions: [TimeInterval] = [30 * 60, 60 * 60, 120 * 60]

    // Each open restores the last persisted selection (epic 018); the sheet
    // is created per presentation, so init is the restore point. Mode is part
    // of that: reopening lands in whichever mode was used last.
    init() {
        _mode = State(initialValue: WanderPresetPersistence.mode)
        _radiusChoice = State(initialValue: WanderPresetPersistence.radiusIsCustom
            ? .custom : .fixed(WanderPresetPersistence.radiusMeters))
        _customRadiusText = State(initialValue: Self.format(WanderPresetPersistence.customRadiusMeters))
        _durationChoice = State(initialValue: WanderPresetPersistence.durationIsCustom
            ? .custom : .fixed(WanderPresetPersistence.durationSeconds))
        _customDurationText = State(initialValue: Self.format(WanderPresetPersistence.customDurationMinutes))
        _laneSpacingText = State(initialValue: Self.format(WanderPresetPersistence.laneSpacingMeters))
    }

    // The magnitude bound keeps Int(value) from trapping if an absurd custom
    // value (e.g. "1e300") was ever persisted — show it raw instead.
    private static func format(_ value: Double) -> String {
        value == value.rounded() && value.magnitude < 1e15 ? String(Int(value)) : String(value)
    }

    private static let customRadiusRange: ClosedRange<Double> = 50...2000
    private static let customDurationRange: ClosedRange<Double> = 5...240
    private static let laneSpacingRange: ClosedRange<Double> = 10...500

    // Slider ↔ text bindings: the text field stays the source of truth — it
    // feeds persistence and resolution — and the slider is a view over it.
    // Typed values outside the slider range stay valid; the knob just pins
    // to the nearest end until the slider is dragged.
    private var customRadiusSlider: Binding<Double> {
        Binding {
            Double(customRadiusText.trimmingCharacters(in: .whitespaces))
                ?? WanderPresetPersistence.defaultCustomRadiusMeters
        } set: { customRadiusText = Self.format($0) }
    }

    private var customDurationSlider: Binding<Double> {
        Binding {
            Double(customDurationText.trimmingCharacters(in: .whitespaces))
                ?? WanderPresetPersistence.defaultCustomDurationMinutes
        } set: { customDurationText = Self.format($0) }
    }

    private var laneSpacingSlider: Binding<Double> {
        Binding {
            Double(laneSpacingText.trimmingCharacters(in: .whitespaces))
                ?? WanderPresetPersistence.defaultLaneSpacingMeters
        } set: { laneSpacingText = Self.format($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Wander nearby")
                    .font(.headline)
                Spacer()
                Button("Close") { dismiss() }
            }

            if let center = appState.pendingWanderCenter {
                HStack(spacing: 6) {
                    Image(systemName: "mappin.and.ellipse")
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.5f, %.5f", center.latitude, center.longitude))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            // Two peer ways to generate a route from the same point and radius,
            // so the mode sits above them as a segmented control rather than
            // reading as a third preset row.
            Picker("Mode", selection: $mode) {
                Text("Random").tag(WanderMode.random)
                Text("Sweeping").tag(WanderMode.sweeping)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("wander.mode")

            VStack(alignment: .leading, spacing: 6) {
                Text("Radius").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(Self.radiusOptions, id: \.self) { meters in
                        ChoiceButton(
                            label: "\(Int(meters)) m",
                            isSelected: radiusChoice == .fixed(meters),
                            accessibilityID: "wander.radius.\(Int(meters))"
                        ) { radiusChoice = .fixed(meters) }
                    }
                    ChoiceButton(
                        label: "Custom",
                        isSelected: radiusChoice == .custom,
                        accessibilityID: "wander.radius.custom"
                    ) { radiusChoice = .custom }
                }
                if radiusChoice == .custom {
                    HStack(spacing: 8) {
                        Slider(value: customRadiusSlider, in: Self.customRadiusRange, step: 50)
                        TextField("meters", text: $customRadiusText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Text("m").foregroundStyle(.secondary)
                    }
                }
                // Radius is the center-to-edge half-side when sweeping, which is
                // easy to misread as a corner distance — so spell the square out.
                if let sweep = sweepResult, let radius = resolvedRadius {
                    Text(String(format: String(localized: "Square side %.0f m · %d lanes"),
                                radius * 2, sweep.laneCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if mode == .random {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Duration").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(Self.durationOptions, id: \.self) { seconds in
                            ChoiceButton(
                                label: "\(Int(seconds / 60)) min",
                                isSelected: durationChoice == .fixed(seconds),
                                accessibilityID: "wander.duration.\(Int(seconds / 60))"
                            ) { durationChoice = .fixed(seconds) }
                        }
                        ChoiceButton(
                            label: "Custom",
                            isSelected: durationChoice == .custom,
                            accessibilityID: "wander.duration.custom"
                        ) { durationChoice = .custom }
                    }
                    if durationChoice == .custom {
                        HStack(spacing: 8) {
                            Slider(value: customDurationSlider, in: Self.customDurationRange, step: 5)
                            TextField("minutes", text: $customDurationText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                            Text("min").foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // No duration control when sweeping: the square and the lane spacing
            // fix the route, so its length — and therefore its time — is derived,
            // not chosen.
            if mode == .sweeping {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lane spacing").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Slider(value: laneSpacingSlider, in: Self.laneSpacingRange, step: 5)
                        TextField("meters", text: $laneSpacingText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                            .accessibilityIdentifier("wander.sweep.spacing")
                        Text("m").foregroundStyle(.secondary)
                    }
                }
            }

            Text(previewText)
                .font(.callout)
                .foregroundStyle(previewIsWarning ? Color.orange : Color.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Start") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canStart)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        // Persist every change, not just Start — quitting with the sheet open
        // must still restore the selection on relaunch. Custom text is only
        // recorded once it parses to a positive number, so a half-typed value
        // never clobbers the last good one.
        .onChange(of: mode) { _, choice in
            WanderPresetPersistence.mode = choice
        }
        .onChange(of: radiusChoice) { _, choice in
            switch choice {
            case .fixed(let m):
                WanderPresetPersistence.radiusIsCustom = false
                WanderPresetPersistence.radiusMeters = m
            case .custom:
                WanderPresetPersistence.radiusIsCustom = true
            }
        }
        .onChange(of: customRadiusText) { _, text in
            // .isFinite: Double("1e999") parses to +inf, which must not persist.
            if let m = Double(text.trimmingCharacters(in: .whitespaces)), m > 0, m.isFinite {
                WanderPresetPersistence.customRadiusMeters = m
            }
        }
        .onChange(of: durationChoice) { _, choice in
            switch choice {
            case .fixed(let s):
                WanderPresetPersistence.durationIsCustom = false
                WanderPresetPersistence.durationSeconds = s
            case .custom:
                WanderPresetPersistence.durationIsCustom = true
            }
        }
        .onChange(of: customDurationText) { _, text in
            if let mins = Double(text.trimmingCharacters(in: .whitespaces)), mins > 0, mins.isFinite {
                WanderPresetPersistence.customDurationMinutes = mins
            }
        }
        .onChange(of: laneSpacingText) { _, text in
            if let m = Double(text.trimmingCharacters(in: .whitespaces)), m > 0, m.isFinite {
                WanderPresetPersistence.laneSpacingMeters = m
            }
        }
    }

    private var resolvedRadius: Double? {
        switch radiusChoice {
        case .fixed(let m): m
        case .custom: Double(customRadiusText.trimmingCharacters(in: .whitespaces))
        }
    }

    private var resolvedDuration: TimeInterval? {
        switch durationChoice {
        case .fixed(let s):
            return s
        case .custom:
            guard let mins = Double(customDurationText.trimmingCharacters(in: .whitespaces)) else { return nil }
            return mins * 60
        }
    }

    private var resolvedSpacing: Double? {
        Double(laneSpacingText.trimmingCharacters(in: .whitespaces))
    }

    // Sweeping geometry is pure arithmetic and bounded by the builder's point
    // cap, so the sheet builds the real route to preview it: the distance and
    // time shown are measured off the very coordinates Start hands to the
    // engine. nil means there's nothing to preview yet (not an error).
    private var sweepPreview: Result<CoverageRouteBuilder.Result, Error>? {
        guard mode == .sweeping,
              let center = appState.pendingWanderCenter,
              let radius = resolvedRadius, radius > 0, radius.isFinite,
              let spacing = resolvedSpacing, spacing > 0, spacing.isFinite
        else { return nil }
        return Result {
            try CoverageRouteBuilder.build(options: CoverageRouteBuilder.Options(
                center: center, halfSideMeters: radius, laneSpacingMeters: spacing
            ))
        }
    }

    private var sweepResult: CoverageRouteBuilder.Result? {
        guard case .success(let result) = sweepPreview else { return nil }
        return result
    }

    private var canStart: Bool {
        guard let r = resolvedRadius, r > 0, r.isFinite else { return false }
        guard appState.pendingWanderCenter != nil else { return false }
        switch mode {
        case .random:
            guard let d = resolvedDuration, d > 0 else { return false }
            return true
        case .sweeping:
            return sweepResult != nil
        }
    }

    private var previewIsWarning: Bool {
        if case .some(.failure) = sweepPreview { return true }
        return false
    }

    private var speedLabel: String {
        if appState.transportMode == .custom {
            return String(format: String(localized: "Custom %.0f km/h"), appState.customSpeedKmh)
        }
        return appState.transportMode.displayName
    }

    private var previewText: String {
        switch mode {
        case .random: randomPreviewText
        case .sweeping: sweepPreviewText
        }
    }

    // Random picks the duration, so distance is speed × duration.
    private var randomPreviewText: String {
        guard let d = resolvedDuration else { return " " }
        let kmh = appState.effectiveBaseSpeedMPS * 3.6
        let km = appState.effectiveBaseSpeedMPS * d / 1000
        return String(format: String(localized: "≈ %.1f km at %@ (%.0f km/h)"), km, speedLabel, kmh)
    }

    // Sweeping inverts it: the geometry fixes the distance, and the time follows
    // from the base speed.
    private var sweepPreviewText: String {
        guard let preview = sweepPreview else { return " " }
        switch preview {
        case .success(let result):
            guard let seconds = CoverageRouteBuilder.estimatedSeconds(
                distanceMeters: result.distanceMeters,
                speedMPS: appState.effectiveBaseSpeedMPS
            ) else { return " " }
            return String(
                format: String(localized: "≈ %.1f km, ~%.0f min at %@ (%.0f km/h)"),
                result.distanceMeters / 1000, seconds / 60, speedLabel, appState.effectiveBaseSpeedMPS * 3.6
            )
        case .failure(let error):
            if let builderError = error as? CoverageRouteBuilder.BuilderError,
               case .tooManyPoints = builderError {
                return String(localized: "Too many lanes — increase the spacing")
            }
            return String(localized: "Can't sweep this area")
        }
    }

    private func start() {
        guard let center = appState.pendingWanderCenter,
              let radius = resolvedRadius else { return }
        switch mode {
        case .random:
            guard let duration = resolvedDuration else { return }
            dismiss()
            Task { await appState.wanderNearby(center: center, radius: radius, duration: duration) }
        case .sweeping:
            guard let spacing = resolvedSpacing else { return }
            dismiss()
            Task { await appState.sweepArea(center: center, halfSideMeters: radius, laneSpacingMeters: spacing) }
        }
    }
}

private struct ChoiceButton: View {
    let label: LocalizedStringKey
    let isSelected: Bool
    // Disambiguates same-labeled buttons (the two "Custom"s) for UI tests.
    var accessibilityID: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor.opacity(0.25) : Color.gray.opacity(0.12),
                            in: Capsule())
                .overlay(
                    Capsule().stroke(isSelected ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID ?? "")
    }
}

// MARK: - Sidebar Components

private struct DevicePickerArea: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        // Bind the picker to the selected session's own target UDID (the per-slot
        // picker value), not a manager-global one.
        @Bindable var session = appState.selectedSession
        let discovery = appState.discovery
        // Hide devices another session is already connected to, so two slots
        // can't fight over one device.
        let available = discovery.devices.filter { device in
            !appState.sessions.contains { $0.id != session.id && $0.connectedUDID == device.udid }
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Device")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await discovery.scan() }
                } label: {
                    if discovery.isScanning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help("Rescan")
            }

            if !available.isEmpty {
                Picker("Device", selection: $session.selectedDeviceUDID) {
                    Text("Select…").tag(String?.none)
                    ForEach(available) { device in
                        Text(device.displayLabel).tag(Optional(device.udid))
                    }
                }
                .labelsHidden()
            } else if discovery.hasScanned && !discovery.isScanning {
                Group {
                    // lastError is a system NSError description (already
                    // OS-localized) — render verbatim, not as a lookup key.
                    if let err = discovery.lastError {
                        Text(verbatim: err)
                    } else {
                        Text("No devices found.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let udid = session.selectedDeviceUDID,
               available.first(where: { $0.udid == udid }) != nil {
                Text("Connect will request admin access to open the RSD tunnel.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if !discovery.hasScanned {
                Task { await discovery.scan() }
            }
        }
    }
}

private struct ConnectionButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let noDevice = (appState.selectedSession.selectedDeviceUDID ?? "").isEmpty
        let isConnecting = appState.connectionStatus == .connecting
        Button {
            Task { await appState.connect() }
        } label: {
            HStack {
                if isConnecting {
                    ProgressView().controlSize(.small)
                }
                Text(isConnecting ? "Connecting…" : "Connect")
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(isConnecting || noDevice)
    }
}

// The action surface while auto-reconnect is running (epic 043). The attempt
// count sits beside the control, so the user reaching to stop it sees which
// attempt is running, and the button always names what pressing it will do:
// Cancel retry while attempts are being scheduled, a disabled Cancelling…
// while an already-running attempt is allowed to finish.
private struct ReconnectControls: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let status = appState.connectionStatus
        let cancelling = status == .cancellingRetry
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(verbatim: status.recoveryText ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("connection.reconnectStatus")
            }
            Button {
                appState.cancelRetry()
            } label: {
                Text(cancelling ? "Cancelling…" : "Cancel retry")
                    .frame(maxWidth: .infinity)
            }
            .disabled(cancelling)
            .accessibilityIdentifier("connection.cancelRetry")
        }
    }
}

// One row in the device switcher. Tap selects which device the control surface
// and map planning target; a color swatch ties the row to that device's marker
// and route on the map. Context menu disconnects this specific session or
// removes its slot (the collection never empties).
private struct DeviceSwitcherRow: View {
    let session: DeviceSession
    @Environment(AppState.self) private var appState

    var body: some View {
        let isSelected = session.id == appState.selectedSessionID
        Button {
            appState.selectedSessionID = session.id
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(appState.color(for: session))
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.deviceName ?? String(localized: "No device"))
                        .font(.callout)
                        // Emphasize the active session's name (epic 026): the
                        // switcher already lists every device's name; weight marks
                        // which one the control surface and status currently track.
                        .fontWeight(isSelected ? .semibold : .regular)
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        .contextMenu {
            if session.connectionStatus.isConnected {
                Button("Disconnect") {
                    Task {
                        await session.disconnect()
                        appState.syncActiveJoystick()
                    }
                }
            }
            if appState.sessions.count > 1 {
                Button("Remove", role: .destructive) {
                    appState.removeSession(session)
                }
            }
        }
    }

    private var statusText: String {
        switch session.connectionStatus {
        case .disconnected:
            return session.selectedDeviceUDID == nil
                ? String(localized: "Not configured")
                : String(localized: "Disconnected")
        case .connecting: return String(localized: "Connecting…")
        case .connected: return String(localized: "Connected")
        case .reconnecting, .cancellingRetry:
            return session.connectionStatus.recoveryText ?? ""
        case .error(let message): return String(localized: "Error: \(message)")
        }
    }

    private var statusColor: Color {
        switch session.connectionStatus {
        case .connected: return .green
        case .error: return .orange
        default: return .secondary
        }
    }
}
