import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Synchronization
import Testing

private func backupFixture() throws -> (LedgerStore, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
    return (store, root)
}

private func archive(_ store: LedgerStore, at url: URL) throws -> BackupManifest {
    try store.makeBackup(at: url, deviceId: UUID(), deviceName: "Test iPhone", appVersion: "1", accountId: "alice")
}

@Test func backupRestoresLocalDataAndPhotosWithoutRestoringExecutionOrEntitlements() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "Alice")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: [ReceiptPage(original: Data([1, 2, 3]), image: Data([4, 5])), ReceiptPage(original: Data([6]), image: Data([9]))])
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Keep this", images: [AgentImage(mimeType: "image/jpeg", data: Data([7, 8]))])
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    try store.markShared(ledgerId: ledger.id)
    let actions = try store.pendingActions(ledgerId: ledger.id, limit: 100)
    try store.markUploaded(actions.enumerated().map { ($0.element.id, Int64($0.offset + 1)) })
    let revision = try store.backupRevision()
    let path = root.appendingPathComponent("test.nyatabi-backup")
    let manifest = try archive(store, at: path)
    #expect(manifest.revision == revision)
    #expect(try store.hasProAccess())
    let actor = EntityID()
    let restored = root.appendingPathComponent("restored")
    _ = try BackupArchive.prepareRestore(from: path, to: restored, accountId: "alice", actorId: actor)
    let copy = try LedgerStore.onDisk(at: restored.appendingPathComponent("ledger.sqlite"), actorId: actor)
    #expect(try copy.receiptImage(id: receipt.id) == Data([1, 2, 3]))
    #expect(try copy.receiptImages(id: receipt.id, original: false) == [Data([4, 5]), Data([9])])
    #expect(try copy.messagePhotos(messageId: run.run.userMessageId).first?.data == Data([7, 8]))
    #expect(try !copy.hasProAccess())
    #expect(try copy.profile()?.displayName == "Alice")
    #expect(try copy.backupRecoveryPending())
    #expect(throws: BackupError.self) { try copy.finishBackupRecovery(accountId: "bob") }
    #expect(try copy.backupRecoveryPending())
    _ = try copy.finishBackupRecovery(accountId: "alice")
    #expect(try !copy.backupRecoveryPending())
    let retained = try copy.pendingActions(ledgerId: ledger.id, limit: 100)
    for original in actions {
        #expect(retained.contains { $0.id == original.id && $0.actorId == original.actorId && $0.payload == original.payload })
    }
    #expect(try copy.writer.read { try String.fetchOne($0, sql: "SELECT status FROM agentRun WHERE id = ?", arguments: [run.run.id]) } == "interrupted")
    #expect(try store.writer.read { try String.fetchOne($0, sql: "SELECT status FROM agentRun WHERE id = ?", arguments: [run.run.id]) } == "running")
    #expect(throws: BackupError.self) {
        try BackupArchive.prepareRestore(from: path, to: root.appendingPathComponent("wrong-account"), accountId: "bob", actorId: actor)
    }
}

@Test func backupExplainsEvictedCloudPhotosButRefusesMissingLocalOnlyPhotos() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let cloud = try store.openCloudConversation(scope: .home)
    let remote = try store.appendCloudUserMessage(conversationId: cloud.id, text: "Remote", images: [.init(mimeType: "image/jpeg", data: Data([1]))])
    try store.startCloudRun(conversationId: cloud.id, userMessageId: remote.id, runId: EntityID())
    try store.clearCloudPhotoFiles()
    let manifest = try archive(store, at: root.appendingPathComponent("cloud.nyatabi-backup"))
    #expect(manifest.missingCloudImages == 1)
    let unsent = try store.appendCloudUserMessage(conversationId: cloud.id, text: "Unsent", images: [.init(mimeType: "image/jpeg", data: Data([2]))])
    let photo = try #require(try store.messagePhotos(messageId: unsent.id).first)
    try FileManager.default.removeItem(at: store.attachmentDirectory.appendingPathComponent(photo.id.description))
    #expect(throws: BackupError.self) { try archive(store, at: root.appendingPathComponent("incomplete.nyatabi-backup")) }
}

@Test func backupSucceedsWhenTheDataDirectoryIsReachedThroughASymlink() throws {
    // iOS app containers live under /var, a symlink to /private/var; enumerators return the resolved path.
    let real = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let alias = FileManager.default.temporaryDirectory.appendingPathComponent("alias-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
    defer { try? FileManager.default.removeItem(at: alias); try? FileManager.default.removeItem(at: real) }
    let store = try LedgerStore.onDisk(at: alias.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "Alice")
    _ = try store.saveReceipt(ledgerId: ledger.id, pages: [ReceiptPage(original: Data([1]), image: Data([2]))])
    let package = alias.appendingPathComponent("work/test.nyatabi-backup")
    try FileManager.default.createDirectory(at: package.deletingLastPathComponent(), withIntermediateDirectories: true)
    let manifest = try archive(store, at: package)
    #expect(try BackupArchive.validate(at: package) == manifest)
}

@Test func backupRejectsTamperingTraversalSymlinksAndMissingDeclaredFiles() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try store.createLedger(name: "Safe", currency: "USD", myName: "Alice")
    let package = root.appendingPathComponent("safe.nyatabi-backup")
    let manifest = try archive(store, at: package)
    let outside = root.appendingPathComponent("do-not-touch")
    try Data([1]).write(to: outside)
    for attack in ["path", "hash", "symlink", "missing", "version"] {
        let candidate = root.appendingPathComponent(attack)
        try FileManager.default.copyItem(at: package, to: candidate)
        var changed = manifest
        switch attack {
        case "path": changed.files[0].path = "../do-not-touch"
        case "hash": changed.files[0].sha256 = String(repeating: "0", count: 64)
        case "version": changed.format = 999
        case "symlink":
            try FileManager.default.createSymbolicLink(at: candidate.appendingPathComponent("link"), withDestinationURL: outside)
        default: try FileManager.default.removeItem(at: candidate.appendingPathComponent("ledger.sqlite"))
        }
        try JSONEncoder().encode(changed).write(to: candidate.appendingPathComponent("manifest.json"))
        #expect(throws: (any Error).self) { try BackupArchive.prepareRestore(from: candidate, to: root.appendingPathComponent("rejected"), accountId: "alice", actorId: EntityID()) }
        #expect(try Data(contentsOf: outside) == Data([1]))
        #expect(try store.writer.read { try Ledger.fetchCount($0) } == 1)
    }
}

@Test func datasetSwitchRecoversInterruptedInstallAndRetainsThePreviousWholeDataset() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Before", currency: "USD", myName: "Alice")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([5]), image: Data([6]))
    let live = root.appendingPathComponent("live")
    let dataset = BackupDataset(root: live)
    let package = root.appendingPathComponent("copy.nyatabi-backup")
    _ = try archive(store, at: package)
    let staged = root.appendingPathComponent("staged")
    _ = try BackupArchive.prepareRestore(from: package, to: staged, accountId: "alice", actorId: store.actorId)
    try store.close()
    #expect(throws: (any Error).self) { try store.createLedger(name: "Stale writer", currency: "USD", myName: "Alice") }
    #expect(throws: BackupError.self) { try store.saveReceipt(ledgerId: ledger.id, original: Data([9]), image: Data([9])) }
    try dataset.install(prepared: staged)
    #expect(try dataset.currentDirectory() != live)
    try dataset.recoverInterruptedRestore()
    #expect(try dataset.currentDirectory() == live)
    let old = try LedgerStore.onDisk(at: live.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
    #expect(try old.receiptImage(id: receipt.id) == Data([5]))
    try old.close()
    _ = try BackupArchive.prepareRestore(from: package, to: staged, accountId: "alice", actorId: EntityID())
    try dataset.install(prepared: staged)
    let installed = try dataset.currentDirectory()
    let replacement = try LedgerStore.onDisk(at: installed.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
    #expect(try replacement.receiptImage(id: receipt.id, original: false) == Data([6]))
    try dataset.commit()
    try dataset.recoverInterruptedRestore()
    try dataset.pruneOrphans()
    #expect(try dataset.currentDirectory() == installed)
    #expect(FileManager.default.fileExists(atPath: live.appendingPathComponent("ledger.sqlite").path))
}

@Test func backupRevisionTracksUserDataAndFilesButNotRelayReceipts() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "Alice")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let revision = try store.backupRevision()
    try store.markShared(ledgerId: ledger.id)
    try store.prepareSync(ledgerId: ledger.id, generation: "new-replica", shared: true)
    try store.markUploaded(store.pendingActions(ledgerId: ledger.id, limit: 100).enumerated().map { ($0.element.id, Int64($0.offset + 1)) })
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    try store.writer.write { try $0.execute(sql: "UPDATE ledger SET name = name") }
    #expect(try store.backupRevision() == revision)
    try store.deleteReceiptOriginals(ids: [receipt.id])
    #expect(try store.backupRevision() > revision)
}

@Test func concurrentReceiptWritesAndBackupsAlwaysProduceCompletePackages() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Concurrent", currency: "USD", myName: "Alice")
    let failures = Mutex<[String]>([])
    DispatchQueue.concurrentPerform(iterations: 8) { index in
        do {
            if index.isMultiple(of: 2) {
                _ = try store.saveReceipt(ledgerId: ledger.id, original: Data(repeating: UInt8(index), count: 500), image: Data([1]))
            } else {
                let url = root.appendingPathComponent("\(index).nyatabi-backup")
                _ = try archive(store, at: url)
                _ = try BackupArchive.validate(at: url)
            }
        } catch { failures.withLock { $0.append(error.localizedDescription) } }
    }
    #expect(failures.withLock { $0.isEmpty })
}

@Test func automaticBackupWaitsForChangedDataAndRetentionKeepsOtherDevices() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try archive(store, at: root.appendingPathComponent("policy.nyatabi-backup"))
    #expect(BackupArchive.automaticBackupIsDue(last: nil, revision: first.revision))
    #expect(!BackupArchive.automaticBackupIsDue(last: first, revision: first.revision, now: first.createdAt.addingTimeInterval(172_800)))
    #expect(!BackupArchive.automaticBackupIsDue(last: first, revision: first.revision + 1, now: first.createdAt.addingTimeInterval(86_399)))
    #expect(BackupArchive.automaticBackupIsDue(last: first, revision: first.revision + 1, now: first.createdAt.addingTimeInterval(86_400)))
    #expect(BackupArchive.automaticBackupIsDue(last: first, revision: nil, now: first.createdAt.addingTimeInterval(86_400)))
    let successful = (0..<9).map { index in
        var value = first
        value.id = UUID()
        value.createdAt = first.createdAt.addingTimeInterval(Double(index))
        return value
    }
    var other = first
    other.id = UUID()
    other.deviceId = UUID()
    #expect(BackupArchive.excessBackups(Array(successful.prefix(7)) + [other], deviceId: first.deviceId).isEmpty)
    #expect(Set(BackupArchive.excessBackups(successful + [other], deviceId: first.deviceId)) == Set(successful.prefix(2).map(\.id)))
    #expect(throws: BackupError.self) { try BackupArchive.requireSpace(at: root, bytes: .max) }
}

@Test func receiptProvenanceDistinguishesRemoteMetadataFromLostLocalPhotos() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Receipts", currency: "USD", myName: "Alice")
    let remoteId = EntityID()
    try store.writer.write { db in
        try db.execute(sql: "INSERT INTO receipt (id, ledgerId, createdAt) VALUES (?, ?, ?)", arguments: [remoteId, ledger.id, Date()])
    }
    let local = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let complete = try archive(store, at: root.appendingPathComponent("complete.nyatabi-backup"))
    #expect(complete.omittedFiles.isEmpty)
    #expect(complete.files.map(\.path).filter { $0.hasPrefix("Blobs/") } == [Data([1]), Data([2])].map { "Blobs/\(BlobStore.hash($0))" }.sorted())
    try store.deleteReceiptOriginals(ids: [local.id])
    _ = try archive(store, at: root.appendingPathComponent("no-original.nyatabi-backup"))
    try FileManager.default.removeItem(at: store.blobDirectory.appendingPathComponent(BlobStore.hash(Data([2]))))
    #expect(throws: BackupError.self) { try archive(store, at: root.appendingPathComponent("lost-local.nyatabi-backup")) }
}

@Test func backupsMadeBeforeTheBlobStoreStillRestoreTheirReceipts() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = root.appendingPathComponent("old.nyatabi-backup"), actor = EntityID()
    try FileManager.default.createDirectory(at: package.appendingPathComponent("Receipts/10"), withIntermediateDirectories: true)
    try Data([1, 2]).write(to: package.appendingPathComponent("Receipts/10/original"))
    try Data([3]).write(to: package.appendingPathComponent("Receipts/10/image.jpg"))
    let queue = try DatabaseQueue(path: package.appendingPathComponent("ledger.sqlite").path)
    try Migrations.migrator(attachmentDirectory: package.appendingPathComponent("Attachments")).migrate(queue, upTo: "execution-boundary-v1")
    let migrations = try queue.write { db in
        try db.execute(sql: """
            INSERT INTO ledger (id, name, type, defaultCurrency, createdAt, updatedAt, version, createdBy, updatedBy) VALUES (1, 'Trip', 'trip', 'USD', 0, 0, 1, 1, 1);
            INSERT INTO receipt (id, ledgerId, createdAt) VALUES (10, 1, 0);
            INSERT INTO receiptFile (receiptId) VALUES (10);
            """)
        return try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier")
    }
    try queue.close()
    let files = try ["Receipts/10/image.jpg", "Receipts/10/original", "ledger.sqlite"].map { path in
        BackupManifest.File(path: path, size: try BackupArchive.size(package.appendingPathComponent(path)), sha256: try BackupArchive.digest(package.appendingPathComponent(path)))
    }
    let manifest = BackupManifest(id: UUID(), createdAt: Date(), appVersion: "1", deviceId: UUID(), deviceName: "Old iPhone", actorId: actor.description,
                                  accountId: "alice", migrations: migrations, revision: 0, ledgerCount: 1, expenseCount: 0, missingCloudImages: 0, omittedFiles: [], files: files)
    try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))

    let restored = root.appendingPathComponent("restored")
    _ = try BackupArchive.prepareRestore(from: package, to: restored, accountId: "alice", actorId: actor)
    let copy = try LedgerStore.onDisk(at: restored.appendingPathComponent("ledger.sqlite"), actorId: actor)
    #expect(try copy.receiptImage(id: EntityID(rawValue: 10)) == Data([1, 2]))
    #expect(try copy.receiptImage(id: EntityID(rawValue: 10), original: false) == Data([3]))
    #expect(!FileManager.default.fileExists(atPath: restored.appendingPathComponent("Receipts").path))
}

@Test func theLegacyLayoutIsClearedWithItsBlobsOnceTwoDatasetsExist() throws {
    let (store, root) = try backupFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let (ledger, _) = try store.createLedger(name: "Before", currency: "USD", myName: "Alice")
    try store.saveReceipt(ledgerId: ledger.id, original: Data([5]), image: Data([6]))
    let live = root.appendingPathComponent("live"), dataset = BackupDataset(root: live)
    let package = root.appendingPathComponent("copy.nyatabi-backup"), staged = root.appendingPathComponent("staged")
    _ = try archive(store, at: package)
    try store.close()
    for _ in 1...2 {
        _ = try BackupArchive.prepareRestore(from: package, to: staged, accountId: "alice", actorId: EntityID())
        try dataset.install(prepared: staged)
        try dataset.commit()
    }
    #expect(FileManager.default.fileExists(atPath: live.appendingPathComponent("Blobs").path))
    try dataset.pruneOrphans()
    #expect(!FileManager.default.fileExists(atPath: live.appendingPathComponent("ledger.sqlite").path))
    #expect(!FileManager.default.fileExists(atPath: live.appendingPathComponent("Blobs").path))
}
