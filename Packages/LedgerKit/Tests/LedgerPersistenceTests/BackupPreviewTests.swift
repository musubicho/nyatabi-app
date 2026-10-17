import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Test func aPreparedRestoreListsItsLedgersBeforeAnythingIsReplaced() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
    let (trip, me) = try store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    _ = try store.addParticipant(ledgerId: trip.id, name: "Bob")
    _ = try store.createExpense(ExpenseDraft(ledgerId: trip.id, merchant: "Ramen", occurredAt: Date(timeIntervalSince1970: 1_790_000_000), currency: "JPY",
                                             lines: [LineDraft(name: "Ramen", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])],
                                             payments: [PaymentDraft(me.id, amountMinor: 1200)]))
    let (done, _) = try store.createLedger(name: "New Year", currency: "JPY", myName: "Alice")
    try store.archiveLedger(id: done.id)
    let (gone, _) = try store.createLedger(name: "Gone", currency: "JPY", myName: "Alice")
    try store.deleteLedger(id: gone.id)
    let package = root.appendingPathComponent("package")
    _ = try store.makeBackup(at: package, deviceId: UUID(), deviceName: "Old iPhone", appVersion: "1", accountId: nil)
    let prepared = root.appendingPathComponent("prepared")
    _ = try BackupArchive.prepareRestore(from: package, to: prepared, accountId: nil, actorId: EntityID())

    let preview = try BackupArchive.ledgers(inPrepared: prepared)

    #expect(preview == [
        BackupLedgerPreview(id: trip.id, name: "Trip", people: 2, expenses: 1, completed: false),
        BackupLedgerPreview(id: done.id, name: "New Year", people: 1, expenses: 0, completed: true),
    ])
}
