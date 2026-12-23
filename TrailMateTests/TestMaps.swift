import MapKit

// Keeps every map a test makes until the process ends. Freeing one that is still
// decoding tiles can crash inside MapKit, which fails every test running at the
// moment.
@MainActor
enum TestMaps {
    private static var maps: [MKMapView] = []

    @discardableResult
    static func keep<Map: MKMapView>(_ map: Map) -> Map {
        maps.append(map)
        return map
    }
}
