import Foundation
import LedgerPersistence

// A server refusal as the request layer saw it: the HTTP status (or the socket frame's) and the server's code.
public struct ServerRefusal: Sendable, Equatable {
    public let status: Int
    public let code: String

    public init(status: Int, code: String) {
        self.status = status
        self.code = code
    }

    public var known: ServerErrorCode? { ServerErrorCode(rawValue: code) }

    // Reads `{ "error": { "code" } }` from a refusal body.
    public init?(status: Int, body: Data) {
        guard let code = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: body).error.code else { return nil }
        self.init(status: status, code: code)
    }
}
