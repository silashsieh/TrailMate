import Foundation

nonisolated struct LibraryShareFiles: Sendable {
    let directory: URL
    private static let lifetime: TimeInterval = 24 * 60 * 60

    static var current: Self {
        #if DEBUG
        if UITestSupport.isTesting {
            return Self(directory: UITestSupport.runtimePaths.rootDirectory.appendingPathComponent("Shares"))
        }
        #endif
        return Self(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("com.shihlien.trailmate.shares", isDirectory: true))
    }

    // Leave room for the extension on a 255-byte filesystem. Truncate by
    // whole characters so a multi-byte label still makes a readable filename.
    static func stem(_ name: String) -> String {
        let unsafe = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/:\\"))
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let cleaned = name.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: trim)
        var result = ""
        for character in cleaned {
            guard result.utf8.count + character.utf8.count <= 240 else { break }
            result.append(character)
        }
        return result.isEmpty ? "TrailMate" : result
    }

    func write(_ file: LibraryFile) throws -> URL {
        let data = try file.encoded()
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let name = Self.stem(file.folder ?? file.items.first?.name ?? "")
        let url = folder.appendingPathComponent(name).appendingPathExtension("trailmate")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        // Services can read the URL after the picker has gone away.
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(Self.lifetime))
            try? FileManager.default.removeItem(at: folder)
        }
        return url
    }

    // Also collect files left behind when TrailMate quits before the timer.
    func removeExpired(now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.creationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        else { return }
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let info = try? folder.resourceValues(forKeys: keys), info.isDirectory == true,
                  info.isSymbolicLink != true, let date = info.creationDate,
                  now.timeIntervalSince(date) >= Self.lifetime else { continue }
            try? manager.removeItem(at: folder)
        }
    }
}
