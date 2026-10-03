import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func planRoute(messageId: EntityID) throws -> PlanRoute? {
        let json = try writer.read { try String.fetchOne($0, sql: "SELECT json FROM planRoute WHERE messageId = ?", arguments: [messageId.description]) }
        return json.flatMap { try? JSONDecoder().decode(PlanRoute.self, from: Data($0.utf8)) }
    }

    public func savePlanRoute(_ route: PlanRoute, messageId: EntityID) throws {
        let json = String(decoding: try JSONEncoder().encode(route), as: UTF8.self)
        try writer.write {
            try $0.execute(sql: "INSERT INTO planRoute (messageId, json) VALUES (?, ?) ON CONFLICT(messageId) DO UPDATE SET json = excluded.json",
                           arguments: [messageId.description, json])
        }
    }
}
