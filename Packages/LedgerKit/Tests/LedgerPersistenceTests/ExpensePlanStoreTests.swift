import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func pendingCard(plan: String? = "美ら海水族館") throws -> (LedgerStore, Ledger, Plan, Plan, EntityID) {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", startsOn: "2027-01-08", endsOn: "2027-01-12", myName: "innei")
    let aquarium = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "美ら海水族館", startDate: "2027-01-10", startTime: "13:00"))
    let lunch = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "午饭", startDate: "2027-01-10", startTime: "12:00"))
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let field = plan.map { #","plan":"\#($0)""# } ?? ""
    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"门票","amount":"2180","currency":"JPY","payer":"innei"\#(field)}"#)
    let message = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    return (store, ledger, aquarium, lunch, message.id)
}

@Test func acceptingAnExpenseCardLinksTheProposedPlan() throws {
    let (store, ledger, aquarium, _, card) = try pendingCard()
    #expect(try store.acceptProposal(messageId: card, ledgerId: ledger.id).planId == aquarium.id)
}

@Test func thePlanPickedOnTheCardWinsAndDecliningLinksNothing() throws {
    let (store, ledger, _, lunch, card) = try pendingCard()
    #expect(try store.acceptProposal(messageId: card, ledgerId: ledger.id, plan: .plan(lunch.id)).planId == lunch.id)
    let (other, otherLedger, _, _, otherCard) = try pendingCard()
    #expect(try other.acceptProposal(messageId: otherCard, ledgerId: otherLedger.id, plan: .declined).planId == nil)
}

@Test func aPlanFromAnotherLedgerIsNotLinked() throws {
    let (store, ledger, _, _, card) = try pendingCard()
    let (other, _) = try store.createLedger(name: "京都", currency: "JPY", startsOn: "2027-01-08", endsOn: "2027-01-12", myName: "innei")
    let foreign = try store.createPlan(PlanDraft(ledgerId: other.id, kind: .sight, title: "清水寺", startDate: "2027-01-10"))
    #expect(try store.acceptProposal(messageId: card, ledgerId: ledger.id, plan: .plan(foreign.id)).planId == nil)
}

@Test func aPlanDeletedBeforeAcceptingStillRecordsTheExpense() throws {
    let (store, ledger, aquarium, _, card) = try pendingCard()
    try store.deletePlan(id: aquarium.id)
    let expense = try store.acceptProposal(messageId: card, ledgerId: ledger.id)
    #expect(expense.planId == nil)
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
    let (picked, pickedLedger, pickedPlan, _, pickedCard) = try pendingCard()
    try picked.deletePlan(id: pickedPlan.id)
    #expect(try picked.acceptProposal(messageId: pickedCard, ledgerId: pickedLedger.id, plan: .plan(pickedPlan.id)).planId == nil)
}
