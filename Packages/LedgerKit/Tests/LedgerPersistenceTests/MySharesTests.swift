import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

@Test func mySharesFollowTheMemberThisDeviceClaimed() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Osaka", currency: "JPY", members: ["neko"], myName: "innei")
    let neko = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "neko" })
    #expect(try store.myParticipantId(ledgerId: ledger.id) == me.id)

    let shared = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: neko.id, participants: [me.id, neko.id],
                                                            amountMinor: 3001, currency: "JPY", category: "food", title: "Ramen", occurredAt: Date()))
    let treat = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: me.id, participants: [neko.id],
                                                           amountMinor: 800, currency: "JPY", category: "drinks", title: "Beer", occurredAt: Date()))
    let deleted = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: me.id, participants: [me.id],
                                                             amountMinor: 500, currency: "JPY", category: "food", title: "Onigiri", occurredAt: Date()))
    try store.deleteExpense(id: deleted.id)

    let shares = try store.myShares(ledgerId: ledger.id)
    let sharedPart = try #require(shares[shared.id])
    #expect(sharedPart == 1500 || sharedPart == 1501)
    #expect(shares[treat.id] == nil)
    #expect(shares[deleted.id] == nil)
}

@Test func aLedgerWithoutMyMemberHasNoShares() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, me) = try owner.createLedger(name: "Kyoto", currency: "JPY", members: ["neko"], myName: "innei")
    _ = try owner.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: me.id, participants: [me.id],
                                                   amountMinor: 500, currency: "JPY", category: "food", title: "Onigiri", occurredAt: Date()))
    let store = try LedgerStore(writer: owner.writer, actorId: EntityID())
    #expect(try store.myParticipantId(ledgerId: ledger.id) == nil)
    #expect(try store.myShares(ledgerId: ledger.id).isEmpty)
}
