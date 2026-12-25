import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

// A merchant refund adds a negative line that follows the original split, and the payer paid that much less.
@Suite struct ExpenseRefundTests {
    struct Trip {
        var store: LedgerStore
        var ledger: EntityID
        var conversation: EntityID
        var me: Participant
        var wang: Participant
        var hotel: Expense
    }

    // The room is shared 2:1, Wang's ticket is his alone; I paid everything.
    func trip(payers: Int = 1) throws -> Trip {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "大阪", currency: "JPY", members: ["小王"], myName: "喵")
        let wang = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "小王" })
        let payments = payers == 1 ? [PaymentDraft(me.id, amountMinor: 34000)] : [PaymentDraft(me.id, amountMinor: 20000), PaymentDraft(wang.id, amountMinor: 14000)]
        let hotel = try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "Hotel", category: "lodging", occurredAt: Date(), currency: "JPY",
                                                         lines: [LineDraft(name: "Room", amountMinor: 30000, consumers: [ConsumerDraft(me.id, weight: 2), ConsumerDraft(wang.id)]),
                                                                 LineDraft(name: "Wang ticket", amountMinor: 4000, consumers: [ConsumerDraft(wang.id)])],
                                                         payments: payments))
        return Trip(store: store, ledger: ledger.id, conversation: try store.openConversation(ledgerId: ledger.id).id, me: me, wang: wang, hotel: hotel)
    }

    func card(_ trip: Trip, _ fields: String) throws -> EntityID {
        try trip.store.appendProposal(conversationId: trip.conversation, payload: #"""
            {"changes":[{"op":"refund","expense_id":"\#(trip.hotel.id)","version":"\#(trip.hotel.version)",\#(fields)}]}
            """#, kind: .expenseChanges)
    }

    func owed(_ trip: Trip, _ participant: Participant) throws -> Int64 {
        try trip.store.writer.read { db in
            try Int64.fetchOne(db, sql: """
                SELECT -COALESCE(SUM(je.amountMinor), 0) FROM journalEntry je JOIN expenseLine l ON l.id = je.lineId
                WHERE l.expenseId = ? AND je.participantId = ?
                """, arguments: [trip.hotel.id.description, participant.id.description]) ?? 0
        }
    }

    @Test func aWholeBillRefundLowersEveryShareInTheOriginalProportion() throws {
        let trip = try trip()
        let id = try card(trip, #""amount":"3400","refunded_on":"2026-12-26""#)
        let pending = try trip.store.expenseChangePlan(messageId: id)
        #expect(pending.rows[0].kind == .refund && pending.rows[0].amount == Money(minor: 3400, currency: "JPY") && pending.rows[0].mySpendDelta == -2000)
        let plan = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.ledger, selected: [0])
        #expect(plan.applied == [0])
        #expect(try owed(trip, trip.me) == 18000 && owed(trip, trip.wang) == 12600)
        let draft = try trip.store.editableExpense(id: trip.hotel.id).draft
        #expect(draft.totalMinor == 30600 && draft.payments.map(\.amountMinor) == [30600])
        let refund = try #require(draft.lines.last)
        #expect(refund.kind == .discount && refund.splitRule == .weighted && refund.amountMinor == -3400 && refund.refundedAt != nil)
        #expect(draft.lines.prefix(2).map(\.amountMinor) == [30000, 4000])
    }

    @Test func anItemRefundLowersOnlyThePeopleWhoSharedIt() throws {
        let trip = try trip()
        let id = try card(trip, #""amount":"4000","item":"wang ticket""#)
        _ = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.ledger, selected: [0])
        #expect(try owed(trip, trip.me) == 20000 && owed(trip, trip.wang) == 10000)
        let refund = try #require(try trip.store.editableExpense(id: trip.hotel.id).draft.lines.last)
        #expect(refund.splitRule == .weighted && refund.consumers.map(\.participantId) == [trip.wang.id])
    }

    // After Wang's ticket came back, shares are 20000:10000; a later whole-bill refund follows that, not the 30000:4000 gross items.
    @Test func aWholeBillRefundFollowsTheSharesAfterEarlierRefunds() throws {
        let trip = try trip()
        _ = try trip.store.acceptExpenseChanges(messageId: try card(trip, #""amount":"4000","item":"wang ticket""#), ledgerId: trip.ledger, selected: [0])
        let current = try trip.store.editableExpense(id: trip.hotel.id)
        let id = try trip.store.appendProposal(conversationId: trip.conversation, payload: #"""
            {"changes":[{"op":"refund","expense_id":"\#(trip.hotel.id)","version":"\#(current.version)","amount":"29000"}]}
            """#, kind: .expenseChanges)
        #expect(try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.ledger, selected: [0]).applied == [0])
        let me = try owed(trip, trip.me), wang = try owed(trip, trip.wang)
        #expect(me + wang == 1000 && (666...667).contains(me) && (333...334).contains(wang))
    }

    // A refund of the whole bill would leave nothing paid; the row says so under the bill's name.
    @Test func aRefundOfTheWholeBillIsNamedAndRefused() throws {
        let trip = try trip()
        let id = try card(trip, #""amount":"34000""#)
        let row = try trip.store.expenseChangePlan(messageId: id).rows[0]
        #expect(row.title == "Hotel" && row.problem == .invalid)
        #expect(try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.ledger, selected: [0]).skipped == [0: .invalid])
    }

    @Test func undoTakesTheRefundBackOut() throws {
        let trip = try trip()
        let id = try card(trip, #""amount":"2000""#)
        let before = try trip.store.editableExpense(id: trip.hotel.id).draft
        _ = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.ledger, selected: [0])
        let undone = try trip.store.undoExpenseChanges(messageId: id)
        #expect(undone.undoSkipped.isEmpty)
        #expect(try trip.store.editableExpense(id: trip.hotel.id).draft == before)
    }

    @Test func aBillPaidBySeveralPeopleOrARefundBeyondItIsLeftAlone() throws {
        let shared = try trip(payers: 2)
        let id = try card(shared, #""amount":"2000""#)
        #expect(try shared.store.expenseChangePlan(messageId: id).rows[0].problem == .payers)
        #expect(try shared.store.acceptExpenseChanges(messageId: id, ledgerId: shared.ledger, selected: [0]).skipped == [0: .payers])

        let single = try trip()
        let tooMuch = try card(single, #""amount":"34001""#)
        #expect(try single.store.acceptExpenseChanges(messageId: tooMuch, ledgerId: single.ledger, selected: [0]).skipped == [0: .invalid])
        let unknownItem = try card(single, #""amount":"100","item":"Breakfast""#)
        #expect(try single.store.acceptExpenseChanges(messageId: unknownItem, ledgerId: single.ledger, selected: [0]).skipped == [0: .invalid])
    }
}
