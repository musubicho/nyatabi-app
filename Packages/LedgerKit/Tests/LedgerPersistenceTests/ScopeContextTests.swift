import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Test func homeContextListsIdentityActiveLedgersBalancesAndDefaultTarget() throws {
    let store = try LedgerStore.inMemory()
    try store.setProfileName("innei")
    let (okinawa, me) = try store.createLedger(name: "冲绳 2026.10", currency: "JPY", settlementCurrency: "JPY", note: "自驾，住那霸",
                                               startsOn: "2026-10-05", endsOn: "2026-10-09", members: ["百合"])
    let white = try #require(try store.participants(ledgerId: okinawa.id).first { $0.name == "百合" })
    try store.createExpense(ExpenseDraft(ledgerId: okinawa.id, merchant: "拉面", occurredAt: Date(), currency: "JPY",
                                         lines: [LineDraft(name: "拉面", amountMinor: 2000, consumers: [ConsumerDraft(me.id), ConsumerDraft(white.id)])],
                                         payments: [PaymentDraft(white.id, amountMinor: 2000)]))
    let archived = try store.createLedger(name: "春节", currency: "CNY").ledger
    try store.archiveLedger(id: archived.id)

    let context = try store.homeContext(defaultTargetId: okinawa.id)
    #expect(context.contains("「innei」"))
    #expect(context.contains("冲绳 2026.10") && context.contains("2026-10-05") && context.contains("自驾，住那霸"))
    #expect(context.contains("百合") && context.contains("应付"))
    #expect(!context.contains("春节"))
    #expect(context.contains("默认记到：冲绳 2026.10"))
    #expect(context.contains("propose_ledger") && context.contains("ledger"))
}

@Test func homeContextAsksForNameWhenIdentityUnknown() throws {
    let store = try LedgerStore.inMemory()
    let context = try store.homeContext(defaultTargetId: nil)
    #expect(context.contains("还不知道用户叫什么"))
    #expect(context.contains("myName"))
    #expect(context.contains("还没有进行中的账本"))
}

@Test func ledgerContextExtrasCarryNoteDatesAndReferenceExcerpt() throws {
    let store = try LedgerStore.inMemory()
    try store.setProfileName("innei")
    let home = try store.openConversation(scope: .home)
    _ = try store.appendUserTurn(conversationId: home.id, text: "下周和百合去冲绳，住那霸")
    let proposal = #"{"name":"冲绳","note":"住那霸","currency":"JPY","members":["百合"],"startsOn":"2026-10-05","endsOn":"2026-10-09"}"#
    try store.writer.write { db in
        let now = Date()
        try Message(id: EntityID(), conversationId: home.id, role: .assistant, text: "", status: .complete, createdAt: now, updatedAt: now,
                    kind: .ledgerProposal, payload: proposal, proposalState: .pending).insert(db)
    }
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "ledgerProposal").fetchOne($0) })
    let ledger = try store.acceptLedgerProposal(messageId: card.id)
    let conversation = try store.openConversation(scope: .ledger(ledger.id))

    let extras = try store.ledgerContextExtras(conversationId: conversation.id)
    #expect(extras.contains("住那霸") && extras.contains("2026-10-05") && extras.contains("2026-10-09"))
    #expect(extras.contains("被引用的对话") && extras.contains("下周和百合去冲绳"))

    let plain = try store.createLedger(name: "大阪", currency: "JPY").ledger
    let plainExtras = try store.ledgerContextExtras(conversationId: store.openConversation(scope: .ledger(plain.id)).id)
    #expect(!plainExtras.contains("被引用的对话"))
}
