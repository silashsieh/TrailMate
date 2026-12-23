import Foundation

// Input rejected before anything reaches the app: the caller has to change the
// command, so the CLI reports these as usage errors.
enum ClientInputError: Error, Equatable, LocalizedError {
    case notANumber(String)
    case noCoordinates
    case unpairedCoordinates(count: Int)
    case latitudeOutOfRange(Double)
    case longitudeOutOfRange(Double)
    case progressOutOfRange(Double)
    case expectedOneCoordinate(count: Int)
    case routeTooShort(count: Int)
    case routeTooLong(points: Int, bytes: Int, limit: Int)
    case invalidDevice(String)

    var errorDescription: String? {
        switch self {
        case .notANumber(let text):
            return "'\(text)' is not a number."
        case .noCoordinates:
            return "No coordinates given. Write latitude then longitude, for example 25.0330,121.5654."
        case .unpairedCoordinates(let count):
            return "Expected latitude and longitude in pairs, but got \(count) numbers."
        case .latitudeOutOfRange(let value):
            return "Latitude \(value) is outside -90...90. Latitude comes first, then longitude."
        case .longitudeOutOfRange(let value):
            return "Longitude \(value) is outside -180...180. Latitude comes first, then longitude."
        case .progressOutOfRange(let value):
            return "Progress \(value) is outside 0...1. Use 0.5 for halfway along the route."
        case .expectedOneCoordinate(let count):
            return "Expected one coordinate, but got \(count). Use 'route' for more than one."
        case .routeTooShort(let count):
            return "A route needs at least 2 coordinates, but got \(count)."
        case .routeTooLong(let points, let bytes, let limit):
            return "This route is too long to send: \(points) coordinates take \(bytes) bytes and TrailMate accepts \(limit) bytes per command. Use fewer coordinates or fewer decimal places."
        case .invalidDevice(let device):
            return "'\(device)' is not a device UDID. Run 'trailmate devices' to list them."
        }
    }
}
