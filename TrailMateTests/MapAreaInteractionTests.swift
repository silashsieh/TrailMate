import AppKit
import CoreLocation
import MapKit
import SwiftUI
import Testing
@testable import TrailMate

extension HostedMapAreaTests {
    // What the user does on the map, on the real MapArea. No test pans the map:
    // MapKit stops moving it a few seconds after its window goes out of sight, and
    // this window is never in sight.
    @MainActor
    struct MapAreaInteractionTests {
        // Empty map, clear of the sidebar, the chips and the joystick.
        private let spot = NSPoint(x: 660, y: 400)

        // MARK: - Moving dot

        // The point of the whole surface: a position tick reaches the dot without a
        // pass over the map scene. updateNSView writes the insets on every pass, so
        // wrong ones that survive show that none happened.
        @Test func aPositionTickMovesTheDotWithoutUpdatingTheScene() async throws {
            let area = try await MapAreaWindow()
            let map = try #require(area.map)
            let host = try #require(map.superview as? MapHostView)
            let state = area.app.simState
            state.moveMapDot(to: point(25.03, 121.56))
            #expect(await dotArrives(at: point(25.03, 121.56), in: area))

            let marked = EdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4)
            host.contentInsets = marked
            for step in 1...5 {
                let position = point(25.03 + Double(step) * 0.0001, 121.56)
                state.moveMapDot(to: position)
                state.simulatedCoordinate = position
                state.navigationProgress = Double(step) / 10
                state.recordingPointCount = step
                #expect(await dotArrives(at: position, in: area))
                await area.settle(.milliseconds(40))
            }
            #expect(host.contentInsets == marked)

            // Control: an edit does make a pass.
            area.app.toCoordinate = point(25.04, 121.57)
            #expect(await area.wait { host.contentInsets != marked })
            #expect(pinTitles(on: map) == [String(localized: "End")])
            await area.finish()
        }

        // MARK: - Long-press

        @Test func longPressTeleportsFirstAndOffersActionsAfterThat() async throws {
            let area = try await MapAreaWindow()
            let map = try #require(area.map)
            let target = map.convert(map.convert(spot, from: nil), toCoordinateFrom: map)

            await longPress(in: area, map: map)
            #expect(await dotArrives(at: target, in: area))
            #expect(CLLocationCoordinate2D.isSame(area.app.simState.simulatedCoordinate, target))
            #expect(pinTitles(on: map).isEmpty)

            await longPress(in: area, map: map)
            #expect(await area.wait { pinTitles(on: map) == [String(localized: "Destination")] })
            await area.finish()
        }

        // MARK: - Menu

        @Test func theMenuIsForThePointUnderThePointer() async throws {
            let area = try await MapAreaWindow()
            let map = try #require(area.map)
            let target = map.convert(map.convert(spot, from: nil), toCoordinateFrom: map)
            let header = String(format: "%.5f, %.5f", target.latitude, target.longitude)
            let teleport = String(localized: "Teleport"), direct = String(localized: "Go directly")
            let route = String(localized: "Route here"), wander = String(localized: "Wander nearby…")
            let copy = String(localized: "Copy Coordinate")

            var menu = try #require(rightClickMenu(in: area, on: map))
            #expect(titles(of: menu) == [header, teleport, direct, route, wander, copy])
            #expect(titles(of: menu, onlyDisabled: true) == [direct, route])

            // A position enables what needs an origin.
            menu.performActionForItem(at: menu.indexOfItem(withTitle: teleport))
            #expect(await dotArrives(at: target, in: area))
            menu = try #require(rightClickMenu(in: area, on: map))
            #expect(titles(of: menu, onlyDisabled: true).isEmpty)

            // A route adds the two ways to extend it.
            await area.app.loadDrawnRoute([target, point(target.latitude + 0.001, target.longitude)])
            menu = try #require(rightClickMenu(in: area, on: map))
            #expect(titles(of: menu) == [
                header, teleport, direct, route,
                String(localized: "Append direct"), String(localized: "Append route"), wander, copy,
            ])
            await area.finish()
        }

        // MARK: - Follow

        // The whole path: button, binding, camera, and back.
        @Test func theFollowButtonKeepsTheDotCentredUntilSomethingElseTakesTheCamera() async throws {
            let area = try await MapAreaWindow()
            let map = try #require(area.map)
            let first = point(25.04, 121.57), second = point(25.05, 121.58), third = point(25.06, 121.59)
            let elsewhere = point(24.148, 120.674)
            func isCentred(on coordinate: CLLocationCoordinate2D) -> Bool { map.pointsFromCenter(to: coordinate) < 1 }

            area.app.teleport(to: first)
            #expect(await dotArrives(at: first, in: area))
            #expect(!isCentred(on: first))

            // The follow button is one chip, 44 pt, to the left of the draw button.
            let draw = try await enterDrawMode(in: area, map: map)
            let follow = NSPoint(x: draw.x - 44, y: draw.y)
            await click(draw, in: area)
            #expect(await area.wait { map.isScrollEnabled })
            await click(follow, in: area)
            #expect(await area.wait { isCentred(on: first) })
            area.app.teleport(to: second)
            #expect(await area.wait { isCentred(on: second) })

            // Drawing needs a still camera.
            await click(draw, in: area)
            #expect(await area.wait { !map.isScrollEnabled })
            area.app.teleport(to: third)
            #expect(await dotArrives(at: third, in: area))
            await area.settle()
            #expect(isCentred(on: second))
            await click(draw, in: area)
            #expect(await area.wait { map.isScrollEnabled })

            // So does looking at a saved place.
            await click(follow, in: area)
            #expect(await area.wait { isCentred(on: third) })
            area.app.mapFocus = MapFocusRequest(region: MapRegionMath.region(around: elsewhere))
            #expect(await area.wait { isCentred(on: elsewhere) })
            area.app.teleport(to: first)
            #expect(await dotArrives(at: first, in: area))
            await area.settle()
            #expect(isCentred(on: elsewhere))
            await area.finish()
        }

        // MARK: - Keyboard

        // W steers from launch, and clicking the map takes the keys back from a
        // sidebar field.
        @Test func steeringKeysReachTheJoystick() async throws {
            let area = try await MapAreaWindow()
            area.app.teleport(to: point(25.03, 121.56))
            #expect(await dotArrives(at: point(25.03, 121.56), in: area))
            #expect(await holdingWMovesNorth(in: area))

            let field = try #require(area.sidebarField)
            area.window.makeFirstResponder(field)
            #expect(await !holdingWMovesNorth(in: area))
            #expect(field.stringValue == "w")

            await click(spot, in: area)
            #expect(await holdingWMovesNorth(in: area))
            #expect(field.stringValue == "w")
            await area.finish()
        }

        // MARK: - Drawing

        @Test func aDrawnStrokeBecomesARouteAndEndsDrawMode() async throws {
            // Close in: about 0.1 m to a point, so a short drag is no route.
            let area = try await MapAreaWindow(region: MKCoordinateRegion(
                center: MapAreaWindow.taipei.center, span: MKCoordinateSpan(latitudeDelta: 0.0005, longitudeDelta: 0.0005)
            ))
            let map = try #require(area.map)
            try await enterDrawMode(in: area, map: map)
            #expect(rightClickMenu(in: area, on: map) == nil)

            // Too short: stays in draw mode, leaves nothing behind.
            await drag(from: spot, byX: 5, in: area)
            #expect(await area.wait { area.app.logMessages.contains { $0.contains("Stroke too short") } })
            await area.settle()
            #expect(!map.isScrollEnabled)
            #expect(map.overlays.isEmpty)
            #expect(area.app.routeCoordinates.isEmpty)

            let start = map.convert(map.convert(spot, from: nil), toCoordinateFrom: map)
            let center = map.centerCoordinate
            await drag(from: spot, byX: 160, in: area)
            #expect(await area.wait { map.isScrollEnabled && map.overlays.first is RouteLine })
            #expect(map.overlays.count == 1)
            #expect(CLLocationCoordinate2D.isSame(map.centerCoordinate, center))
            // The route starts where the button went down, not where the recognizer
            // decided it was a drag.
            let first = try #require(area.app.routeCoordinates.first)
            #expect(abs(first.latitude - start.latitude) < 1e-9)
            #expect(abs(first.longitude - start.longitude) < 1e-9)
            await area.finish()
        }

        @Test func escapeLeavesDrawMode() async throws {
            let area = try await MapAreaWindow()
            let map = try #require(area.map)
            try await enterDrawMode(in: area, map: map)
            await click(spot, in: area)
            #expect(!map.isScrollEnabled)
            area.key(.keyDown, "\u{1b}", code: 53)
            area.key(.keyUp, "\u{1b}", code: 53)
            #expect(await area.wait { map.isScrollEnabled })
            await area.finish()
        }

        // MARK: - Helpers

        private func point(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }

        private func dotArrives(at coordinate: CLLocationCoordinate2D, in area: MapAreaWindow) async -> Bool {
            await area.wait {
                area.map?.annotations.contains { $0 is DotPin && CLLocationCoordinate2D.isSame($0.coordinate, coordinate) } == true
            }
        }

        private func pinTitles(on map: MKMapView) -> [String] {
            map.annotations.compactMap { ($0 as? MarkerPin)?.title }
        }

        private func click(_ point: NSPoint, in area: MapAreaWindow) async {
            area.mouse(.leftMouseDown, at: point)
            await area.settle(.milliseconds(40))
            area.mouse(.leftMouseUp, at: point)
            await area.settle(.milliseconds(40))
        }

        // Holds until our recognizer (MapKit has its own) has seen the press. A
        // fixed time is not enough: on a busy main thread the mouse-up can
        // overtake its timer.
        private func longPress(in area: MapAreaWindow, map: MKMapView) async {
            area.mouse(.leftMouseDown, at: spot)
            let press = map.gestureRecognizers.first { $0 is NSPressGestureRecognizer && $0.delegate is MapCoordinator }
            #expect(await area.wait { press?.state == .began || press?.state == .changed })
            area.mouse(.leftMouseUp, at: spot)
        }

        private func drag(from start: NSPoint, byX distance: CGFloat, in area: MapAreaWindow) async {
            area.mouse(.leftMouseDown, at: start)
            await area.settle(.milliseconds(20))
            for step in 1...10 {
                area.mouse(.leftMouseDragged, at: NSPoint(x: start.x + distance * CGFloat(step) / 10, y: start.y))
                await area.settle(.milliseconds(20))
            }
            area.mouse(.leftMouseUp, at: NSPoint(x: start.x + distance, y: start.y))
        }

        // The draw button is the last chip, and its place depends on the language,
        // so click from the right until draw mode is on.
        @discardableResult
        private func enterDrawMode(in area: MapAreaWindow, map: MKMapView) async throws -> NSPoint {
            let chips = area.window.contentLayoutRect.maxY - 23
            for x in stride(from: CGFloat(1060), to: 700, by: -14) {
                let point = NSPoint(x: x, y: chips)
                await click(point, in: area)
                await area.settle(.milliseconds(80))
                if !map.isScrollEnabled { return point }
            }
            try #require(!map.isScrollEnabled, "found no draw button")
            return .zero
        }

        private func rightClickMenu(in area: MapAreaWindow, on map: MKMapView) -> NSMenu? {
            guard let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: spot, modifierFlags: [], timestamp: 0,
                windowNumber: area.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ), let menu = map.menu(for: event) else { return nil }
            menu.update()
            return menu
        }

        private func titles(of menu: NSMenu, onlyDisabled: Bool = false) -> [String] {
            menu.items.filter { !$0.isSeparatorItem && !($0.isEnabled && onlyDisabled) }.map(\.title)
        }

        // Simulated walking pace is about 0.14 m a tick.
        private func holdingWMovesNorth(in area: MapAreaWindow) async -> Bool {
            let start = area.app.simState.simulatedCoordinate?.latitude ?? 0
            func metersMoved() -> Double { ((area.app.simState.simulatedCoordinate?.latitude ?? 0) - start) * 111_000 }
            func tick() async {
                area.session.simulationClock.advance(by: .milliseconds(100))
                await area.settle(.milliseconds(20))
            }
            area.key(.keyDown, "w", code: 13)
            var ticks = 0
            while metersMoved() < 0.5, ticks < 30 {
                await tick()
                ticks += 1
            }
            let moved = metersMoved() >= 0.5
            area.key(.keyUp, "w", code: 13)
            await area.settle()
            // Come to rest before anyone measures again.
            for _ in 0..<3 { await tick() }
            return moved
        }
    }
}
