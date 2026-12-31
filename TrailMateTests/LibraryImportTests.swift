import Foundation
import Testing
@testable import TrailMate

@MainActor
struct LibraryImportTests {
    private let place = SavedWaypoint(name: "Gate", latitude: 25, longitude: 120, category: "Field")
    private let route = SavedRoute(
        id: UUID(), name: "Circuit", createdAt: .distantPast, transportModeRaw: "Custom",
        customSpeedKmh: 12.5, coordinates: [.init(lat: 25, lon: 121), .init(lat: 26, lon: 120)],
        source: "calculated", sourceDetail: nil, fromWaypoint: .init(lat: 25, lon: 121, label: "Start"),
        toWaypoint: .init(lat: 26, lon: 120, label: "End"),
        stopWaypoints: [.init(lat: 25.5, lon: 120.5, label: "Middle")], category: "Field"
    )

    @Test func previewAndAddDoNotMoveADeviceOrLoadThePlanner() async throws {
        let h = try SessionWorkflowHarness()
        let app = h.app
        let backend = FakeSimulationBackend()
        await app.selectedSession.bindConnectedForTesting(udid: "TEST", backend: backend)
        try app.savedRoutes.save(route)
        try app.savedWaypointsStore.save(place)
        let second = SavedWaypoint(name: "Gate", latitude: 25, longitude: 121)
        var other = route
        other.name = "Path"
        let file = LibraryFile(folder: "Field", items: [.location(place), .route(route), .location(second), .route(other)])
        let url = h.runtime.rootDirectory.appendingPathComponent("exchange.trailmate")
        try file.encoded().write(to: url)
        let before = backend.quietLocationCount
        let preview = try LibraryPreview.read(url, locations: app.savedWaypoints, routes: app.savedRoutes.routes)
        #expect(preview.initialSelection == [2, 3])
        #expect(preview.rows[1].distance == route.distanceMeters)
        #expect(app.savedRoutes.routes == [route] && app.savedWaypoints == [place])
        #expect(app.selectedSession.routeCoordinates.isEmpty && app.mapFocus == nil)
        #expect(backend.quietLocationCount == before)
        try await app.libraryImport.add([1, 2, 3], from: preview)
        #expect(app.savedWaypoints.map(\.longitude) == [121, 120])
        #expect(app.savedWaypoints.first?.id != second.id)
        #expect(app.savedLocationCategories == ["Field"] && app.savedRouteCategories == ["Field"])
        #expect(app.savedRoutes.routes.map(\.name) == ["Circuit", "Path", "Circuit"])
        #expect(app.savedRoutes.routes.first?.id != route.id)
        #expect(app.selectedSession.routeCoordinates.isEmpty && app.mapFocus == nil)
        #expect(app.selectedSession.stops.isEmpty && app.transportMode == .walk)
        #expect(backend.quietLocationCount == before && backend.commands.isEmpty)
        let saved = app.savedRoutes.routes
        app.savedRoutes.load()
        try app.savedWaypointsStore.load()
        #expect(app.savedRoutes.routes == saved && app.savedWaypoints.count == 2)
        let copy = try #require(saved.first)
        #expect(copy.fromWaypoint == route.fromWaypoint && copy.stopWaypoints == route.stopWaypoints)
        #expect(copy.toWaypoint == route.toWaypoint && copy.customSpeedKmh == 12.5)
        await h.finish()
    }

    @Test func editsDuringStagingSurviveCommitAndReload() async throws {
        let h = try SessionWorkflowHarness()
        let app = h.app
        let file = try LibraryFile.decode(LibraryFile(items: [.location(place), .route(route)]).encoded())
        let preview = LibraryPreview(file: file, locations: [], routes: [])
        try await app.libraryImport.add([0, 1], from: preview) { routes, directory in
            try await SavedRoutesStore.stage(routes, in: directory)
            try app.savedWaypointsStore.save(self.place)
            try app.savedRoutes.save(self.route)
            #expect(app.savedRoutes.routes == [self.route])
        }
        let expectedLocations = app.savedWaypoints
        let expectedRoutes = app.savedRoutes.routes
        #expect(expectedLocations.count == 2 && expectedLocations.last == place)
        #expect(expectedRoutes.count == 2 && expectedRoutes.last == route)
        try app.savedWaypointsStore.load()
        app.savedRoutes.load()
        #expect(app.savedWaypoints == expectedLocations)
        #expect(app.savedRoutes.routes == expectedRoutes)
        await h.finish()
    }

    @Test func failedSidecarWriteRollsBackBothKinds() async throws {
        let h = try SessionWorkflowHarness()
        let directory = h.runtime.runtimePaths.savedRoutesDirectory
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("order.json"),
                                                withIntermediateDirectories: true)
        let file = LibraryFile(items: [.location(place), .route(route)])
        let preview = LibraryPreview(file: file, locations: [], routes: [])
        await #expect(throws: (any Error).self) { try await h.app.libraryImport.add([0, 1], from: preview) }
        #expect(h.app.savedWaypoints.isEmpty && h.app.savedRoutes.routes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["order.json"])
        #expect(h.runtime.defaults.data(forKey: "savedWaypoints") == nil)
        await h.finish()
    }

    @Test func duplicatesCompareKindNameAndAllPointsOnly() {
        var copy = route
        copy.category = nil
        let renamed = SavedWaypoint(name: "Circuit", latitude: 25, longitude: 121)
        let file = LibraryFile(items: [.route(copy), .location(renamed)])
        let preview = LibraryPreview(file: file, locations: [], routes: [route])
        #expect(preview.initialSelection == [1])
    }

    @Test func strictGPXImportDistinguishesOneAndManyPoints() throws {
        let point = #"<wpt lat="25" lon="121"><name>Gate &amp; Park</name></wpt>"#
        let second = #"<trkpt lat="26" lon="122"/>"#
        let file = try GPXLibraryReader.read(Data("<gpx>\(point)</gpx>".utf8), defaultName: "Test")
        #expect(file.items.first?.name == "Gate & Park")
        guard case .location = file.items.first else { Issue.record("Expected a location"); return }
        let path = try GPXLibraryReader.read(Data("<gpx>\(second)\(second)</gpx>".utf8), defaultName: "Path")
        guard case .route(let route) = path.items.first else { Issue.record("Expected a route"); return }
        #expect(route.name == "Path" && route.coordinates.count == 2)
        for xml in ["<gpx/>", "<gpx>\(point)", "<gpx>\(point)<wpt lat=\"999\" lon=\"1\"/></gpx>"] {
            #expect(throws: LibraryFile.Failure.invalid) {
                try GPXLibraryReader.read(Data(xml.utf8), defaultName: "Test")
            }
        }
    }
}
