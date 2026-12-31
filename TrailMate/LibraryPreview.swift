import Foundation

nonisolated struct LibraryPreview: Identifiable, Sendable {
    struct Row: Identifiable, Sendable {
        let id: Int
        let item: LibraryItem
        let duplicate: Bool
        let distance: Double?
    }

    private enum Identity: Hashable {
        case location(String, Double, Double)
        case route(String, [SavedRoute.Coord])
    }

    let id = UUID()
    let folder: String?
    let rows: [Row]

    init(file: LibraryFile, locations: [SavedWaypoint], routes: [SavedRoute]) {
        folder = file.folder
        var existing = Set(locations.map { Identity.location($0.name, $0.latitude, $0.longitude) })
        for route in routes { existing.insert(.route(route.name, route.coordinates)) }
        rows = file.items.enumerated().map { index, item in
            let duplicate: Bool
            let distance: Double?
            switch item {
            case .location(let point):
                duplicate = existing.contains(.location(point.name, point.latitude, point.longitude))
                distance = nil
            case .route(let route):
                duplicate = existing.contains(.route(route.name, route.coordinates))
                distance = route.distanceMeters
            }
            return Row(id: index, item: item, duplicate: duplicate, distance: distance)
        }
    }

    var initialSelection: Set<Int> {
        Set(rows.lazy.filter { !$0.duplicate }.map(\.id))
    }

    static func read(_ url: URL, locations: [SavedWaypoint], routes: [SavedRoute]) throws -> Self {
        let file: LibraryFile
        switch url.pathExtension.lowercased() {
        case "trailmate":
            file = try LibraryFile.read(from: url)
        case "gpx":
            file = try GPXLibraryReader.read(LibraryFile.readData(from: url),
                                             defaultName: url.deletingPathExtension().lastPathComponent)
        default:
            throw LibraryFile.Failure.invalid
        }
        return Self(file: file, locations: locations, routes: routes)
    }
}
