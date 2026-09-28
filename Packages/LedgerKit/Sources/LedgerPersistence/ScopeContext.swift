import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func homeContext(defaultTargetId: EntityID?) throws -> String {
        try writer.read { db in
            var lines: [String] = []
            if let me = try Profile.fetchOne(db, key: actorId.description) {
                lines.append("正在和你对话的用户是「\(me.displayName)」，用户说的「我」指这个人。")
            } else {
                lines.append("还不知道用户叫什么。用户要建账本时，先问一句怎么称呼，把回答填进 propose_ledger 的 myName。")
            }
            lines.append("这里是首屏对话，能看到所有进行中的账本。用户要开始一段新的旅行或聚会时，调用 propose_ledger 生成新建账本卡片，members 只写同行的人，不含用户自己；卡片出现后不要声称已经建好。")
            lines.append("用户要记一笔消费时，调用 propose_expense，并在 ledger 里填账本名称；用户没说记到哪本就用默认记到的账本，没有默认账本时先问。")
            lines.append("")
            let ledgers = try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).order(Column("createdAt").desc).fetchAll(db)
            if ledgers.isEmpty {
                lines.append("还没有进行中的账本。")
            } else {
                lines.append("进行中的账本：")
                for ledger in ledgers { lines.append(try Self.ledgerSummary(db, ledger, actorId: actorId)) }
            }
            let target = try defaultTargetId.flatMap { try Ledger.fetchOne(db, key: $0.description) }.flatMap { $0.deletedAt == nil && $0.archivedAt == nil ? $0 : nil }
            lines.append(target.map { "默认记到：\($0.name)" } ?? "没有默认记到的账本。")
            return lines.joined(separator: "\n")
        }
    }

    public func ledgerContextExtras(conversationId: EntityID) throws -> String {
        let (ledger, conversation) = try writer.read { db -> (Ledger?, Conversation?) in
            let conversation = try Conversation.fetchOne(db, key: conversationId.description)
            return (try conversation?.ledgerId.flatMap { try Ledger.fetchOne(db, key: $0.description) }, conversation)
        }
        var lines: [String] = []
        let receipts = try writer.read { db in
            try Receipt.fetchAll(db, sql: """
                SELECT DISTINCT r.* FROM receipt r
                JOIN receiptInput i ON i.receiptId = r.id
                JOIN message m ON m.id = i.messageId
                WHERE m.conversationId = ? AND r.expenseId IS NULL
                ORDER BY r.createdAt DESC LIMIT 10
                """, arguments: [conversationId])
        }
        if !receipts.isEmpty {
            lines.append("本对话尚未入账的小票编号（最新在前）：" + receipts.map { $0.id.description }.joined(separator: "、"))
            lines.append("根据对应小票生成消费时，将编号填入 receipt_id；用户补充分摊说明后仍关联原小票。无明确分摊要求时全员均摊、小票未注明付款人时用当前成员，直接生成待确认卡片。")
        }
        if let note = ledger?.note { lines.append("账本描述：\(note)") }
        if let dates = ledger.flatMap(Self.dateRange) { lines.append("行程日期：\(dates)") }
        if let reference = conversation?.referenceConversationId, let until = conversation?.referenceUntil,
           let excerpt = try referenceExcerpt(conversationId: reference, until: until) {
            lines.append("")
            lines.append("以下是被引用的对话（这本账是在那里建立的），只读，仅供参考：")
            lines.append(excerpt)
        }
        return lines.joined(separator: "\n")
    }

    private static func ledgerSummary(_ db: Database, _ ledger: Ledger, actorId: EntityID) throws -> String {
        let names = try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil)
            .order(Column("createdAt")).fetchAll(db).map(\.name)
        var line = "- \(ledger.name)"
        if let dates = dateRange(ledger) { line += "（\(dates)）" }
        line += "：成员 \(names.joined(separator: "、"))；记账 \(ledger.defaultCurrency)，结算 \(ledger.settlementCurrency)"
        let me = try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == actorId.description).fetchOne(db)?.participantId
        let settlement = try fetchSettlement(db, ledgerId: ledger.id)
        if let net = settlement.rows.first(where: { $0.participantId == me })?.net, net.minor != 0 {
            line += "；我\(net.minor > 0 ? "应收" : "应付") \(Money(minor: abs(net.minor), currency: net.currency).formatted)"
        }
        if let note = ledger.note { line += "；描述：\(note)" }
        return line
    }

    private static func dateRange(_ ledger: Ledger) -> String? {
        switch (ledger.startsOn, ledger.endsOn) {
        case let (start?, end?): "\(start) 至 \(end)"
        case let (start?, nil): "\(start) 起"
        case let (nil, end?): "至 \(end)"
        default: nil
        }
    }
}
