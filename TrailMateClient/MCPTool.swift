// One tool the MCP server offers: what the client is told about it, and what
// it does. The tools themselves are listed in MCPTool+Catalog.swift.
struct MCPTool: Sendable {
    enum Effect: Sendable {
        case readOnly
        // Another call can put things back.
        case reversible
        // Loses something no other tool can restore.
        case destructive
    }

    let name: String
    let title: String
    let description: String
    // JSON Schemas of the arguments, by name.
    let parameters: [String: JSON]
    let required: [String]
    let effect: Effect
    // Whether repeating a call changes nothing more.
    let isIdempotent: Bool
    // Returns the text for the model; throws whatever MCPToolError explains.
    let action: @Sendable (MCPArguments, AppClient) throws -> String

    func run(_ arguments: [String: JSON], using client: AppClient) throws -> String {
        try action(MCPArguments(arguments, allowed: parameters.keys), client)
    }

    var definition: JSON {
        // Every hint is stated, because the defaults assume the worst. None of
        // the tools reaches past this Mac and its iPhones (openWorldHint).
        var annotations: [String: JSON] = ["readOnlyHint": .bool(effect == .readOnly), "openWorldHint": false]
        if effect != .readOnly {
            annotations["destructiveHint"] = .bool(effect == .destructive)
            annotations["idempotentHint"] = .bool(isIdempotent)
        }
        var schema: [String: JSON] = ["type": "object", "additionalProperties": false]
        if !parameters.isEmpty { schema["properties"] = .object(parameters) }
        if !required.isEmpty { schema["required"] = .array(required.map(JSON.string)) }
        return ["name": .string(name), "title": .string(title), "description": .string(description),
                "inputSchema": .object(schema), "annotations": .object(annotations)]
    }
}
