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
        let name = try values.decode(String.self, forKey: .name)
        try LibraryFile.validate(name: name)
        switch try values.decode(Kind.self, forKey: .kind) {
        case .location:
            let point = try values.decode(SavedRoute.Coord.self, forKey: .coordinate)
            try Self.validate(point.lat, point.lon)
            self = .location(SavedWaypoint(name: name, latitude: point.lat, longitude: point.lon))
        case .route:
            let mode = try values.decode(String.self, forKey: .transportMode)
            let speed = try values.decodeIfPresent(Double.self, forKey: .customSpeedKmh)
            try Self.validate(mode: mode, speed: speed)
            let from = try values.decodeIfPresent(SavedRoute.NamedCoord.self, forKey: .from)
            let to = try values.decodeIfPresent(SavedRoute.NamedCoord.self, forKey: .to)
            if let from { try Self.validate(from) }
            if let to { try Self.validate(to) }
            let stops: [SavedRoute.NamedCoord]?
            if values.contains(.stops), try !values.decodeNil(forKey: .stops) {
                stops = try Self.points(in: values, key: .stops, validate: Self.validate)
            } else {
                stops = nil
            }
            let points: [SavedRoute.Coord] = try Self.points(in: values, key: .coordinates) {
                try Self.validate($0.lat, $0.lon)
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
        in values: KeyedDecodingContainer<Key>, key: Key, validate: (Point) throws -> Void
    ) throws -> [Point] {
        var list = try values.nestedUnkeyedContainer(forKey: key)
        guard (list.count ?? 0) <= LibraryFile.maxPoints else { throw Failure.tooManyPoints }
        var points: [Point] = []
        while !list.isAtEnd {
            guard points.count < LibraryFile.maxPoints else { throw Failure.tooManyPoints }
            let point = try list.decode(Point.self)
            try validate(point)
            points.append(point)
        }
        return points
    }

    func encode(to encoder: Encoder) throws {
        try LibraryFile.validate(name: name)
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
            try Self.validate(mode: route.transportModeRaw, speed: route.customSpeedKmh)
            for point in route.coordinates { try Self.validate(point.lat, point.lon) }
            if let from = route.fromWaypoint { try Self.validate(from) }
            if let to = route.toWaypoint { try Self.validate(to) }
            for stop in route.stopWaypoints ?? [] { try Self.validate(stop) }
            try values.encode(Kind.route, forKey: .kind)
            try values.encode(route.transportModeRaw, forKey: .transportMode)
            try values.encodeIfPresent(route.customSpeedKmh, forKey: .customSpeedKmh)
            try values.encode(route.coordinates, forKey: .coordinates)
            try values.encodeIfPresent(route.fromWaypoint, forKey: .from)
            try values.encodeIfPresent(route.toWaypoint, forKey: .to)
            try values.encodeIfPresent(route.stopWaypoints, forKey: .stops)
        }
    }

    private static func validate(_ lat: Double, _ lon: Double) throws {
        guard lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else {
            throw Failure.invalid
        }
    }

    private static func validate(_ point: SavedRoute.NamedCoord) throws {
        try validate(point.lat, point.lon)
        if let label = point.label { try LibraryFile.validate(name: label, isLabel: true) }
    }

    private static func validate(mode: String, speed: Double?) throws {
        guard let mode = TransportMode(rawValue: mode) else { throw Failure.invalid }
        if let speed {
            guard speed.isFinite, speed > 0, mode == .custom else { throw Failure.invalid }
        } else if mode == .custom {
            throw Failure.invalid
        }
    }
}
