import Foundation

@Observable
@MainActor
final class SavedRoutesStore {
    private(set) var routes: [SavedRoute] = []

    let baseURL: URL

    nonisolated static var baseURL: URL {
        AppRuntimePaths.live.savedRoutesDirectory
    }

    init(baseURL: URL = AppProcessConfiguration.current.runtimePaths.savedRoutesDirectory) {
        self.baseURL = baseURL.standardizedFileURL
    }

    // The user's drag-reordered sequence lives in a sidecar so a reorder is one
    // tiny write, not a rewrite of every route file (epic 029). It sits in the
    // routes dir but isn't a route, so the loader skips it by name.
    private static let orderFileName = "order.json"
    private var orderURL: URL { baseURL.appendingPathComponent(Self.orderFileName) }

    func load() {
        let base = baseURL
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else {
            routes = []
            return
        }
        let decoder = JSONDecoder()
        var loaded: [SavedRoute] = []
        for file in files
        where file.pathExtension.lowercased() == "json" && file.lastPathComponent != Self.orderFileName {
            if let data = try? Data(contentsOf: file),
               let route = try? decoder.decode(SavedRoute.self, from: data) {
                loaded.append(route)
            }
        }
        // Saved order first; anything the sidecar doesn't know yet (fresh saves,
        // pre-029 libraries) leads, newest-first — the prior default order.
        routes = LibraryOrder.ordered(loaded, byIDOrder: loadOrder(), fallback: { $0.createdAt > $1.createdAt })
    }

    func save(_ route: SavedRoute) throws {
        try write(route)
        load()
    }

    // Keep staged files out of load() until the synchronous commit. A save,
    // rename or delete can reload the library while the batch is being written.
    nonisolated static func stage(_ routes: [SavedRoute], in directory: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for route in routes {
                let url = directory.appendingPathComponent("\(route.id.uuidString).json")
                try data(for: route).write(to: url, options: .withoutOverwriting)
            }
        }.value
    }

    func insert(_ additions: [SavedRoute], stagedIn directory: URL) throws {
        guard !additions.isEmpty else { return }
        let updated = additions + routes
        let order = try JSONEncoder().encode(updated.map(\.id.uuidString))
        var written: [URL] = []
        do {
            for route in additions {
                let name = "\(route.id.uuidString).json"
                let url = baseURL.appendingPathComponent(name)
                try FileManager.default.moveItem(at: directory.appendingPathComponent(name), to: url)
                written.append(url)
            }
            try order.write(to: orderURL, options: .atomic)
        } catch {
            for url in written { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        routes = updated
    }

    func delete(_ route: SavedRoute) {
        let url = baseURL.appendingPathComponent("\(route.id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
        routes.removeAll { $0.id == route.id }
        // Drop the deleted id from the sidecar so it can't resurrect a stale slot.
        saveOrder(routes.map(\.id))
    }

    // MARK: - Grouping & ordering (epic 029)

    func setCategory(_ category: String?, for route: SavedRoute) {
        guard var updated = routes.first(where: { $0.id == route.id }) else { return }
        updated.category = category
        try? write(updated)
        load()
    }

    // Reorder within one folder from stable drag identities, then persist the
    // full visible order to the sidecar. IDs outside the folder are rejected by
    // LibraryOrder, which keeps cross-section drops out of this operation.
    func move(
        inCategory category: String?,
        movingIDs: [SavedRoute.ID],
        before destinationID: SavedRoute.ID?
    ) {
        let groupIDs = Set(routes.filter { $0.category == category }.map(\.id))
        routes = LibraryOrder.moveWithinGroup(
            routes,
            groupIDs: groupIDs,
            movingIDs: movingIDs,
            before: destinationID
        )
        saveOrder(routes.map(\.id))
    }

    // MARK: - Private

    private func write(_ route: SavedRoute) throws {
        let base = baseURL
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appendingPathComponent("\(route.id.uuidString).json")
        try Self.data(for: route).write(to: url, options: .atomic)
    }

    private nonisolated static func data(for route: SavedRoute) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(route)
    }

    private func loadOrder() -> [UUID] {
        guard let data = try? Data(contentsOf: orderURL),
              let strings = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return strings.compactMap(UUID.init(uuidString:))
    }

    private func saveOrder(_ ids: [UUID]) {
        let strings = ids.map(\.uuidString)
        guard let data = try? JSONEncoder().encode(strings) else { return }
        try? data.write(to: orderURL, options: .atomic)
    }
}
