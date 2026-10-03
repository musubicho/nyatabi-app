import Foundation

public enum PushEnvironment: String, Sendable, Encodable { case sandbox, production }

extension RelayClient {
    public func registerPush(token: String, environment: PushEnvironment, enabled: Bool) async throws {
        struct Body: Encodable { let token: String; let environment: PushEnvironment; let enabled: Bool }
        _ = try await request("POST", "devices/push", body: JSONEncoder().encode(Body(token: token, environment: environment, enabled: enabled)), token: try await self.token(), as: Ignored.self)
    }
}
