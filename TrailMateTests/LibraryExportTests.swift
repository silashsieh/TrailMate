import CoreLocation
import Foundation
import Testing
@testable import TrailMate

struct LibraryExportTests {
    private let location = SavedWaypoint(name: "A & <B>", latitude: 25, longitude: 121, category: "Local")
    private let route = SavedRoute(
        id: UUID(), name: "Walk & Ride", createdAt: .distantPast, transportModeRaw: "Custom", customSpeedKmh: 36,
        coordinates: [.init(lat: 25, lon: 121), .init(lat: 25 + 100 / 111_320, lon: 121)],
        source: "recorded", sourceDetail: "private.gpx", fromWaypoint: nil, toWaypoint: nil,
        stopWaypoints: nil, category: "Local"
    )

    @Test func namesAndPointsSurviveGPXExport() throws {
        let point = Data(GPXService.generate(item: .location(location)).utf8)
        let line = Data(GPXService.generate(item: .route(route)).utf8)
        let place = try GPXLibraryReader.read(point, defaultName: "Fallback")
        #expect(place.items.first?.name == location.name)
        #expect(GPXService.parse(data: point).count == 1)
        let path = try GPXLibraryReader.read(line, defaultName: "Fallback")
        #expect(path.items.first?.name == route.name)
        let points = GPXService.parseTimestamped(data: line)
        try #require(points.count == 2)
        #expect(points[0].1.latitude == 25 && points[1].1.latitude == route.coordinates[1].lat)
        #expect((9...10).contains(points[1].0.timeIntervalSince(points[0].0)))
    }

    @Test func temporaryNamesAreSafeAndCleanupOnlyRemovesExpiredShares() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = LibraryShareFiles(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = "../../A:B\\C\n" + String(repeating: "站", count: 160)
        let file = LibraryFile(folder: name, items: [.location(location), .route(route)])
        let first = try files.write(file)
        let second = try files.write(file)
        #expect(first != second && first.lastPathComponent == second.lastPathComponent)
        #expect(first.deletingLastPathComponent().deletingLastPathComponent().path == directory.path)
        #expect(first.pathExtension == "trailmate")
        #expect(first.lastPathComponent.utf8.count <= 255)
        #expect(first.lastPathComponent.rangeOfCharacter(from: CharacterSet(charactersIn: ":\\/\n")) == nil)
        #expect(!first.lastPathComponent.hasPrefix("."))
        #expect(LibraryShareFiles.stem("... ") == "TrailMate")
        #expect(try LibraryFile.read(from: first).items.count == 2)
        let other = directory.appendingPathComponent("untouched")
        try Data().write(to: other)
        files.removeExpired()
        #expect(FileManager.default.fileExists(atPath: first.path))
        files.removeExpired(now: Date().addingTimeInterval(90_000))
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func rejectedExportLeavesNoFile() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = LibraryShareFiles(directory: directory)
        let item = LibraryItem.location(location)
        #expect(throws: LibraryFile.Failure.tooManyItems) {
            try files.write(LibraryFile(items: Array(repeating: item, count: 1_001)))
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
