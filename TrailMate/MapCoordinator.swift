import AppKit
import CoreLocation
import MapKit
import Observation
import os

// Connects the three things that change the map: SwiftUI (update), the live
// positions (show), and the user's gestures and camera moves.
final class MapCoordinator: NSObject, MKMapViewDelegate, NSGestureRecognizerDelegate {
    private var parent: MapSurface
    private weak var map: ContextMenuMapView?
    private let content = MapContentRenderer()
    let camera = MapCamera()

    private var positions: [UUID: CLLocationCoordinate2D] = [:]
    private var positionFeed: Task<Void, Never>?

    // What the binding last asked for. Compared with the binding, not with the
    // camera: the camera lets go first and the binding follows a turn later.
    private var followRequested = false
    private var lastFocusID: UUID?

    private lazy var longPress = NSPressGestureRecognizer(target: self, action: #selector(pressed))
    private lazy var draw = NSPanGestureRecognizer(target: self, action: #selector(drew))

    private var selectedPosition: CLLocationCoordinate2D? {
        parent.scene.sessions.first(where: \.isSelected).flatMap { positions[$0.id] }
    }

    init(_ parent: MapSurface) {
        self.parent = parent
        // A request made before this view existed has been shown already.
        lastFocusID = parent.focus?.id
    }

    // MARK: - Lifecycle

    func attach(_ map: ContextMenuMapView) {
        self.map = map
        map.delegate = self
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .realistic)
        map.showsCompass = true
        map.showsZoomControls = true
        map.menuProvider = { [weak self] coordinate in
            guard let self, !parent.isDrawing else { return nil }
            return parent.menu(coordinate)
        }
        longPress.minimumPressDuration = 0.5
        for recognizer in [longPress, draw] {
            recognizer.delegate = self
            // On by default for these two, and AppKit then holds back every kind of
            // event, keys included, and drops them once the gesture succeeds: a
            // steering key let go during a press, or Esc during a stroke.
            recognizer.delaysPrimaryMouseButtonEvents = false
            map.addGestureRecognizer(recognizer)
        }
        camera.show(MapCameraPersistence.loadRegion(from: parent.defaults), in: map, animated: false)

        let source = parent.positions
        positionFeed = Task { [weak self] in
            for await latest in Observations({ source() }) {
                guard let self else { return }
                show(latest)
            }
        }
    }

    func stop() {
        positionFeed?.cancel()
    }

    // MARK: - SwiftUI to map

    func update(_ parent: MapSurface) {
        self.parent = parent
        guard let map else { return }
        MapPerf.signposter.emitEvent("scene-apply")
        content.apply(parent.scene, positions: positions, to: map)
        setDrawing(parent.isDrawing, in: map)

        if let focus = parent.focus, focus.id != lastFocusID {
            lastFocusID = focus.id
            if camera.isFollowing { endFollow() }
            camera.show(focus.region, in: map, animated: true)
        }
        if parent.isFollowing != followRequested {
            followRequested = parent.isFollowing
            if !followRequested {
                if camera.isFollowing { camera.letGo() }
            } else if let dot = selectedPosition {
                camera.follow(dot, in: map)
            } else {
                endFollow()
            }
        }
        trackSelected()
    }

    // Drawing claims the drag, so the camera has to hold still under it. Zoom
    // stays on: it does not collide with a one-button drag.
    private func setDrawing(_ isDrawing: Bool, in map: MKMapView) {
        guard draw.isEnabled != isDrawing else { return }
        draw.isEnabled = isDrawing
        longPress.isEnabled = !isDrawing
        map.isScrollEnabled = !isDrawing
        map.isRotateEnabled = !isDrawing
        map.isPitchEnabled = !isDrawing
    }

    // MARK: - Live positions to map

    private func show(_ latest: [SessionPosition]) {
        guard let map else { return }
        MapPerf.signposter.emitEvent("dot-move")
        positions = Dictionary(uniqueKeysWithValues: latest.compactMap { position in
            position.coordinate.map { (position.id, $0) }
        })
        content.applyDots(parent.scene.sessions, positions: positions, to: map)
        trackSelected()
    }

    private func trackSelected() {
        guard camera.isFollowing, let map else { return }
        if let dot = selectedPosition { camera.dotMoved(to: dot, in: map) } else { endFollow() }
    }

    private func endFollow() {
        camera.letGo()
        // Deferred, because this can run inside a SwiftUI update.
        Task { parent.isFollowing = false }
    }

    // MARK: - Camera reports

    func geometryChanged() {
        if let map { camera.geometryChanged(in: map) }
    }

    // MapKit also reports in the middle of a layout, when frame, camera and safe
    // area disagree, so the question is asked once the turn is over. By then we
    // may have moved the camera again, which the stamp shows.
    private func cameraChanged(settled: Bool) {
        let stamp = camera.stamp
        Task {
            guard let map else { return }
            if camera.stamp == stamp {
                if camera.cameraChanged(in: map, settled: settled) {
                    parent.isFollowing = false
                } else if settled {
                    // The dot is not tracked during a glide, so a teleport or a
                    // session switch may have left it elsewhere.
                    trackSelected()
                }
            }
            // Last, when the camera knows whether the user moved the map.
            if settled { MapCameraPersistence.save(camera.regionToSave(of: map), to: parent.defaults) }
        }
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        cameraChanged(settled: false)
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        cameraChanged(settled: true)
    }

    // MARK: - Drawing for MapKit

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        content.renderer(for: overlay)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        content.view(for: annotation)
    }

    // MARK: - Gestures

    // Points always come from location(in: map), which is already in the space
    // convert(_:toCoordinateFrom:) expects.

    @objc private func pressed(_ recognizer: NSPressGestureRecognizer) {
        guard recognizer.state == .ended, let map else { return }
        parent.onLongPress(map.convert(recognizer.location(in: map), toCoordinateFrom: map))
    }

    @objc private func drew(_ recognizer: NSPanGestureRecognizer) {
        guard let map else { return }
        let point = recognizer.location(in: map)
        switch recognizer.state {
        case .began:
            // A pan begins a few points after the mouse went down; the stroke
            // starts where it did.
            let moved = recognizer.translation(in: map)
            send(NSPoint(x: point.x - moved.x, y: point.y - moved.y), in: map)
            send(point, in: map)
        case .changed:
            send(point, in: map)
        case .ended:
            parent.onStroke(.ended)
        case .cancelled, .failed:
            parent.onStroke(.cancelled)
        default:
            break
        }
    }

    private func send(_ point: NSPoint, in map: MKMapView) {
        parent.onStroke(.point(point, map.convert(point, toCoordinateFrom: map)))
    }

    // MapKit's own recognizers must keep working beside ours.
    func gestureRecognizer(
        _ gestureRecognizer: NSGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer
    ) -> Bool {
        true
    }
}
