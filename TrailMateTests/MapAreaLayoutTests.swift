import AppKit
import CoreLocation
import MapKit
import Testing
@testable import TrailMate

extension HostedMapAreaTests {
    // The map around the joystick. Making room for the stick by shrinking the map
    // left a dead strip across its whole width (#87); not making room put the stick
    // on top of the zoom control (#57). Both are checked on the real MapArea.
    @MainActor
    struct MapAreaLayoutTests {
        // VirtualJoystickView is a 120 pt circle, padded 24 pt from the corner.
        private static let stickRadius: CGFloat = 60
        private static let stickInset: CGFloat = 84

        // The app's default window, and one short enough for the strip to be half
        // of the map.
        @Test(arguments: [CGFloat(700), 400])
        func theMapTakesInputEverywhereButTheJoystick(windowHeight: CGFloat) async throws {
            let area = try await MapAreaWindow(height: windowHeight)
            let map = try #require(area.map)

            // The stick reserves 168 pt; these x positions are clear of its circle.
            for y in [30.0, 90, 150] {
                for x in [420.0, 660, 900] {
                    let hit = area.hitView(at: NSPoint(x: x, y: y))
                    #expect(hit?.isDescendant(of: map) == true, "(\(x), \(y)) is dead: hit \(String(describing: hit))")
                }
            }
            #expect(area.hitView(at: stickCenter(in: area))?.isDescendant(of: map) == false)
            await area.finish()
        }

        // MapKit hides both controls in a map with less than about 240 pt to spare,
        // so the short window here is one that still has them.
        @Test(arguments: [CGFloat(700), 480])
        func mapKitControlsStayClearOfTheJoystick(windowHeight: CGFloat) async throws {
            let area = try await MapAreaWindow(height: windowHeight)
            let stick = stickCenter(in: area)
            for name in ["ZoomControl", "CompassView"] {
                let control = try #require(area.control(named: name), "the map has no \(name)")
                let frame = control.convert(control.bounds, to: nil)
                let gap = hypot(max(frame.minX - stick.x, 0, stick.x - frame.maxX),
                                max(frame.minY - stick.y, 0, stick.y - frame.maxY))
                #expect(!frame.isEmpty)
                #expect(gap >= Self.stickRadius, "\(name) \(frame) is under the joystick")
            }
            await area.finish()
        }

        // The insets must also move what MapKit calls the centre: to the middle of
        // the part that no sidebar, title bar or joystick covers. A saved region is
        // fitted into that part, after SwiftUI has tried several other sizes.
        @Test(arguments: [CGFloat(700), 400])
        func theSavedRegionFillsTheVisiblePart(windowHeight: CGFloat) async throws {
            let center = CLLocationCoordinate2D(latitude: 24.148, longitude: 120.674)
            let span = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            let area = try await MapAreaWindow(height: windowHeight, region: MKCoordinateRegion(center: center, span: span))
            let map = try #require(area.map)

            let drawn = map.convert(map.convert(center, toPointTo: map), to: nil)
            let visible = map.convert(map.safeAreaRect, to: nil)
            #expect(map.frame.size == area.window.contentView?.bounds.size)
            #expect(visible.minY == 2 * Self.stickInset)
            #expect(abs(drawn.x - visible.midX) < 1)
            #expect(abs(drawn.y - visible.midY) < 1)
            #expect(abs(map.region.span.latitudeDelta / span.latitudeDelta - 1) < 0.02)
            await area.finish()
        }

        private func stickCenter(in area: MapAreaWindow) -> NSPoint {
            NSPoint(x: area.window.contentLayoutRect.width - Self.stickInset, y: Self.stickInset)
        }
    }
}
