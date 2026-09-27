import AgentClient
import Foundation

// Compatibility with the existing on-disk transcript. UI and SDK never handle this legacy encoding.
extension PreparedAgentRun {
    public func agentSnapshot() throws -> AgentSnapshot {
        AgentSnapshot(entries: try JSONDecoder().decode([AgentEntry].self, from: Data(historyJSON.utf8)))
    }
    public func agentInput() throws -> AgentInput? {
        try inputJSON.map { try JSONDecoder().decode(AgentInput.self, from: Data($0.utf8)) }
    }
}

extension LedgerStore {
    public func saveAgentCheckpoint(_ checkpoint: AgentCheckpoint) throws {
        guard let conversationID = UUID(uuidString: checkpoint.run.conversationID),
              let runID = UUID(uuidString: checkpoint.run.runID) else { throw AgentStoreError.invalidMessage }
        try checkpointAgentMessage(conversationId: conversationID, runId: runID, id: checkpoint.entry.id,
                                   payload: String(decoding: JSONEncoder().encode(checkpoint.entry.message), as: UTF8.self))
    }

    public func executeAgentProposal(_ call: AgentToolCall) throws -> AgentToolResult {
        guard let conversationID = UUID(uuidString: call.conversationID),
              let runID = UUID(uuidString: call.runID) else { throw AgentStoreError.invalidMessage }
        let execution = try executeAgentProposal(conversationId: conversationID, runId: runID,
            assistantMessageId: call.messageID, toolCallId: call.toolCallID,
            arguments: String(decoding: JSONEncoder().encode(call.arguments), as: UTF8.self))
        if execution.isError { throw AgentToolError(execution.errorMessage ?? "工具执行失败") }
        return try JSONDecoder().decode(AgentToolResult.self, from: Data(execution.resultJSON.utf8))
    }
}
