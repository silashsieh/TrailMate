import Foundation
import Testing
@testable import TrailMate

// The command-line client writes the protocol by hand; the app's own parser is
// the judge of whether it got it right.
struct ClientRequestTests {
    private static let udid = "00008140-001A2B3C4D5E801C"

    private static func coordinate(_ latitude: Double, _ longitude: Double) throws -> ClientCoordinate {
        try ClientCoordinate(latitude: latitude, longitude: longitude)
    }

    private func parsed(_ request: ClientRequest) throws -> Command {
        let line = try request.line()
        #expect(line.last == "\n")
        #expect(line.filter(\.isNewline).count == 1)
        return try Command.parse(String(line.dropLast())).get()
    }

    @Test func everyRequestReadsBackAsTheSameCommand() throws {
        let udid = Self.udid
        #expect(try parsed(.devices) == .devices)
        #expect(try parsed(.status) == .status)
        #expect(try parsed(.connect(device: udid)) == .connect(udid: udid))
        #expect(try parsed(.disconnect(device: udid)) == .disconnect(udid: udid))
        #expect(try parsed(.play(device: udid)) == .play(udid: udid))
        #expect(try parsed(.pause(device: udid)) == .pause(udid: udid))
        #expect(try parsed(.stop(device: udid)) == .stop(udid: udid))
        #expect(try parsed(.clear(device: udid)) == .clear(udid: udid))
        #expect(try parsed(.seek(device: udid, progress: 0.25)) == .seek(udid: udid, progress: 0.25))
        #expect(try parsed(.teleport(device: udid, to: Self.coordinate(37.7749, -122.4194)))
            == .teleport(udid: udid, latitude: 37.7749, longitude: -122.4194))
        #expect(try parsed(.route(device: udid, through: [
            Self.coordinate(-33.8568, 151.2153), Self.coordinate(0, -0.5), Self.coordinate(90, 180),
        ])) == .route(udid: udid, coordinates: [
            .init(latitude: -33.8568, longitude: 151.2153),
            .init(latitude: 0, longitude: -0.5),
            .init(latitude: 90, longitude: 180),
        ]))
    }

    // Swift prints small and precise values in ways a hand-written formatter
    // might not, such as 1e-07; none may lose precision on the way.
    @Test(arguments: [1e-7, -1e-7, 25.033000000000001, 0.1 + 0.2, -89.999999999999986, 5e-324])
    func numbersSurviveExactly(value: Double) throws {
        #expect(try parsed(.teleport(device: "D", to: Self.coordinate(value, value)))
            == .teleport(udid: "D", latitude: value, longitude: value))
    }

    @Test func clientSpeaksTheAppsProtocolVersion() {
        #expect(ClientRequest.protocolVersion == AIProtocol.version)
        #expect(ClientRequest.maxLineBytes == CommandServer.Configuration.live.maxLineBytes)
    }

    // MARK: - Refused before sending

    @Test(arguments: ["", " ", "A B", "A\tB", "A\nCLEAR B", "A\r", "裝置"])
    func deviceThatWouldNotStayOneArgumentIsRefused(device: String) {
        #expect(throws: ClientInputError.invalidDevice(device)) {
            try ClientRequest.play(device: device).line()
        }
    }

    @Test func coordinatesOutOfRangeAreRefused() {
        #expect(throws: ClientInputError.latitudeOutOfRange(121.5654)) { try Self.coordinate(121.5654, 25.033) }
        #expect(throws: ClientInputError.latitudeOutOfRange(-90.1)) { try Self.coordinate(-90.1, 0) }
        #expect(throws: ClientInputError.longitudeOutOfRange(180.1)) { try Self.coordinate(0, 180.1) }
        #expect(throws: ClientInputError.latitudeOutOfRange(.infinity)) { try Self.coordinate(.infinity, 0) }
        #expect(throws: ClientInputError.self) { try Self.coordinate(.nan, 0) }
        #expect(throws: ClientInputError.self) { try Self.coordinate(0, .nan) }
    }

    @Test(arguments: [-0.01, 1.01, 50, .infinity])
    func progressOutOfRangeIsRefused(progress: Double) {
        #expect(throws: ClientInputError.progressOutOfRange(progress)) {
            try ClientRequest.seek(device: "D", progress: progress).line()
        }
    }

    @Test func routesTooShortOrTooLongAreRefused() throws {
        #expect(throws: ClientInputError.routeTooShort(count: 1)) {
            try ClientRequest.route(device: "D", through: [Self.coordinate(1, 2)]).line()
        }

        let point = try Self.coordinate(25.033, 121.5654)
        let bytesPerPoint = " 25.033 121.5654".utf8.count
        let overhead = "ROUTE D\n".utf8.count
        let most = (ClientRequest.maxLineBytes - overhead) / bytesPerPoint
        #expect(try ClientRequest.route(device: "D", through: Array(repeating: point, count: most))
            .line().utf8.count <= ClientRequest.maxLineBytes)
        #expect(throws: ClientInputError.routeTooLong(
            points: most + 1, bytes: overhead + (most + 1) * bytesPerPoint, limit: ClientRequest.maxLineBytes)) {
            try ClientRequest.route(device: "D", through: Array(repeating: point, count: most + 1)).line()
        }
    }

    // MARK: - Coordinate text

    @Test(arguments: ["37.7749 -122.4194", "37.7749,-122.4194", "37.7749, -122.4194", " 37.7749 ,\t-122.4194 "])
    func oneCoordinateIsReadHoweverItIsSeparated(text: String) throws {
        #expect(try ClientCoordinate.parse(text) == [Self.coordinate(37.7749, -122.4194)])
    }

    @Test func malformedCoordinateTextIsRefused() throws {
        #expect(try ClientCoordinate.parse("1,2 3,4") == [Self.coordinate(1, 2), Self.coordinate(3, 4)])
        #expect(throws: ClientInputError.noCoordinates) { try ClientCoordinate.parse(" , ") }
        #expect(throws: ClientInputError.unpairedCoordinates(count: 3)) { try ClientCoordinate.parse("1 2 3") }
        #expect(throws: ClientInputError.notANumber("north")) { try ClientCoordinate.parse("1 north") }
        #expect(throws: ClientInputError.self) { try ClientCoordinate.parse("nan nan") }
    }
}
