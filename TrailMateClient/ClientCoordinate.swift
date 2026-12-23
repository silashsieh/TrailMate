import Foundation

// A checked latitude/longitude pair. The app's parser accepts any number, so a
// swapped pair or a "nan" would be acknowledged with ok and then do something
// odd on the phone; every client checks here, before anything is sent.
struct ClientCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) throws {
        guard latitude.isFinite, (-90...90).contains(latitude) else {
            throw ClientInputError.latitudeOutOfRange(latitude)
        }
        guard longitude.isFinite, (-180...180).contains(longitude) else {
            throw ClientInputError.longitudeOutOfRange(longitude)
        }
        self.latitude = latitude
        self.longitude = longitude
    }

    // Reads coordinates the way people paste them: "25.03 121.56",
    // "25.03,121.56", "25.03, 121.56", or several pairs in a row. Commas and
    // spaces both separate, so only the count has to come out even.
    static func parse(_ text: String) throws -> [ClientCoordinate] {
        let numbers = try text
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map { try number(String($0)) }
        guard !numbers.isEmpty else { throw ClientInputError.noCoordinates }
        guard numbers.count.isMultiple(of: 2) else {
            throw ClientInputError.unpairedCoordinates(count: numbers.count)
        }
        return try stride(from: 0, to: numbers.count, by: 2).map {
            try ClientCoordinate(latitude: numbers[$0], longitude: numbers[$0 + 1])
        }
    }

    static func number(_ text: String) throws -> Double {
        guard let value = Double(text) else { throw ClientInputError.notANumber(text) }
        return value
    }
}
