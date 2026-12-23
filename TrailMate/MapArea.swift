import AppKit
import CoreLocation
import SwiftUI

// The map with its joystick and controls. This body must not read the position,
// the playback progress or the recording count (simulatedCoordinate,
// mapCoordinate, navigationProgress, recordingPointCount): it would then run
// several times a second and compare the whole map scene each time. The dot gets
// its position through MapSurface.positions, and the readouts that need these
// values are in MapControlsOverlay. Reading them in an event handler is fine.
struct MapArea: View {
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale
    @State private var pendingDestination: CLLocationCoordinate2D?
    // Session-only, like MapKit's user-tracking: not persisted across launches.
    // The map turns it off itself when the user moves the camera.
    @State private var isFollowing = false
    // Draw mode (hand-drawn routes). The stroke is kept as coordinates (converted
    // at capture time, so it stays world-anchored) plus the last raw screen point
    // for jitter decimation.
    @State private var isDrawingRoute = false
    @State private var strokeCoords: [CLLocationCoordinate2D] = []
    @State private var lastStrokePoint: NSPoint?

    var body: some View {
        // The map observes `positions` for as long as it lives, so that closure
        // holds the object itself and not this view's environment.
        let appState = appState
        GeometryReader { geo in
            // The map fills the whole area, under the joystick as well. The insets
            // only tell MapKit where not to put its controls and its centre.
            MapSurface(
                scene: scene,
                focus: appState.mapFocus,
                isDrawing: isDrawingRoute,
                insets: geo.safeAreaInsets,
                defaults: appState.defaults,
                isFollowing: $isFollowing,
                positions: {
                    appState.sessions.map { SessionPosition(id: $0.id, coordinate: $0.simState.mapCoordinate) }
                },
                onLongPress: longPressed,
                onStroke: stroked,
                menu: { [locale] coordinate in
                    // A hosting menu starts with an empty locale, which shows every
                    // item in English whatever the app's language is.
                    NSHostingMenu(rootView: DestinationMenu(coordinate: coordinate, appState: appState)
                        .environment(\.locale, locale))
                }
            )
            .ignoresSafeArea()
        }
        // Placed as a bottom-trailing safe-area inset rather than a plain overlay so
        // MapKit moves its built-in zoom/compass controls up and clear of the joystick
        // instead of letting the joystick occlude them.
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
            MapControlsOverlay(
                isDrawingRoute: isDrawingRoute,
                isFollowing: $isFollowing,
                pendingDestination: $pendingDestination,
                onToggleDrawMode: toggleDrawMode
            )
        }
    }

    // MARK: - Scene

    private var scene: MapScene {
        // Every session's route, color-coded so multiple devices are
        // distinguishable on the shared map. The selected session is emphasized;
        // the planning markers belong to it alone.
        let sessions = appState.sessions.enumerated().map { index, session in
            MapScene.Session(
                id: session.id,
                color: AppState.sessionPalette[index % AppState.sessionPalette.count],
                isSelected: session.id == appState.selectedSessionID,
                routeVersion: session.routeVersion,
                route: session.routeCoordinates
            )
        }
        return MapScene(sessions: sessions, markers: markers, stroke: strokeCoords)
    }

    private var markers: [MapScene.Marker] {
        var markers: [MapScene.Marker] = []
        if let from = appState.fromCoordinate {
            markers.append(.init(id: "start", title: String(localized: "Start"),
                                 symbol: "flag.fill", tint: .systemGreen, coordinate: from))
        }
        for (index, stop) in appState.stops.enumerated() {
            // Numbered by slot, matching the sidebar, even when an earlier stop
            // has no place yet.
            guard let coordinate = stop.coordinate else { continue }
            markers.append(.init(id: "stop-\(stop.id)", title: String(localized: "Stop \(index + 1)"),
                                 symbol: "\(index + 1).circle.fill", tint: .systemBlue, coordinate: coordinate))
        }
        if let to = appState.toCoordinate {
            markers.append(.init(id: "end", title: String(localized: "End"),
                                 symbol: "mappin", tint: .systemOrange, coordinate: to))
        }
        if let dest = pendingDestination {
            markers.append(.init(id: "destination", title: String(localized: "Destination"),
                                 symbol: "mappin.and.ellipse", tint: .systemPurple, coordinate: dest))
        }
        return markers
    }

    // MARK: - Long-press

    // Long-press fallback for the right-click menu — kept so existing muscle
    // memory survives.
    private func longPressed(at coordinate: CLLocationCoordinate2D) {
        // First press: there's no origin yet, so a popover offering "Go directly"
        // or "Route here" would have nothing to anchor from. Teleport instead
        // (works whether or not a device is connected — it moves the red dot).
        if appState.simState.simulatedCoordinate == nil {
            appState.teleport(to: coordinate)
        } else {
            pendingDestination = coordinate
        }
    }

    // MARK: - Draw mode

    private func toggleDrawMode() {
        if isDrawingRoute {
            exitDrawMode()
        } else {
            isDrawingRoute = true
            // The camera must hold still under the stroke.
            isFollowing = false
        }
    }

    private func exitDrawMode() {
        isDrawingRoute = false
        clearStroke()
    }

    private func clearStroke() {
        strokeCoords = []
        lastStrokePoint = nil
    }

    // Raw drag locations are decimated in screen space: hand jitter lives there,
    // and its meter size scales with zoom.
    private func stroked(_ phase: MapSurface.StrokePhase) {
        switch phase {
        case .point(let point, let coordinate):
            if let last = lastStrokePoint {
                let dx = point.x - last.x
                let dy = point.y - last.y
                guard dx * dx + dy * dy >= 9 else { return }  // < 3 pt: jitter
            }
            lastStrokePoint = point
            strokeCoords.append(coordinate)
        case .ended:
            finishStroke()
        case .cancelled:
            clearStroke()
        }
    }

    private func finishStroke() {
        defer { clearStroke() }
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
}
