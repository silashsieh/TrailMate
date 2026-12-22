import CoreLocation
import MapKit
import os

// The only code that moves the camera. It remembers what it was asked to show
// and where that left the camera; Follow is on exactly as long as the camera is
// still there, whichever gesture, button or key moved it away.
final class MapCamera {
    // How far the dot may drift before the map glides back to it, as a share of
    // the smaller visible side. Each glide costs a burst of rendering, so a
    // smaller value follows more tightly and uses more CPU.
    static let followSlack = 0.12

    private enum Target {
        case region(MKCoordinateRegion)
        case dot
    }

    private var hold: (target: Target, pose: CameraPose)?
    private var isGliding = false

    // Bumped after each of our own MapKit calls. A report made before or during a
    // call says nothing about where that call leaves the camera, so the
    // coordinator drops reports with an older stamp.
    private(set) var stamp = 0

    // MapKit does not run animations in a hidden or covered window.
    var animates: (MKMapView) -> Bool = { $0.window?.occlusionState.contains(.visible) == true }

    var isFollowing: Bool {
        if case .dot = hold?.target { true } else { false }
    }

    func show(_ region: MKCoordinateRegion, in map: MKMapView, animated: Bool) {
        isGliding = animated && animates(map)
        move { map.setRegion(region, animated: isGliding) }
        hold = (.region(region), CameraPose(of: map, center: region.center))
    }

    func follow(_ dot: CLLocationCoordinate2D, in map: MKMapView) {
        glide(to: dot, in: map)
    }

    func letGo() {
        hold = nil
        isGliding = false
    }

    func dotMoved(to dot: CLLocationCoordinate2D, in map: MKMapView) {
        guard isFollowing, !(isGliding && animates(map)) else { return }
        let visible = map.safeAreaRect.size
        if map.pointsFromCenter(to: dot) > Self.followSlack * min(visible.width, visible.height) {
            glide(to: dot, in: map)
        }
    }

    // The view size or safe area changed: put the camera back where it was held.
    func geometryChanged(in map: MKMapView) {
        guard let hold, !map.safeAreaRect.isEmpty else { return }
        switch hold.target {
        case .region(let region):
            show(region, in: map, animated: false)
        case .dot:
            isGliding = false
            move { map.setCenter(hold.pose.center, animated: false) }
        }
    }

    // MapKit reported a camera change. Returns true when it ended Follow. A map
    // that shows nothing, such as one still waiting for its first layout, says
    // nothing about the user either.
    func cameraChanged(in map: MKMapView, settled: Bool) -> Bool {
        guard let pose = hold?.pose, !map.safeAreaRect.isEmpty else { return false }
        if isGliding {
            guard settled else { return false }
            isGliding = false
            // Judged by arrival only: MapKit rescales by latitude when zoomed far out.
            guard map.pointsFromCenter(to: pose.center) > 2 else {
                hold?.pose = CameraPose(of: map, center: pose.center)
                return false
            }
        } else if pose.matches(map) {
            return false
        }
        defer { letGo() }
        return isFollowing
    }

    private func glide(to dot: CLLocationCoordinate2D, in map: MKMapView) {
        isGliding = animates(map) && map.pointsFromCenter(to: dot) > 1
        MapPerf.signposter.emitEvent("camera-glide")
        move { map.setCenter(dot, animated: isGliding) }
        hold = (.dot, CameraPose(of: map, center: dot))
    }

    private func move(_ body: () -> Void) {
        body()
        stamp += 1
    }
}
