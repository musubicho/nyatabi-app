import AgentClient
import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func requireExecutionModel(runId: EntityID, model: AgentModel) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = String(decoding: try encoder.encode(model), as: UTF8.self)
        try writer.write { db in
            // Form and receipt assistants run without an agentRun row; only chat runs can pause and resume.
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM agentRun WHERE id=?)", arguments: [runId.description]) == true else { return }
            if let previous = try String.fetchOne(db, sql: "SELECT model FROM agentExecutionState WHERE runId=?", arguments: [runId.description]), previous != encoded {
                throw AgentError.invalidResponse(String(localized: "The model configuration changed. Restore the original model to continue this reply.", bundle: .module))
            }
            try db.execute(sql: "INSERT INTO agentExecutionState(runId,model) VALUES (?,?) ON CONFLICT(runId) DO UPDATE SET model=excluded.model", arguments: [runId.description,encoded])
        }
    }

    public func executionModel(runId: EntityID) throws -> Data? {
        try writer.read { try String.fetchOne($0, sql: "SELECT model FROM agentExecutionState WHERE runId=?", arguments: [runId.description]).map { Data($0.utf8) } }
    }

    public func executionGeneration(runId: EntityID) throws -> Int {
        try writer.read { try Int.fetchOne($0, sql: "SELECT generation FROM agentExecutionState WHERE runId = ?", arguments: [runId.description]) ?? 0 }
    }

    public func pausedAgentRun(conversationId: EntityID) throws -> AgentRunRecord? {
        try writer.read { try AgentRunRecord.fetchOne($0, sql: """
            SELECT r.* FROM agentRun r JOIN agentExecutionState s ON s.runId = r.id
            WHERE r.conversationId = ? AND r.status = 'running' AND s.boundary IS NOT NULL
            """, arguments: [conversationId.description]) }
    }

    public func pauseAgentRun(_ boundary: AgentExecutionBoundary, generation: Int) throws {
        let payload = String(decoding: try JSONEncoder().encode(boundary), as: UTF8.self)
        try writer.write { db in
            guard ["client", "server"].contains(boundary.location), let run = try AgentRunRecord.fetchOne(db, key: boundary.runId), run.status == .running else { throw AgentStoreError.staleRun }
            try db.execute(sql: """
                INSERT INTO agentExecutionState(runId,generation,boundary) VALUES (?,?,?)
                ON CONFLICT(runId) DO UPDATE SET generation=excluded.generation,boundary=excluded.boundary
                WHERE agentExecutionState.generation <= excluded.generation
                """, arguments: [boundary.runId, generation, payload])
            guard db.changesCount == 1 else { throw AgentStoreError.staleRun }
            let existing = try Message.filter(Column("agentRunId") == boundary.runId && Column("kind") == "executionLocation").fetchOne(db)
            try Message(id: existing?.id ?? EntityID(), conversationId: run.conversationId, role: .assistant, text: "", status: .complete,
                        createdAt: existing?.createdAt ?? Date(), updatedAt: Date(), kind: .executionLocation, payload: payload, agentRunId: run.id).save(db)
        }
    }

    public func continueExecutionInCloud(runId: EntityID) throws {
        try writer.write { db in
            guard try AgentRunRecord.fetchOne(db, key: runId.description)?.status == .running,
                  try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM agentCapsule WHERE runId=?)", arguments: [runId.description]) == true else { throw AgentStoreError.staleRun }
            try db.execute(sql: "UPDATE agentExecutionState SET boundary=NULL WHERE runId=?", arguments: [runId.description])
            try db.execute(sql: "DELETE FROM message WHERE agentRunId=? AND kind='executionLocation'", arguments: [runId.description])
        }
    }

    public func resumeExecutionRun(runId: EntityID, generation: Int) throws -> PreparedAgentRun {
        try writer.write { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId.description), run.status == .running,
                  let row = try Row.fetchOne(db, sql: "SELECT generation,boundary FROM agentExecutionState WHERE runId=?", arguments: [runId.description]),
                  row["boundary"] as String? != nil, generation >= (row["generation"] as Int) else { throw AgentStoreError.cannotResume }
            let boundary = try JSONDecoder().decode(AgentExecutionBoundary.self, from: Data((row["boundary"] as String).utf8))
            let pending = try Self.pendingCalls(Self.contextEntries(Self.transcript(db, run.conversationId))).first
            guard pending?.0.id == boundary.messageId, pending?.1.id == boundary.toolCallId,
                  pending?.1.name == boundary.toolName else { throw AgentStoreError.needsRecovery }
            try db.execute(sql: "UPDATE agentExecutionState SET generation=?,boundary=NULL WHERE runId=?", arguments: [generation, runId.description])
            try db.execute(sql: "DELETE FROM message WHERE agentRunId=? AND kind='executionLocation'", arguments: [runId.description])
            try db.execute(sql: "DELETE FROM agentCapsule WHERE runId=?", arguments: [runId.description])
            return PreparedAgentRun(run: run, historyJSON: "[]", inputJSON: nil)
        }
    }
}
