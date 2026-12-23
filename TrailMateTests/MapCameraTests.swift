import AppKit
import CoreLocation
import MapKit
import Testing
@testable import TrailMate

// Follow is on exactly as long as the camera is where Follow put it. The map
// sits in a window that is never shown, where MapKit does not animate, so each
// move has happened when the call returns. The glide tests override `animates`
// and use a map that stays put.
@MainActor
struct MapCameraTests {
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
        styleMask: [.borderless], backing: .buffered, defer: false
    )
    private let map = TestMaps.keep(GlidingMapView(frame: NSRect(x: 0, y: 0, width: 800, height: 600)))
    private let camera = MapCamera()
    private let dot = CLLocationCoordinate2D(latitude: 25.033, longitude: 121.565)
    private let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.555),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )

    init() {
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(map)
        map.setRegion(region, animated: false)
        // AppKit announces a safe-area change only to a view whose safe area has
        // been read; MapHostView does that on every layout.
        _ = map.safeAreaInsets
    }

    // MARK: - What keeps Follow on

    @Test func followSurvivesResizingInsetsAndMovement() {
        camera.follow(dot, in: map)
        #expect(camera.isFollowing)
        #expect(offset(of: dot) < 1)

        for size in [CGSize(width: 920, height: 690), CGSize(width: 500, height: 300), CGSize(width: 800, height: 600)] {
            map.frame.size = size
            camera.geometryChanged(in: map)
            expectStillFollowing("resized to \(size)")
        }
        for bottom in [CGFloat(168), 0] {
            setBottomInset(bottom)
            camera.geometryChanged(in: map)
            expectStillFollowing("bottom inset \(bottom)")
        }
        for step in 1...40 {
            let moved = CLLocationCoordinate2D(latitude: dot.latitude + Double(step) * 0.0004, longitude: dot.longitude)
            camera.dotMoved(to: moved, in: map)
            #expect(!camera.cameraChanged(in: map, settled: true))
            #expect(offset(of: moved) <= slack + 1, "step \(step)")
        }
        #expect(camera.isFollowing)
    }

    @Test func aOnePointNudgeKeepsFollowOn() {
        camera.follow(dot, in: map)
        pan(byPoints: 1)
        #expect(!camera.cameraChanged(in: map, settled: true))
        #expect(camera.isFollowing)
    }

    // MARK: - What ends it

    enum UserMove: CaseIterable { case pan, zoom, rotate, pitch }

    @Test(arguments: UserMove.allCases)
    func followEndsWhenTheUserMovesTheCamera(_ move: UserMove) throws {
        // Close enough in for MapKit to allow a pitch.
        map.setRegion(MKCoordinateRegion(center: dot, latitudinalMeters: 1_000, longitudinalMeters: 1_000), animated: false)
        camera.follow(dot, in: map)

        let moved = try #require(map.camera.copy() as? MKMapCamera)
        switch move {
        case .pan: pan(byPoints: 4)
        case .zoom: moved.centerCoordinateDistance *= 1.1
        case .rotate: moved.heading = 10
        case .pitch: moved.pitch = 20
        }
        if move != .pan { map.setCamera(moved, animated: false) }

        #expect(camera.cameraChanged(in: map, settled: false))
        #expect(!camera.isFollowing)
        // Once let go it has no more to report, and no more to move.
        #expect(!camera.cameraChanged(in: map, settled: true))
        let stamp = camera.stamp
        camera.dotMoved(to: region.center, in: map)
        camera.geometryChanged(in: map)
        #expect(camera.stamp == stamp)
    }

    // MARK: - The band the dot may drift in

    @Test func theCameraMovesOnlyWhenTheDotLeavesTheBand() {
        camera.follow(dot, in: map)
        let stamp = camera.stamp

        camera.dotMoved(to: coordinate(rightOfCenterBy: slack - 4), in: map)
        #expect(camera.stamp == stamp)

        let outside = coordinate(rightOfCenterBy: slack + 4)
        camera.dotMoved(to: outside, in: map)
        #expect(camera.stamp == stamp + 1)
        #expect(offset(of: outside) < 1)
    }

    // The joystick's inset moves the visible centre away from the middle of the
    // view. Measuring from the middle put a perfectly centred dot 84 pt off, and
    // the map recentred on every tick.
    @Test func theJoystickInsetDoesNotCauseConstantRecentring() {
        setBottomInset(168)
        camera.follow(dot, in: map)
        let stamp = camera.stamp
        for step in 0..<20 {
            camera.dotMoved(to: coordinate(rightOfCenterBy: CGFloat(step)), in: map)
        }
        #expect(camera.stamp == stamp)
    }

    // MARK: - Glides

    @Test func ticksDuringAGlideAreIgnored() {
        startGlide()
        let stamp = camera.stamp
        camera.dotMoved(to: coordinate(rightOfCenterBy: slack + 20), in: map)
        #expect(camera.stamp == stamp)
        // Reports from under way do not end Follow either.
        #expect(!camera.cameraChanged(in: map, settled: false))
        #expect(camera.isFollowing)
    }

    @Test func aGlideThatLandsKeepsFollowAndAcceptsTicksAgain() {
        startGlide()
        map.staysPut = false
        map.setCenter(dot, animated: false)
        #expect(!camera.cameraChanged(in: map, settled: true))
        #expect(camera.isFollowing)

        let stamp = camera.stamp
        camera.dotMoved(to: coordinate(rightOfCenterBy: slack + 20), in: map)
        #expect(camera.stamp == stamp + 1)
    }

    @Test func aGlideThatMissesItsTargetEndsFollow() {
        startGlide()
        map.staysPut = false
        map.setCenter(CLLocationCoordinate2D(latitude: 25.05, longitude: 121.58), animated: false)
        #expect(camera.cameraChanged(in: map, settled: true))
        #expect(!camera.isFollowing)
    }

    // No landing is reported when MapKit jumps, so waiting for one would ignore
    // every later tick and the dot would walk off the map.
    @Test func followGoesOnWhenMapKitJumpsInsteadOfGliding() {
        camera.animates = { _ in true }
        camera.follow(dot, in: map)
        let outside = coordinate(rightOfCenterBy: slack + 20)
        camera.dotMoved(to: outside, in: map)
        #expect(offset(of: outside) < 1)
        #expect(camera.isFollowing)
    }

    // MARK: - Showing a region

    // SwiftUI lays the view out at provisional sizes first, one of them 488x194.
    // Fitting the saved region once, at the first of them, restored it at
    // several times its zoom.
    @Test func aRegionIsRefittedAtEverySizeUntilTheUserMovesTheMap() {
        let fresh = TestMaps.keep(MKMapView(frame: .zero))
        window.contentView?.addSubview(fresh)
        camera.show(region, in: fresh, animated: false)
        #expect(!camera.cameraChanged(in: fresh, settled: true))
        for size in [CGSize(width: 488, height: 194), CGSize(width: 780, height: 60), CGSize(width: 780, height: 700)] {
            fresh.frame.size = size
            camera.geometryChanged(in: fresh)
            #expect(!camera.cameraChanged(in: fresh, settled: true))
            let span = fresh.region.span
            // Whichever axis is the tight one shows exactly what was asked for.
            let tightest = min(span.latitudeDelta, span.longitudeDelta) / 0.05
            #expect(abs(tightest - 1) < 0.02, "\(size): \(span)")
            #expect(fresh.pointsFromCenter(to: region.center) < 1)
        }
        #expect(!camera.isFollowing)

        fresh.setCenter(dot, animated: false)
        #expect(!camera.cameraChanged(in: fresh, settled: true))
        let stamp = camera.stamp
        fresh.frame.size = CGSize(width: 800, height: 600)
        camera.geometryChanged(in: fresh)
        #expect(camera.stamp == stamp)
    }

    // MapKit reports no landing when it has nothing to animate: it jumps to some
    // far regions within the call, and does nothing for one it already shows. The
    // next report is then the user's own.
    @Test func aRegionReachedWithoutAGlideIsLetGoWhenTheUserZooms() throws {
        camera.animates = { _ in true }
        camera.show(region, in: map, animated: true)
        try #require(offset(of: region.center) < 1)

        // The zoom buttons keep the centre.
        let zoomed = try #require(map.camera.copy() as? MKMapCamera)
        zoomed.centerCoordinateDistance /= 2
        map.setCamera(zoomed, animated: false)
        #expect(!camera.cameraChanged(in: map, settled: true))

        let stamp = camera.stamp, span = map.region.span.latitudeDelta
        map.frame.size = CGSize(width: 800, height: 620)
        camera.geometryChanged(in: map)
        #expect(camera.stamp == stamp)
        #expect(abs(map.region.span.latitudeDelta / span - 1) < 0.05)
    }

    @Test func showingARegionTakesTheCameraFromFollow() {
        camera.follow(dot, in: map)
        camera.show(region, in: map, animated: true)
        #expect(!camera.isFollowing)
        #expect(offset(of: region.center) < 1)
    }

    // MARK: - Helpers

    private func startGlide() {
        camera.animates = { _ in true }
        map.staysPut = true
        camera.follow(dot, in: map)
    }

    private var slack: CGFloat {
        MapCamera.followSlack * min(map.safeAreaRect.width, map.safeAreaRect.height)
    }

    private func offset(of coordinate: CLLocationCoordinate2D) -> CGFloat {
        map.pointsFromCenter(to: coordinate)
    }

    private func coordinate(rightOfCenterBy points: CGFloat) -> CLLocationCoordinate2D {
        let center = map.convert(map.centerCoordinate, toPointTo: map)
        return map.convert(CGPoint(x: center.x + points, y: center.y), toCoordinateFrom: map)
    }

    private func pan(byPoints points: CGFloat) {
        map.setCenter(coordinate(rightOfCenterBy: points), animated: false)
    }

    // Checks that the visible centre really moved, or the tests using this would
    // pass whatever the camera measured from.
    private func setBottomInset(_ inset: CGFloat) {
        map.additionalSafeAreaInsets.bottom = inset
        let center = map.convert(map.centerCoordinate, toPointTo: map)
        #expect(abs(abs(center.y - map.bounds.midY) - inset / 2) < 1)
    }

    private func expectStillFollowing(_ change: String) {
        #expect(!camera.cameraChanged(in: map, settled: true), "\(change)")
        #expect(camera.isFollowing, "\(change)")
        #expect(offset(of: dot) < 1.5, "\(change)")
    }
}
