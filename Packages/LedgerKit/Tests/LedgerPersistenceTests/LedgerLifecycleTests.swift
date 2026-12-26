import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func fetch(_ store: LedgerStore, _ id: EntityID) throws -> Ledger? {
    try store.writer.read { try Ledger.fetchOne($0, key: id.description) }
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

@Test func ledgerDatesCanBeSetChangedAndClearedButNotReversed() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "关西", currency: "JPY", settlementCurrency: "CNY", myName: "我")
    try store.setLedgerDates(id: ledger.id, startsOn: "2026-09-15", endsOn: "2026-09-24")
    let dated = try #require(try fetch(store, ledger.id))
    #expect(dated.startsOn == "2026-09-15" && dated.endsOn == "2026-09-24" && dated.version > ledger.version)
    #expect(throws: LedgerInputError.invalidDates) { try store.setLedgerDates(id: ledger.id, startsOn: "2026-09-24", endsOn: "2026-09-15") }
    try store.setLedgerDates(id: ledger.id, startsOn: nil, endsOn: nil)
    let cleared = try #require(try fetch(store, ledger.id))
    #expect(cleared.startsOn == nil && cleared.endsOn == nil)
}

@Test func ledgerCoverTakesOnlyKnownCovers() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "东京五日游", currency: "JPY", myName: "我")
    try store.setLedgerCover(id: ledger.id, cover: "hotpot")
    let covered = try #require(try fetch(store, ledger.id))
    #expect(LedgerCovers.cover(type: covered.type, name: covered.name) == "hotpot")
    #expect(covered.version == ledger.version + 1)
    try store.setLedgerCover(id: ledger.id, cover: "rocket")
    #expect(try fetch(store, ledger.id)?.type == "hotpot")
}

@Test func renamingALedgerTrimsTheNameAndBumpsItsVersion() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "大阪", currency: "JPY", myName: "我")
    try store.setLedgerName(id: ledger.id, name: "  大阪 · 京都  ")
    let renamed = try #require(try fetch(store, ledger.id))
    #expect(renamed.name == "大阪 · 京都" && renamed.version == ledger.version + 1)
    #expect(throws: LedgerInputError.emptyName) { try store.setLedgerName(id: ledger.id, name: "   ") }
    #expect(try fetch(store, ledger.id)?.name == "大阪 · 京都")
}
