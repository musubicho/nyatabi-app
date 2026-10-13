import Foundation
import LedgerDomain

extension RelayClient {
    public func createJourneyShare(ledgerId: EntityID, date: String?) async throws -> String {
        struct Share: Decodable { var token: String }
        let body = try JSONSerialization.data(withJSONObject: ["date": date as Any? ?? NSNull()])
        return try await send("POST", "ledgers/\(ledgerId)/journey-shares", body: body, as: Share.self).value.token
    }

    public func revokeJourneyShares(ledgerId: EntityID) async throws {
        _ = try await send("DELETE", "ledgers/\(ledgerId)/journey-shares", as: Ignored.self)
    }
}
