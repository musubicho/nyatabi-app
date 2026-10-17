import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private struct Browse {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: LedgerStore
    private var count = 0

    init() throws {
        store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
    }

    mutating func capture() throws -> (package: URL, manifest: BackupManifest) {
        count += 1
        let package = root.appendingPathComponent("package-\(count)")
        let manifest = try store.makeBackup(at: package, deviceId: UUID(), deviceName: "Test iPhone", appVersion: "1", accountId: nil)
        return (package, manifest)
    }

    func spend(_ ledger: EntityID, _ payer: EntityID, currency: String = "JPY") throws {
        _ = try store.createExpense(ExpenseDraft(ledgerId: ledger, merchant: "Ramen", occurredAt: Date(timeIntervalSince1970: 1_790_000_000), currency: currency,
                                                 lines: [LineDraft(name: "Ramen", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                                                 payments: [PaymentDraft(payer, amountMinor: 1200)]))
    }
}

@Test func browseHasASpreadsheetAndNoteForEachLedgerInTheCapture() throws {
    var fixture = try Browse()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (trip, me) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    try fixture.spend(trip.id, me.id)
    let (gone, _) = try fixture.store.createLedger(name: "Gone", currency: "JPY", myName: "Alice")
    try fixture.store.deleteLedger(id: gone.id)
    let capture = try fixture.capture()
    let output = fixture.root.appendingPathComponent("browse")
    let result = try BackupBrowse.write(package: capture.package, manifest: capture.manifest, to: output)
    #expect(result.ledgers == [trip.id.description])
    #expect(result.failed.isEmpty)
    let folder = output.appendingPathComponent(trip.id.description)
    #expect(try Data(contentsOf: folder.appendingPathComponent("Ledger.xlsx")).starts(with: [0x50, 0x4B]))
    let note = try String(contentsOf: folder.appendingPathComponent("README.txt"), encoding: .utf8)
    #expect(note.contains("Trip"))
    #expect(note.contains("Records"))
}

@Test func aLedgerThatCannotBeExportedIsReportedWithoutStoppingTheOthers() throws {
    var fixture = try Browse()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (good, me) = try fixture.store.createLedger(name: "Good", currency: "JPY", myName: "Alice")
    try fixture.spend(good.id, me.id)
    let (mixed, other) = try fixture.store.createLedger(name: "Mixed", currency: "JPY", myName: "Alice")
    try fixture.spend(mixed.id, other.id, currency: "USD")
    let capture = try fixture.capture()
    let result = try BackupBrowse.write(package: capture.package, manifest: capture.manifest, to: fixture.root.appendingPathComponent("browse"))
    #expect(result.ledgers == [good.id.description])
    #expect(result.failed == [mixed.id.description])
}

@Test func publishingBrowseReplacesOnlyChangedLedgersAndDropsDeletedOnes() throws {
    var fixture = try Browse()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (stays, me) = try fixture.store.createLedger(name: "Stays", currency: "JPY", myName: "Alice")
    try fixture.spend(stays.id, me.id)
    let (removed, _) = try fixture.store.createLedger(name: "Removed", currency: "JPY", myName: "Alice")
    let library = BackupLibrary(root: fixture.root.appendingPathComponent("library"))
    let first = try fixture.capture()
    let firstOutput = fixture.root.appendingPathComponent("browse-1")
    try library.updateBrowse(from: firstOutput, result: BackupBrowse.write(package: first.package, manifest: first.manifest, to: firstOutput))
    let note = library.root.appendingPathComponent("Browse/\(stays.id.description)/README.txt")
    let firstNote = try Data(contentsOf: note)
    try fixture.store.deleteLedger(id: removed.id)
    let second = try fixture.capture()
    let secondOutput = fixture.root.appendingPathComponent("browse-2")
    try library.updateBrowse(from: secondOutput, result: BackupBrowse.write(package: second.package, manifest: second.manifest, to: secondOutput))
    #expect(try Data(contentsOf: note) == firstNote)
    #expect(!FileManager.default.fileExists(atPath: library.root.appendingPathComponent("Browse/\(removed.id.description)").path))
}

@Test func aLedgerThatFailedKeepsItsPreviousBrowseCopy() throws {
    var fixture = try Browse()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (ledger, me) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    try fixture.spend(ledger.id, me.id)
    let library = BackupLibrary(root: fixture.root.appendingPathComponent("library"))
    let first = try fixture.capture()
    let firstOutput = fixture.root.appendingPathComponent("browse-1")
    try library.updateBrowse(from: firstOutput, result: BackupBrowse.write(package: first.package, manifest: first.manifest, to: firstOutput))
    try fixture.spend(ledger.id, me.id, currency: "USD")
    let second = try fixture.capture()
    let secondOutput = fixture.root.appendingPathComponent("browse-2")
    let result = try BackupBrowse.write(package: second.package, manifest: second.manifest, to: secondOutput)
    #expect(result.failed == [ledger.id.description])
    try library.updateBrowse(from: secondOutput, result: result)
    #expect(FileManager.default.fileExists(atPath: library.root.appendingPathComponent("Browse/\(ledger.id.description)/Ledger.xlsx").path))
}
