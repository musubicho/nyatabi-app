import Foundation
import GRDB
import LedgerDomain

// Cards a tool builds from device data rather than from the model's arguments.
extension LedgerStore {
    public static let generatedCardTools: [String: MessageKind] = ["propose_backfill": .expenseBackfill]

    static func insertGeneratedCard(_ db: Database, _ conversationId: EntityID, source: String, tool: String, card: String, kind: MessageKind,
                                    id: EntityID, now: Date) throws -> EntityID {
        // In code mode the card comes back on the repl (or poll) call whose script ran the tool.
        let fromScript = ["repl", "poll"].contains(tool) && generatedCardTools.values.contains(kind)
        guard generatedCardTools[tool] == kind || fromScript else { throw AgentStoreError.invalidMessage(.nearbyTool) }
        let message = Message(id: id, conversationId: conversationId, role: .assistant, text: "", status: .complete,
                              createdAt: now, updatedAt: now, kind: kind, payload: card, proposalState: .pending)
        try message.insert(db)
        try db.execute(sql: "UPDATE message SET agentRunId = (SELECT runId FROM agentTranscript WHERE conversationId = ? AND id = ?) WHERE id = ?",
                       arguments: [conversationId.description, source, id.description])
        return id
    }
}
