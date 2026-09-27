import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence

extension LedgerStore {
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
                try executeAgentProposal(call)
            }
        }
    }
}
