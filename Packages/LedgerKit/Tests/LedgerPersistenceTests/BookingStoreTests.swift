import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let hotel = #"{"kind":"lodging","title":"Hotel Collective","startDate":"2026-11-01","startTime":"15:00","endDate":"2026-11-04","endTime":"11:00","confirmation":"4821","note":" ","place":{"name":"Hotel Collective","area":"那霸"}}"#
private let payment = #"{"merchant":"Hotel Collective","amount":"2400","currency":"CNY","payer":"小雨","occurred_at":"2026-10-03T21:12"}"#

private struct Trip {
    let store: LedgerStore
    let ledger: Ledger
    let stay: Plan
    let receipt: Receipt
    let card: EntityID
}

private func trip(_ payload: String) throws -> Trip {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", startsOn: "2026-11-01", endsOn: "2026-11-06", members: ["阿林"], myName: "小雨")
    let stay = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .lodging, title: "那霸住宿", startDate: "2026-11-01", endDate: "2026-11-04", note: "靠近国际通"))
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "记这张小票", receiptId: receipt.id)
    try store.appendProposal(conversationId: conversation.id, payload: payload)
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    try store.writer.write {
        try $0.execute(sql: "UPDATE message SET kind = 'booking', agentRunId = ? WHERE id = ?", arguments: [run.run.id.description, card.id.description])
    }
    return Trip(store: store, ledger: ledger, stay: stay, receipt: receipt, card: card.id)
}

private func receipt(_ trip: Trip) throws -> Receipt {
    try #require(try trip.store.writer.read { try Receipt.fetchOne($0, key: trip.receipt.id.description) })
}

private func card(_ trip: Trip) throws -> Message {
    try #require(try trip.store.writer.read { try Message.fetchOne($0, key: trip.card.description) })
}

@Test func aPaidBookingFillsTheStayAndRecordsThePrepaymentUnderIt() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel),"payment":\#(payment)}"#)
    let (plan, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    #expect(plan.id == trip.stay.id)
    #expect(plan.title == "Hotel Collective" && plan.confirmation == "4821" && plan.note == "靠近国际通")
    #expect(plan.startDate == "2026-11-01" && plan.startTime == "15:00" && plan.endDate == "2026-11-04" && plan.endTime == "11:00")
    let paid = try #require(expense)
    #expect(paid.planId == plan.id)
    #expect(try receipt(trip).expenseId == paid.id && receipt(trip).planId == nil)
    #expect(try card(trip).proposalState == .accepted && card(trip).expenseId == paid.id)
    #expect(throws: ProposalError.notPending) { try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id) }
    #expect(try trip.store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func anUnpaidBookingMarksTheReceiptHandledOnEveryDevice() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel)}"#)
    let conversation = try card(trip).conversationId.description
    #expect(try trip.store.harnessPendingReceiptIds(conversationId: conversation) == [trip.receipt.id.description])
    let peer = try replica(of: trip.store)
    #expect(try peer.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: trip.ledger.id) } == 1)

    let (plan, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    #expect(expense == nil)
    #expect(try receipt(trip).planId == plan.id && receipt(trip).expenseId == nil)
    #expect(try card(trip).proposalState == .accepted && card(trip).expenseId == nil)
    #expect(try trip.store.harnessPendingReceiptIds(conversationId: conversation).isEmpty)
    #expect(try trip.store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: trip.ledger.id) } == 0)
    #expect(try trip.store.writer.read { try LedgerStore.receipts($0, ledgerId: trip.ledger.id).first?.title } == "Plan updated")
    let action = try #require(try actions(trip.store).last { $0.entity == .receipt && $0.entityId == trip.receipt.id })
    #expect(action.payload.contains(#""planId":"\#(plan.id.description)""#))

    let deferred = try peer.applyRemote(delivered(try actions(trip.store)))
    #expect(deferred.isEmpty)
    #expect(try peer.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: trip.ledger.id) } == 0)
    #expect(try peer.writer.read { try Receipt.fetchOne($0, key: trip.receipt.id.description)?.planId } == plan.id)
    #expect(throws: AgentStoreError.invalidMessage) {
        try trip.store.beginAgentRun(conversationId: try card(trip).conversationId, text: "再记一次", receiptId: trip.receipt.id)
    }
}

@Test func aBookingWithNoMatchingPlanAddsOneWithThePrepayment() throws {
    let trip = try trip(#"{"booking":{"kind":"flight","title":"MM123","startDate":"2026-11-01","startTime":"08:00","confirmation":"K7Q2"},"payment":\#(payment)}"#)
    let (plan, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    #expect(plan.id != trip.stay.id && plan.kind == .flight && plan.title == "MM123" && plan.confirmation == "K7Q2")
    #expect(try #require(expense).planId == plan.id)
    #expect(try trip.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: trip.ledger.id) }.count == 2)
    #expect(try receipt(trip).expenseId == expense?.id)
}

@Test func aBookingWhosePlanWentAwayIsRefusedAndStaysPending() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel),"payment":\#(payment)}"#)
    try trip.store.deletePlan(id: trip.stay.id)
    #expect(throws: PlanError.notFound) { try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id) }
    #expect(try card(trip).proposalState == .pending)
    #expect(try trip.store.writer.read { try Expense.fetchCount($0) } == 0)
    #expect(try receipt(trip).isUnprocessed)
}

@Test func aBookingOnlyFillsALivePlanOfTheSameKind() throws {
    let stay = Plan(id: EntityID(), draft: PlanDraft(ledgerId: EntityID(), kind: .lodging, title: "那霸住宿", startDate: "2026-11-01", startTime: "15:00",
                                                    endDate: "2026-11-04", confirmation: "OLD"),
                    createdAt: Date(), updatedAt: Date(), version: 1, createdBy: EntityID(), updatedBy: EntityID())
    let flight = BookingProposal(plan: " 那霸住宿 ", booking: PlanDraftInput(kind: .flight, title: "MM123", startDate: "2026-11-01"))
    #expect(flight.matchPlan(in: [stay]) == nil)
    let bare = BookingProposal(plan: "那霸住宿", booking: PlanDraftInput(kind: .lodging, title: "Hotel Collective", startDate: "2026-11-02"))
    #expect(bare.matchPlan(in: [stay])?.id == stay.id)
    var canceled = stay
    canceled.canceledAt = Date()
    #expect(bare.matchPlan(in: [canceled]) == nil)
    let applied = bare.applied(to: stay)
    #expect(applied.title == "Hotel Collective" && applied.startDate == "2026-11-02" && applied.startTime == nil && applied.endDate == nil)
    #expect(applied.confirmation == "OLD")
}
