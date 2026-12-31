import Foundation
import Testing
@testable import TrailMate

// Literal fixtures keep this test independent of changes to the encoder.
@MainActor
struct LibraryCompatibilityTests {
    @Test func existingLibraryLoadsInPlace() throws {
        let runtime = try IsolatedTestRuntime()
        defer { runtime.cleanup() }
        let locations = Data("""
        [
            {"id":"00000000-0000-4000-8000-000000000001","name":"Gate","latitude":25,"longitude":121,"category":"Field"},
            {"id":"00000000-0000-4000-8000-000000000002","name":"Depot","latitude":26,"longitude":120}
        ]
        """.utf8)
        runtime.defaults.set(locations, forKey: "savedWaypoints")
        let directory = runtime.runtimePaths.savedRoutesDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let current = "00000000-0000-4000-8000-000000000003"
        let old = "00000000-0000-4000-8000-000000000004"
        let files = [
            "\(current).json": """
            {"id":"\(current)","name":"Circuit","createdAt":300,"transportModeRaw":"Custom","customSpeedKmh":12.5,
             "coordinates":[{"lat":25,"lon":121},{"lat":26,"lon":120}],"source":"calculated","sourceDetail":"test.gpx",
             "fromWaypoint":{"lat":25,"lon":121,"label":"Gate"},"toWaypoint":{"lat":26,"lon":120,"label":"Depot"},
             "stopWaypoints":[{"lat":25.5,"lon":120.5,"label":"Stop"}],"category":"Field"}
            """,
            "\(old).json": """
            {"id":"\(old)","name":"Path","createdAt":200,"transportModeRaw":"Cycle",
             "coordinates":[{"lat":1,"lon":2},{"lat":3,"lon":4}],"source":"recorded"}
            """,
            "order.json": #"["\#(old)","\#(current)"]"#
        ]
        for (file, json) in files {
            try Data(json.utf8).write(to: directory.appendingPathComponent(file))
        }

        let waypoints = SavedWaypointsStore(defaults: runtime.defaults)
        try waypoints.load()
        #expect(waypoints.waypoints.map(\.name) == ["Gate", "Depot"])
        #expect(waypoints.waypoints.map(\.category) == ["Field", nil])
        #expect(waypoints.waypoints.map(\.longitude) == [121, 120])
        let routes = SavedRoutesStore(baseURL: directory)
        routes.load()
        #expect(routes.routes.map(\.id.uuidString) == [old, current])
        let first = try #require(routes.routes.first)
        #expect(first.transportMode == .cycle)
        #expect(first.stopWaypoints == nil)
        #expect(first.category == nil)
        let last = try #require(routes.routes.last)
        #expect(last.name == "Circuit")
        #expect(last.createdAt == Date(timeIntervalSinceReferenceDate: 300))
        #expect(last.transportMode == .custom)
        #expect(last.customSpeedKmh == 12.5)
        #expect(last.sourceDetail == "test.gpx")
        #expect(last.coordinates == [.init(lat: 25, lon: 121), .init(lat: 26, lon: 120)])
        #expect(last.fromWaypoint?.label == "Gate")
        #expect(last.toWaypoint?.label == "Depot")
        #expect(last.stopWaypoints == [.init(lat: 25.5, lon: 120.5, label: "Stop")])
        #expect(last.category == "Field")
        #expect(runtime.defaults.data(forKey: "savedWaypoints") == locations)
        for (file, json) in files {
            #expect(try Data(contentsOf: directory.appendingPathComponent(file)) == Data(json.utf8))
        }
    }
}
