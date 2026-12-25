import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

// An agent update resends the bill in the propose_expense format, which cannot carry weights, service lines or item lists it drops.
@Suite struct ExpenseChangesDetailTests {
    struct Bill {
        var store: LedgerStore
        var ledger: EntityID
        var conversation: EntityID
        var me: Participant
        var wang: Participant
        var receipt: Expense
    }

    // Ramen weighted 2:1, gyoza shared evenly, and a service charge split in proportion.
    func receipt(rich: Bool = true) throws -> Bill {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "大阪", currency: "JPY", members: ["小王"], myName: "喵")
        let wang = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "小王" })
        var lines = [
            LineDraft(name: "Ramen", amountMinor: 2000, consumers: [ConsumerDraft(me.id, weight: rich ? 2 : 1), ConsumerDraft(wang.id)]),
            LineDraft(name: "Gyoza", amountMinor: 800, consumers: [ConsumerDraft(me.id), ConsumerDraft(wang.id)]),
        ]
        if rich { lines.append(LineDraft(kind: .service, name: "Service", amountMinor: 280, splitRule: .proportional)) }
        let total = lines.reduce(0) { $0 + $1.amountMinor }
        let draft = ExpenseDraft(ledgerId: ledger.id, merchant: "Ichiran", category: "food", occurredAt: Date(), currency: "JPY",
                                 lines: lines, payments: [PaymentDraft(me.id, amountMinor: total)])
        let receipt = try store.createExpense(draft)
        let conversation = try store.openConversation(ledgerId: ledger.id)
        return Bill(store: store, ledger: ledger.id, conversation: conversation.id, me: me, wang: wang, receipt: receipt)
    }

    func card(_ bill: Bill, _ expense: String) throws -> EntityID {
        try bill.store.appendProposal(conversationId: bill.conversation, payload: #"""
            {"changes":[{"op":"update","expense_id":"\#(bill.receipt.id)","version":"\#(bill.receipt.version)","expense":\#(expense)}]}
            """#, kind: .expenseChanges)
    }

    func stored(_ bill: Bill) throws -> ExpenseDraft {
        try bill.store.editableExpense(id: bill.receipt.id).draft
    }

    @Test func aPayerChangeKeepsWeightsAndServiceLines() throws {
        let bill = try receipt()
        let id = try card(bill, #"""
            {"merchant":"Ichiran","amount":"3080","currency":"JPY","payer":"小王","items":[
              {"name":"Ramen","amount":"2000","consumers":["喵","小王"]},{"name":"Gyoza","amount":"800","consumers":["喵","小王"]},
              {"name":"Service","amount":"280","consumers":["喵","小王"]}]}
            """#)
        #expect(try bill.store.expenseChangePlan(messageId: id).rows[0].problem == nil)
        let result = try bill.store.acceptExpenseChanges(messageId: id, ledgerId: bill.ledger, selected: [0])
        #expect(result.applied == [0])
        let after = try stored(bill)
        #expect(after.lines.map(\.kind) == [.item, .item, .service])
        #expect(after.lines[0].consumers.first { $0.participantId == bill.me.id }?.weight == 2)
        #expect(after.lines[2].splitRule == .proportional)
        #expect(after.payments.map(\.participantId) == [bill.wang.id])
    }

    @Test func changingTheSplitOfADetailedBillIsRefusedOnTheCard() throws {
        let bill = try receipt()
        let id = try card(bill, #"""
            {"merchant":"Ichiran","amount":"3380","currency":"JPY","payer":"喵","items":[
              {"name":"Ramen","amount":"2300","consumers":["喵","小王"]},{"name":"Gyoza","amount":"800","consumers":["喵","小王"]},
              {"name":"Service","amount":"280","consumers":["喵","小王"]}]}
            """#)
        let plan = try bill.store.expenseChangePlan(messageId: id)
        #expect(plan.rows[0].problem == .detail && plan.rows[0].title == "Ichiran")
        let result = try bill.store.acceptExpenseChanges(messageId: id, ledgerId: bill.ledger, selected: [0])
        #expect(result.skipped[0] == .detail && result.applied.isEmpty)
        #expect(try stored(bill).lines.count == 3)
    }

    @Test func collapsingAnItemizedBillIntoOneLineIsRefused() throws {
        let bill = try receipt(rich: false)
        let id = try card(bill, #"{"merchant":"Ichiran","amount":"2800","currency":"JPY","payer":"小王","consumers":["喵","小王"]}"#)
        #expect(try bill.store.expenseChangePlan(messageId: id).rows[0].problem == .detail)
    }

    @Test func theAgentSeesChangeCardsAmongItsCards() throws {
        let bill = try receipt(rich: false)
        let id = try bill.store.appendProposal(conversationId: bill.conversation, payload: #"""
            {"changes":[{"op":"delete","expense_id":"\#(bill.receipt.id)","version":"\#(bill.receipt.version)"}]}
            """#, kind: .expenseChanges)
        let cards = try bill.store.harnessProposalCards(conversationId: bill.conversation.description)
        #expect(cards.contains { $0["id"] as? String == id.description && $0["kind"] as? String == "expenseChanges" })
    }

    @Test func eachRowSaysWhetherItWasAppliedLeftOutOrSkipped() throws {
        let bill = try receipt(rich: false)
        let other = try bill.store.createExpense(QuickExpense.draft(ledgerId: bill.ledger, payer: bill.me.id, participants: [bill.me.id], amountMinor: 500,
                                                                    currency: "JPY", category: "food", title: "Lawson", occurredAt: Date()))
        let id = try bill.store.appendProposal(conversationId: bill.conversation, payload: #"""
            {"changes":[{"op":"delete","expense_id":"\#(bill.receipt.id)","version":"\#(bill.receipt.version)"},
                        {"op":"delete","expense_id":"\#(other.id)","version":"\#(other.version)"},
                        {"op":"delete","expense_id":"\#(other.id)","version":"1"}]}
            """#, kind: .expenseChanges)
        let pending = try bill.store.expenseChangePlan(messageId: id)
        #expect(pending.status(of: 0) == .pending)
        let plan = try bill.store.acceptExpenseChanges(messageId: id, ledgerId: bill.ledger, selected: [1, 2])
        #expect(plan.status(of: 0) == .notChosen)
        #expect(plan.status(of: 1) == .applied)
        #expect(plan.status(of: 2) == .skipped(.changed))
        let undone = try bill.store.undoExpenseChanges(messageId: id)
        #expect(undone.status(of: 1) == .undone && undone.status(of: 0) == .notChosen)
    }
}
