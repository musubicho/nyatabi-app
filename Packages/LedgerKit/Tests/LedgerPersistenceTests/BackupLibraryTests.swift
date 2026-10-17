import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private struct Library {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: LedgerStore
    let ledger: EntityID
    let payer: EntityID
    let library: BackupLibrary
    var deviceId = UUID()
    private var count = 0

    init() throws {
        store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
        let (ledger, me) = try store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
        self.ledger = ledger.id
        payer = me.id
        library = BackupLibrary(root: BackupLibrary.directory(documents: root.appendingPathComponent("Documents"), accountId: "alice", deviceId: UUID()))
    }

    mutating func encode() throws -> EncodedSnapshot {
        count += 1
        let package = root.appendingPathComponent("package-\(count)")
        _ = try store.makeBackup(at: package, deviceId: deviceId, deviceName: "Test iPhone", appVersion: "1", accountId: "alice")
        return try BackupFiles.encode(package: package, into: root.appendingPathComponent("encoded-\(count)"))
    }

    mutating func spend(_ merchant: String, month: Int) throws {
        let date = try #require(ISO8601DateFormatter().date(from: String(format: "2026-%02d-03T12:00:00Z", month)))
        _ = try store.createExpense(ExpenseDraft(ledgerId: ledger, merchant: merchant, occurredAt: date, currency: "JPY",
                                                 lines: [LineDraft(name: merchant, amountMinor: 900, consumers: [ConsumerDraft(payer)])],
                                                 payments: [PaymentDraft(payer, amountMinor: 900)]))
    }

    mutating func backUp() throws -> (path: String, encoded: EncodedSnapshot) {
        let encoded = try encode()
        try library.stage(encoded, known: [])
        return (try library.publish(encoded.snapshot), encoded)
    }
}

private func files(under root: URL) -> Set<String> {
    let items = FileManager.default.enumerator(atPath: root.path)
    var result: Set<String> = []
    while let path = items?.nextObject() as? String {
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path, isDirectory: &directory), !directory.boolValue { result.insert(path) }
    }
    return result
}

@Test func publishingTheSameDataWritesOnlyANewSnapshot() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try fixture.spend("Ramen", month: 9)
    let first = try fixture.backUp()
    let again = try fixture.encode()
    #expect(try fixture.library.stage(again, known: []).isEmpty)
    let second = try fixture.library.publish(again.snapshot)
    #expect(second != first.path)
    #expect(Set(try fixture.library.snapshotPaths()) == [first.path, second])
    #expect(try fixture.library.snapshot(at: second) == again.snapshot)
}

@Test func knownFilesAreNotReadAgain() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    let segment = try #require(first.encoded.snapshot.segments.first)
    try Data(repeating: 0x20, count: Int(segment.size)).write(to: fixture.library.root.appendingPathComponent(segment.path))
    let again = try fixture.encode()
    #expect(throws: BackupError.self) { try fixture.library.stage(again, known: []) }
    #expect(try fixture.library.stage(again, known: Set(again.snapshot.segments.map(\.path) + again.snapshot.media.map(\.path))).isEmpty)
}

@Test func aKnownFileThatWasDeletedIsWrittenAgain() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    let segment = try #require(first.encoded.snapshot.segments.first)
    try FileManager.default.removeItem(at: fixture.library.root.appendingPathComponent(segment.path))
    let again = try fixture.encode()
    let known = Set(again.snapshot.segments.map(\.path) + again.snapshot.media.map(\.path))
    #expect(try fixture.library.stage(again, known: known) == [segment.path])
    _ = try BackupFiles.rebuild(again.snapshot, from: fixture.library.root, to: fixture.root.appendingPathComponent("rebuilt"))
}

@Test func aKnownFileWithTheWrongSizeStopsStaging() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    let segment = try #require(first.encoded.snapshot.segments.first)
    try Data("short".utf8).write(to: fixture.library.root.appendingPathComponent(segment.path))
    let again = try fixture.encode()
    #expect(throws: BackupError.self) { try fixture.library.stage(again, known: Set(again.snapshot.segments.map(\.path))) }
}

@Test func anInterruptedMediaCopyLeavesNothingAtTheFinalPath() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    _ = try fixture.store.saveReceipt(ledgerId: fixture.ledger, pages: [ReceiptPage(original: Data([1, 2, 3]), image: Data([4, 5]))])
    let encoded = try fixture.encode()
    let media = try #require(encoded.snapshot.media.first)
    let source = try #require(encoded.files[media.path])
    try Data(repeating: 9, count: Int(media.size)).write(to: source)
    #expect(throws: BackupError.self) { try fixture.library.stage(encoded, known: []) }
    let directory = fixture.library.root.appendingPathComponent("Media")
    #expect(!FileManager.default.fileExists(atPath: fixture.library.root.appendingPathComponent(media.path).path))
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty)
}

@Test func retentionRemovesLeftoverPartialCopies() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    _ = try fixture.backUp()
    let partial = fixture.library.root.appendingPathComponent("Media/.abc.jpg.\(UUID().uuidString).partial")
    try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([1]).write(to: partial)
    _ = try fixture.library.retain(keep: 7, protected: [])
    #expect(!FileManager.default.fileExists(atPath: partial.path))
}

@Test func encodingKeepsSegmentBytesOnDisk() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let encoded = try fixture.encode()
    for segment in encoded.snapshot.segments {
        let local = try #require(encoded.files[segment.path])
        #expect(local.path.hasPrefix(fixture.root.path))
        #expect(try Data(contentsOf: local).count == Int(segment.size))
    }
}

@Test func retentionKeepsSevenSnapshotsAndEveryFileTheyUse() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    var published: [(path: String, encoded: EncodedSnapshot)] = []
    for month in 1...9 {
        try fixture.spend("Month \(month)", month: month)
        published.append(try fixture.backUp())
    }
    let removed = try fixture.library.retain(keep: 7, protected: [])
    #expect(Set(try fixture.library.snapshotPaths()) == Set(published.suffix(7).map(\.path)))
    #expect(removed.contains(published[0].path) && removed.contains(published[1].path))
    let kept = Set(published.suffix(7).flatMap { $0.encoded.snapshot.segments.map(\.path) + $0.encoded.snapshot.media.map(\.path) })
    let remaining = files(under: fixture.library.root).filter { $0.hasPrefix("Records/") || $0.hasPrefix("Media/") }
    #expect(remaining == kept)
    for (index, item) in published.suffix(7).enumerated() {
        _ = try BackupFiles.rebuild(item.encoded.snapshot, from: fixture.library.root, to: fixture.root.appendingPathComponent("rebuilt-\(index)"))
    }
}

@Test func retentionKeepsFilesAnUnfinishedPublishStillNeeds() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try fixture.spend("Old", month: 1)
    let old = try fixture.backUp()
    try FileManager.default.removeItem(at: fixture.library.root.appendingPathComponent(old.path))
    let protected = Set(old.encoded.snapshot.segments.map(\.path))
    _ = try fixture.library.retain(keep: 7, protected: protected)
    #expect(protected.isSubset(of: files(under: fixture.library.root)))
}

@Test func retentionStopsWhenASnapshotCannotBeRead() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    let orphan = fixture.library.root.appendingPathComponent("Records/ledger/orphan/0000.json")
    try FileManager.default.createDirectory(at: orphan.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: orphan)
    try Data("not json".utf8).write(to: fixture.library.root.appendingPathComponent("Snapshots/20260101T000000Z-broken.json"))
    #expect(throws: (any Error).self) { try fixture.library.retain(keep: 7, protected: []) }
    #expect(FileManager.default.fileExists(atPath: orphan.path))
    #expect(FileManager.default.fileExists(atPath: fixture.library.root.appendingPathComponent(first.path).path))
}

@Test func retentionTreatsEvictedPlaceholdersAsTheFilesTheyStandFor() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    let segment = try #require(first.encoded.snapshot.segments.first)
    let url = fixture.library.root.appendingPathComponent(segment.path)
    let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
    try FileManager.default.moveItem(at: url, to: placeholder)
    let browse = fixture.library.root.appendingPathComponent("Browse/notes.txt")
    try FileManager.default.createDirectory(at: browse.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("keep".utf8).write(to: browse)
    let removed = try fixture.library.retain(keep: 7, protected: [])
    #expect(removed.isEmpty)
    #expect(FileManager.default.fileExists(atPath: placeholder.path))
    #expect(FileManager.default.fileExists(atPath: browse.path))
    #expect(try fixture.library.snapshotPaths() == [first.path])
}

@Test func accountsAndDevicesGetSeparateDirectories() {
    let documents = URL(fileURLWithPath: "/tmp/Documents")
    let device = UUID()
    let alice = BackupLibrary.directory(documents: documents, accountId: "alice", deviceId: device)
    #expect(alice != BackupLibrary.directory(documents: documents, accountId: "bob", deviceId: device))
    #expect(alice != BackupLibrary.directory(documents: documents, accountId: "alice", deviceId: UUID()))
    #expect(alice != BackupLibrary.directory(documents: documents, accountId: nil, deviceId: device))
    #expect(alice.path.hasPrefix("/tmp/Documents/FileBackups/"))
    #expect(!alice.path.contains("alice"))
}

@Test func retentionKeepsSevenSnapshotsForEachSourceDevice() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    var mine: [String] = [], converted: [String] = []
    let other = UUID()
    for month in 1...9 {
        try fixture.spend("Month \(month)", month: month)
        mine.append(try fixture.backUp().path)
        let own = fixture.deviceId
        fixture.deviceId = other
        converted.append(try fixture.backUp().path)
        fixture.deviceId = own
    }
    _ = try fixture.library.retain(keep: 7, protected: [])
    #expect(Set(try fixture.library.snapshotPaths()) == Set(mine.suffix(7) + converted.suffix(7)))
}

@Test func usageCountsSharedFilesOnce() throws {
    var fixture = try Library()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let first = try fixture.backUp()
    try fixture.spend("Ramen", month: 4)
    let second = try fixture.backUp()
    var unique: [String: Int64] = [:]
    for snapshot in [first.encoded.snapshot, second.encoded.snapshot] {
        for segment in snapshot.segments { unique[segment.path] = segment.size }
        for media in snapshot.media { unique[media.path] = media.size }
    }
    #expect(try fixture.library.usage() == unique.values.reduce(0, +))
    #expect(try fixture.library.usage() < first.encoded.snapshot.byteCount + second.encoded.snapshot.byteCount)
}
