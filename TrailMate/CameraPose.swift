import CoreLocation
import MapKit

// Where we last left the camera. MapKit does not say who moved it, so the only
// question asked is whether it is still there. Resizing the view or changing its
// safe area keeps the pose; every gesture breaks it.
struct CameraPose {
    let center: CLLocationCoordinate2D
    private let scale: Double
    private let heading: Double
    private let pitch: Double

    init(of map: MKMapView, center: CLLocationCoordinate2D) {
        self.center = center
        scale = Self.scale(of: map)
        heading = map.camera.heading
        pitch = map.camera.pitch
    }

    func matches(_ map: MKMapView) -> Bool {
        let camera = map.camera
        return map.pointsFromCenter(to: center) <= 2
            && abs(Self.scale(of: map) / scale - 1) <= 0.01
            && abs((camera.heading - heading).remainder(dividingBy: 360)) <= 1
            && abs(camera.pitch - pitch) <= 1
    }

    // MapKit changes the camera distance with the view height, so only the ratio
    // survives a resize.
    private static func scale(of map: MKMapView) -> Double {
        map.camera.centerCoordinateDistance / max(map.bounds.height, 1)
    }
}

extension MKMapView {
    // The centre is converted as well, rather than taken from the bounds, because
    // the safe area moves it.
    func pointsFromCenter(to coordinate: CLLocationCoordinate2D) -> CGFloat {
        let point = convert(coordinate, toPointTo: self)
        let center = convert(centerCoordinate, toPointTo: self)
        return hypot(point.x - center.x, point.y - center.y)
    }
}
