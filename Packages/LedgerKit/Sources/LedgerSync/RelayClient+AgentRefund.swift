import Foundation
import LedgerDomain

extension RelayClient {
    // Gives back what a failed group run on this phone spent, including points pool members paid. The server refuses runs already posted or over an hour old.
    public func refundAgentRun(sessionToken: String, runId: EntityID) async throws {
        struct Refunded: Decodable { let refunded: Bool }
        _ = try await request("POST", "agent/runs/\(runId.description)/refund", body: nil, token: sessionToken, as: Refunded.self)
    }
}
