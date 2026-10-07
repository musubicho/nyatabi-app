import Foundation
import LedgerDomain

extension RelayClient {
    public func shareLocation(ledgerId: EntityID, fix: CompanionFix) async throws {
        struct Body: Encodable { let latitude: Double; let longitude: Double; let accuracy: Double; let at: String }
        let body = try JSONEncoder().encode(Body(latitude: fix.latitude, longitude: fix.longitude, accuracy: fix.accuracy, at: fix.wireTimestamp))
        _ = try await send("POST", "ledgers/\(ledgerId.description)/location", body: body, as: Ignored.self)
    }

    public func stopSharingLocation(ledgerId: EntityID) async throws {
        _ = try await send("DELETE", "ledgers/\(ledgerId.description)/location", as: Ignored.self)
    }

    public func locate(ledgerId: EntityID, deviceId: EntityID) async throws -> Bool {
        struct Sent: Decodable { var sent: Bool }
        let body = try JSONEncoder().encode(["deviceId": deviceId.description])
        return try await send("POST", "ledgers/\(ledgerId.description)/locate", body: body, as: Sent.self).value.sent
    }

    public func registerLocationPush(token: String, environment: PushEnvironment) async throws {
        struct Body: Encodable { let token: String; let environment: PushEnvironment }
        _ = try await send("POST", "devices/location-push", body: JSONEncoder().encode(Body(token: token, environment: environment)), as: Ignored.self)
    }
}
