import CoreLocation
import SwiftUI

// The chips and the destination bar above the map. They are a view of their own
// because they read the position and the playback progress: here that costs a
// redraw of the chips, in MapArea it would cost a pass over the whole map scene.
struct MapControlsOverlay: View {
    @Environment(AppState.self) private var appState
    let isDrawingRoute: Bool
    @Binding var isFollowing: Bool
    @Binding var pendingDestination: CLLocationCoordinate2D?
    let onToggleDrawMode: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                statusChip

                // Record, Follow, and Draw all act on the local red dot or
                // route, not the device — Record captures the simulated path
                // (offline too), Follow tracks the dot's camera, Draw builds a
                // route — so all three show whether or not a device is connected.
                RecordButton()
                followButton
                drawButton
            }

            if let dest = pendingDestination {
                DestinationActionBar(coord: dest) { perform($0, at: dest) }
            }
        }
        .padding(.top, 8)
    }

    private var statusChip: some View {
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
    }

    private var followButton: some View {
        Button {
            isFollowing.toggle()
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

    private var drawButton: some View {
        Button(action: onToggleDrawMode) {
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

    private func perform(_ action: DestinationActionBar.Action, at dest: CLLocationCoordinate2D) {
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
