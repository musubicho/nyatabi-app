import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Suite struct ExpenseChangesStoreTests {
    struct Trip {
        var store: LedgerStore
        var ledger: EntityID
        var conversation: EntityID
        var me: Participant
        var wang: Participant
        var ramen: Expense
        var haruka: Expense
        var hotel: Expense
        var repayment: Transfer
    }

    func trip() throws -> Trip {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "大阪出差", currency: "JPY", members: ["小王"], myName: "喵")
        let wang = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "小王" })
        let ramen = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: wang.id, participants: [me.id, wang.id],
                                                               amountMinor: 6400, currency: "JPY", category: "food", title: "一兰", occurredAt: Date()))
        var card = QuickExpense.draft(ledgerId: ledger.id, payer: me.id, participants: [me.id], amountMinor: 3600, currency: "JPY",
                                      category: "transport", title: "Haruka", occurredAt: Date())
        card.payments[0].method = "card"
        let haruka = try store.createExpense(card)
        let hotel = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: me.id, participants: [me.id, wang.id],
                                                               amountMinor: 35000, currency: "JPY", category: "lodging", title: "新阪急", occurredAt: Date()))
        let repayment = try store.recordTransfer(ledgerId: ledger.id, from: wang.id, to: me.id, amount: Money(minor: 500, currency: "JPY"))
        let conversation = try store.openConversation(ledgerId: ledger.id)
        return Trip(store: store, ledger: ledger.id, conversation: conversation.id, me: me, wang: wang, ramen: ramen, haruka: haruka, hotel: hotel, repayment: repayment)
    }

    func card(_ trip: Trip, _ changes: String) throws -> EntityID {
        try trip.store.appendProposal(conversationId: trip.conversation, payload: #"{"changes":[\#(changes)]}"#, kind: .expenseChanges)
    }

    func total(_ store: LedgerStore, _ id: EntityID) throws -> Int64? {
        try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: id) }?.total.minor
    }

    @Test func everyKindOfChangeAppliesAndTheCardRecordsIt() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"},
            {"op":"update","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)","expense":{"merchant":"新阪急","amount":"38000","currency":"JPY","payer":"喵","consumers":["喵","小王"]}},
            {"op":"cashback","expense_id":"\(t.haruka.id)","version":"\(t.haruka.version)","amount":"15","currency":"CNY"},
            {"op":"delete_transfer","transfer_id":"\(t.repayment.id)","version":"\(t.repayment.version)"},
            {"op":"delete","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"}
            """)
        let plan = try t.store.expenseChangePlan(messageId: id)
        #expect(plan.rows.map(\.kind) == [.reimburse, .update, .cashback, .deleteTransfer, .delete])
        #expect(plan.rows[0].amount == Money(minor: 3200, currency: "JPY"))
        #expect(plan.rows[1].before == Money(minor: 35000, currency: "JPY") && plan.rows[1].amount == Money(minor: 38000, currency: "JPY"))

        let result = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: Set(0..<5))
        #expect(result.applied == Set(0..<5) && result.skipped.isEmpty && result.state == .accepted)
        #expect(result.rows[1].before == Money(minor: 35000, currency: "JPY") && result.rows[1].amount == Money(minor: 38000, currency: "JPY"))
        #expect(try total(t.store, t.hotel.id) == 38000)
        #expect(try total(t.store, t.ramen.id) == nil)
        #expect(try t.store.writer.read { try Transfer.fetchOne($0, key: t.repayment.id.description)?.deletedAt } != nil)
        let cashback = try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.haruka.id) }?.payments.first?.cashback
        #expect(cashback == Money(minor: 1500, currency: "CNY"))
    }

    @Test func unselectedRowsStayUntouched() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)","amount":"1000"},
            {"op":"delete","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)"}
            """)
        let result = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: [0])
        #expect(result.applied == [0])
        #expect(try t.store.reimbursements(expenseId: t.ramen.id) == [t.me.id: 1000])
        #expect(try total(t.store, t.hotel.id) == 35000)
    }

    @Test func aBillChangedAfterTheCardWasWrittenIsSkippedAndTheRestApplies() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"delete","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)"},
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"}
            """)
        let editable = try t.store.editableExpense(id: t.hotel.id)
        var draft = editable.draft
        draft.merchant = "新阪急 本館"
        try t.store.updateExpense(id: t.hotel.id, draft, expectedVersion: editable.version)

        let result = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: [0, 1])
        #expect(result.applied == [1])
        #expect(result.skipped == [0: .changed])
        #expect(try total(t.store, t.hotel.id) == 35000)
        #expect(try t.store.expenseChangePlan(messageId: id).skipped == [0: .changed])
    }

    @Test func aCompanyPayingForEveryoneBecomesATreatPlusAWholeReimbursement() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"update","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)","expense":{"merchant":"新阪急","amount":"35000","currency":"JPY","payer":"喵","consumers":["喵","小王"],"treat":{"by":"喵"}}},
            {"op":"reimburse","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)"}
            """)
        let result = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: [0, 1])
        #expect(result.applied == [0, 1])
        #expect(try t.store.reimbursements(expenseId: t.hotel.id) == [t.me.id: 35000])
    }

    @Test func undoPutsEveryChangeBack() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"},
            {"op":"update","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)","expense":{"merchant":"新阪急","amount":"38000","currency":"JPY","payer":"喵","consumers":["喵","小王"]}},
            {"op":"cashback","expense_id":"\(t.haruka.id)","version":"\(t.haruka.version)","amount":"15"},
            {"op":"delete_transfer","transfer_id":"\(t.repayment.id)","version":"\(t.repayment.version)"},
            {"op":"delete","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"}
            """)
        _ = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: Set(0..<5))
        let undone = try t.store.undoExpenseChanges(messageId: id)
        #expect(undone.undone && undone.undoSkipped.isEmpty)
        #expect(try total(t.store, t.hotel.id) == 35000)
        #expect(try total(t.store, t.ramen.id) == 6400)
        #expect(try t.store.reimbursements(expenseId: t.ramen.id).isEmpty)
        #expect(try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.haruka.id) }?.payments.first?.cashback == nil)
        #expect(try t.store.writer.read { try Transfer.fetchOne($0, key: t.repayment.id.description)?.deletedAt } == nil)
        let hotel = try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.hotel.id) }
        #expect(hotel?.expense.category == "lodging")
        #expect(throws: (any Error).self) { try t.store.undoExpenseChanges(messageId: id) }
    }

    @Test func undoLeavesABillSomeoneChangedAfterwards() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"update","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)","expense":{"merchant":"新阪急","amount":"38000","currency":"JPY","payer":"喵","consumers":["喵","小王"]}},
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"}
            """)
        _ = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: [0, 1])
        let editable = try t.store.editableExpense(id: t.hotel.id)
        var draft = editable.draft
        draft.merchant = "改过了"
        try t.store.updateExpense(id: t.hotel.id, draft, expectedVersion: editable.version)

        let undone = try t.store.undoExpenseChanges(messageId: id)
        #expect(undone.undoSkipped == [0])
        #expect(try t.store.reimbursements(expenseId: t.ramen.id).isEmpty)
        #expect(try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.hotel.id) }?.expense.merchant == "改过了")
    }

    @Test func severalChangesToOneBillApplyInOrderAndUndoTogether() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"update","expense_id":"\(t.haruka.id)","version":"\(t.haruka.version)","expense":{"merchant":"Haruka","amount":"3800","currency":"JPY","payer":"喵","consumers":["喵"]}},
            {"op":"cashback","expense_id":"\(t.haruka.id)","version":"\(t.haruka.version)","amount":"20"},
            {"op":"reimburse","expense_id":"\(t.haruka.id)","version":"\(t.haruka.version)"}
            """)
        let result = try t.store.acceptExpenseChanges(messageId: id, ledgerId: t.ledger, selected: [0, 1, 2])
        #expect(result.applied == [0, 1, 2])
        let detail = try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.haruka.id) }
        #expect(detail?.total.minor == 3800 && detail?.payments.first?.cashback == Money(minor: 20, currency: "JPY") && detail?.payments.first?.method == "card")
        #expect(detail?.reimbursements == [t.me.id: 3800])

        let undone = try t.store.undoExpenseChanges(messageId: id)
        #expect(undone.undoSkipped.isEmpty)
        let back = try t.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: t.haruka.id) }
        #expect(back?.total.minor == 3600 && back?.payments.first?.cashback == nil && back?.reimbursements.isEmpty == true)
    }

    @Test func myActualSpendDeltaSumsTheRowsThatTouchMyShare() throws {
        let t = try trip()
        let id = try card(t, """
            {"op":"reimburse","expense_id":"\(t.ramen.id)","version":"\(t.ramen.version)"},
            {"op":"update","expense_id":"\(t.hotel.id)","version":"\(t.hotel.version)","expense":{"merchant":"新阪急","amount":"38000","currency":"JPY","payer":"喵","consumers":["喵","小王"]}}
            """)
        let plan = try t.store.expenseChangePlan(messageId: id)
        #expect(plan.mySpendDelta(selected: [0, 1]) == ["JPY": -3200 + 1500])
        #expect(plan.mySpendDelta(selected: [1]) == ["JPY": 1500])
    }
}
