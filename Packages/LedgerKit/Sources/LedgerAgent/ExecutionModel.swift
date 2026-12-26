import AgentClient
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

extension LedgerStore {
    public func requireExecutionModel(runId: EntityID, model: AgentModel) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = String(decoding: try encoder.encode(model), as: UTF8.self)
        try writer.write { db in
            if let previous = try String.fetchOne(db, sql: "SELECT model FROM agentExecutionState WHERE runId=?", arguments: [runId.description]), previous != encoded {
                throw AgentError.invalidResponse(.modelChanged, String(localized: "The model configuration changed. Restore the original model to continue this reply.", bundle: .module))
            }
            try db.execute(sql: "INSERT INTO agentExecutionState(runId,model) VALUES (?,?) ON CONFLICT(runId) DO UPDATE SET model=excluded.model", arguments: [runId.description,encoded])
        }
    }

    public func executionModel(runId: EntityID) throws -> Data? {
        try writer.read { try String.fetchOne($0, sql: "SELECT model FROM agentExecutionState WHERE runId=?", arguments: [runId.description]).map { Data($0.utf8) } }
    }
}
