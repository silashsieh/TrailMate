import AppKit
import CoreLocation
import MapKit
import SwiftUI
import Testing
@testable import TrailMate

// The renderer may only touch what changed. Object identity is the evidence:
// an overlay or annotation that is replaced makes MapKit rebuild and redraw it.
@MainActor
struct MapContentRendererTests {
    private let map = TestMaps.keep(MKMapView(frame: CGRect(x: 0, y: 0, width: 400, height: 400)))
    private let renderer = MapContentRenderer()
    private let a = UUID()
    private let b = UUID()
    private let lineA = [point(25.033, 121.565), point(25.034, 121.566)]
    private let lineB = [point(25.040, 121.560), point(25.041, 121.561)]

    @Test func applyingTheSameSceneTwiceKeepsEveryObject() {
        let scene = MapScene(
            sessions: [session(a, selected: true, route: lineA), session(b, color: .blue, route: lineB)],
            markers: [marker("start", "Start", point(25.030, 121.564)), marker("stop-1", "Stop 1", point(25.037, 121.565))],
            stroke: lineB
        )
        let positions = [a: lineA[0], b: lineB[0]]
        renderer.apply(scene, positions: positions, to: map)
        let before = objects()
        #expect(map.overlays.count == 3)
        #expect(map.annotations.count == 4)

        renderer.apply(scene, positions: positions, to: map)
        #expect(objects() == before)
    }

    @Test func aNewRouteVersionReplacesOnlyThatSessionsLine() throws {
        renderer.apply(MapScene(sessions: [session(a, route: lineA), session(b, color: .blue, route: lineB)]), positions: [:], to: map)
        let oldA = try #require(line(.red))
        let oldB = try #require(line(.blue))

        let longer = lineA + [point(25.035, 121.567)]
        renderer.apply(MapScene(sessions: [session(a, version: 2, route: longer), session(b, color: .blue, route: lineB)]), positions: [:], to: map)
        #expect(line(.red) !== oldA)
        #expect(line(.red)?.pointCount == 3)
        #expect(line(.blue) === oldB)
        #expect(map.overlays.count == 2)

        renderer.apply(MapScene(sessions: [session(a, version: 3, route: []), session(b, color: .blue, route: lineB)]), positions: [:], to: map)
        #expect(line(.red) == nil)
        #expect(line(.blue) === oldB)
    }

    // Where routes overlap, the last one drawn hides the others, so the order must
    // not depend on which was edited last.
    @Test func routesAreDrawnInSessionOrder() {
        let ids = (0..<5).map { _ in UUID() }
        let colors: [Color] = [.red, .blue, .green, .orange, .purple]
        func sessions(versions: [Int], empty: Int? = nil) -> [MapScene.Session] {
            ids.indices.map { session(ids[$0], color: colors[$0], version: versions[$0], route: $0 == empty ? [] : lineA) }
        }
        var drawn: [Color] { map.overlays(in: .aboveRoads).compactMap { ($0 as? RouteLine)?.color } }

        renderer.apply(MapScene(sessions: sessions(versions: [1, 1, 1, 1, 1], empty: 3)), positions: [:], to: map)
        #expect(drawn == [.red, .blue, .green, .purple])
        // Edits at both ends and in the middle, and a route where there was none.
        renderer.apply(MapScene(sessions: sessions(versions: [2, 1, 2, 2, 1])), positions: [:], to: map)
        #expect(drawn == colors)
        renderer.apply(MapScene(sessions: sessions(versions: [2, 1, 2, 2, 2])), positions: [:], to: map)
        #expect(drawn == colors)
    }

    @Test func selectionRestylesInPlace() throws {
        let positions = [a: lineA[0]]
        renderer.apply(MapScene(sessions: [session(a, route: lineA)]), positions: positions, to: map)
        let line = try #require(line(.red))
        let dot = try #require(dots.first)
        #expect(!line.isSelected && !dot.isSelected)

        renderer.apply(MapScene(sessions: [session(a, selected: true, route: lineA)]), positions: positions, to: map)
        #expect(self.line(.red) === line)
        #expect(dots.first === dot)
        #expect(line.isSelected && dot.isSelected)
    }

    // MapKit moves a pin's view only when its coordinate changes, so a view that
    // resized or moved itself on selection would leave the dot in the wrong place.
    @Test func restylingTheDotLeavesItsFrameAlone() throws {
        renderer.apply(MapScene(sessions: [session(a)]), positions: [a: lineA[0]], to: map)
        let dot = try #require(dots.first)
        let view = try #require(renderer.view(for: dot) as? DotPinView)
        view.frame.origin = CGPoint(x: 100, y: 80)
        let frame = view.frame
        #expect(frame.size == CGSize(width: 19, height: 19))
        #expect(circleDiameters(of: view) == [14, 10])

        dot.isSelected = true
        view.restyle()
        #expect(view.frame == frame)
        #expect(circleDiameters(of: view) == [19, 13])
    }

    @Test func aDotAppearsMovesInPlaceAndDisappearsWithItsPosition() throws {
        let sessions = [session(a, selected: true), session(b, color: .blue)]
        renderer.apply(MapScene(sessions: sessions), positions: [:], to: map)
        #expect(dots.isEmpty)

        renderer.applyDots(sessions, positions: [a: lineA[0]], to: map)
        let dot = try #require(dots.first)
        renderer.applyDots(sessions, positions: [a: lineA[1]], to: map)
        #expect(dots.count == 1)
        #expect(dots.first === dot)
        #expect(CLLocationCoordinate2D.isSame(dot.coordinate, lineA[1]))

        renderer.applyDots(sessions, positions: [:], to: map)
        #expect(dots.isEmpty)
    }

    @Test func removingASessionRemovesItsRouteAndDot() {
        let positions = [a: lineA[0], b: lineB[0]]
        renderer.apply(MapScene(sessions: [session(a, route: lineA), session(b, color: .blue, route: lineB)]), positions: positions, to: map)
        renderer.apply(MapScene(sessions: [session(a, route: lineA)]), positions: positions, to: map)
        #expect(line(.blue) == nil)
        #expect(line(.red) != nil)
        #expect(dots.map(\.color) == [.red])
    }

    @Test func removingAStopRelabelsTheLaterOnes() throws {
        let first = marker("stop-x", "Stop 1", lineA[0], symbol: "1.circle.fill")
        let second = marker("stop-y", "Stop 2", lineA[1], symbol: "2.circle.fill")
        renderer.apply(MapScene(markers: [first, second]), positions: [:], to: map)

        renderer.apply(MapScene(markers: [marker("stop-y", "Stop 1", lineA[1], symbol: "1.circle.fill")]), positions: [:], to: map)
        let pin = try #require(pins.first)
        #expect(pins.count == 1)
        #expect(pin.title == "Stop 1")
        #expect(pin.marker.symbol == "1.circle.fill")
        #expect(CLLocationCoordinate2D.isSame(pin.coordinate, lineA[1]))
    }

    @Test func movingAMarkerKeepsItsPin() throws {
        renderer.apply(MapScene(markers: [marker("end", "End", lineA[0])]), positions: [:], to: map)
        let pin = try #require(pins.first)
        renderer.apply(MapScene(markers: [marker("end", "End", lineA[1])]), positions: [:], to: map)
        #expect(pins.first === pin)
        #expect(CLLocationCoordinate2D.isSame(pin.coordinate, lineA[1]))
    }

    @Test func aStrokeNeedsTwoPointsGrowsAndClears() {
        renderer.apply(MapScene(stroke: [lineA[0]]), positions: [:], to: map)
        #expect(map.overlays.isEmpty)
        renderer.apply(MapScene(stroke: lineA), positions: [:], to: map)
        renderer.apply(MapScene(stroke: lineA + lineB), positions: [:], to: map)
        #expect(map.overlays.map { ($0 as? MKPolyline)?.pointCount } == [4])
        renderer.apply(MapScene(), positions: [:], to: map)
        #expect(map.overlays.isEmpty)
    }

    @Test func routesAndStrokeKeepTheirStyles() throws {
        renderer.apply(MapScene(sessions: [session(a, selected: true, route: lineA), session(b, color: .blue, route: lineB)], stroke: lineA), positions: [:], to: map)
        let selected = try #require(line(.red).map { renderer.renderer(for: $0) } as? MKPolylineRenderer)
        let other = try #require(line(.blue).map { renderer.renderer(for: $0) } as? MKPolylineRenderer)
        #expect(selected.lineWidth == 4)
        #expect(other.lineWidth == 3)
        #expect(selected.strokeColor?.alphaComponent == 1)
        #expect(abs((other.strokeColor?.alphaComponent ?? 0) - 0.7) < 0.01)

        let stroke = try #require(map.overlays.first { !($0 is RouteLine) })
        let dashed = try #require(renderer.renderer(for: stroke) as? MKPolylineRenderer)
        #expect(dashed.strokeColor == .systemOrange)
        #expect(dashed.lineWidth == 3)
        #expect(dashed.lineCap == .round)
        #expect(dashed.lineDashPattern == [6, 4])
    }

    @Test func pinsStayVisibleAndLeaveClicksToTheMap() throws {
        renderer.apply(MapScene(sessions: [session(a)], markers: [marker("start", "Start", lineA[0])]), positions: [a: lineA[0]], to: map)
        let dot = try #require(dots.first.flatMap { renderer.view(for: $0) })
        let pin = try #require(pins.first.flatMap { renderer.view(for: $0) } as? MKMarkerAnnotationView)
        #expect(pin.markerTintColor == .systemGreen)
        #expect(pin.glyphImage != nil)
        // Titles give way where they would overlap; the pins stay.
        #expect(pin.titleVisibility == .adaptive)
        for view in [dot, pin] {
            #expect(view.displayPriority == .required)
            // A selected pin doubles in size and stays that way.
            #expect(!view.isEnabled)
            #expect(view.hitTest(NSPoint(x: view.frame.midX, y: view.frame.midY)) == nil)
        }
        #expect(dot.zPriority == .max)
    }

    // MARK: - Helpers

    private static func point(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private func point(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
        Self.point(latitude, longitude)
    }

    private func session(
        _ id: UUID, color: Color = .red, selected: Bool = false, version: Int = 1, route: [CLLocationCoordinate2D] = []
    ) -> MapScene.Session {
        MapScene.Session(id: id, color: color, isSelected: selected, routeVersion: version, route: route)
    }

    private func marker(
        _ id: String, _ title: String, _ coordinate: CLLocationCoordinate2D, symbol: String = "flag.fill"
    ) -> MapScene.Marker {
        MapScene.Marker(id: id, title: title, symbol: symbol, tint: .systemGreen, coordinate: coordinate)
    }

    private var dots: [DotPin] { map.annotations.compactMap { $0 as? DotPin } }
    private var pins: [MarkerPin] { map.annotations.compactMap { $0 as? MarkerPin } }

    private func line(_ color: Color) -> RouteLine? {
        map.overlays.compactMap { $0 as? RouteLine }.first { $0.color == color }
    }

    private func objects() -> Set<ObjectIdentifier> {
        Set(map.overlays.map { ObjectIdentifier($0) } + map.annotations.map { ObjectIdentifier($0) })
    }

    private func circleDiameters(of view: DotPinView) -> [CGFloat] {
        (view.layer?.sublayers ?? []).filter { $0.cornerRadius > 0 }.map(\.bounds.width)
    }
}
