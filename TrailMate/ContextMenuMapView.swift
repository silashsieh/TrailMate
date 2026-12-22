import AppKit
import CoreLocation
import MapKit

final class ContextMenuMapView: MKMapView {
    var menuProvider: ((CLLocationCoordinate2D) -> NSMenu?)?

    // The steering keys and Esc are SwiftUI key presses on the view around the
    // map; a map that took the keyboard would swallow them.
    override var acceptsFirstResponder: Bool { false }

    // AppKit asks here for right-click and Control-click alike.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return menuProvider?(convert(point, toCoordinateFrom: self))
    }
}
