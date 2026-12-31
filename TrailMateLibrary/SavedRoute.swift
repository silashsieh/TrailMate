import CoreLocation
import Foundation

nonisolated struct SavedRoute: Identifiable, Codable, Hashable, Sendable {
    struct Coord: Codable, Hashable {
        let lat: Double
        let lon: Double
    }

    // Planner-editable input snapshot. Distinct from `coordinates` (the flat
    // playback polyline) so a saved route can be re-loaded into From/To/stops
    // fields and re-calculated. Nil on routes saved before this field existed
    // and on routes whose source has no editable inputs (recorded / imported).
    struct NamedCoord: Codable, Hashable {
        let lat: Double
        let lon: Double
        let label: String?
    }

    let id: UUID
    var name: String
    let createdAt: Date
    let transportModeRaw: String
    let customSpeedKmh: Double?
    let coordinates: [Coord]
    // "calculated" | "direct" | "recorded" | "imported"
    let source: String
    let sourceDetail: String?
    let fromWaypoint: NamedCoord?
    let toWaypoint: NamedCoord?
    let stopWaypoints: [NamedCoord]?
    // User-defined folder this route lives under (epic 029). nil = ungrouped.
    // decodeIfPresent keeps routes saved before this field existed loadable.
    var category: String?

    var transportMode: TransportMode {
        TransportMode(rawValue: transportModeRaw) ?? .walk
    }

    var clCoordinates: [CLLocationCoordinate2D] {
        coordinates.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }

    var distanceMeters: Double {
        guard coordinates.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<coordinates.count {
            let a = CLLocation(latitude: coordinates[i - 1].lat, longitude: coordinates[i - 1].lon)
            let b = CLLocation(latitude: coordinates[i].lat, longitude: coordinates[i].lon)
            total += a.distance(from: b)
        }
        return total
    }
}
