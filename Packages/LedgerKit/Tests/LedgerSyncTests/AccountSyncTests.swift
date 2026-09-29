import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private struct Device {
    let store: LedgerStore
    let client: RelayClient
    let engine: SyncEngine

    init(_ relay: FakeRelay) throws {
        let actor = EntityID()
        store = try LedgerStore.inMemory(actorId: actor)
        client = makeClient(relay, actorId: actor)
        engine = SyncEngine(store: store, client: client)
    }

    func signIn(_ user: String) async throws -> (session: String, account: RelayAccount) {
        let session = try await client.signIn(appleIdToken: user, nonce: "nonce")
        return (session, try await client.bindDevice(sessionToken: session))
    }
}

private func dinner(_ ledgerId: EntityID, payer: EntityID) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: "晚饭", occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

@Test func accountCallsBindReadAndSignOutTheDevice() async throws {
    let relay = FakeRelay()
    let phone = try Device(relay)
    #expect(try await phone.client.account() == nil)

    let (session, account) = try await phone.signIn("alice")
    #expect(account == RelayAccount(userId: "alice", deviceIds: [phone.store.actorId], ledgerIds: []))
    #expect(try await phone.client.account() == account)

    let bob = try await phone.client.signIn(appleIdToken: "bob", nonce: "nonce")
    await #expect(throws: RelayError.rejected(409, "DEVICE_BOUND")) { try await phone.client.bindDevice(sessionToken: bob) }

    try await phone.client.signOut(sessionToken: session)
    #expect(try await phone.client.account() == nil)
    await #expect(throws: RelayError.unauthorized) { try await phone.client.bindDevice(sessionToken: session) }

    let again = try await phone.signIn("alice")
    #expect(again.account.deviceIds == [phone.store.actorId])
}

@Test func signingInUploadsLocalLedgersAndRestoresTheAccountOnes() async throws {
    let relay = FakeRelay()
    let phone = try Device(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))
    _ = try await phone.signIn("alice")
    try await phone.engine.shareLocalLedgers()
    #expect(try phone.store.unsharedLedgerIds().isEmpty)

    let tablet = try Device(relay)
    let (local, _) = try tablet.store.createLedger(name: "日常", currency: "CNY", myName: "innei")
    let (_, account) = try await tablet.signIn("alice")
    #expect(account.ledgerIds == [ledger.id])
    try await tablet.engine.shareLocalLedgers()
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)

    #expect(try merchants(tablet.store) == ["晚饭"])
    let claimed = try await tablet.store.writer.read { try Member.filter(Column("actorId") == tablet.store.actorId.description && Column("ledgerId") == ledger.id.description).fetchAll($0) }
    #expect(claimed.map(\.participantId) == [me.id])

    try await tablet.engine.sync(ledgerId: ledger.id)
    try await phone.engine.sync(ledgerId: ledger.id)
    let sharedByBoth = try await phone.store.writer.read { try Member.filter(Column("participantId") == me.id.description).fetchCount($0) }
    #expect(sharedByBoth == 2)
    let ledgerIds = try await phone.client.account()?.ledgerIds ?? []
    #expect(Set(ledgerIds) == [ledger.id, local.id])
}

@Test func joiningALedgerTheAccountIsInReusesItsParticipant() async throws {
    let relay = FakeRelay()
    let phone = try Device(relay)
    let tablet = try Device(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try await phone.engine.share(ledgerId: ledger.id)
    _ = try await phone.signIn("alice")
    _ = try await tablet.signIn("alice")

    try await tablet.engine.join(token: try await phone.client.createInvite(ledgerId: ledger.id, kind: .link).token)

    #expect(try tablet.store.hasClaimed(ledgerId: ledger.id))
    let mine = try await tablet.store.writer.read { try Member.filter(Column("actorId") == tablet.store.actorId.description).fetchAll($0) }
    #expect(mine.map(\.participantId) == [me.id])
}

@Test func deletingTheAccountKeepsSoloLedgersEditableAndSharedOnesReadOnly() async throws {
    let relay = FakeRelay()
    let phone = try Device(relay)
    let friend = try Device(relay)
    let (solo, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try phone.store.createExpense(dinner(solo.id, payer: me.id))
    let (shared, other) = try phone.store.createLedger(name: "聚餐", currency: "CNY", myName: "innei")
    try await phone.engine.share(ledgerId: solo.id)
    try await phone.engine.share(ledgerId: shared.id)
    try await friend.engine.join(token: try await phone.client.createInvite(ledgerId: shared.id, kind: .link).token)
    let (session, _) = try await phone.signIn("alice")

    let soloLedgerIds = try await phone.client.deleteAccount(sessionToken: session, authorizationCode: "code")
    #expect(soloLedgerIds == [solo.id])
    try phone.store.detachAccount(soloLedgerIds: soloLedgerIds)
    try await phone.engine.sync(ledgerId: shared.id)
    #expect(try phone.store.syncLedgers().map(\.state) == [.removed])
    #expect(throws: SyncWriteError.ledgerReadOnly) { try phone.store.createExpense(dinner(shared.id, payer: other.id)) }

    try phone.store.createExpense(dinner(solo.id, payer: me.id))
    try await phone.engine.share(ledgerId: solo.id)
    let late = try Device(relay)
    try await late.engine.join(token: try await phone.client.createInvite(ledgerId: solo.id, kind: .link).token)
    #expect(try merchants(late.store) == ["晚饭", "晚饭"])
}
