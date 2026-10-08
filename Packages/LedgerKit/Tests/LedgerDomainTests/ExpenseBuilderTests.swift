import Foundation
import LedgerDomain
import Testing

private let ledger = EntityID()
private let me = EntityID(), a = EntityID(), b = EntityID(), c = EntityID()
private let actor = EntityID()

private func draft(lines: [LineDraft], payments: [PaymentDraft]) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledger, merchant: "焼肉 弘", occurredAt: Date(), currency: "JPY", lines: lines, payments: payments)
}

@Test func journalBalancesToZeroAndPayerIsOwed() throws {
    let d = draft(
        lines: [LineDraft(name: "合計", amountMinor: 18420, consumers: [me, a, b, c].map { ConsumerDraft($0) })],
        payments: [PaymentDraft(me, amountMinor: 18420)]
    )
    let agg = try ExpenseBuilder.build(d, ledgerParticipantIds: [me, a, b, c], actorId: actor)
    #expect(agg.entries.reduce(0) { $0 + $1.amountMinor } == 0)
    let net = Dictionary(grouping: agg.entries, by: \.participantId).mapValues { $0.reduce(0) { $0 + $1.amountMinor } }
    #expect(net[me] ?? .min == 18420 - 4605)
    #expect(net[a]! + net[b]! + net[c]! == -(18420 - 4605))
}

@Test func treatLeavesOthersAtZero() throws {
    let d = draft(
        lines: [LineDraft(name: "合計", amountMinor: 1000, consumers: [ConsumerDraft(me), ConsumerDraft(a, weight: 0)])],
        payments: [PaymentDraft(me, amountMinor: 1000)]
    )
    let agg = try ExpenseBuilder.build(d, ledgerParticipantIds: [me, a], actorId: actor)
    let net = Dictionary(grouping: agg.entries, by: \.participantId).mapValues { $0.reduce(0) { $0 + $1.amountMinor } }
    #expect(net[me] ?? .min == 0)
    #expect(net[a] ?? .min == 0)
    #expect(agg.consumers.count == 2)
}

@Test func paymentsMustMatchLines() {
    let d = draft(lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me)])], payments: [PaymentDraft(me, amountMinor: 90)])
    #expect(throws: DomainError.paymentsMismatch(expected: 100, actual: 90)) {
        try ExpenseBuilder.build(d, ledgerParticipantIds: [me], actorId: actor)
    }
}

@Test func outsiderIsRejected() {
    let d = draft(lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(a)])], payments: [PaymentDraft(me, amountMinor: 100)])
    #expect(throws: DomainError.participantNotInLedger(a)) {
        try ExpenseBuilder.build(d, ledgerParticipantIds: [me], actorId: actor)
    }
}

@Test func cardAndCashbackRideOnThePaymentWithoutTouchingTheJournal() throws {
    let lines = [LineDraft(name: "入場券", amountMinor: 18400, consumers: [me, a].map { ConsumerDraft($0) })]
    let plain = try ExpenseBuilder.build(draft(lines: lines, payments: [PaymentDraft(me, amountMinor: 18400)]), ledgerParticipantIds: [me, a], actorId: actor)
    let carded = try ExpenseBuilder.build(draft(lines: lines, payments: [
        PaymentDraft(me, amountMinor: 18400, method: "card", cardNetwork: .visa, cardLast4: "1234", cashback: Money(minor: 1500, currency: "CNY")),
    ]), ledgerParticipantIds: [me, a], actorId: actor)
    let payment = try #require(carded.payments.first)
    #expect(payment.cardNetwork == .visa)
    #expect(payment.cardLast4 == "1234")
    #expect(payment.cashback == Money(minor: 1500, currency: "CNY"))
    #expect(carded.entries.map(\.amountMinor).sorted() == plain.entries.map(\.amountMinor).sorted())
}

@Test func malformedCardOrCashbackIsRejected() {
    let lines = [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me)])]
    for payment in [
        PaymentDraft(me, amountMinor: 100, cardLast4: "12a4"),
        PaymentDraft(me, amountMinor: 100, cardLast4: "123"),
    ] {
        #expect(throws: DomainError.invalidCard) { try ExpenseBuilder.build(draft(lines: lines, payments: [payment]), ledgerParticipantIds: [me], actorId: actor) }
    }
    let zeroCashback = PaymentDraft(me, amountMinor: 100, cashback: Money(minor: 0, currency: "JPY"))
    #expect(throws: DomainError.invalidAmount) { try ExpenseBuilder.build(draft(lines: lines, payments: [zeroCashback]), ledgerParticipantIds: [me], actorId: actor) }
}

@Test func includedTaxIsStoredAndMustFitInsideTheItems() throws {
    var d = draft(
        lines: [
            LineDraft(name: "おにぎり", amountMinor: 500, consumers: [ConsumerDraft(me)]),
            LineDraft(kind: .tax, name: "外税", amountMinor: 50, splitRule: .proportional),
        ],
        payments: [PaymentDraft(me, amountMinor: 550)]
    )
    d.includedTaxMinor = 37
    #expect(try ExpenseBuilder.build(d, ledgerParticipantIds: [me], actorId: actor).expense.includedTaxMinor == 37)
    for invalid: Int64 in [-1, 501] {
        d.includedTaxMinor = invalid
        #expect(throws: DomainError.invalidAmount) { try ExpenseBuilder.build(d, ledgerParticipantIds: [me], actorId: actor) }
    }
}
