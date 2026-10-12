import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func aSuspendableStoreRefusesWritesUntilResumed() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try LedgerStore.onDisk(at: directory.appending(path: "ledger.sqlite"), actorId: EntityID(), observesSuspension: true)

    NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
    #expect(throws: (any Error).self) { try store.createLedger(name: "Osaka", currency: "JPY", myName: "innei") }

    NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
    #expect(try store.createLedger(name: "Osaka", currency: "JPY", myName: "innei").ledger.name == "Osaka")
}
