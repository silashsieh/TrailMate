import Foundation

nonisolated enum LibraryItem: Codable, Sendable {
    case location(SavedWaypoint)
    case route(SavedRoute)

    var name: String {
        switch self {
        case .location(let point): point.name
        case .route(let route): route.name
        }
    }

    private typealias Failure = LibraryFile.Failure
    private enum Kind: String, Codable { case location, route }
    private enum Key: CodingKey {
        case kind, name, coordinate, coordinates, transportMode, customSpeedKmh, from, to, stops
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let name = try LibraryFile.clean(values.decode(String.self, forKey: .name))
        switch try values.decode(Kind.self, forKey: .kind) {
        case .location:
            let point = try values.decode(SavedRoute.Coord.self, forKey: .coordinate)
            try Self.validate(point.lat, point.lon)
            self = .location(SavedWaypoint(name: name, latitude: point.lat, longitude: point.lon))
        case .route:
            let mode = try values.decode(String.self, forKey: .transportMode)
            let speed = try values.decodeIfPresent(Double.self, forKey: .customSpeedKmh)
            try Self.validate(mode: mode, speed: speed)
            let from = try values.decodeIfPresent(SavedRoute.NamedCoord.self, forKey: .from).map { try Self.clean($0) }
            let to = try values.decodeIfPresent(SavedRoute.NamedCoord.self, forKey: .to).map { try Self.clean($0) }
            let stops: [SavedRoute.NamedCoord]?
            if values.contains(.stops), try !values.decodeNil(forKey: .stops) {
                stops = try Self.points(in: values, key: .stops, transform: { try Self.clean($0) })
            } else {
                stops = nil
            }
            let points: [SavedRoute.Coord] = try Self.points(in: values, key: .coordinates) {
                try Self.validate($0.lat, $0.lon)
                return $0
            }
            guard points.count >= 2 else { throw Failure.invalid }
            self = .route(SavedRoute(
                id: UUID(), name: name, createdAt: Date(), transportModeRaw: mode,
                customSpeedKmh: speed, coordinates: points, source: "imported", sourceDetail: nil,
                fromWaypoint: from, toWaypoint: to, stopWaypoints: stops, category: nil
            ))
        }
    }

    private static func points<Point: Decodable>(
        in values: KeyedDecodingContainer<Key>, key: Key, transform: (Point) throws -> Point
    ) throws -> [Point] {
        var list = try values.nestedUnkeyedContainer(forKey: key)
        guard (list.count ?? 0) <= LibraryFile.maxPoints else { throw Failure.tooManyPoints }
        var points: [Point] = []
        while !list.isAtEnd {
            guard points.count < LibraryFile.maxPoints else { throw Failure.tooManyPoints }
            let point = try list.decode(Point.self)
            points.append(try transform(point))
        }
        return points
    }

    func encode(to encoder: Encoder) throws {
        let name = try LibraryFile.clean(name, exporting: true)
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(name, forKey: .name)
        switch self {
        case .location(let location):
            try Self.validate(location.latitude, location.longitude)
            try values.encode(Kind.location, forKey: .kind)
            try values.encode(SavedRoute.Coord(lat: location.latitude, lon: location.longitude), forKey: .coordinate)
        case .route(let route):
            guard route.coordinates.count >= 2 else { throw Failure.invalid }
            guard route.coordinates.count <= LibraryFile.maxPoints,
                  (route.stopWaypoints?.count ?? 0) <= LibraryFile.maxPoints else { throw Failure.tooManyPoints }
            let mode = route.transportMode
            let speed = mode == .custom ? min(LibraryFile.maxSpeedKmh, max(0.1, route.customSpeedKmh ?? 0.1)) : nil
            for point in route.coordinates { try Self.validate(point.lat, point.lon) }
            let from = try route.fromWaypoint.map { try Self.clean($0, exporting: true) }
            let to = try route.toWaypoint.map { try Self.clean($0, exporting: true) }
            let stops = try route.stopWaypoints?.map { try Self.clean($0, exporting: true) }
            try values.encode(Kind.route, forKey: .kind)
            try values.encode(mode.rawValue, forKey: .transportMode)
            try values.encodeIfPresent(speed, forKey: .customSpeedKmh)
            try values.encode(route.coordinates, forKey: .coordinates)
            try values.encodeIfPresent(from, forKey: .from)
            try values.encodeIfPresent(to, forKey: .to)
            try values.encodeIfPresent(stops, forKey: .stops)
        }
    }

    private static func validate(_ lat: Double, _ lon: Double) throws {
        guard lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else {
            throw Failure.invalid
        }
    }

    private static func clean(_ point: SavedRoute.NamedCoord, exporting: Bool = false) throws -> SavedRoute.NamedCoord {
        try validate(point.lat, point.lon)
        let label = try point.label.map { try LibraryFile.clean($0, isLabel: true, exporting: exporting) }
        return .init(lat: point.lat, lon: point.lon, label: label)
    }

    private static func validate(mode: String, speed: Double?) throws {
        guard let mode = TransportMode(rawValue: mode) else { throw Failure.invalid }
        if let speed {
            guard speed.isFinite, speed > 0, speed <= LibraryFile.maxSpeedKmh, mode == .custom else { throw Failure.invalid }
        } else if mode == .custom {
            throw Failure.invalid
        }
    }
}
