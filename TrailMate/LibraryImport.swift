import AppKit
import UniformTypeIdentifiers

extension UTType {
    static let trailMateLibrary = UTType(exportedAs: LibraryFile.format, conformingTo: .json)
}

@MainActor @Observable
final class LibraryImport {
    private let locations: SavedWaypointsStore
    private let routes: SavedRoutesStore
    private var pending: [URL] = []
    private var busy = false
    var preview: LibraryPreview?
    var errorMessage: String?

    init(locations: SavedWaypointsStore, routes: SavedRoutesStore) {
        self.locations = locations
        self.routes = routes
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.trailMateLibrary, UTType(filenameExtension: "gpx") ?? .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open([url])
    }

    func open(_ urls: [URL]) {
        pending.append(contentsOf: urls)
        openNext()
    }

    // Wait for confirmation before reading the next file. Its duplicates
    // depend on the choices made in this preview.
    func openNext() {
        guard !busy, preview == nil, errorMessage == nil, !pending.isEmpty else { return }
        busy = true
        let url = pending.removeFirst()
        let locations = locations.waypoints
        let routes = routes.routes
        Task {
            defer { busy = false }
            do {
                preview = try await Task.detached(priority: .userInitiated) {
                    try LibraryPreview.read(url, locations: locations, routes: routes)
                }.value
            } catch {
                errorMessage = (error as? LibraryFile.Failure ?? .invalid).message
            }
        }
    }

    func add(
        _ selection: Set<Int>, from preview: LibraryPreview,
        stage: ([SavedRoute], URL) async throws -> Void = SavedRoutesStore.stage
    ) async throws {
        var newLocations: [SavedWaypoint] = []
        var newRoutes: [SavedRoute] = []
        for row in preview.rows where selection.contains(row.id) {
            // The reader has already assigned fresh local IDs to every item.
            switch row.item {
            case .location(var location):
                location.category = preview.folder
                newLocations.append(location)
            case .route(var route):
                route.category = preview.folder
                newRoutes.append(route)
            }
        }
        let directory = routes.baseURL.appendingPathComponent(".import-" + UUID().uuidString)
        defer {
            if !newRoutes.isEmpty { try? FileManager.default.removeItem(at: directory) }
        }
        if !newRoutes.isEmpty { try await stage(newRoutes, directory) }

        // Merge with both current stores after the last suspension. From here
        // through the preference write no other main-actor edit can interleave.
        let commitLocations = try locations.prepareInsert(newLocations)
        try routes.insert(newRoutes, stagedIn: directory)
        commitLocations()
    }
}

extension LibraryFile.Failure {
    var message: String {
        switch self {
        case .newerVersion:
            String(localized: "This file was made with a newer version of TrailMate. Update TrailMate to open it.")
        case .unreadable:
            String(localized: "TrailMate can’t read this file. Check that it’s available and you have permission to open it.")
        case .invalid:
            String(localized: "This file is incomplete or contains invalid data. Ask for a new copy.")
        case .tooLarge:
            String(localized: "The file is larger than 20 MB. Share fewer items at a time.")
        case .tooManyItems:
            String(localized: "The file contains more than 1,000 items. Share fewer items at a time.")
        case .tooManyPoints:
            String(localized: "A route has more than 100,000 points. Split it into shorter routes.")
        case .longName:
            String(localized: "A name or label is longer than 200 characters. Shorten it and try again.")
        }
    }
}
