import SwiftUI
import MapKit

struct MapArea: View {
    @Environment(AppState.self) private var appState
    @State private var cameraPosition: MapCameraPosition = .region(MapCameraPersistence.loadRegion())
    @State private var pendingDestination: CLLocationCoordinate2D?
    // Session-only, like MapKit's user-tracking: not persisted across launches.
    @State private var isFollowing = false
    // Last user-chosen zoom, so follow recenters without changing it.
    @State private var followSpan: MKCoordinateSpan = MapCameraPersistence.loadRegion().span
    // .contextMenu doesn't expose its click location, so a hover tracker records the last
    // pointer position (map-local space); it's converted to a coordinate lazily at menu
    // time, since a stored coordinate would go stale if the camera moved under the cursor.
    @State private var lastHoverPoint: CGPoint?
    // Draw mode (hand-drawn routes): gates the freehand stroke gesture and drops
    // .pan from the map's interaction modes while active. The stroke is kept as
    // coordinates (converted at capture time, so it stays world-anchored) plus the
    // last raw screen point for jitter decimation.
    @State private var isDrawingRoute = false
    @State private var strokeCoords: [CLLocationCoordinate2D] = []
    @State private var lastStrokePoint: CGPoint?

    var body: some View {
        MapReader { proxy in
            // Drawing claims the drag for the stroke; zoom stays live (scroll/pinch
            // don't collide with a one-button drag), pan returns when drawing ends.
            Map(position: $cameraPosition, interactionModes: isDrawingRoute ? .zoom : .all) {
                // Every session's route + simulated dot, color-coded so multiple
                // devices are distinguishable on the shared map. The selected
                // session is emphasized (thicker line, larger dot+ring); its
                // planning markers (start/stop/end below) belong to it alone.
                ForEach(Array(appState.sessions.enumerated()), id: \.element.id) { index, session in
                    let color = AppState.sessionPalette[index % AppState.sessionPalette.count]
                    let isSelected = session.id == appState.selectedSessionID

                    if !session.routeCoordinates.isEmpty {
                        MapPolyline(coordinates: session.routeCoordinates)
                            .stroke(color.opacity(isSelected ? 1.0 : 0.7), lineWidth: isSelected ? 4 : 3)
                    }

                    if let coord = session.simState.simulatedCoordinate {
                        Annotation("", coordinate: coord) {
                            Circle()
                                .fill(color)
                                .frame(width: isSelected ? 16 : 12, height: isSelected ? 16 : 12)
                                .overlay(Circle().stroke(.white, lineWidth: isSelected ? 3 : 2))
                        }
                    }
                }

                if strokeCoords.count >= 2 {
                    MapPolyline(coordinates: strokeCoords)
                        .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 4]))
                }

                if let from = appState.fromCoordinate {
                    Marker("Start", systemImage: "flag.fill", coordinate: from)
                        .tint(.green)
                }

                ForEach(Array(appState.stops.enumerated()), id: \.element.id) { idx, stop in
                    if let coord = stop.coordinate {
                        Marker("Stop \(idx + 1)",
                               systemImage: "\(idx + 1).circle.fill",
                               coordinate: coord)
                            .tint(.blue)
                    }
                }

                if let to = appState.toCoordinate {
                    Marker("End", systemImage: "mappin", coordinate: to)
                        .tint(.orange)
                }

                if let dest = pendingDestination {
                    Marker("Destination", systemImage: "mappin.and.ellipse", coordinate: dest)
                        .tint(.purple)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapZoomStepper()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                MapCameraPersistence.save(region: context.region)
                followSpan = context.region.span
            }
            // Any user camera gesture hands control back to the user, mirroring
            // MapKit's user-tracking semantics. Follow's own programmatic updates
            // report positionedByUser == false, so they don't self-disengage.
            .onMapCameraChange(frequency: .continuous) { _ in
                if isFollowing && cameraPosition.positionedByUser {
                    isFollowing = false
                }
            }
            // CLLocationCoordinate2D isn't Equatable; compare a derived [Double]? instead.
            .onChange(of: appState.simState.simulatedCoordinate.map { [$0.latitude, $0.longitude] }) { _, _ in
                guard isFollowing else { return }
                guard let coord = appState.simState.simulatedCoordinate else {
                    // Nothing left to follow (location cleared back to real GPS).
                    isFollowing = false
                    return
                }
                recenter(on: coord)
            }
            // Selecting a saved location/route frames it on the map (#53). A fresh
            // request id fires this even when the same item is picked twice. The
            // selection takes camera control, so any active follow disengages.
            .onChange(of: appState.mapFocus?.id) { _, newID in
                guard newID != nil, let region = appState.mapFocus?.region else { return }
                isFollowing = false
                withAnimation {
                    cameraPosition = .region(region)
                }
            }
            // Long-press fallback for the right-click context menu below — kept so existing
            // muscle memory survives. Long-press, not tap: a plain tap would steal the Map's
            // own pan/zoom gestures, and the 0.5s threshold disambiguates intent from
            // incidental clicks.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .onEnded { value in
                        guard case .second(true, let drag) = value, let drag else { return }
                        guard let coordinate = proxy.convert(drag.location, from: .local) else { return }

                        // First press: there's no origin yet, so a popover offering "Go directly"
                        // or "Route here" would have nothing to anchor from. Teleport instead
                        // (works whether or not a device is connected — it moves the red dot).
                        if appState.simState.simulatedCoordinate == nil {
                            appState.teleport(to: coordinate)
                        } else {
                            pendingDestination = coordinate
                        }
                    }
            )
            // Draw mode's gesture arbitration: while drawing, `.gesture` enables the
            // stroke drag and masks out the long-press wrapped above (a slow stroke
            // would otherwise trigger it); while not drawing, `.subviews` disables the
            // stroke gesture entirely so the map's normal interactions are untouched.
            .gesture(drawGesture(proxy: proxy), including: isDrawingRoute ? .gesture : .subviews)
            .onContinuousHover(coordinateSpace: .local) { phase in
                // Keep the last point on .ended — the menu's content is evaluated after the
                // right-click, by which time hover tracking has already stopped.
                if case .active(let point) = phase {
                    lastHoverPoint = point
                }
            }
            .contextMenu {
                destinationMenu(proxy: proxy)
            }
            // Placed as a bottom-trailing safe-area inset rather than a plain overlay so
            // MapKit reflows its built-in zoom/compass controls (which it positions within
            // the map's safe area) up and clear of the joystick instead of letting the
            // joystick occlude them. The Map still draws full-bleed behind the inset, so the
            // joystick keeps floating over the map; when it's idle the inset collapses to
            // zero and the controls return to the corner.
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                if appState.simState.joystickIsActive {
                    VirtualJoystickView { x, y in
                        appState.updateStickInput(x: x, y: y)
                    }
                    .padding(24)
                }
            }
            .focusable()
            .pointerStyle(isDrawingRoute ? .rectSelection : nil)
            .onKeyPress(.escape) {
                guard isDrawingRoute else { return .ignored }
                exitDrawMode()
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, "w", "a", "s", "d"], phases: [.down, .up]) { press in
                guard appState.simState.joystickIsActive else {
                    return .ignored
                }

                let direction: JoystickEngine.Direction
                let key = press.key
                if key == .upArrow || key == "w" {
                    direction = .up
                } else if key == .downArrow || key == "s" {
                    direction = .down
                } else if key == .leftArrow || key == "a" {
                    direction = .left
                } else if key == .rightArrow || key == "d" {
                    direction = .right
                } else {
                    return .ignored
                }

                if press.phase == .down {
                    appState.pressDirection(direction)
                } else {
                    appState.releaseDirection(direction)
                }
                return .handled
            }
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(appState.connectionStatus.isConnected ? .green : .gray)
                                .frame(width: 8, height: 8)
                            Text(mapHintText)
                                .font(.callout)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))

                        // Record, Follow, and Draw all act on the local red dot or
                        // route, not the device — Record captures the simulated path
                        // (offline too), Follow tracks the dot's camera, Draw builds a
                        // route — so all three show whether or not a device is connected.
                        RecordButton()
                        followButton
                        drawButton
                    }

                    if let dest = pendingDestination {
                        DestinationActionBar(coord: dest) { action in
                            switch action {
                            case .teleport:
                                appState.teleport(to: dest)
                            case .direct:
                                appState.travelDirectly(to: dest)
                            case .route:
                                Task { await appState.routeFromCurrent(to: dest) }
                            case .wander:
                                appState.pendingWanderCenter = dest
                                appState.showWanderSheet = true
                            case .appendDirect:
                                Task { await appState.appendDirectly(to: dest) }
                            case .appendRoute:
                                Task { await appState.appendRoute(to: dest) }
                            case .copy:
                                // Leave the bar up so copy can precede another
                                // action on the same point.
                                appState.copyCoordinate(dest)
                                return
                            case .cancel:
                                break
                            }
                            pendingDestination = nil
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private var followButton: some View {
        Button {
            if isFollowing {
                isFollowing = false
            } else if let coord = appState.simState.simulatedCoordinate {
                isFollowing = true
                // Center now rather than waiting for the next snapshot push.
                recenter(on: coord)
            }
        } label: {
            Image(systemName: isFollowing ? "location.fill" : "location")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .disabled(appState.simState.simulatedCoordinate == nil)
        .help(isFollowing ? "Stop following the simulated position"
                          : "Follow the simulated position")
    }

    private func recenter(on coord: CLLocationCoordinate2D) {
        withAnimation {
            cameraPosition = .region(MKCoordinateRegion(center: coord, span: followSpan))
        }
    }

    private var drawButton: some View {
        Button {
            if isDrawingRoute {
                exitDrawMode()
            } else {
                isDrawingRoute = true
                // The camera must hold still under the stroke.
                isFollowing = false
            }
        } label: {
            Image(systemName: "pencil.line")
                .font(.callout)
                .foregroundStyle(isDrawingRoute ? Color.accentColor : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .help(isDrawingRoute ? "Stop drawing (Esc)" : "Draw a route by dragging on the map")
    }

    // Freehand stroke capture. Raw drag locations are decimated in screen space
    // (hand jitter lives there, and its meter size scales with zoom) and converted
    // to coordinates immediately, so the stroke stays world-anchored no matter
    // what the camera does afterwards.
    private func drawGesture(proxy: MapProxy) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if let last = lastStrokePoint {
                    let dx = value.location.x - last.x
                    let dy = value.location.y - last.y
                    guard dx * dx + dy * dy >= 9 else { return }  // < 3 pt: jitter
                }
                guard let coord = proxy.convert(value.location, from: .local) else { return }
                lastStrokePoint = value.location
                strokeCoords.append(coord)
            }
            .onEnded { _ in
                finishStroke()
            }
    }

    private func finishStroke() {
        defer {
            strokeCoords = []
            lastStrokePoint = nil
        }
        let spacing = StrokeGeometry.spacing(forSpeedMPS: appState.effectiveBaseSpeedMPS)
        guard let route = StrokeGeometry.resampleUniform(
            StrokeGeometry.chaikin(strokeCoords),
            spacingMeters: spacing
        ) else {
            // A stray click or jitter blob shouldn't kick the user out of draw mode.
            appState.addLog("Stroke too short to form a route — drag a longer line.")
            return
        }
        isDrawingRoute = false
        Task { await appState.loadDrawnRoute(route) }
    }

    private func exitDrawMode() {
        isDrawingRoute = false
        strokeCoords = []
        lastStrokePoint = nil
    }

    // Right-click destination menu: same actions as DestinationActionBar (the long-press
    // capsule), presented as a native context menu at the pointer — macOS convention, and
    // consistent with the sidebar rows' .contextMenu. Every action drives the local red dot
    // (the device mirrors it when connected), so none gate on connection; only origin-
    // dependent actions disable until a position exists.
    @ViewBuilder
    private func destinationMenu(proxy: MapProxy) -> some View {
        if !isDrawingRoute,
           let point = lastHoverPoint,
           let coordinate = proxy.convert(point, from: .local) {
            Section(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)) {
                Button {
                    appState.teleport(to: coordinate)
                } label: {
                    Label("Teleport", systemImage: "bolt.fill")
                }

                // Unlike long-press (which teleports instantly when there's no origin), a
                // context menu always opens; origin-dependent actions just disable instead.
                Button {
                    appState.travelDirectly(to: coordinate)
                } label: {
                    Label("Go directly", systemImage: "arrow.up.right.circle")
                }
                .disabled(appState.simState.simulatedCoordinate == nil)

                Button {
                    Task { await appState.routeFromCurrent(to: coordinate) }
                } label: {
                    Label("Route here", systemImage: "map.fill")
                }
                .disabled(appState.simState.simulatedCoordinate == nil || appState.isCalculatingRoute)
            }

            if !appState.routeCoordinates.isEmpty {
                Section {
                    Button {
                        Task { await appState.appendDirectly(to: coordinate) }
                    } label: {
                        Label("Append direct", systemImage: "arrow.forward.to.line")
                    }

                    Button {
                        Task { await appState.appendRoute(to: coordinate) }
                    } label: {
                        Label("Append route", systemImage: "arrow.triangle.branch")
                    }
                    .disabled(appState.isCalculatingRoute)
                }
            }

            Section {
                Button {
                    appState.pendingWanderCenter = coordinate
                    appState.showWanderSheet = true
                } label: {
                    Label("Wander nearby…", systemImage: "shuffle.circle")
                }
                .disabled(appState.isCalculatingRoute)

                Button {
                    appState.copyCoordinate(coordinate)
                } label: {
                    Label("Copy Coordinate", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private var mapHintText: String {
        if isDrawingRoute {
            return String(localized: "Drag to draw a route — Esc to cancel")
        }
        switch appState.connectionStatus {
        case .connecting:
            return String(localized: "Connecting…")
        case .reconnecting, .cancellingRetry:
            return appState.connectionStatus.recoveryText ?? ""
        case .error:
            return String(localized: "Connection error — check sidebar")
        case .connected, .disconnected:
            // The map drives the local red dot whether or not a device is
            // attached; the status dot beside this text already shows the
            // connection. So the copy is about the simulation, only
            // distinguishing "mirrored to a device" (Simulating) from
            // "local only" (Local position).
            if appState.simState.navigationPlaybackState == .playing {
                let pct = Int(appState.simState.navigationProgress * 100)
                // Explicit format string keeps the lone % escaped as %%.
                return String(format: String(localized: "Playing route — %d%%"), pct)
            }
            if let coord = appState.simState.simulatedCoordinate {
                return appState.connectionStatus.isConnected
                    ? String(format: String(localized: "Simulating: %.4f, %.4f"), coord.latitude, coord.longitude)
                    : String(format: String(localized: "Local position: %.4f, %.4f"), coord.latitude, coord.longitude)
            }
            return String(localized: "Right-click the map to set a starting location")
        }
    }
}
