// Reads a tool call's arguments as strictly as its schema describes them.
// Unknown names are refused above all: a misspelt `device` that was ignored
// would let the command move whichever iPhone happens to be connected.
struct MCPArguments {
    private let values: [String: JSON]
    private let path: String

    init(_ values: [String: JSON], allowed: some Collection<String>, path: String = "") throws {
        if let unknown = values.keys.filter({ !allowed.contains($0) }).min() {
            let known = allowed.isEmpty ? "none" : allowed.sorted().joined(separator: ", ")
            throw MCPToolError("Unknown argument '\(path)\(unknown)'. Allowed here: \(known).")
        }
        self.values = values
        self.path = path
    }

    func optionalString(_ name: String) throws -> String? {
        guard let value = values[name] else { return nil }
        guard case .string(let text) = value else { throw MCPToolError("\(path)\(name) must be a string.") }
        return text
    }

    func number(_ name: String) throws -> Double {
        switch values[name] {
        case .integer(let value)?: return Double(value)
        case .number(let value)?: return value
        case nil: throw MCPToolError("\(path)\(name) is missing.")
        default: throw MCPToolError("\(path)\(name) must be a number.")
        }
    }

    func coordinate() throws -> ClientCoordinate {
        try ClientCoordinate(latitude: number("latitude"), longitude: number("longitude"))
    }

    func coordinates(_ name: String) throws -> [ClientCoordinate] {
        guard case .array(let points)? = values[name] else {
            throw MCPToolError("\(path)\(name) must be a list of points, each with latitude and longitude.")
        }
        return try points.enumerated().map { index, point in
            guard case .object(let fields) = point else {
                throw MCPToolError("\(path)\(name)[\(index)] must be an object with latitude and longitude.")
            }
            return try MCPArguments(fields, allowed: ["latitude", "longitude"], path: "\(path)\(name)[\(index)].")
                .coordinate()
        }
    }
}
