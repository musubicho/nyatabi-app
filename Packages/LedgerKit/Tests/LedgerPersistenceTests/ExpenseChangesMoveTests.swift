import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

// A move row recreates the bill in the named ledger and deletes it here; undo reverses both.
@Suite struct ExpenseChangesMoveTests {
    struct Trip {
        var store: LedgerStore
        var osaka: EntityID
        var tokyo: EntityID
        var conversation: EntityID
        var me: Participant
        var wang: Participant
        var dinner: Expense
    }

    // The free plan allows two ledgers; the second is shared with Wang unless the trip is a solo one.
    func trip(solo: Bool = false) throws -> Trip {
        let store = try LedgerStore.inMemory()
        let (osaka, me) = try store.createLedger(name: "大阪", currency: "JPY", members: ["小王"], myName: "喵")
        let (tokyo, _) = try store.createLedger(name: solo ? "一人旅" : "东京周末", currency: "JPY", members: solo ? [] : ["小王"], myName: "喵")
        let wang = try #require(try store.participants(ledgerId: osaka.id).first { $0.name == "小王" })
        let dinner = try store.createExpense(QuickExpense.draft(ledgerId: osaka.id, payer: me.id, participants: [me.id, wang.id],
                                                                amountMinor: 6400, currency: "JPY", category: "food", title: "Ichiran", occurredAt: Date()))
        return Trip(store: store, osaka: osaka.id, tokyo: tokyo.id, conversation: try store.openConversation(ledgerId: osaka.id).id, me: me, wang: wang, dinner: dinner)
    }

    func card(_ trip: Trip, _ changes: String) throws -> EntityID {
        try trip.store.appendProposal(conversationId: trip.conversation, payload: #"{"changes":[\#(changes)]}"#, kind: .expenseChanges)
    }

    func move(_ trip: Trip, to ledger: String) -> String {
        #"{"op":"move","expense_id":"\#(trip.dinner.id)","version":"\#(trip.dinner.version)","ledger":"\#(ledger)"}"#
    }

    func live(_ trip: Trip, in ledgerId: EntityID) throws -> [Expense] {
        try trip.store.writer.read { try Expense.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll($0) }
    }

    @Test func aMoveRecreatesTheBillThereAndUndoBringsItBack() throws {
        let trip = try trip()
        let id = try card(trip, move(trip, to: " 东京周末 "))
        let pending = try trip.store.expenseChangePlan(messageId: id).rows[0]
        #expect(pending.kind == .move && pending.targetLedger == "东京周末" && pending.problem == nil)
        #expect(try trip.store.expenseChangeMovePlan(messageId: id, index: 0)?.needsConfirmation == false)
        let plan = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.osaka, selected: [0])
        #expect(plan.applied == [0])
        #expect(try live(trip, in: trip.osaka).isEmpty)
        #expect(try live(trip, in: trip.tokyo).map(\.merchant) == ["Ichiran"])
        let undone = try trip.store.undoExpenseChanges(messageId: id)
        #expect(undone.undoSkipped.isEmpty)
        #expect(try live(trip, in: trip.osaka).map(\.id) == [trip.dinner.id])
        #expect(try live(trip, in: trip.tokyo).isEmpty)
    }

    @Test func aCompletedOrUnknownLedgerLeavesTheRowAlone() throws {
        let trip = try trip()
        try trip.store.archiveLedger(id: trip.tokyo)
        let id = try card(trip, move(trip, to: "东京周末") + "," + move(trip, to: "札幌"))
        let rows = try trip.store.expenseChangePlan(messageId: id).rows
        #expect(rows.map(\.problem) == [.target, .invalid])
        let plan = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.osaka, selected: [0, 1])
        #expect(plan.skipped == [0: .target, 1: .invalid])
        #expect(try live(trip, in: trip.osaka).count == 1)
    }

    @Test func aMoveRunsAfterTheOtherRowsOfTheCard() throws {
        let trip = try trip()
        let update = #"{"op":"update","expense_id":"\#(trip.dinner.id)","version":"\#(trip.dinner.version)","expense":{"merchant":"一兰","amount":"6400","currency":"JPY","payer":"喵"}}"#
        let id = try card(trip, move(trip, to: "东京周末") + "," + update)
        let plan = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.osaka, selected: [0, 1])
        #expect(plan.applied.sorted() == [0, 1] && plan.skipped.isEmpty)
        #expect(try live(trip, in: trip.tokyo).map(\.merchant) == ["一兰"])
    }

    @Test func someoneMissingThereIsLeftOutWhenTheUserSaysSo() throws {
        let trip = try trip(solo: true)
        let id = try card(trip, move(trip, to: "一人旅"))
        let movePlan = try #require(try trip.store.expenseChangeMovePlan(messageId: id, index: 0))
        #expect(movePlan.needsConfirmation && movePlan.people.contains { $0.id == trip.wang.id && !$0.isInTarget && $0.canLeaveOut })
        _ = try trip.store.acceptExpenseChanges(messageId: id, ledgerId: trip.osaka, selected: [0], leavingOut: [0: [trip.wang.id]])
        #expect(try trip.store.participants(ledgerId: trip.tokyo).map(\.name) == ["喵"])
        #expect(try live(trip, in: trip.tokyo).count == 1)
    }
}
