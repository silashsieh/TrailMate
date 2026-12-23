import AppKit
import CoreLocation
import MapKit
import Observation
import SwiftUI
import Testing
@testable import TrailMate

// How SwiftUI state, live positions and MapKit's reports meet in the coordinator.
@MainActor
struct MapCoordinatorTests {
    private static let taipei = CLLocationCoordinate2D(latitude: 25.033, longitude: 121.565)
    private static let taichung = CLLocationCoordinate2D(latitude: 24.148, longitude: 120.674)

    // MARK: - Follow and the binding

    @Test func followCentresOnTheSelectedSession() async {
        let h = await Harness(a: Self.taipei, b: Self.taichung)
        h.follow()
        #expect(await h.wait { h.offset(of: Self.taipei) < 1 })
        await h.settle()
        #expect(h.isFollowing)
    }

    @Test func followWithNoPositionTurnsItselfOffAgain() async {
        let h = await Harness(a: nil, b: Self.taichung)
        h.follow()
        #expect(await h.wait { !h.isFollowing })
        #expect(!h.coordinator.camera.isFollowing)
    }

    @Test func followMovesToANewlySelectedSessionOrEndsWithoutAPosition() async {
        let h = await Harness(a: Self.taipei, b: Self.taichung)
        h.follow()
        await h.settle()

        h.select(.b)
        #expect(await h.wait { h.offset(of: Self.taichung) < 1 })
        await h.settle()
        #expect(h.isFollowing)

        h.positions.a = nil
        #expect(await h.wait { h.dotCount == 1 })
        await h.settle()
        #expect(h.isFollowing)
        h.select(.a)
        #expect(await h.wait { !h.isFollowing })
    }

    @Test func clearingThePositionEndsFollowAndRemovesTheDot() async {
        let h = await Harness(a: Self.taipei, b: nil)
        h.follow()
        await h.settle()
        #expect(h.dotCount == 1)
        h.positions.a = nil
        #expect(await h.wait { !h.isFollowing })
        #expect(h.dotCount == 0)
    }

    @Test func movingTheMapEndsFollowInTheBinding() async {
        let h = await Harness(a: Self.taipei, b: nil)
        h.follow()
        await h.settle()
        h.map.setCenter(Self.taichung, animated: false)
        #expect(await h.wait { !h.isFollowing })
    }

    // MARK: - Overlapping glides

    // MapKit reports the end of an interrupted glide while the next one starts.
    // Read a turn later, that old report says "settled, and not at the target",
    // which is exactly what a glide the user stopped looks like.
    @Test func aReportFromBeforeOurOwnMoveIsIgnored() async {
        let h = await Harness(a: Self.taipei, b: Self.taichung)
        h.coordinator.camera.animates = { _ in true }
        h.map.staysPut = true
        h.follow()
        h.coordinator.mapView(h.map, regionDidChangeAnimated: true)
        h.isFollowing = false
        h.update()
        h.follow()
        h.map.staysPut = false
        h.map.park(at: Self.taichung)
        await h.settle()
        #expect(h.isFollowing)
        #expect(h.coordinator.camera.isFollowing)
    }

    // Ticks are ignored during a glide, and an idle session sends none, so the
    // landing is the only chance to notice that the dot to follow has changed.
    @Test func aSelectionChangedMidGlideIsFollowedOnLanding() async {
        let h = await Harness(a: Self.taipei, b: Self.taichung)
        h.coordinator.camera.animates = { _ in true }
        h.map.staysPut = true
        h.follow()
        h.select(.b)
        let stamp = h.coordinator.camera.stamp

        h.map.staysPut = false
        h.coordinator.camera.animates = { _ in false }
        h.map.park(at: Self.taipei)
        h.coordinator.mapView(h.map, regionDidChangeAnimated: true)
        #expect(await h.wait { h.coordinator.camera.stamp > stamp })
        #expect(h.isFollowing)
        #expect(h.offset(of: Self.taichung) < 1)
    }

    // MARK: - Focus

    @Test func focusTakesTheCameraFromFollow() async {
        let h = await Harness(a: Self.taipei, b: nil)
        h.follow()
        await h.settle()
        h.focus = MapFocusRequest(region: MapRegionMath.region(around: Self.taichung))
        h.update()
        #expect(await h.wait { !h.isFollowing })
        #expect(h.offset(of: Self.taichung) < 1)

        // Applying the same request again must not pull the map back.
        h.map.setCenter(Self.taipei, animated: false)
        h.update()
        await h.settle()
        #expect(h.offset(of: Self.taipei) < 1)
    }

    // The window can be closed and reopened long after a saved place was chosen.
    @Test func aFocusFromBeforeTheMapExistedIsNotReplayed() async {
        let h = await Harness(a: nil, b: nil, focus: MapFocusRequest(region: MapRegionMath.region(around: Self.taichung)))
        #expect(h.offset(of: Self.taichung) > 100)
    }

    // MARK: - The saved region

    // SwiftUI may create the view several turns before it gives it a size, and
    // then tries a few sizes on the way to the final one.
    @Test func theSavedRegionSurvivesTheWaitForAFirstLayout() async {
        let h = await Harness(a: nil, b: nil, saved: Self.region(Self.taichung, 0.02), size: .zero)
        h.coordinator.mapView(h.map, regionDidChangeAnimated: false)
        await h.settle()
        for size in [CGSize(width: 488, height: 194), CGSize(width: 780, height: 60), CGSize(width: 780, height: 700)] {
            h.map.frame.size = size
            h.coordinator.geometryChanged()
            await h.settle()
        }
        #expect(h.offset(of: Self.taichung) < 1)
        let span = h.map.region.span
        #expect(abs(min(span.latitudeDelta, span.longitudeDelta) / 0.02 - 1) < 0.02, "\(span)")
    }

    // The view shows more than the region in one direction. Saving that would fit
    // it again at the next window shape, and the map would open further out each time.
    @Test func resizingTheWindowDoesNotChangeTheSavedRegion() async {
        let saved = Self.region(Self.taichung, 0.02)
        let h = await Harness(a: nil, b: nil, saved: saved)
        for size in [CGSize(width: 1100, height: 400), CGSize(width: 500, height: 900)] {
            h.map.frame.size = size
            h.coordinator.geometryChanged()
            await h.settle()
            #expect(max(h.map.region.span.latitudeDelta, h.map.region.span.longitudeDelta) > 0.03)
            #expect(isSame(h.savedRegion, saved, tolerance: 1e-9), "\(size): \(h.savedRegion)")
        }
    }

    @Test func whereTheUserLeavesTheMapIsSaved() async throws {
        let h = await Harness(a: nil, b: nil)
        h.map.setCenter(Self.taichung, animated: false)
        #expect(await h.wait { isSame(h.savedRegion, h.map.region, tolerance: 1e-6) })
        #expect(abs(h.savedRegion.center.latitude - Self.taichung.latitude) < 0.001)

        // A zoom from the restored region keeps its centre.
        let fresh = await Harness(a: nil, b: nil)
        let zoomed = try #require(fresh.map.camera.copy() as? MKMapCamera)
        zoomed.centerCoordinateDistance /= 4
        fresh.map.setCamera(zoomed, animated: false)
        #expect(await fresh.wait { isSame(fresh.savedRegion, fresh.map.region, tolerance: 1e-6) })
        #expect(fresh.savedRegion.span.latitudeDelta < 0.02)
    }

    nonisolated private static func region(_ center: CLLocationCoordinate2D, _ span: CLLocationDegrees) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
    }

    private func isSame(_ a: MKCoordinateRegion, _ b: MKCoordinateRegion, tolerance: Double) -> Bool {
        abs(a.center.latitude - b.center.latitude) < tolerance && abs(a.center.longitude - b.center.longitude) < tolerance
            && abs(a.span.latitudeDelta - b.span.latitudeDelta) < tolerance
            && abs(a.span.longitudeDelta - b.span.longitudeDelta) < tolerance
    }

    // MARK: - Drawing

    @Test func drawingHoldsTheCameraAndHidesTheMenu() async {
        let h = await Harness(a: Self.taipei, b: nil)
        #expect(h.map.isScrollEnabled && h.map.isRotateEnabled && h.map.isPitchEnabled)
        #expect(h.map.menuProvider?(Self.taipei) != nil)

        h.isDrawing = true
        h.update()
        #expect(!h.map.isScrollEnabled && !h.map.isRotateEnabled && !h.map.isPitchEnabled)
        #expect(h.map.isZoomEnabled)
        #expect(h.map.menuProvider?(Self.taipei) == nil)

        h.isDrawing = false
        h.update()
        #expect(h.map.isScrollEnabled && h.map.isRotateEnabled && h.map.isPitchEnabled)
        #expect(h.map.menuProvider?(Self.taipei) != nil)
    }

    // MARK: - Harness

    @Observable final class Positions {
        var a: CLLocationCoordinate2D?
        var b: CLLocationCoordinate2D?
    }

    enum Selection { case a, b }

    // Plays SwiftUI's part: holds the state MapArea holds and calls update.
    @MainActor
    final class Harness {
        let map: GlidingMapView
        let positions = Positions()
        private(set) var coordinator: MapCoordinator!
        var isFollowing = false
        var isDrawing = false
        var focus: MapFocusRequest?
        private var selection = Selection.a
        private let a = UUID()
        private let b = UUID()
        private let defaultsSuite = TestDefaults.checkOut()
        private let defaults: UserDefaults

        // Starts a little away from both sessions unless told otherwise.
        init(
            a: CLLocationCoordinate2D?, b: CLLocationCoordinate2D?, focus: MapFocusRequest? = nil,
            saved: MKCoordinateRegion = region(CLLocationCoordinate2D(latitude: 25.02, longitude: 121.55), 0.05),
            size: CGSize = CGSize(width: 800, height: 600)
        ) async {
            defaults = UserDefaults(suiteName: defaultsSuite)!
            MapCameraPersistence.save(saved, to: defaults)
            map = TestMaps.keep(GlidingMapView(frame: NSRect(origin: .zero, size: size)))
            positions.a = a
            positions.b = b
            self.focus = focus
            coordinator = MapCoordinator(surface)
            coordinator.attach(map)
            update()
            // Follow needs to know the positions first.
            let expected = [a, b].count { $0 != nil }
            _ = await wait { dotCount == expected }
            await settle()
        }

        isolated deinit {
            coordinator.stop()
            TestDefaults.checkIn(defaultsSuite)
        }

        var savedRegion: MKCoordinateRegion { MapCameraPersistence.loadRegion(from: defaults) }

        var dotCount: Int { map.annotations.count { $0 is DotPin } }

        func offset(of coordinate: CLLocationCoordinate2D) -> CGFloat { map.pointsFromCenter(to: coordinate) }

        func update() { coordinator.update(surface) }

        func follow() {
            isFollowing = true
            update()
        }

        func select(_ selection: Selection) {
            self.selection = selection
            update()
        }

        // Positions arrive through an async sequence and reports a turn late. Wait
        // for what should happen: on a busy machine it can take seconds. Settle only
        // before checking that nothing did.
        func wait(until condition: () -> Bool) async -> Bool {
            for _ in 0..<500 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return condition()
        }

        func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

        private var surface: MapSurface {
            let positions = positions, a = a, b = b
            return MapSurface(
                scene: MapScene(sessions: [
                    .init(id: a, color: .red, isSelected: selection == .a, routeVersion: 0, route: []),
                    .init(id: b, color: .blue, isSelected: selection == .b, routeVersion: 0, route: []),
                ]),
                focus: focus,
                isDrawing: isDrawing,
                insets: EdgeInsets(),
                defaults: defaults,
                // Weak, because the coordinator writes a turn late and the test may be over.
                isFollowing: Binding { [weak self] in self?.isFollowing ?? false } set: { [weak self] in self?.isFollowing = $0 },
                positions: { [.init(id: a, coordinate: positions.a), .init(id: b, coordinate: positions.b)] },
                onLongPress: { _ in },
                onStroke: { _ in },
                menu: { _ in NSMenu() }
            )
        }
    }
}

private extension MKMapView {
    // Put the camera somewhere without the coordinator hearing about it, as an
    // animation under way would.
    func park(at coordinate: CLLocationCoordinate2D) {
        let delegate = delegate
        self.delegate = nil
        setCenter(coordinate, animated: false)
        self.delegate = delegate
    }
}
