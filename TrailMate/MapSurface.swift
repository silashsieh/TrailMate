import AppKit
import CoreLocation
import SwiftUI

// The map as SwiftUI sees it: what to draw, whether to follow, and what the
// user did on it. MapCoordinator does the work.
struct MapSurface: NSViewRepresentable {
    enum StrokePhase {
        // The view point comes along so the caller can filter hand jitter,
        // which is a screen distance whatever the zoom.
        case point(NSPoint, CLLocationCoordinate2D)
        case ended
        case cancelled
    }

    let scene: MapScene
    let focus: MapFocusRequest?
    let isDrawing: Bool
    let insets: EdgeInsets
    // Where the visible region is kept between launches.
    let defaults: UserDefaults
    @Binding var isFollowing: Bool
    // Observed by the coordinator, never by a view.
    let positions: @MainActor @Sendable () -> [SessionPosition]
    let onLongPress: (CLLocationCoordinate2D) -> Void
    let onStroke: (StrokePhase) -> Void
    let menu: (CLLocationCoordinate2D) -> NSMenu?

    func makeCoordinator() -> MapCoordinator { MapCoordinator(self) }

    func makeNSView(context: Context) -> MapHostView {
        let host = MapHostView()
        context.coordinator.attach(host.map)
        host.onGeometryChange = { [weak coordinator = context.coordinator] in coordinator?.geometryChanged() }
        return host
    }

    func updateNSView(_ host: MapHostView, context: Context) {
        host.contentInsets = insets
        context.coordinator.update(self)
    }

    static func dismantleNSView(_ host: MapHostView, coordinator: MapCoordinator) {
        coordinator.stop()
    }
}
