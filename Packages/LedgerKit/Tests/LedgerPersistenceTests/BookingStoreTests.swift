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
    let card: EntityID
}

private func trip(_ payload: String) throws -> Trip {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", startsOn: "2026-11-01", endsOn: "2026-11-06", members: ["阿林"], myName: "小雨")
    let stay = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .lodging, title: "那霸住宿", startDate: "2026-11-01", endDate: "2026-11-04", note: "靠近国际通"))
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "订好了", images: [AgentImage(mimeType: "image/jpeg", data: Data([2]))])
    try store.appendProposal(conversationId: conversation.id, payload: payload)
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    try store.writer.write {
        try $0.execute(sql: "UPDATE message SET kind = 'booking', agentRunId = ? WHERE id = ?", arguments: [run.run.id.description, card.id.description])
    }
    return Trip(store: store, ledger: ledger, stay: stay, card: card.id)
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
    #expect(try card(trip).proposalState == .accepted && card(trip).expenseId == paid.id)
    #expect(throws: ProposalError.notPending(.bookingCard)) { try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id) }
    #expect(try trip.store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func anUnpaidBookingFillsThePlanWithoutRecordingAnExpense() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel)}"#)
    let (plan, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    #expect(plan.id == trip.stay.id && expense == nil)
    #expect(try card(trip).proposalState == .accepted && card(trip).expenseId == nil)
    #expect(try trip.store.writer.read { try Expense.fetchCount($0) } == 0)
}

@Test func aBookingWithNoMatchingPlanAddsOneWithThePrepayment() throws {
    let trip = try trip(#"{"booking":{"kind":"flight","title":"MM123","startDate":"2026-11-01","startTime":"08:00","confirmation":"K7Q2"},"payment":\#(payment)}"#)
    let (plan, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    #expect(plan.id != trip.stay.id && plan.kind == .flight && plan.title == "MM123" && plan.confirmation == "K7Q2")
    #expect(try #require(expense).planId == plan.id)
    #expect(try trip.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: trip.ledger.id) }.count == 2)
}

@Test func aBookingWhosePlanWentAwayIsRefusedAndStaysPending() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel),"payment":\#(payment)}"#)
    try trip.store.deletePlan(id: trip.stay.id)
    #expect(throws: PlanError.notFound(.bookingPlan)) { try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id) }
    #expect(try card(trip).proposalState == .pending)
    #expect(try trip.store.writer.read { try Expense.fetchCount($0) } == 0)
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

@Test func aBookingPaymentKeepsThePlaceTheAgentAttached() throws {
    let trip = try trip(#"{"plan":"那霸住宿","booking":\#(hotel),"payment":\#(payment)}"#)
    let attached = #"{"payment/place":{"address":"那霸市 1-2","latitude":26.21,"longitude":127.68,"name":"Hotel Collective","placeId":"apple-hc","provider":"apple"}}"#
    try trip.store.writer.write { try $0.execute(sql: "UPDATE message SET resolvedPlaces = ? WHERE id = ?", arguments: [attached, trip.card.description]) }
    let (_, expense) = try trip.store.acceptBooking(messageId: trip.card, ledgerId: trip.ledger.id)
    let paid = try #require(expense)
    let placeId = try #require(paid.placeId)
    let place = try #require(try trip.store.writer.read { try Place.fetchOne($0, key: placeId.description) })
    #expect(place.providerId == "apple-hc" && place.latitude == 26.21 && place.name == "Hotel Collective")
}
