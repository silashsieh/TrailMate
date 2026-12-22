import AppKit
import CoreLocation
import SwiftUI

// Everything the map draws that changes only when the user edits something.
// Live positions are left out on purpose: they reach the map through
// MapSurface.positions, so a moving dot evaluates no SwiftUI view.
struct MapScene {
    struct Session {
        let id: UUID
        let color: Color
        let isSelected: Bool
        // Stands in for the coordinates when looking for changes; a route can
        // have thousands of them.
        let routeVersion: Int
        let route: [CLLocationCoordinate2D]
    }

    struct Marker {
        let id: String
        let title: String
        let symbol: String
        let tint: NSColor
        let coordinate: CLLocationCoordinate2D
    }

    var sessions: [Session] = []
    var markers: [Marker] = []
    var stroke: [CLLocationCoordinate2D] = []
}

struct SessionPosition: Sendable {
    let id: UUID
    let coordinate: CLLocationCoordinate2D?
}
