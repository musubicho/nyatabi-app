import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func refundedHotel(_ store: LedgerStore, refundedAt: Date) throws -> (Participant, Expense) {
    let (ledger, me) = try store.createLedger(name: "Osaka", currency: "JPY", members: ["neko"], myName: "innei")
    let neko = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "neko" })
    let people = [ConsumerDraft(me.id), ConsumerDraft(neko.id)]
    let draft = ExpenseDraft(ledgerId: ledger.id, merchant: "Hotel", occurredAt: Date(), currency: "JPY",
                             lines: [LineDraft(name: "Room", amountMinor: 30000, consumers: people),
                                     LineDraft(kind: .discount, name: "Refund", amountMinor: -2000, splitRule: .proportional, refundedAt: refundedAt)],
                             payments: [PaymentDraft(me.id, amountMinor: 28000)])
    return (me, try store.createExpense(draft))
}

@Suite struct ExpenseLineRefundTests {
    private let day = Date(timeIntervalSince1970: 1_798_243_200)

    @Test func aRefundLineKeepsItsDateThroughSaveAndRead() throws {
        let store = try LedgerStore.inMemory()
        let (_, expense) = try refundedHotel(store, refundedAt: day)
        let lines = try store.editableExpense(id: expense.id).draft.lines
        #expect(lines.map(\.refundedAt) == [nil, day])
    }

    @Test func aRefundLineReachesAnotherDevice() throws {
        let store = try LedgerStore.inMemory()
        let (_, expense) = try refundedHotel(store, refundedAt: day)
        let copy = try replica(of: store)
        #expect(try copy.editableExpense(id: expense.id).draft.lines.map(\.refundedAt) == [nil, day])
    }

    @Test func anOlderAppsSnapshotWithoutTheColumnStillApplies() throws {
        let store = try LedgerStore.inMemory()
        let (_, expense) = try refundedHotel(store, refundedAt: day)
        let older = try actions(store).map { action -> SyncAction in
            guard action.entity == .expense else { return action }
            var action = action
            var payload = try #require(try JSONSerialization.jsonObject(with: Data(action.payload.utf8)) as? [String: Any])
            payload["expenseLine"] = (payload["expenseLine"] as? [[String: Any]])?.map { $0.filter { $0.key != "refundedAt" } }
            action.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
            return action
        }
        let copy = try LedgerStore.inMemory()
        #expect(try copy.applyRemote(delivered(older)).isEmpty)
        let lines = try copy.editableExpense(id: expense.id).draft.lines
        #expect(lines.map(\.refundedAt) == [nil, nil] && lines[1].kind == .discount)
        #expect(try syncState(copy)["balances"] == syncState(store)["balances"])
    }
}
