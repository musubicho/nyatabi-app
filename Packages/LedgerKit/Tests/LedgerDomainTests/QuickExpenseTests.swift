import Foundation
import LedgerDomain
import Testing

private let me = EntityID(), innei = EntityID(), misaki = EntityID(), jie = EntityID()

@Test func quickExpenseIsPaidByMeAndSplitEvenlyAcrossEveryone() throws {
    let ledgerId = EntityID()
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let draft = QuickExpense.draft(ledgerId: ledgerId, payer: me, participants: [me, innei, misaki, jie],
                                   amountMinor: 3600, currency: "JPY", category: "food", title: "Takoyaki", occurredAt: at)
    #expect(draft.ledgerId == ledgerId)
    #expect(draft.merchant == "Takoyaki")
    #expect(draft.category == "food")
    #expect(draft.currency == "JPY")
    #expect(draft.occurredAt == at)
    #expect(draft.payments == [PaymentDraft(me, amountMinor: 3600)])
    #expect(draft.lines.count == 1)
    #expect(draft.lines[0].amountMinor == 3600)
    #expect(draft.lines[0].consumers == [ConsumerDraft(me), ConsumerDraft(innei), ConsumerDraft(misaki), ConsumerDraft(jie)])

    let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: [me, innei, misaki, jie], actorId: EntityID())
    let jieEntries: [Int64] = aggregate.entries.filter { $0.participantId == jie }.map(\.amountMinor)
    #expect(jieEntries == [-900])
}

@Test func quickExpenseFallsBackToTheCategoryWhenTitleIsBlank() {
    let draft = QuickExpense.draft(ledgerId: EntityID(), payer: me, participants: [me], amountMinor: 100, currency: "JPY",
                                   category: "transit", title: "  ", occurredAt: Date())
    #expect(draft.merchant == "")
    #expect(draft.lines[0].name == "transit")
}

@Test func personalBalanceSumsWhatIOwe() {
    let balance = PersonalBalance(transfers: [
        PlannedTransfer(from: me, to: innei, minor: 8200),
        PlannedTransfer(from: me, to: misaki, minor: 4200),
        PlannedTransfer(from: jie, to: innei, minor: 500),
    ], me: me)
    #expect(balance.state == .owes(12_400))
    #expect(balance.lines == [PersonalBalance.Line(counterpart: innei, minor: 8200), PersonalBalance.Line(counterpart: misaki, minor: 4200)])
}

@Test func personalBalanceSumsWhatIAmOwed() {
    let balance = PersonalBalance(transfers: [PlannedTransfer(from: jie, to: me, minor: 300), PlannedTransfer(from: innei, to: me, minor: 700)], me: me)
    #expect(balance.state == .receives(1000))
    #expect(balance.lines == [PersonalBalance.Line(counterpart: innei, minor: 700), PersonalBalance.Line(counterpart: jie, minor: 300)])
}

@Test func personalBalanceIsSettledWhenNoTransferInvolvesMe() {
    let balance = PersonalBalance(transfers: [PlannedTransfer(from: jie, to: innei, minor: 500)], me: me)
    #expect(balance.state == .settled)
    #expect(balance.lines.isEmpty)
}
