import Foundation
import LedgerDomain
import Testing

private let neko = EntityID(), innei = EntityID()
private let cashback = Money(minor: 1500, currency: "CNY")
private let stored = PaymentDraft(neko, amountMinor: 18400, method: "card", cardNetwork: .visa, cardLast4: "1234", cashback: cashback)

@Test func formPaymentStartsFromTheStoredPaymentAndKeepsItsCashback() throws {
    let form = FormPayment(stored)
    #expect(form.method == "card")
    #expect(form.cardNetwork == .visa)
    #expect(form.cardLast4 == "1234")
    #expect(try form.draft(payer: neko, amountMinor: 20000, base: stored) == PaymentDraft(neko, amountMinor: 20000, method: "card", cardNetwork: .visa, cardLast4: "1234", cashback: cashback))
}

@Test func cashbackAndCardOnlySurviveForTheSameCardPayer() throws {
    var form = FormPayment(stored)
    form.payerChanged()
    #expect(try form.draft(payer: innei, amountMinor: 18400, base: stored) == PaymentDraft(innei, amountMinor: 18400, method: "card"))
    form.method = "cash"
    #expect(try form.draft(payer: neko, amountMinor: 18400, base: stored) == PaymentDraft(neko, amountMinor: 18400, method: "cash"))
}

@Test func pickingARecentCardSelectsCardAndAnEmptyLast4IsLeftOut() throws {
    var form = FormPayment(nil)
    form.pick(PaymentCard(network: .jcb, last4: "8812"))
    #expect(form.method == "card")
    #expect(try form.draft(payer: neko, amountMinor: 100, base: nil).cardLast4 == "8812")
    form.cardLast4 = " "
    #expect(try form.draft(payer: neko, amountMinor: 100, base: nil).cardLast4 == nil)
    form.cardLast4 = "88a2"
    #expect(throws: DomainError.invalidCard) { try form.draft(payer: neko, amountMinor: 100, base: nil) }
}
