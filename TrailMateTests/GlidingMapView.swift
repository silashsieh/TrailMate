import CoreLocation
import MapKit
@testable import TrailMate

// Stands in for a map under way. MapKit jumps instead of gliding in a window
// nobody sees, so with `staysPut` this one ignores the move, as a map has not
// moved yet when a glide starts. The test then puts it where the glide ends.
final class GlidingMapView: ContextMenuMapView {
    var staysPut = false

    override func setCenter(_ coordinate: CLLocationCoordinate2D, animated: Bool) {
        if !staysPut { super.setCenter(coordinate, animated: animated) }
    }
}
