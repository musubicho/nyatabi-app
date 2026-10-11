import GRDB
import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class BackupRuntimeTests: XCTestCase {
    func testOpaqueIdentityUsesEqualityAcrossInstancesAndDetectsSwitches() throws {
        let saved = UserDefaults.standard.data(forKey: "backup.identityToken")
        defer { UserDefaults.standard.set(saved, forKey: "backup.identityToken") }
        let token = NSUUID()
        let first = BackupModel.identity(for: token)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, BackupModel.identity(for: NSUUID(uuidString: token.uuidString)!))
        XCTAssertNotEqual(first, BackupModel.identity(for: NSUUID()))
        XCTAssertNil(BackupModel.identity(for: nil))
    }

    func testRestoreReplacesServicesAndLeavesOldWritersClosed() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Backup runtime tests require a disposable simulator.")
        #else
        let account = Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 }
        let old = AppServices.store
        try old.setBillingAccess(proExpiresAt: .distantFuture)
        let (ledger, _) = try old.createLedger(name: "Restore runtime", currency: "USD", myName: "Alice")
        let receipt = try old.saveReceipt(ledgerId: ledger.id, original: Data([1, 2]), image: Data([3]))
        let root = AppServices.dataRoot.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("runtime.nyatabi-backup")
        _ = try old.makeBackup(at: archive, deviceId: UUID(), deviceName: "QA", appVersion: "1", accountId: account)
        let prepared = root.appendingPathComponent("prepared")
        _ = try BackupArchive.prepareRestore(from: archive, to: prepared, accountId: account, actorId: AppServices.actorId)
        let before = try AppServices.dataset.currentDirectory()
        try await AppServices.installBackup(prepared: prepared, accountId: account)
        XCTAssertFalse(AppServices.isRestoring)
        XCTAssertFalse(old === AppServices.store)
        XCTAssertNotEqual(try AppServices.dataset.currentDirectory(), before)
        XCTAssertEqual(try AppServices.store.receiptImage(id: receipt.id), Data([1, 2]))
        XCTAssertTrue(try AppServices.store.backupRecoveryPending())
        XCTAssertThrowsError(try old.saveReceipt(ledgerId: ledger.id, original: Data([9]), image: Data([9])))
        XCTAssertThrowsError(try old.createLedger(name: "Stale", currency: "USD", myName: "Alice"))
        // A failed subsequent install reopens the same complete dataset and services.
        let current = try AppServices.dataset.currentDirectory()
        do {
            try await AppServices.installBackup(prepared: root.appendingPathComponent("missing"), accountId: account)
            XCTFail("Missing prepared data must fail")
        } catch {}
        XCTAssertFalse(AppServices.isRestoring)
        XCTAssertEqual(try AppServices.dataset.currentDirectory(), current)
        XCTAssertEqual(try AppServices.store.receiptImage(id: receipt.id), Data([1, 2]))
        XCTAssertNoThrow(try AppServices.store.setProfileName("Restored Alice"))
        XCTAssertEqual(try AppServices.store.profile()?.displayName, "Restored Alice")
        // A corrupt working database still leaves a recovery screen and never erases the broken file.
        let recoveryPrepared = root.appendingPathComponent("recovery")
        _ = try BackupArchive.prepareRestore(from: archive, to: recoveryPrepared, accountId: account, actorId: AppServices.actorId)
        await AppServices.stopSync()
        try AppServices.store.close()
        let damaged = current.appendingPathComponent("ledger.sqlite")
        try Data("corrupt database".utf8).write(to: damaged)
        let fallback = AppServices.openStore()
        XCTAssertTrue(AppServices.needsDataRecovery)
        XCTAssertEqual(try Data(contentsOf: damaged), Data("corrupt database".utf8))
        try fallback.close()
        try await AppServices.installBackup(prepared: recoveryPrepared, accountId: account)
        XCTAssertFalse(AppServices.needsDataRecovery)
        XCTAssertEqual(try AppServices.store.receiptImage(id: receipt.id), Data([1, 2]))
        #endif
    }
}
