import Darwin
import Foundation

/// The exchange format has its own allowlist. Never encode the on-disk library directly.
nonisolated struct LibraryFile: Codable, Sendable {
    static let format = "com.shihlien.trailmate.library"
    static let maxBytes = 20_000_000
    static let maxItems = 1_000
    static let maxPoints = 100_000
    static let maxName = 200
    static let maxSpeedKmh = 1_000.0

    enum Failure: Error, Equatable {
        case unreadable, invalid, newerVersion, tooLarge, tooManyItems, tooManyPoints, longName
    }

    let folder: String?
    let items: [LibraryItem]

    init(folder: String? = nil, items: [LibraryItem]) {
        self.folder = folder
        self.items = items
    }

    static func read(from url: URL) throws -> Self {
        try decode(readData(from: url))
    }

    static func readData(from url: URL) throws -> Data {
        // Check the opened file, so replacing a path cannot bypass the limit.
        // O_NONBLOCK prevents even opening a named pipe from stalling the reader.
        guard url.isFileURL else { throw Failure.unreadable }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw Failure.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw Failure.unreadable
        }
        guard info.st_size <= maxBytes else { throw Failure.tooLarge }
        // Bound the read as well, in case the file grows after fstat.
        var data = Data()
        do {
            while data.count <= maxBytes,
                  let chunk = try handle.read(upToCount: maxBytes + 1 - data.count), !chunk.isEmpty {
                data.append(chunk)
            }
        } catch {
            throw Failure.unreadable
        }
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch let failure as Failure {
            throw failure
        } catch {
            // Foundation diagnostics can contain values supplied by the file.
            throw Failure.invalid
        }
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes else { throw Failure.tooLarge }
        return data
    }

    private enum Key: CodingKey { case format, version, folder, items }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        guard try values.decode(String.self, forKey: .format) == Self.format else { throw Failure.invalid }
        let version = try values.decode(Int.self, forKey: .version)
        guard version <= 1 else { throw Failure.newerVersion }
        guard version == 1 else { throw Failure.invalid }
        folder = try values.decodeIfPresent(String.self, forKey: .folder).map { try Self.clean($0) }
        var list = try values.nestedUnkeyedContainer(forKey: .items)
        guard !list.isAtEnd else { throw Failure.invalid }
        guard (list.count ?? 0) <= Self.maxItems else { throw Failure.tooManyItems }
        var items: [LibraryItem] = []
        while !list.isAtEnd {
            guard items.count < Self.maxItems else { throw Failure.tooManyItems }
            items.append(try list.decode(LibraryItem.self))
        }
        self.items = items
    }

    func encode(to encoder: Encoder) throws {
        guard !items.isEmpty else { throw Failure.invalid }
        guard items.count <= Self.maxItems else { throw Failure.tooManyItems }
        let folder = try folder.map { try Self.clean($0, exporting: true) }
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(Self.format, forKey: .format)
        try values.encode(1, forKey: .version)
        try values.encodeIfPresent(folder, forKey: .folder)
        try values.encode(items, forKey: .items)
    }

    // A local library may predate the exchange limits. Only shorten on export.
    static func clean(_ name: String, isLabel: Bool = false, exporting: Bool = false) throws -> String {
        let text = exporting ? String(name.prefix(maxName)) : name
        guard text.prefix(maxName + 1).count <= maxName else { throw Failure.longName }
        var result = ""
        // CRLF counts as one Swift Character. Keep it one space so even
        // a name at the length limit can be read back after sharing.
        for scalar in text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            if scalar.properties.generalCategory == .control || scalar.properties.isBidiControl
                || CharacterSet.newlines.contains(scalar) {
                result.append(" ")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        guard isLabel || !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure.invalid
        }
        return result
    }
}
