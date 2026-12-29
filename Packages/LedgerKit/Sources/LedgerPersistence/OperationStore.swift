import Foundation
import GRDB
import LedgerDomain

// An operation from the app catalog as a message holds it: its id and arguments, and for a direct one what undoing it takes.
public struct StoredOperation: @unchecked Sendable {
    public let id: String
    public let args: [String: Any]
    public let undo: Any?
}

// The states of tools.run's messages. The app runs the operations themselves (OperationRegistry); the store records what ran and keeps
// an undo to one use: claiming it flips the message first, so two taps or a tap racing the next message cannot undo twice.
extension LedgerStore {
    public func beginOperationUndo(messageId: EntityID, at now: Date = Date()) throws -> StoredOperation {
        try writer.write { db in
            let (message, payload) = try Self.pendingOperation(db, messageId, .operationDone)
            var undone = message
            undone.proposalState = .dismissed
            undone.updatedAt = now
            try undone.update(db)
            return try Self.stored(payload)
        }
    }

    // The undo did not run (the data changed since, or it failed): the operation stays done, with the reason on the record.
    public func failOperationUndo(messageId: EntityID, reason: String, at now: Date = Date()) throws {
        try writer.write { db in
            guard var message = try Message.fetchOne(db, key: messageId.description), message.kind == .operationDone, message.proposalState == .dismissed,
                  var payload = try? AgentJSON.object(message.payload ?? "") else { throw ProposalError.notPending(.operationDone) }
            payload["undoFailed"] = reason
            message.payload = try AgentJSON.encode(payload)
            message.proposalState = .accepted
            message.updatedAt = now
            try message.update(db)
        }
    }

    public func pendingOperationProposal(messageId: EntityID) throws -> StoredOperation {
        try writer.read { db in try Self.stored(Self.pendingOperation(db, messageId, .operationProposal).1) }
    }

    public func acceptOperationProposal(messageId: EntityID, summary: String, line: String? = nil, result: Any?, at now: Date = Date()) throws {
        try writer.write { db in
            var (message, payload) = try Self.pendingOperation(db, messageId, .operationProposal)
            payload["done"] = ["summary": summary, "line": line ?? NSNull(), "result": result ?? NSNull(), "at": ISO8601DateFormatter().string(from: now)] as [String: Any]
            message.payload = try AgentJSON.encode(payload)
            message.proposalState = .accepted
            message.updatedAt = now
            try message.update(db)
        }
    }

    // The reply a direct operation call already got, or nil when this call has not run here.
    public func operationRunReply(callId: String) throws -> String? {
        try writer.read { try String.fetchOne($0, sql: "SELECT reply FROM operationRun WHERE callId = ?", arguments: [callId]) }
    }

    // Kept a week: long enough for any recovery of the turn that made the call.
    public func recordOperationRun(callId: String, reply: String, at now: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM operationRun WHERE createdAt < ?", arguments: [now.addingTimeInterval(-7 * 86_400)])
            try db.execute(sql: "INSERT OR IGNORE INTO operationRun (callId, reply, createdAt) VALUES (?, ?, ?)", arguments: [callId, reply, now])
        }
    }

    private static func pendingOperation(_ db: Database, _ messageId: EntityID, _ kind: MessageKind) throws -> (Message, [String: Any]) {
        guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == kind, message.proposalState == .pending,
              let payload = try? AgentJSON.object(message.payload ?? "") else { throw ProposalError.notPending(kind == .operationDone ? .operationDone : .operationProposal) }
        return (message, payload)
    }

    private static func stored(_ payload: [String: Any]) throws -> StoredOperation {
        guard let id = payload["id"] as? String, let args = payload["args"] as? [String: Any] else { throw AgentStoreError.invalidMessage(.outcomeKind) }
        return StoredOperation(id: id, args: args, undo: payload["undo"])
    }
}
