import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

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
    let phone = try await SyncDevice(relay)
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
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    #expect(try phone.store.unsharedLedgerIds().isEmpty)

    let tablet = try await SyncDevice(relay)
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

@Test func signingBackInRestoresTheLedgersSigningOutMadeReadOnly() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let (session, _) = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)

    try await phone.client.signOut(sessionToken: session)
    await phone.engine.refresh()
    #expect(try await eventually { try phone.store.syncLedgers().first?.state == .removed })
    #expect(throws: SyncWriteError.ledgerReadOnly) { try phone.store.createExpense(dinner(ledger.id, payer: me.id)) }

    let (_, account) = try await phone.signIn("alice")
    #expect(account.ledgerIds == [ledger.id])
    try await phone.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)

    #expect(try phone.store.syncLedgers().first?.state == .active)
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))

    try phone.store.setSyncState(ledgerId: ledger.id, .removed)
    try phone.store.discardLocalCopy(ledgerId: ledger.id)
    try await phone.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)
    #expect(try phone.store.syncLedgers().first?.state == .discarded)
}

@Test func joiningALedgerTheAccountIsInReusesItsParticipant() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let tablet = try await SyncDevice(relay)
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
    let phone = try await SyncDevice(relay)
    let friend = try await SyncDevice(relay)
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
    await phone.engine.refresh()
    #expect(try await eventually { try phone.store.syncLedgers().map(\.state) == [.removed] })
    #expect(throws: SyncWriteError.ledgerReadOnly) { try phone.store.createExpense(dinner(shared.id, payer: other.id)) }

    try phone.store.createExpense(dinner(solo.id, payer: me.id))
    try await phone.engine.share(ledgerId: solo.id)
    let late = try await SyncDevice(relay)
    try await late.engine.join(token: try await phone.client.createInvite(ledgerId: solo.id, kind: .link).token)
    #expect(try merchants(late.store) == ["晚饭", "晚饭"])
}

@Test func restoredBackupWaitsForAccountAndRecoversAfterRelayLoss() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "Backup", currency: "JPY", myName: "Alice")
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = root.appendingPathComponent("snapshot.nyatabi-backup")
    _ = try phone.store.makeBackup(at: package, deviceId: UUID(), deviceName: "Phone", appVersion: "1", accountId: "alice")
    let actor = EntityID(), destination = root.appendingPathComponent("restored")
    _ = try BackupArchive.prepareRestore(from: package, to: destination, accountId: "alice", actorId: actor)
    let store = try LedgerStore.onDisk(at: destination.appendingPathComponent("ledger.sqlite"), actorId: actor)
    let client = makeClient(relay, actorId: actor)
    let device = try await SyncDevice(relay, store: store, client: client)
    let engine = device.engine
    await #expect(throws: RelayError.recoveryPending) { try await engine.sync(ledgerId: ledger.id) }
    #expect(try store.backupRecoveryPending())
    relay.eraseServer()
    let token = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    let account = try await client.bindDevice(sessionToken: token)
    relay.offline = true
    await #expect(throws: (any Error).self) {
        try await engine.recoverBackup(accountId: account.userId, ledgerIds: account.ledgerIds, deviceIds: account.deviceIds, cloudSync: true)
    }
    #expect(try store.backupRecoveryPending())
    #expect(try store.syncLedgers().first?.state == .active)
    relay.offline = false
    try await engine.recoverBackup(accountId: account.userId, ledgerIds: account.ledgerIds, deviceIds: account.deviceIds, cloudSync: true)
    #expect(try !store.backupRecoveryPending())
    #expect(try store.hasClaimed(ledgerId: ledger.id))
    try await engine.sync(ledgerId: ledger.id)
    let count = try await store.writer.read { try SyncAction.fetchCount($0) }
    try await engine.recoverBackup(accountId: account.userId, ledgerIds: [ledger.id], deviceIds: account.deviceIds, cloudSync: true)
    #expect(try await store.writer.read { try SyncAction.fetchCount($0) } == count)
    try store.setSyncState(ledgerId: ledger.id, .removed)
    try await engine.restore(ledgerIds: [ledger.id], claimingFrom: [phone.store.actorId])
    #expect(try store.syncLedgers().first?.state == .active)
    #expect(try merchants(store) == ["晚饭"])
}

@Test func restoredBackupMergesNewerCloudDeletionsAndChecksServerRevocation() async throws {
    for revoked in [false, true] {
        let relay = FakeRelay(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = try await SyncDevice(relay)
        let (ledger, me) = try phone.store.createLedger(name: "Cloud changes", currency: "JPY", myName: "Alice")
        let expense = try phone.store.createExpense(dinner(ledger.id, payer: me.id))
        _ = try await phone.signIn("alice")
        try await phone.engine.setCloudSync(true)
        let package = root.appendingPathComponent("snapshot.nyatabi-backup")
        _ = try phone.store.makeBackup(at: package, deviceId: UUID(), deviceName: "Phone", appVersion: "1", accountId: "alice")
        try phone.store.deleteExpense(id: expense.id)
        try await phone.engine.sync(ledgerId: ledger.id)
        let actor = EntityID(), destination = root.appendingPathComponent("restored")
        _ = try BackupArchive.prepareRestore(from: package, to: destination, accountId: "alice", actorId: actor)
        let store = try LedgerStore.onDisk(at: destination.appendingPathComponent("ledger.sqlite"), actorId: actor)
        let client = makeClient(relay, actorId: actor)
        let token = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
        let account = try await client.bindDevice(sessionToken: token)
        if revoked { try await phone.client.removeMember(ledgerId: ledger.id, deviceId: actor) }
        let device = try await SyncDevice(relay, store: store, client: client)
        let engine = device.engine
        try await engine.recoverBackup(accountId: account.userId, ledgerIds: account.ledgerIds, deviceIds: account.deviceIds, cloudSync: true)
        #expect(try !store.backupRecoveryPending())
        if revoked {
            #expect(try store.syncLedgers().first?.state == .removed)
            #expect(try merchants(store) == ["晚饭"])
        } else {
            #expect(try merchants(store).isEmpty)
            #expect(try await store.writer.read { try Expense.fetchOne($0, key: expense.id)?.deletedAt } != nil)
        }
    }
}

@Test func turningCloudSyncOnUploadsLocalLedgersWithTheirHistory() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))
    #expect(try await phone.signIn("alice").account.cloudSync == false)
    await #expect(throws: RelayError.cloudSyncOff) { try await phone.engine.shareLocalLedgers() }

    relay.withState { $0.failPushes = true }
    try await phone.engine.setCloudSync(true)
    #expect(try phone.store.unsharedLedgerIds().isEmpty)
    relay.withState { $0.failPushes = false }
    try await phone.engine.sync(ledgerId: ledger.id)
    let tablet = try await SyncDevice(relay)
    let (_, account) = try await tablet.signIn("alice")
    #expect(account.cloudSync)
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)
    #expect(try merchants(tablet.store) == ["晚饭"])
}

@Test func turningCloudSyncOffDetachesPrivateLedgersAndKeepsSharedOnes() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (solo, me) = try phone.store.createLedger(name: "日常", currency: "CNY", myName: "innei")
    try phone.store.createExpense(dinner(solo.id, payer: me.id))
    let (trip, _) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    _ = try await phone.signIn("alice")
    try await phone.engine.share(ledgerId: trip.id)
    try await phone.engine.setCloudSync(true)

    try await phone.engine.setCloudSync(false)
    #expect(try phone.store.syncLedgers().map(\.ledgerId) == [trip.id])
    #expect(try phone.store.unsharedLedgerIds() == [solo.id])
    #expect(try merchants(phone.store) == ["晚饭"])
    #expect(try await phone.client.account()?.ledgerIds == [trip.id])
}

@Test func aDeviceStillSyncingALedgerTheAccountStoppedSyncingDetachesIt() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (solo, _) = try phone.store.createLedger(name: "日常", currency: "CNY", myName: "innei")
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    let tablet = try await SyncDevice(relay)
    let (_, account) = try await tablet.signIn("alice")
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)

    try await phone.engine.setCloudSync(false)
    await tablet.engine.refresh()
    #expect(try await eventually { try tablet.store.syncLedgers().isEmpty })
    #expect(try tablet.store.unsharedLedgerIds() == [solo.id])
    #expect(try await tablet.store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: solo.id) } == false)
}

@Test func turningCloudSyncOffFirstPullsEveryPrivateLedgerTheServerHolds() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "日常", currency: "CNY", myName: "innei")
    try phone.store.createExpense(dinner(ledger.id, payer: me.id))
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    try await phone.engine.sync(ledgerId: ledger.id)
    let tablet = try await SyncDevice(relay)
    _ = try await tablet.signIn("alice")

    relay.withState { $0.offline = true }
    await #expect(throws: RelayError.offline) { try await tablet.engine.setCloudSync(false) }
    relay.withState { $0.offline = false }
    #expect(try await tablet.client.account()?.ledgerIds == [ledger.id])

    try await tablet.engine.setCloudSync(false)
    #expect(try merchants(tablet.store) == ["晚饭"])
    #expect(try await tablet.client.account()?.ledgerIds == [])
}
