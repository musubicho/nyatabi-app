import Foundation
import LedgerDomain
import LedgerPersistence
import Synchronization
import XCTest
@testable import Nyatabi

private final class LocalCloud: BackupCloudAccess {
    let pendingUploads = Mutex(false)
    let failDeletes = Mutex(0)
    let failDownloads = Mutex(0)
    let downloads = Mutex(0)
    let downloaded = Mutex([URL]())

    func download(_ urls: [URL]) async throws {
        downloads.withLock { $0 += 1 }
        downloaded.withLock { $0 += urls }
        if failDownloads.withLock({ value in defer { value = max(0, value - 1) }; return value > 0 }) { throw BackupCloudError.waiting }
    }

    func notUploaded(_ root: URL, paths: Set<String>) throws -> Set<String> {
        pendingUploads.withLock { $0 } ? paths : []
    }

    func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T { try body(url) }

    func write<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T { try body(url) }

    func delete(_ url: URL) throws {
        if failDeletes.withLock({ value in defer { value = max(0, value - 1) }; return value > 0 }) { throw CancellationError() }
        try FileManager.default.removeItem(at: url)
    }
}

@MainActor
final class LegacyBackupMigrationTests: XCTestCase {
    private var root: URL!
    private var store: LedgerStore!
    private var install: BackupInstall!
    private let cloud = LocalCloud()
    private var documents: URL { root.appendingPathComponent("Documents") }
    private var work: URL { root.appendingPathComponent("Work") }
    private var publish: BackupPublishStore { BackupPublishStore(root: root.appendingPathComponent("Publish")) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
        _ = try store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
        install = BackupInstall(deviceId: UUID(), legacyDeviceId: UUID())
    }

    override func tearDown() async throws {
        try? store.close()
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func legacyPackage(device: UUID, account: String? = "alice") throws -> BackupManifest {
        let package = documents.appendingPathComponent("Backups/\(device.uuidString)/\(UUID().uuidString).\(BackupArchive.pathExtension)")
        return try store.makeBackup(at: package, deviceId: device, deviceName: "Old iPhone", appVersion: "1", accountId: account)
    }

    private func migrate(identities: (@Sendable (Int) -> String)? = nil, work: URL? = nil) async -> AppMigrationCoordinator {
        let documents = documents, install = install!
        let calls = Mutex(0)
        let environment: @Sendable () async -> LegacyBackupMigration.Environment? = {
            let call = calls.withLock { value in defer { value += 1 }; return value }
            return .init(documents: documents, identity: identities?(call) ?? "icloud", install: install)
        }
        let migration = LegacyBackupMigration(environment: environment, cloud: cloud, store: publish, work: work ?? self.work, uploadPatience: 0)
        let coordinator = AppMigrationCoordinator(store: AppMigrationStore(root: root.appendingPathComponent("Migrations")), migrations: [migration], canRun: { true })
        await coordinator.resume().value
        return coordinator
    }

    private func library(account: String? = "alice") -> BackupLibrary {
        BackupLibrary(root: BackupLibrary.directory(documents: documents, accountId: account, deviceId: install.deviceId))
    }

    private func legacyDirectory(_ device: UUID) -> URL { documents.appendingPathComponent("Backups/\(device.uuidString)") }

    func testOwnOldBackupsBecomeSnapshotsWithTheirOriginalTimesAndAreRemoved() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        let first = try legacyPackage(device: legacy)
        let second = try legacyPackage(device: legacy)
        let coordinator = await migrate()
        XCTAssertEqual(coordinator.states.first?.phase, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDirectory(legacy).path))
        let snapshots = try library().snapshotPaths().map { try library().snapshot(at: $0) }
        XCTAssertEqual(Set(snapshots.map(\.id)), [first.id, second.id])
        XCTAssertEqual(Set(snapshots.map(\.createdAt)), [first.createdAt, second.createdAt])
        XCTAssertTrue(snapshots.allSatisfy { $0.deviceId == legacy })
        for (index, snapshot) in snapshots.enumerated() {
            let rebuilt = root.appendingPathComponent("rebuilt-\(index)")
            _ = try BackupFiles.rebuild(snapshot, from: library().root, to: rebuilt)
            XCTAssertNoThrow(try BackupArchive.validate(at: rebuilt))
        }
    }

    func testOtherDevicesAreConvertedOnlyAfterTheUserAsks() async throws {
        let other = UUID()
        try legacyPackage(device: other)
        _ = await migrate()
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyDirectory(other).path))
        try publish.requestConversion(of: other)
        _ = await migrate()
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDirectory(other).path))
        XCTAssertEqual(try library().snapshotPaths().count, 1)
        XCTAssertEqual(try publish.requestedConversions(), [])
    }

    func testOldBackupsWithoutAnAccountStayOutOfTheSignedInAccount() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy, account: nil)
        _ = await migrate()
        XCTAssertEqual(try library(account: nil).snapshotPaths().count, 1)
        XCTAssertEqual(try library().snapshotPaths().count, 0)
    }

    func testARetryAfterAFailedDeleteOnlyFinishesTheDelete() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        cloud.failDeletes.withLock { $0 = 1 }
        _ = await migrate()
        XCTAssertEqual(try library().snapshotPaths().count, 1)
        _ = await migrate()
        XCTAssertEqual(try library().snapshotPaths().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDirectory(legacy).path))
    }

    func testUnfinishedUploadsKeepTheSourceAndPublishNothing() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        cloud.pendingUploads.withLock { $0 = true }
        let coordinator = await migrate()
        XCTAssertEqual(coordinator.states.first?.phase, .waiting)
        XCTAssertEqual(try library().snapshotPaths(), [])
        XCTAssertFalse(try publish.migrationProtected().isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: legacyDirectory(legacy).path).count, 1)
    }

    func testADamagedOldBackupIsKeptWhileTheOthersConvert() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        try legacyPackage(device: legacy)
        let damaged = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: legacyDirectory(legacy), includingPropertiesForKeys: nil).first)
        try Data("damaged".utf8).write(to: damaged.appendingPathComponent("ledger.sqlite"))
        let coordinator = await migrate()
        XCTAssertEqual(coordinator.states.first?.phase, .failed)
        XCTAssertEqual(try library().snapshotPaths().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.path))
    }

    private func runAgainNow() throws {
        let store = AppMigrationStore(root: root.appendingPathComponent("Migrations"))
        for file in try FileManager.default.contentsOfDirectory(at: store.root.appendingPathComponent("icloud-file-backup-v1"), includingPropertiesForKeys: nil) {
            var state = try JSONDecoder().decode(AppMigrationState.self, from: Data(contentsOf: file))
            state.nextAttempt = .distantPast
            try store.save(state)
        }
    }

    func testOldBackupsThatAppearAfterFinishingAreConvertedToo() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        _ = await migrate()
        let late = try legacyPackage(device: legacy)
        let coordinator = await migrate()
        XCTAssertEqual(coordinator.states.first?.phase, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyDirectory(legacy).path))
        XCTAssertTrue(try library().snapshotPaths().map { try library().snapshot(at: $0).id }.contains(late.id))
    }

    func testAnICloudSwitchDuringConversionPublishesAndDeletesNothing() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        let coordinator = await migrate(identities: { $0 < 2 ? "icloud" : "someone-else" })
        XCTAssertNotEqual(coordinator.states.first?.phase, .completed)
        XCTAssertEqual(try library().snapshotPaths(), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: legacyDirectory(legacy).path).count, 1)
    }

    func testAnICloudHiccupWaitsInsteadOfFailing() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        cloud.failDownloads.withLock { $0 = 1 }
        let coordinator = await migrate()
        XCTAssertEqual(coordinator.states.first?.phase, .waiting)
        XCTAssertEqual(coordinator.states.first?.waitReason, .iCloud)
        try runAgainNow()
        let again = await migrate()
        XCTAssertEqual(again.states.first?.phase, .completed)
    }

    func testARetryAfterWaitingForUploadOnlyWaitsAgain() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        cloud.pendingUploads.withLock { $0 = true }
        _ = await migrate()
        let downloads = cloud.downloads.withLock { $0 }
        cloud.pendingUploads.withLock { $0 = false }
        try runAgainNow()
        let again = await migrate()
        XCTAssertEqual(again.states.first?.phase, .completed)
        XCTAssertEqual(try library().snapshotPaths().count, 1)
        XCTAssertEqual(cloud.downloads.withLock { $0 }, downloads)
    }

    func testAMissingWorkFolderDoesNotStopConversion() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        let coordinator = await migrate(work: root.appendingPathComponent("Fresh/BackupWork/Migration"))
        XCTAssertEqual(coordinator.states.first?.phase, .completed)
    }

    func testCopiesLeftByAnInterruptedRunAreRemoved() async throws {
        let leftover = work.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data([1]).write(to: leftover.appendingPathComponent("ledger.sqlite"))
        try legacyPackage(device: try XCTUnwrap(install.legacyDeviceId))
        _ = await migrate()
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
    }

    func testAConvertedFileThatWentMissingIsWrittenAgain() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        _ = await migrate()
        let first = try XCTUnwrap(try library().snapshotPaths().first)
        let segment = try XCTUnwrap(try library().snapshot(at: first).segments.first)
        try FileManager.default.removeItem(at: library().root.appendingPathComponent(segment.path))
        let second = try legacyPackage(device: legacy)
        _ = await migrate()
        let snapshot = try XCTUnwrap(try library().snapshotPaths().map { try library().snapshot(at: $0) }.first { $0.id == second.id })
        _ = try BackupFiles.rebuild(snapshot, from: library().root, to: root.appendingPathComponent("rebuilt"))
    }

    // On device, files inside a package report no iCloud status of their own; only the package does.
    func testOldPackagesAreDownloadedWholeNotFileByFile() async throws {
        try legacyPackage(device: try XCTUnwrap(install.legacyDeviceId))
        _ = await migrate()
        let inside = cloud.downloaded.withLock { $0 }.filter { $0.path.contains(".\(BackupArchive.pathExtension)/") }
        XCTAssertEqual(inside, [])
    }

    func testASourceChangedAfterConversionIsNotDeleted() async throws {
        let legacy = try XCTUnwrap(install.legacyDeviceId)
        try legacyPackage(device: legacy)
        cloud.failDeletes.withLock { $0 = 1 }
        _ = await migrate()
        let package = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: legacyDirectory(legacy), includingPropertiesForKeys: nil).first)
        try Data("{}".utf8).write(to: package.appendingPathComponent("manifest.json"))
        _ = await migrate()
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }
}
