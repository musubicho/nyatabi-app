import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func blobNames(_ store: LedgerStore) -> Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: store.blobDirectory.path)) ?? [])
}

@Test func receiptsWithTheSamePagesShareTheirFiles() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let page = ReceiptPage(original: Data([1, 2, 3]), image: Data([4, 5]))
    let first = try store.saveReceipt(ledgerId: ledger.id, pages: [page])
    let second = try store.saveReceipt(ledgerId: ledger.id, pages: [page])
    #expect(blobNames(store) == [BlobStore.hash(page.original), BlobStore.hash(page.image)])
    #expect(try store.receiptImage(id: first.id) == page.original)
    #expect(try store.receiptImages(id: second.id, original: false) == [page.image])
}

@Test func deletingASharedOriginalFreesItForEveryReceiptThatHoldsIt() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let original = Data(count: 30)
    let first = try store.saveReceipt(ledgerId: ledger.id, original: original, image: Data([1]))
    let second = try store.saveReceipt(ledgerId: ledger.id, original: original, image: Data([2]))
    let other = try store.saveReceipt(ledgerId: ledger.id, original: Data(count: 7), image: Data([3]))
    #expect(try store.receiptOriginals().map(\.byteCount).sorted() == [7, 30])
    #expect(store.hasReceiptOriginal(id: second.id))

    try store.deleteReceiptOriginals(ids: [first.id])
    #expect(!store.hasReceiptOriginal(id: first.id))
    #expect(!store.hasReceiptOriginal(id: second.id))
    #expect(try store.receiptOriginals().map(\.id) == [other.id])
    #expect(!blobNames(store).contains(BlobStore.hash(original)))
    #expect(try store.receiptImage(id: first.id, original: false) == Data([1]))
    #expect(try store.receiptImage(id: second.id, original: false) == Data([2]))
    #expect(try store.receiptImage(id: other.id) == Data(count: 7))
}

@Test func unreferencedBlobsAreRemovedWhenTheStoreOpens() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let actor = EntityID()
    let url = directory.appendingPathComponent("ledger.sqlite")
    var store = try LedgerStore.onDisk(at: url, actorId: actor)
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "me")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let stray = try BlobStore(directory: store.blobDirectory).put(Data([9, 9]))
    try store.close()

    store = try LedgerStore.onDisk(at: url, actorId: actor)
    #expect(blobNames(store) == [BlobStore.hash(Data([1])), BlobStore.hash(Data([2]))])
    #expect(!blobNames(store).contains(stray))
    #expect(try store.receiptImage(id: receipt.id) == Data([1]))
}

@Test func receiptFoldersMoveIntoTheBlobStoreOnUpgrade() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let receipts = directory.appendingPathComponent("Receipts"), blobs = directory.appendingPathComponent("Blobs")
    let attachments = directory.appendingPathComponent("Attachments")
    let queue = try DatabaseQueue()
    try Migrations.migrator(attachmentDirectory: attachments).migrate(queue, upTo: "execution-boundary-v1")
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO ledger (id, name, type, defaultCurrency, createdAt, updatedAt, version, createdBy, updatedBy) VALUES (1, 'Trip', 'trip', 'USD', 0, 0, 1, 1, 1);
            INSERT INTO receipt (id, ledgerId, createdAt) VALUES (10, 1, 0), (11, 1, 0), (12, 1, 0);
            INSERT INTO receiptFile (receiptId) VALUES (10), (11);
            """)
    }
    func write(_ bytes: [UInt8], _ path: String) throws {
        let url = receipts.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }
    try write([1], "10/original")
    try write([2], "10/image.jpg")
    try write([3], "10/original-2")
    try write([4], "10/image-2.jpg")
    try write([5], "11/image.jpg")

    let store = try LedgerStore(writer: queue, actorId: EntityID(), receiptDirectory: receipts, attachmentDirectory: attachments, blobDirectory: blobs)
    #expect(try store.receiptImages(id: EntityID(rawValue: 10)) == [Data([1]), Data([3])])
    #expect(try store.receiptImages(id: EntityID(rawValue: 10), original: false) == [Data([2]), Data([4])])
    #expect(try store.receiptImages(id: EntityID(rawValue: 11), original: false) == [Data([5])])
    #expect(!store.hasReceiptOriginal(id: EntityID(rawValue: 11)))
    #expect(try store.receiptImages(id: EntityID(rawValue: 12), original: false).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: receipts.path))
    #expect(try store.writer.read { try !$0.tableExists("receiptFile") })
}

@Test func forgettingAReceiptsFilesLeavesOnlyItsRecord() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let kept = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let forgotten = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([3]))
    try store.forgetReceiptFiles(id: forgotten.id)
    #expect(try store.receiptImages(id: forgotten.id, original: false).isEmpty)
    #expect(!store.hasReceiptOriginal(id: forgotten.id))
    #expect(blobNames(store) == [BlobStore.hash(Data([1])), BlobStore.hash(Data([2]))])
    #expect(try store.receiptImage(id: kept.id) == Data([1]))
    #expect(try store.writer.read { try Receipt.fetchCount($0) } == 2)
}
