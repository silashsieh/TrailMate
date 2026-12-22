import CoreLocation

extension CLLocationCoordinate2D {
    // A named helper rather than an Equatable conformance: the type is Apple's,
    // and a conformance added here would clash if CoreLocation ever ships one.
    nonisolated static func isSame(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Bool {
        a?.latitude == b?.latitude && a?.longitude == b?.longitude
    }
}
