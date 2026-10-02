#if DEBUG
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

@MainActor
enum DebugChatRegression {
    static let fakeReply = "收到<next/>等待中的那个 cell 应该在发送动画落地后才出现"

    // Reuses the demo ledger's local conversation (one per ledger is enforced) and rewrites it on every open.
    static func makeController(store: LedgerStore, fixtures: DebugFixtures) throws -> ChatViewController {
        let conversation = try store.openConversation(scope: .ledger(fixtures.ledger.id))
        try seed(store: store, conversationId: conversation.id, names: fixtures.names)
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(fixtures.ledger), reply: fakeReply)
        let controller = ChatViewController(session: session)
        controller.title = "聊天回归"
        controller.navigationItem.subtitle = "发一条消息看等待动画"
        return controller
    }

    private static func seed(store: LedgerStore, conversationId: EntityID, names: [String]) throws {
        let payer = names.first ?? ""
        let other = names.last ?? ""
        let rows: [(role: MessageRole, kind: MessageKind, text: String, payload: String?, state: ProposalState?, status: MessageStatus, error: String?)] = [
            (.user, .text, "金额改成 88", nil, nil, .complete, nil),
            (.assistant, .text, "I can't edit the card, so here's a fresh one with 88", nil, nil, .complete, nil),
            (.assistant, .proposal, "", #"{"merchant":"6673号小馆","amount":"824","currency":"CNY","payer":"\#(payer)","category":"food"}"#, .dismissed, .complete, nil),
            (.assistant, .proposal, "", #"{"merchant":"6673号小馆","amount":"88","currency":"CNY","payer":"\#(payer)","category":"food"}"#, .pending, .complete, nil),
            (.assistant, .text, "New card at 88 CNY for 6673号小馆 is up.<next/>The old 824 CNY card is still sitting there — just dismiss that one so it doesn't get recorded.", nil, nil, .complete, nil),
            (.user, .text, "顺便记一下还款", nil, nil, .complete, nil),
            (.assistant, .repayment, "", #"{"from":"\#(other)","to":"\#(payer)","amount":"3000","currency":"JPY"}"#, .pending, .complete, nil),
            (.assistant, .text, "还款卡片在上面", nil, nil, .complete, nil),
            (.user, .text, "开个新旅行", nil, nil, .complete, nil),
            (.assistant, .ledgerProposal, "", #"{"name":"冲绳 5 日","members":["阿猫","小林"],"currency":"JPY","settlementCurrency":"CNY","startsOn":"2026-10-12","endsOn":"2026-10-16","cover":"beach"}"#, .pending, .complete, nil),
            (.assistant, .text, "已经输出的一部分内容……", nil, nil, .failed, "已停止"),
        ]
        let start = Date().addingTimeInterval(-Double(rows.count))
        try store.writer.write { db in
            try db.execute(sql: "DELETE FROM message WHERE conversationId = ?", arguments: [conversationId.description])
            for (index, row) in rows.enumerated() {
                let at = start.addingTimeInterval(Double(index))
                try db.execute(
                    sql: "INSERT INTO message (id, conversationId, role, text, status, error, createdAt, updatedAt, kind, payload, proposalState) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    arguments: [EntityID().description, conversationId.description, row.role.rawValue, row.text, row.status.rawValue, row.error, at, at,
                                row.kind.rawValue, row.payload, row.state?.rawValue]
                )
            }
        }
    }
}
#endif
