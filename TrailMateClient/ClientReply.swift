import Foundation

// One JSON line from the app. `rawLine` is the app's own text without the
// newline: --json and other machine-facing output pass it on untouched, so new
// fields the app adds reach the caller without a client change.
struct ClientReply: Equatable, Sendable {
    let rawLine: String
    let ok: Bool
    let code: String?
    let error: String?
    let data: Payload?

    // Every field any reply is known to carry, all optional. The documents are
    // small and disjoint enough that one lenient type beats one per verb.
    struct Payload: Decodable, Equatable, Sendable {
        var service: String?
        var `protocol`: Int?
        var state: String?
        var udid: String?
        var devices: [ClientDevice]?
    }

    init(line: String) throws {
        struct Envelope: Decodable {
            var ok: Bool
            var code: String?
            var error: String?
            var data: Payload?
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: Data(line.utf8))
        } catch {
            throw ClientFailure.unreadableReply(String(line.prefix(200)))
        }
        rawLine = line
        ok = envelope.ok
        code = envelope.code
        error = envelope.error
        data = envelope.data
    }
}
