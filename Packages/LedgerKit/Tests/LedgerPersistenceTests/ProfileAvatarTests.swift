import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

@Test func profileAvatarLandsOnlyOnMyParticipantsAndSyncs() throws {
    let a = try LedgerStore.inMemory(actorId: EntityID())
    let (ledger, me) = try a.createLedger(name: "冲绳", currency: "JPY", members: ["neko"], myName: "innei")
    try a.setProfileAvatar("shiba")
    #expect(try a.profile()?.avatar == "shiba")
    let rows = try a.participants(ledgerId: ledger.id)
    #expect(rows.first { $0.id == me.id }?.avatar == "shiba")
    #expect(rows.first { $0.name == "neko" }?.avatar == nil)

    let b = try replica(of: a)
    #expect(try b.participants(ledgerId: ledger.id).first { $0.id == me.id }?.avatar == "shiba")

    try a.setProfileName("百合")
    #expect(try a.profile()?.avatar == "shiba")
    #expect(try a.createLedger(name: "北海道", currency: "JPY").me.avatar == "shiba")
}

@Test func claimingCarriesMyAvatar() throws {
    let owner = try LedgerStore.inMemory(actorId: EntityID())
    let (ledger, _) = try owner.createLedger(name: "冲绳", currency: "JPY", members: ["neko"], myName: "innei")
    let joiner = try replica(of: owner)
    try joiner.setProfileName("neko")
    try joiner.setProfileAvatar("panda")
    let neko = try #require(try joiner.unclaimedParticipants(ledgerId: ledger.id).first)
    try joiner.claim(ledgerId: ledger.id, participantId: neko.id)
    #expect(try joiner.participants(ledgerId: ledger.id).first { $0.id == neko.id }?.avatar == "panda")

    let late = try replica(of: owner)
    try late.setProfileName("百合")
    try late.setProfileAvatar("usagi")
    #expect(try late.claimAsNew(ledgerId: ledger.id, name: "百合").avatar == "usagi")
}
