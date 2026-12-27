import Foundation
import LedgerSync

extension RelayClient {
    // Every memory the server kept for this account, deleted ones included, to move onto the phone: `{ "memories": [...] }`.
    public func exportMemories(sessionToken: String) async throws -> Data {
        let (data, _) = try await load("GET", "agent/memories/export", body: nil, token: sessionToken)
        let value = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] ?? [String: Any]()
        return try JSONSerialization.data(withJSONObject: value)
    }
}
