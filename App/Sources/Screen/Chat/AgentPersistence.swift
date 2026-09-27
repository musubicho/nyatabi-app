import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence

// Compatibility with the existing on-disk transcript. UI and SDK never handle this legacy encoding.
extension PreparedAgentRun {
    func agentSnapshot() throws -> AgentSnapshot {
        AgentSnapshot(entries: try JSONDecoder().decode([AgentEntry].self, from: Data(historyJSON.utf8)))
    }
    func agentInput() throws -> AgentInput? {
        try inputJSON.map { try JSONDecoder().decode(AgentInput.self, from: Data($0.utf8)) }
    }
}

extension LedgerStore {
    func saveAgentCheckpoint(_ checkpoint: AgentCheckpoint) throws {
        guard let conversationID = UUID(uuidString: checkpoint.run.conversationID),
              let runID = UUID(uuidString: checkpoint.run.runID) else { throw AgentStoreError.invalidMessage }
        try checkpointAgentMessage(conversationId: conversationID, runId: runID, id: checkpoint.entry.id,
                                   payload: String(decoding: JSONEncoder().encode(checkpoint.entry.message), as: UTF8.self))
    }

    func agentTools(for scope: ChatScope) throws -> [AgentTool] {
        let expense = "为一张账单生成一张待确认记账卡片；逐项目分摊时用 items，按指定金额分摊时用 shares，一次确认整张账单。"
        let definitions: [(String, String, String, String)] = switch scope {
        case .ledger: [
            ("propose_expense", "记账卡片", expense, ExpenseProposal.inputSchema),
            ("propose_repayment", "还款卡片", "成员之间直接转账还钱（不是消费）时，生成一张待确认还款卡片。", RepaymentProposal.inputSchema),
        ]
        case .home: [
            ("propose_ledger", "新建账本卡片", "用户要开始一段新的旅行或聚会时，生成一张待确认的新建账本卡片。", LedgerProposal.inputSchema),
            ("propose_expense", "记账卡片", expense + "必须用 ledger 指明记到哪个账本。", ExpenseProposal.homeInputSchema),
        ]
        }
        return try definitions.map { name, label, description, schema in
            AgentTool(name: name, label: label, description: description,
                      parameters: try JSONDecoder().decode(AgentValue.self, from: Data(schema.utf8))) { [self] call in
                guard let conversationID = UUID(uuidString: call.conversationID), let runID = UUID(uuidString: call.runID) else {
                    throw AgentStoreError.invalidMessage
                }
                let execution = try executeAgentProposal(conversationId: conversationID, runId: runID,
                    assistantMessageId: call.messageID, toolCallId: call.toolCallID,
                    arguments: String(decoding: JSONEncoder().encode(call.arguments), as: UTF8.self))
                if execution.isError { throw AgentToolError(execution.errorMessage ?? "工具执行失败") }
                return try JSONDecoder().decode(AgentToolResult.self, from: Data(execution.resultJSON.utf8))
            }
        }
    }
}
