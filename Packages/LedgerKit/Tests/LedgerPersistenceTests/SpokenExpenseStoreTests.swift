import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let ramen = #"{"merchant":"拉面","amount":"3000","currency":"JPY","payer":"innei","category":"food"}"#

@Test func aSpokenExpenseIsSavedUnderTheGivenId() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "大阪", currency: "JPY", myName: "innei")
    let id = EntityID()

    let expense = try store.saveSpokenExpense(payload: ramen, id: id, ledgerId: ledger.id, now: Date(), timeZone: .current)

    #expect(expense.id == id)
    #expect(expense.merchant == "拉面")
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func savingTheSameSpokenExpenseTwiceKeepsOneRow() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "大阪", currency: "JPY", myName: "innei")
    let id = EntityID()

    let first = try store.saveSpokenExpense(payload: ramen, id: id, ledgerId: ledger.id, now: Date(), timeZone: .current)
    let second = try store.saveSpokenExpense(payload: ramen, id: id, ledgerId: ledger.id, now: Date(), timeZone: .current)

    #expect(first.id == second.id)
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func aSpokenExpenseLinksTheMatchingPlan() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "大阪", currency: "JPY", myName: "innei")
    let plan = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "一蘭", startDate: "2026-10-17", startTime: "12:00"))
    let payload = #"{"merchant":"一蘭","amount":"2000","currency":"JPY","payer":"innei","plan":"一蘭"}"#

    let expense = try store.saveSpokenExpense(payload: payload, id: EntityID(), ledgerId: ledger.id, now: Date(), timeZone: .current)

    #expect(expense.planId == plan.id)
}
