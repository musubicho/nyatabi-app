import Foundation
import LedgerPersistence
import Synchronization
import XCTest
@testable import Nyatabi

final class BackupInstallTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    func testInstallKeepsItsDeviceAndRemembersTheLegacyOne() throws {
        let legacy = UUID()
        defaults.set(legacy.uuidString, forKey: "backup.deviceId")
        let first = try BackupInstall.current(root: root, defaults: defaults)
        XCTAssertNotEqual(first.deviceId, legacy)
        XCTAssertEqual(first.legacyDeviceId, legacy)
        XCTAssertEqual(try BackupInstall.current(root: root, defaults: defaults), first)
        let values = try BackupInstall.url(root: root).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testLaunchesThatAskAtTheSameTimeGetTheSameDevice() {
        let root = root!, suite = suite
        let ids = Mutex(Set<UUID>())
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            if let install = try? BackupInstall.current(root: root, defaults: UserDefaults(suiteName: suite)!) {
                ids.withLock { _ = $0.insert(install.deviceId) }
            }
        }
        XCTAssertEqual(ids.withLock { $0.count }, 1)
    }

    func testACopiedInstallWithoutTheMarkerGetsItsOwnDevice() throws {
        let first = try BackupInstall.current(root: root, defaults: defaults)
        try FileManager.default.removeItem(at: BackupInstall.url(root: root))
        XCTAssertNotEqual(try BackupInstall.current(root: root, defaults: defaults).deviceId, first.deviceId)
    }

    func testPublishRecordSurvivesARelaunchUntilCleared() throws {
        let store = BackupPublishStore(root: root)
        XCTAssertNil(try store.pending())
        let pending = BackupPending(library: "Documents/FileBackups/a/b", snapshotId: UUID(), snapshotPath: nil, protected: ["Records/x.json"],
                                    awaiting: ["Records/x.json"], identity: "id", account: "alice", dataset: "/data", revision: 3, summary: nil)
        try store.save(pending)
        XCTAssertEqual(try BackupPublishStore(root: root).pending(), pending)
        try store.clear()
        XCTAssertNil(try store.pending())
    }

    func testKnownFilesAreKeptPerLibrary() throws {
        let store = BackupPublishStore(root: root)
        try store.addKnown(["Records/a.json"], library: "one", identity: "icloud")
        try store.addKnown(["Media/b.jpg"], library: "one", identity: "icloud")
        try store.addKnown(["Records/c.json"], library: "two", identity: "icloud")
        XCTAssertEqual(try store.known(library: "one", identity: "icloud"), ["Records/a.json", "Media/b.jpg"])
        try store.removeKnown(["Records/a.json"], library: "one", identity: "icloud")
        XCTAssertEqual(try store.known(library: "one", identity: "icloud"), ["Media/b.jpg"])
        XCTAssertEqual(try store.known(library: "two", identity: "icloud"), ["Records/c.json"])
    }

    func testKnownFilesAreKeptPerICloudAccount() throws {
        let store = BackupPublishStore(root: root)
        try store.addKnown(["Records/a.json"], library: "same", identity: "first")
        XCTAssertEqual(try store.known(library: "same", identity: "second"), [])
    }

    func testAPublishInterruptedBeforeStagingFinishedIsDroppedOnLaunch() throws {
        let store = BackupPublishStore(root: root)
        var pending = BackupPending(library: "Documents/FileBackups/a/b", snapshotId: UUID(), snapshotPath: nil, protected: ["Records/x.json"],
                                    awaiting: ["Records/x.json"], identity: "id", account: nil, dataset: "/data", revision: 1, summary: nil)
        try store.save(pending)
        XCTAssertNil(try store.resumablePending())
        XCTAssertNil(try store.pending())
        pending.staged = true
        try store.save(pending)
        XCTAssertEqual(try store.resumablePending(), pending)
    }

    func testAStagedFileThatDisappearedIsReportedAsMissing() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertThrowsError(try BackupCloudFiles.notUploaded(root, paths: ["Records/gone.json"])) { error in
            XCTAssertEqual(error as? BackupCloudError, .missing)
        }
    }
}
