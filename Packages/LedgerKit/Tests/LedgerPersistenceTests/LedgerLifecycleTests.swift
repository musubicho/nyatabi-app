import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func fetch(_ store: LedgerStore, _ id: EntityID) throws -> Ledger? {
    try store.writer.read { try Ledger.fetchOne($0, key: id.description) }
}

@Test func archiveAndUnarchiveToggleArchivedAt() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")

    try store.archiveLedger(id: ledger.id)
    let archived = try #require(try fetch(store, ledger.id))
    #expect(archived.archivedAt != nil)
    #expect(archived.version == ledger.version + 1)

    try store.unarchiveLedger(id: ledger.id)
    #expect(try fetch(store, ledger.id)?.archivedAt == nil)
}

@Test func deleteHidesLedgerAndRestoreBringsItBack() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let (other, _) = try store.createLedger(name: "聚餐", currency: "CNY", myName: "innei")

    try store.deleteLedger(id: ledger.id)
    let visible = try store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }
    #expect(visible.map(\.id) == [other.id])

    try store.restoreLedger(id: ledger.id)
    #expect(try fetch(store, ledger.id)?.deletedAt == nil)
}

@Test func lifecycleChangesOnMissingLedgerThrow() throws {
    let store = try LedgerStore.inMemory()
    #expect(throws: (any Error).self) { try store.archiveLedger(id: EntityID()) }
    #expect(throws: (any Error).self) { try store.deleteLedger(id: EntityID()) }
}
