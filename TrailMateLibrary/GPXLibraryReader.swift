import Foundation

// File > Import uses a strict, named GPX reader. The Route control retains
// its existing permissive point parser and playback behavior.
nonisolated final class GPXLibraryReader: NSObject, XMLParserDelegate {
    private var points: [SavedRoute.Coord] = []
    private var name: String?
    private var readingName = false
    private var failure: LibraryFile.Failure?

    static func read(_ data: Data, defaultName: String) throws -> LibraryFile {
        guard data.count <= LibraryFile.maxBytes else { throw LibraryFile.Failure.tooLarge }
        let reader = GPXLibraryReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let parsed = parser.parse()
        if let failure = reader.failure { throw failure }
        guard parsed, parser.parserError == nil, let first = reader.points.first else {
            throw LibraryFile.Failure.invalid
        }
        let title = reader.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = try LibraryFile.clean(title.isEmpty ? defaultName : title)
        if reader.points.count == 1 {
            return LibraryFile(items: [.location(.init(name: name, latitude: first.lat, longitude: first.lon))])
        }
        let route = SavedRoute(
            id: UUID(), name: name, createdAt: Date(), transportModeRaw: TransportMode.walk.rawValue,
            customSpeedKmh: nil, coordinates: reader.points, source: "imported", sourceDetail: nil,
            fromWaypoint: nil, toWaypoint: nil, stopWaypoints: nil, category: nil
        )
        return LibraryFile(items: [.route(route)])
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        if element == "name", name == nil {
            name = ""
            readingName = true
        }
        guard ["wpt", "trkpt", "rtept"].contains(element) else { return }
        guard points.count < LibraryFile.maxPoints else {
            failure = .tooManyPoints
            parser.abortParsing()
            return
        }
        guard let lat = attributes["lat"].flatMap(Double.init), (-90...90).contains(lat),
              let lon = attributes["lon"].flatMap(Double.init), (-180...180).contains(lon) else {
            failure = .invalid
            parser.abortParsing()
            return
        }
        points.append(.init(lat: lat, lon: lon))
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if readingName { name?.append(text) }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if element == "name" { readingName = false }
    }
}
