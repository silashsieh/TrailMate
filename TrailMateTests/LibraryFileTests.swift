import Foundation
import Testing
@testable import TrailMate

struct LibraryFileTests {
    private let point = #"{"lat":-90,"lon":180}"#
    private let location = #"{"kind":"location","name":"Gate","coordinate":{"lat":90,"lon":-180}}"#
    private let route = """
    {"kind":"route","name":"Line","transportMode":"Cycle","coordinates":[{"lat":0,"lon":0},{"lat":1,"lon":2}]}
    """

    private func document(_ items: String, version: Int = 1, extra: String = "") -> Data {
        Data("""
        {"format":"com.shihlien.trailmate.library","version":\(version),"items":[\(items)]\(extra)}
        """.utf8)
    }

    @Test func roundTripExportsOnlyPublicFields() throws {
        let place = SavedWaypoint(name: "Gate", latitude: 25, longitude: 120, category: "Private")
        let path = SavedRoute(
            id: UUID(), name: "**路線**", createdAt: .distantPast, transportModeRaw: "Custom",
            customSpeedKmh: 7.5, coordinates: [.init(lat: 1.123456789, lon: -2), .init(lat: 89, lon: 0)],
            source: "calculated", sourceDetail: "/private/test.gpx",
            fromWaypoint: .init(lat: 1, lon: 2, label: "From"), toWaypoint: .init(lat: 3, lon: 4, label: "To"),
            stopWaypoints: [.init(lat: 2, lon: 3, label: "中途"), .init(lat: 3, lon: 3, label: nil)],
            category: "Private"
        )
        let file = LibraryFile(folder: "Shared", items: [.location(place), .route(path)])
        let data = try file.encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["format", "version", "folder", "items"])
        let items = try #require(json["items"] as? [[String: Any]])
        #expect(Set(items[0].keys) == ["kind", "name", "coordinate"])
        #expect(Set(items[1].keys) == ["kind", "name", "coordinates", "transportMode", "customSpeedKmh", "from", "to", "stops"])
        let text = String(decoding: data, as: UTF8.self)
        for excluded in ["Private", "private", "test.gpx", "calculated", path.id.uuidString, place.id.uuidString] {
            #expect(!text.contains(excluded))
        }
        let single = try LibraryFile(items: [.route(path)]).encoded()
        #expect(!String(decoding: single, as: UTF8.self).contains("folder"))
        let copy = try LibraryFile.decode(data)
        #expect(copy.folder == "Shared")
        guard case .location(let a) = copy.items[0], case .route(let b) = copy.items[1] else {
            Issue.record("Expected location and route in file order")
            return
        }
        #expect(a.id != place.id)
        #expect(a.name == place.name && a.longitude == place.longitude && a.latitude == place.latitude)
        #expect(b.id != path.id && b.createdAt != path.createdAt)
        #expect(b.name == path.name && b.coordinates == path.coordinates)
        #expect(b.customSpeedKmh == 7.5 && b.transportMode == .custom)
        #expect(b.fromWaypoint == path.fromWaypoint && b.toWaypoint == path.toWaypoint)
        #expect(b.stopWaypoints == path.stopWaypoints)
        #expect(b.source == "imported" && b.sourceDetail == nil)
    }

    @Test func unknownFieldsIgnoredAtEveryLevel() throws {
        let extra = #"{"kind":"location","name":"Gate","id":17,"coordinate":{"lat":0,"lon":0,"alt":123}}"#
        let copy = try LibraryFile.decode(document(extra, extra: #","unknown":42"#))
        #expect(copy.items.first?.name == "Gate")
    }

    @Test func envelopeFailures() throws {
        for data in [Data(), Data("{}".utf8), Data(document(location).dropLast()), document(""),
                     document(location, version: 0), document(location, version: -1),
                     Data(#"{"format":"other","version":1,"items":[1]}"#.utf8)] {
            #expect(throws: LibraryFile.Failure.invalid) { try LibraryFile.decode(data) }
        }
        #expect(throws: LibraryFile.Failure.newerVersion) { try LibraryFile.decode(document("", version: 2)) }
        #expect(throws: LibraryFile.Failure.invalid) { try LibraryFile(items: []).encoded() }
    }

    @Test func badItemRejectsWholeFile() throws {
        for bad in [
            "null", "{}", location.replacingOccurrences(of: "location", with: "recording"),
            location.replacingOccurrences(of: "Gate", with: "  "),
            location.replacingOccurrences(of: "90", with: "91"),
            location.replacingOccurrences(of: "-180", with: "-181"),
            location.replacingOccurrences(of: "90", with: "1e999"),
            location.replacingOccurrences(of: "90", with: #""NaN""#),
            route.replacingOccurrences(of: "Cycle", with: "Unknown"),
            route.replacingOccurrences(of: "Cycle", with: "Custom"),
            route.replacingOccurrences(of: #""Cycle""#, with: #""Custom","customSpeedKmh":0"#),
            route.replacingOccurrences(of: #""Cycle""#, with: #""Custom","customSpeedKmh":-1"#),
            route.replacingOccurrences(of: #""Cycle""#, with: #""Walk","customSpeedKmh":5"#),
            route.replacingOccurrences(of: #",{"lat":1,"lon":2}"#, with: ""),
            route.replacingOccurrences(of: #""lat":1"#, with: #""lat":-91"#),
            route.replacingOccurrences(of: #""lon":2"#, with: #""lon":181"#),
            route.dropLast() + #","from":{"lat":91,"lon":0}}"#,
            route.dropLast() + #","to":{"lat":1,"lon":182}}"#,
            route.dropLast() + #","stops":[{"lat":-92,"lon":5}]}"#
        ] {
            #expect(throws: LibraryFile.Failure.invalid) { try LibraryFile.decode(document(location + "," + bad)) }
        }
        let invalid = SavedWaypoint(name: "Bad", latitude: .infinity, longitude: .nan)
        #expect(throws: LibraryFile.Failure.invalid) { try LibraryFile(items: [.location(invalid)]).encoded() }
    }

    @Test func exportNormalizesOlderLocalValues() throws {
        let name = String(repeating: "站", count: 201)
        for (mode, speed, expected) in [("Custom", -2.0, 0.1 as Double?), ("Custom", 0, 0.1),
                                        ("Custom", 1_500, 1_000), ("Legacy", 7, nil), ("Drive", 50, nil)] {
            let point = SavedRoute.NamedCoord(lat: 2, lon: 3, label: name)
            let path = SavedRoute(
                id: UUID(), name: name, createdAt: Date(), transportModeRaw: mode, customSpeedKmh: speed,
                coordinates: [.init(lat: 0, lon: 0), .init(lat: 1, lon: 2)], source: "calculated",
                sourceDetail: nil, fromWaypoint: point, toWaypoint: point, stopWaypoints: [point], category: nil
            )
            let data = try LibraryFile(folder: name, items: [.route(path)]).encoded()
            let file = try LibraryFile.decode(data)
            guard case .route(let copy) = file.items.first else { Issue.record("Missing route"); return }
            #expect(copy.transportModeRaw == (mode == "Legacy" ? "Walk" : mode))
            #expect(copy.customSpeedKmh == expected)
            #expect(file.folder?.count == 200 && copy.name.count == 200)
            #expect(copy.fromWaypoint?.label?.count == 200 && copy.toWaypoint?.label?.count == 200)
            #expect(copy.stopWaypoints?.first?.label?.count == 200)
            #expect(path.name == name)
        }
    }

    @Test func strictSpeedLimit() throws {
        for speed in ["1000.01", "1e300"] {
            let bad = route.replacingOccurrences(of: #""Cycle""#, with: "\"Custom\",\"customSpeedKmh\":\(speed)")
            #expect(throws: LibraryFile.Failure.invalid) { try LibraryFile.decode(document(bad)) }
        }
    }

    @Test func untrustedNamesAndLabelsStayOnOneLine() throws {
        let label = #"{"lat":1,"lon":2,"label":"A\nB\tC\u0000D"}"#
        let path = route.dropLast() + ",\"from\":\(label),\"to\":\(label),\"stops\":[\(label)]}"
        let item = location.replacingOccurrences(of: "Gate", with: #"A\rB\u2028C\u202eD"#)
        let file = try LibraryFile.decode(document(item + "," + path, extra: #","folder":"A\nB""#))
        #expect(file.folder == "A B" && file.items.first?.name == "A B C D")
        guard case .route(let copy) = file.items.last else { Issue.record("Missing route"); return }
        #expect(copy.fromWaypoint?.label == "A B C D" && copy.toWaypoint?.label == "A B C D")
        #expect(copy.stopWaypoints?.first?.label == "A B C D")
    }

    @Test func nameLimits() throws {
        let name = String(repeating: "站", count: 200)
        let valid = location.replacingOccurrences(of: "Gate", with: name)
        let copy = try LibraryFile.decode(document(valid, extra: ",\"folder\":\"\(name)\""))
        #expect(copy.folder == name && copy.items.first?.name == name)
        let multiline = String(name.dropLast()) + "\r\n"
        let data = try LibraryFile(folder: multiline, items: copy.items).encoded()
        #expect(try LibraryFile.decode(data).folder == String(name.dropLast()) + " ")
        let long = name + "A"
        #expect(throws: LibraryFile.Failure.longName) {
            try LibraryFile.decode(document(location, extra: ",\"folder\":\"\(long)\""))
        }
        for bad in [valid.replacingOccurrences(of: name, with: long), route.replacingOccurrences(of: "Line", with: long),
                    route.dropLast() + ",\"stops\":[{\"lat\":1,\"lon\":2,\"label\":\"\(long)\"}]}"] {
            #expect(throws: LibraryFile.Failure.longName) { try LibraryFile.decode(document(bad)) }
        }
    }

    @Test func itemLimits() throws {
        let items = Array(repeating: location, count: 1_000).joined(separator: ",")
        let copy = try LibraryFile.decode(document(items))
        #expect(copy.items.count == 1_000)
        #expect(throws: LibraryFile.Failure.tooManyItems) { try LibraryFile.decode(document(items + ",null")) }
        #expect(throws: LibraryFile.Failure.tooManyItems) {
            try LibraryFile(items: copy.items + [copy.items[0]]).encoded()
        }
    }

    @Test func pointLimitsBeforeDecodingElements() throws {
        let points = Array(repeating: point, count: 100_000).joined(separator: ",")
        let prefix = #"{"kind":"route","name":"Line","transportMode":"Walk","coordinates":["#
        let copy = try LibraryFile.decode(document(prefix + points + "]}"))
        guard case .route(let path) = copy.items.first else {
            Issue.record("Missing route")
            return
        }
        #expect(path.coordinates.count == 100_000)
        for bad in [prefix + "null," + points + "]}", route.dropLast() + ",\"stops\":[null," + points + "]}"] {
            #expect(throws: LibraryFile.Failure.tooManyPoints) { try LibraryFile.decode(document(bad)) }
        }
    }

    @Test func fileSizeAndIO() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(throws: LibraryFile.Failure.unreadable) { try LibraryFile.read(from: url) }
        #expect(throws: LibraryFile.Failure.unreadable) { try LibraryFile.read(from: url.deletingLastPathComponent()) }
        var data = document(location)
        data.append(Data(repeating: 32, count: 20_000_000 - data.count))
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try LibraryFile.read(from: url).items.count == 1)
        data.append(32)
        #expect(throws: LibraryFile.Failure.tooLarge) { try LibraryFile.decode(data) }
        try data.write(to: url)
        #expect(throws: LibraryFile.Failure.tooLarge) { try LibraryFile.read(from: url) }
    }
}
