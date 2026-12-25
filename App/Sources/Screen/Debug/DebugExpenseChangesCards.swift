import LedgerDomain
import LedgerPersistence
import UIKit

// The expense change card on the real chat page over an in-memory business trip; nothing reaches a model.
@MainActor enum DebugExpenseChangesCards {
    static let variants = ["pending", "accepted", "partial", "conflict", "undone"]

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "Osaka Business Trip", currency: "JPY", members: ["Wang", "Jie"], myName: "Me")
        let people = try store.participants(ledgerId: ledger.id)
        let wang = try people.first { $0.name == "Wang" }.orThrow()
        let jie = try people.first { $0.name == "Jie" }.orThrow()
        let yesterday = Date().addingTimeInterval(-86_400)
        func spend(_ title: String, _ category: String, _ minor: Int64, payer: EntityID, sharers: [EntityID], hour: Double, card: Bool = false) throws -> Expense {
            var draft = QuickExpense.draft(ledgerId: ledger.id, payer: payer, participants: sharers, amountMinor: minor, currency: "JPY",
                                           category: category, title: title, occurredAt: yesterday.addingTimeInterval(hour * 3600))
            if card { draft.payments[0].method = "card" }
            return try store.createExpense(draft)
        }
        let all = [me.id, wang.id, jie.id]
        let ramen = try spend("Ichiran Dotonbori", "food", 9600, payer: wang.id, sharers: all, hour: -2)
        let haruka = try spend("Haruka Airport Express", "transport", 3600, payer: me.id, sharers: [me.id], hour: -5, card: true)
        let dinner = try spend("Torikizoku Namba", "food", 17400, payer: jie.id, sharers: all, hour: 5)
        let hotel = try spend("Hotel New Hankyu", "lodging", 35000, payer: me.id, sharers: all, hour: -24)
        let conversation = try store.openConversation(ledgerId: ledger.id)
        _ = try store.appendUserTurn(conversationId: conversation.id, text: "Those three from yesterday were all reimbursed. The hotel was wrong, it's 38,000", answer: nil)
        try store.writer.write { db in
            try db.execute(sql: "UPDATE message SET text = ?, status = 'complete' WHERE conversationId = ? AND role = 'assistant' AND status = 'streaming'",
                           arguments: ["Found yesterday's three, and fixed the hotel too. Please check:", conversation.id.description])
        }
        let changes = [
            #"{"op":"reimburse","expense_id":"\#(ramen.id)","version":"\#(ramen.version)"}"#,
            #"{"op":"reimburse","expense_id":"\#(haruka.id)","version":"\#(haruka.version)"}"#,
            #"{"op":"reimburse","expense_id":"\#(dinner.id)","version":"\#(dinner.version)"}"#,
            #"{"op":"update","expense_id":"\#(hotel.id)","version":"\#(hotel.version)","expense":{"merchant":"Hotel New Hankyu","amount":"38000","currency":"JPY","payer":"Me","consumers":["Me","Wang","Jie"]}}"#,
        ]
        let card = try store.appendProposal(conversationId: conversation.id, payload: #"{"changes":["# + changes.joined(separator: ",") + "]}", kind: .expenseChanges)
        if variant == "conflict" {
            let editable = try store.editableExpense(id: hotel.id)
            var draft = editable.draft
            draft.note = "Edited on another phone"
            try store.updateExpense(id: hotel.id, draft, expectedVersion: editable.version)
        }
        if variant != "pending" { try store.acceptExpenseChanges(messageId: card, ledgerId: ledger.id, selected: variant == "partial" ? [0, 2, 3] : [0, 1, 2, 3]) }
        if variant == "undone" { try store.undoExpenseChanges(messageId: card) }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Done.", store: store)
        return ChatViewController(session: session)
    }
}

extension DebugExpenseChangesCards {
    // The latest sample expense with half of my share marked reimbursed.
    static func reimbursedDetail() -> UIViewController? {
        let store = AppServices.store
        guard let fixtures = DebugFixtures.load(store: store), let me = fixtures.me,
              let latest = try? store.writer.read({ try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first }),
              let share = try? store.writer.read({ try LedgerStore.fetchExpenseDetail($0, expenseId: latest.id) })?
                .shares.first(where: { $0.participantId == me }) else { return nil }
        try? store.setMyReimbursement(expenseId: latest.id, amountMinor: share.owedMinor / 2)
        return ExpenseDetailViewController(expenseId: latest.id, myParticipantId: me)
    }
}

private extension Optional {
    func orThrow() throws -> Wrapped {
        guard let self else { throw ProposalError.malformed(.debugSeed) }
        return self
    }
}
