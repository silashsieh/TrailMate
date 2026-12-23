import AppKit
import MapKit
import SwiftUI

// Reconciles the scene with the map's overlays and annotations, touching only
// what changed. Routes are compared by version, never by coordinates.
final class MapContentRenderer {
    private var routes: [UUID: RouteLine] = [:]
    private var stroke: MKPolyline?
    private var markers: [String: MarkerPin] = [:]
    private var dots: [UUID: DotPin] = [:]

    // MARK: - Scene to map

    func apply(_ scene: MapScene, positions: [UUID: CLLocationCoordinate2D], to map: MKMapView) {
        applyRoutes(scene.sessions, to: map)
        applyStroke(scene.stroke, to: map)
        applyMarkers(scene.markers, to: map)
        applyDots(scene.sessions, positions: positions, to: map)
    }

    // Also the whole of a position tick.
    func applyDots(_ sessions: [MapScene.Session], positions: [UUID: CLLocationCoordinate2D], to map: MKMapView) {
        for (id, dot) in dots where positions[id] == nil || !sessions.contains(where: { $0.id == id }) {
            map.removeAnnotation(dot)
            dots[id] = nil
        }
        for session in sessions {
            guard let position = positions[session.id] else { continue }
            guard let dot = dots[session.id] else {
                let dot = DotPin(position, color: session.color, isSelected: session.isSelected)
                dots[session.id] = dot
                map.addAnnotation(dot)
                continue
            }
            if !CLLocationCoordinate2D.isSame(dot.coordinate, position) { dot.coordinate = position }
            if dot.color != session.color || dot.isSelected != session.isSelected {
                dot.color = session.color
                dot.isSelected = session.isSelected
                (map.view(for: dot) as? DotPinView)?.restyle()
            }
        }
    }

    private func applyRoutes(_ sessions: [MapScene.Session], to map: MKMapView) {
        let wanted = sessions.filter { !$0.route.isEmpty }
        for (id, line) in routes where !wanted.contains(where: { $0.id == id && $0.routeVersion == line.version }) {
            map.removeOverlay(line)
            routes[id] = nil
        }
        for (index, session) in wanted.enumerated() {
            guard let line = routes[session.id] else {
                let line = RouteLine(coordinates: session.route, count: session.route.count)
                line.version = session.routeVersion
                line.color = session.color
                line.isSelected = session.isSelected
                routes[session.id] = line
                // Always drawn in session order. Where routes overlap, a replaced
                // one would otherwise come out on top.
                if let above = wanted[(index + 1)...].lazy.compactMap({ self.routes[$0.id] }).first {
                    map.insertOverlay(line, below: above)
                } else {
                    map.addOverlay(line, level: .aboveRoads)
                }
                continue
            }
            if line.color != session.color || line.isSelected != session.isSelected {
                line.color = session.color
                line.isSelected = session.isSelected
                if let renderer = map.renderer(for: line) as? MKPolylineRenderer {
                    line.style(renderer)
                    renderer.setNeedsDisplay()
                }
            }
        }
    }

    // A stroke only grows until it is cleared, so its length identifies it.
    private func applyStroke(_ points: [CLLocationCoordinate2D], to map: MKMapView) {
        let count = points.count < 2 ? 0 : points.count
        guard stroke?.pointCount ?? 0 != count else { return }
        if let stroke { map.removeOverlay(stroke) }
        stroke = count == 0 ? nil : MKPolyline(coordinates: points, count: count)
        if let stroke { map.addOverlay(stroke, level: .aboveLabels) }
    }

    private func applyMarkers(_ wanted: [MapScene.Marker], to map: MKMapView) {
        let byID = Dictionary(uniqueKeysWithValues: wanted.map { ($0.id, $0) })
        // A renumbered stop is replaced, not mutated: MapKit reads the title once.
        for (id, pin) in markers where byID[id]?.title != pin.title {
            map.removeAnnotation(pin)
            markers[id] = nil
        }
        for marker in wanted {
            guard let pin = markers[marker.id] else {
                let pin = MarkerPin(marker)
                markers[marker.id] = pin
                map.addAnnotation(pin)
                continue
            }
            if !CLLocationCoordinate2D.isSame(pin.coordinate, marker.coordinate) { pin.coordinate = marker.coordinate }
        }
    }

    // MARK: - Views for MapKit

    func renderer(for overlay: any MKOverlay) -> MKOverlayRenderer {
        let renderer = MKPolylineRenderer(overlay: overlay)
        if let line = overlay as? RouteLine {
            line.style(renderer)
        } else {
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 3
            renderer.lineCap = .round
            renderer.lineDashPattern = [6, 4]
        }
        return renderer
    }

    func view(for annotation: any MKAnnotation) -> MKAnnotationView? {
        switch annotation {
        case let dot as DotPin: DotPinView(annotation: dot, reuseIdentifier: nil)
        case let pin as MarkerPin: MarkerPinView(annotation: pin, reuseIdentifier: nil)
        default: nil
        }
    }
}

// The classes below are nonisolated because MapKit's own are; everything added
// here is touched on the main actor only.

nonisolated final class RouteLine: MKPolyline {
    var version = 0
    var color = Color.red
    var isSelected = false

    func style(_ renderer: MKPolylineRenderer) {
        renderer.strokeColor = NSColor(color).withAlphaComponent(isSelected ? 1 : 0.7)
        renderer.lineWidth = isSelected ? 4 : 3
    }
}

nonisolated final class MarkerPin: NSObject, MKAnnotation {
    let marker: MapScene.Marker
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { marker.title }

    init(_ marker: MapScene.Marker) {
        self.marker = marker
        coordinate = marker.coordinate
    }
}

// One session's position. `coordinate` is dynamic because MapKit observes it and
// moves the existing view, so a tick creates nothing.
nonisolated final class DotPin: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var color: Color
    var isSelected: Bool

    init(_ coordinate: CLLocationCoordinate2D, color: Color, isSelected: Bool) {
        self.coordinate = coordinate
        self.color = color
        self.isSelected = isSelected
    }
}

// Neither pin view takes clicks: a drag, press or right-click that starts on a
// pin belongs to the map, which is what hitTest is for. MapKit does not ask it
// when it selects a pin; only a disabled view is left alone.
final class MarkerPinView: MKMarkerAnnotationView {
    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isEnabled = false
        displayPriority = .required
        animatesWhenAdded = false
        guard let marker = (annotation as? MarkerPin)?.marker else { return }
        markerTintColor = marker.tint
        glyphImage = NSImage(systemSymbolName: marker.symbol, accessibilityDescription: marker.title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// The view keeps one size and only the circle inside it changes with selection.
// MapKit does not reposition a view that resizes itself, so the dot would jump.
final class DotPinView: MKAnnotationView {
    static let side: CGFloat = 19
    private let ring = CALayer()
    private let fill = CALayer()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        wantsLayer = true
        layer?.addSublayer(ring)
        layer?.addSublayer(fill)
        isEnabled = false
        displayPriority = .required
        zPriority = .max
        restyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // A layer keeps the colour it was given, so light and dark need a restyle.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    func restyle() {
        guard let dot = annotation as? DotPin else { return }
        // A circle with a stroke centred on its edge, as the SwiftUI dot was:
        // the ring reaches half its width outside the circle and half inside.
        let diameter: CGFloat = dot.isSelected ? 16 : 12
        let ringWidth: CGFloat = dot.isSelected ? 3 : 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            set(ring, diameter: diameter + ringWidth, color: .white)
            set(fill, diameter: diameter - ringWidth, color: NSColor(dot.color))
        }
        CATransaction.commit()
    }

    private func set(_ circle: CALayer, diameter: CGFloat, color: NSColor) {
        circle.frame = CGRect(x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2,
                              width: diameter, height: diameter)
        circle.cornerRadius = diameter / 2
        circle.backgroundColor = color.cgColor
    }
}
