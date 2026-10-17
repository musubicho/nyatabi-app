import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private struct Restore {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: LedgerStore

    init() throws {
        store = try LedgerStore.onDisk(at: root.appendingPathComponent("old/ledger.sqlite"), actorId: EntityID())
    }

    func onNewInstall() throws -> LedgerStore {
        let package = root.appendingPathComponent("package")
        _ = try store.makeBackup(at: package, deviceId: UUID(), deviceName: "Old iPhone", appVersion: "1", accountId: nil)
        let actor = EntityID()
        let restored = root.appendingPathComponent("restored")
        _ = try BackupArchive.prepareRestore(from: package, to: restored, accountId: nil, actorId: actor)
        return try LedgerStore.onDisk(at: restored.appendingPathComponent("ledger.sqlite"), actorId: actor)
    }
}

@Test func aSignedOutRestoreKeepsWhoIAmInEachLedger() throws {
    let fixture = try Restore()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (ledger, me) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    let restored = try fixture.onNewInstall()
    #expect(try restored.myParticipantId(ledgerId: ledger.id) == nil)
    #expect(try restored.adoptBackupAuthorship() == [])
    #expect(try restored.myParticipantId(ledgerId: ledger.id) == me.id)
}

@Test func aLedgerWhoseOwnerIsUnclearIsLeftForThePersonToChoose() throws {
    let fixture = try Restore()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (ledger, _) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    try fixture.store.writer.write { try $0.execute(sql: "UPDATE member SET actorId = ? WHERE ledgerId = ?", arguments: [EntityID().description, ledger.id.description]) }
    let restored = try fixture.onNewInstall()
    #expect(try restored.adoptBackupAuthorship() == [ledger.id])
    #expect(try restored.myParticipantId(ledgerId: ledger.id) == nil)
}

@Test func sharedLedgersAreLeftToAccountRecovery() throws {
    let fixture = try Restore()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (ledger, _) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    try fixture.store.writer.write { try $0.execute(sql: "INSERT INTO syncLedger (ledgerId, state, sharedAt) VALUES (?, 'active', ?)", arguments: [ledger.id.description, Date()]) }
    let restored = try fixture.onNewInstall()
    #expect(try restored.adoptBackupAuthorship() == [])
    #expect(try restored.myParticipantId(ledgerId: ledger.id) == nil)
}

@Test func aCompletedLedgerGetsItsOwnerBackWithoutBlockingTheOthers() throws {
    let fixture = try Restore()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (open, me) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    let (done, meToo) = try fixture.store.createLedger(name: "New Year", currency: "JPY", myName: "Alice")
    try fixture.store.archiveLedger(id: done.id)
    let restored = try fixture.onNewInstall()
    #expect(try restored.adoptBackupAuthorship() == [])
    #expect(try restored.myParticipantId(ledgerId: open.id) == me.id)
    #expect(try restored.myParticipantId(ledgerId: done.id) == meToo.id)
}
