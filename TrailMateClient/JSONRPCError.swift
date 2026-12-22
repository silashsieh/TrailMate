// An error answer to a JSON-RPC request. These are for the client program;
// anything the model could act on is a tool result with isError instead.
struct JSONRPCError: Error, Equatable {
    var code: Int
    var message: String
    var data: JSON?

    static let parse = Self(code: -32700, message: "Parse error: the line is not valid JSON.")
    static func invalidRequest(_ message: String) -> Self { Self(code: -32600, message: message) }
    static func methodNotFound(_ method: String) -> Self { Self(code: -32601, message: "Method not found: \(method)") }
    static func invalidParams(_ message: String) -> Self { Self(code: -32602, message: message) }

    // Defined by MCP 2026-07-28. Its data tells the client what to retry with.
    static func unsupportedVersion(_ requested: String, supported: String) -> Self {
        Self(code: -32022, message: "Unsupported protocol version",
             data: ["supported": [.string(supported)], "requested": .string(requested)])
    }

    // `id` is nil when the request was too malformed to have a usable one. MCP
    // leaves the field out then, where plain JSON-RPC would send null.
    func response(to id: JSON?) -> JSON {
        var error: [String: JSON] = ["code": .integer(code), "message": .string(message)]
        error["data"] = data
        var response: [String: JSON] = ["jsonrpc": "2.0", "error": .object(error)]
        response["id"] = id
        return .object(response)
    }
}
