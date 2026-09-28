import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence

extension ChatSession {
    static func contextMiddleware(store: LedgerStore, scope: ChatScope, defaultTargetId: EntityID?, runId: EntityID) -> [ContextMiddleware] {
        [
            ContextMiddleware(id: "memory") { context in try store.memoryContributions(context) },
            ContextMiddleware(id: "session") { context in
                guard context.isNewSession else { return [] }
                let formatter = ISO8601DateFormatter()
                formatter.timeZone = .current
                return [ContextContribution(id: "clock", kind: .sessionContext, placement: .sessionStart,
                    content: [.text("Session 开始时间：\(formatter.string(from: Date()))；时区：\(TimeZone.current.identifier)。这不是后续轮次的当前时间。")], source: "harness.clock")]
            },
            ContextMiddleware(id: "ledger") { context in
                let state = try AgentContextBuilder.sessionContext(store: store, scope: scope, conversationId: context.conversationId, defaultTargetId: defaultTargetId)
                let cards = try store.agentProposalContext(conversationId: context.conversationId)
                let content: [AgentContent] = [.text(state + "\n现有记账卡片状态：\n" + cards)]
                guard context.previousContributions.last(where: { $0.source == "ledger-state" })?.content != content else { return [] }
                return [ContextContribution(id: runId.description, kind: context.isNewSession ? .sessionContext : .systemReminder,
                    placement: context.isNewSession ? .sessionStart : .beforeCurrentUserMessage,
                    content: content, source: "ledger-state")]
            },
        ]
    }
}
