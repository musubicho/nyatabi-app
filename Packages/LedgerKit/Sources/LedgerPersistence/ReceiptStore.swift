import Foundation
import GRDB
import LedgerDomain

public struct Receipt: Codable, FetchableRecord, PersistableRecord, TableRecord, Identifiable, Sendable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var createdAt: Date
    public var expenseId: EntityID?
    public var planId: EntityID?
    public var dismissedAt: Date?
    public var thumbhash: String?

    public var isUnprocessed: Bool { expenseId == nil && planId == nil && dismissedAt == nil }

    static let reading = hasOne(ReceiptReading.self, using: ForeignKey(["receiptId"]))

    public static let unprocessedSQL = "expenseId IS NULL AND planId IS NULL AND dismissedAt IS NULL"
}

public struct ReceiptReading: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "receiptReading"

    public enum Status: String, Codable, Sendable { case running, ready, failed }

    public var receiptId: EntityID
    public var status: Status
    public var draft: String?
    public var error: String?
    public var reply: String?
    public var note: String
    public var updatedAt: Date
}

public struct ReceiptPage: Sendable {
    public static let limit = 4
    public var original: Data
    public var image: Data
    public init(original: Data, image: Data) {
        self.original = original
        self.image = image
    }

    static func original(_ page: Int) -> String { page == 1 ? "original" : "original-\(page)" }
    static func image(_ page: Int) -> String { page == 1 ? "image.jpg" : "image-\(page).jpg" }
    static func thumbnail(_ page: Int) -> String { page == 1 ? "thumb.jpg" : "thumb-\(page).jpg" }
    static let fileNames = Set((1...limit).flatMap { [original($0), image($0), thumbnail($0)] })

    static func insert(_ db: Database, _ blobs: BlobStore, receiptId: EntityID, page: Int, image: Data, original: Data?, thumbnail: Data? = nil) throws {
        let imageHash = try blobs.put(image), originalHash = try original.map { try blobs.put($0) }, thumbnailHash = try thumbnail.map { try blobs.put($0) }
        try db.execute(sql: "INSERT INTO receiptPage (receiptId, page, imageHash, imageBytes, originalHash, originalBytes) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [receiptId, page, imageHash, image.count, originalHash, original?.count])
        // receipt-blobs-v1 inserts pages before receipt-page-thumbnail-v1 adds the column.
        if let thumbnailHash {
            try db.execute(sql: "UPDATE receiptPage SET thumbnailHash = ? WHERE receiptId = ? AND page = ?", arguments: [thumbnailHash, receiptId, page])
        }
    }
}

public struct ReceiptStatus: FetchableRecord, Sendable {
    public let receipt: Receipt
    public let reading: ReceiptReading?
    public init(row: Row) throws {
        receipt = try Receipt(row: row)
        reading = try row.scopes["reading"].flatMap { $0["receiptId"] == nil ? nil : try ReceiptReading(row: $0) }
    }

    public var hasProposal: Bool { reading?.status == .ready }

    public var title: String {
        if receipt.expenseId != nil { return String(localized: "Recorded", bundle: .module) }
        if receipt.planId != nil { return String(localized: "Plan updated", bundle: .module) }
        switch reading?.status {
        case .ready: return String(localized: "Read and waiting for you to confirm", bundle: .module)
        case .running: return String(localized: "Reading…", bundle: .module)
        case nil: return String(localized: "Waiting to be read", bundle: .module)
        case .failed: return String(localized: "Couldn't read it", bundle: .module)
        }
    }

    public var failureDetail: String? {
        let code = (reading?.error ?? "").lowercased()
        if code == "interrupted" { return String(localized: "Reading was interrupted", bundle: .module) }
        if code == "aborted" || code.contains("cancel") { return String(localized: "Reading stopped", bundle: .module) }
        return AgentFailure.known(reading?.error) ?? reading?.reply
    }
}

extension LedgerStore {
    public static func openReceiptCount(_ db: Database, ledgerId: EntityID) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM receipt WHERE ledgerId = ? AND \(Receipt.unprocessedSQL)", arguments: [ledgerId.description]) ?? 0
    }

    public static func receiptReading(_ db: Database, receiptId: EntityID) throws -> ReceiptReading? {
        try ReceiptReading.fetchOne(db, key: receiptId.description)
    }

    public func beginReceiptReading(id: EntityID, note: String = "") throws {
        try writer.write { db in
            guard let receipt = try Receipt.fetchOne(db, key: id.description), receipt.isUnprocessed,
                  try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM receiptPage WHERE receiptId = ?)", arguments: [id]) == true else { throw AgentStoreError.invalidMessage(.receiptNotReadable) }
            try Self.requireActiveLedger(db, receipt.ledgerId)
            guard try Self.receiptReading(db, receiptId: id)?.status != .running else { throw AgentStoreError.busy(.receiptReading) }
            try ReceiptReading(receiptId: id, status: .running, note: note, updatedAt: Date()).save(db)
        }
    }

    public func finishReceiptReading(id: EntityID, draft: String) throws {
        try settleReceiptReading(id) { reading in
            if (try? ExpenseProposal.decode(draft)) == nil {
                reading.status = .failed
                reading.error = "invalidResponse"
            } else {
                reading.status = .ready
                reading.draft = draft
            }
        }
    }

    public func failReceiptReading(id: EntityID, error: String?, reply: String? = nil) throws {
        try settleReceiptReading(id) { reading in
            reading.status = .failed
            reading.error = error
            reading.reply = reply
        }
    }

    // A reading that was discarded or restarted while its request was in flight keeps the newer state.
    private func settleReceiptReading(_ id: EntityID, _ change: (inout ReceiptReading) -> Void) throws {
        try writer.write { db in
            guard var reading = try Self.receiptReading(db, receiptId: id), reading.status == .running else { return }
            change(&reading)
            reading.updatedAt = Date()
            try reading.update(db)
        }
    }

    static func interruptReceiptReadings(_ db: Database) throws {
        try db.execute(sql: "UPDATE receiptReading SET status = 'failed', error = 'interrupted', updatedAt = ? WHERE status = 'running'", arguments: [Date()])
    }

    @discardableResult
    public func saveReceipt(ledgerId: EntityID, original: Data, image: Data) throws -> Receipt {
        try saveReceipt(ledgerId: ledgerId, pages: [ReceiptPage(original: original, image: image)])
    }

    @discardableResult
    public func saveReceipt(ledgerId: EntityID, pages: [ReceiptPage]) throws -> Receipt {
        return try withFiles {
            guard (1...ReceiptPage.limit).contains(pages.count), pages.allSatisfy({ !$0.original.isEmpty && !$0.image.isEmpty }) else { throw AgentStoreError.invalidMessage(.receiptPages) }
            let variants = pages.map { ImageVariants.make(original: $0.image) }
            let receipt = Receipt(id: EntityID(), ledgerId: ledgerId, createdAt: Date(), thumbhash: variants.first??.thumbhash)
            let blobs = blobs
            do {
                try syncWrite { db in
                    try Self.requireActiveLedger(db, ledgerId)
                    try receipt.insert(db)
                    for (index, page) in pages.enumerated() {
                        try ReceiptPage.insert(db, blobs, receiptId: receipt.id, page: index + 1, image: page.image, original: page.original, thumbnail: variants[index]?.thumbnail)
                    }
                    try SyncLog.touch(db, .receipt, receipt.id)
                }
            } catch {
                try? removeUnreferencedBlobs(pages.flatMap { [BlobStore.hash($0.original), BlobStore.hash($0.image)] } + variants.compactMap { $0.map { BlobStore.hash($0.thumbnail) } })
                throw error
            }
            return receipt
        }
    }

    public func receiptImage(id: EntityID, original: Bool = true, page: Int = 1) throws -> Data {
        guard let hash = try receiptHashes(id: id, original: original).dropFirst(page - 1).first else { throw CocoaError(.fileReadNoSuchFile) }
        return try blobs.data(hash)
    }

    public func receiptThumbnails(id: EntityID) throws -> [Data] {
        let hashes = try writer.read { db in
            try Optional<String>.fetchAll(db, sql: "SELECT thumbnailHash FROM receiptPage WHERE receiptId = ? ORDER BY page", arguments: [id])
        }
        guard !hashes.isEmpty, hashes.allSatisfy({ $0 != nil }) else { throw CocoaError(.fileReadNoSuchFile) }
        return try hashes.compactMap { $0 }.map { try blobs.data($0) }
    }

    public func receiptImages(id: EntityID, original: Bool = true) throws -> [Data] {
        try receiptHashes(id: id, original: original).map { try blobs.data($0) }
    }

    public func hasReceiptOriginal(id: EntityID) -> Bool {
        guard let hash = try? receiptHashes(id: id, original: true).first else { return false }
        return blobs.exists(hash)
    }

    public func forgetReceiptFiles(id: EntityID) throws {
        try withFiles {
            let hashes = try writer.write { db in
                let rows = try Row.fetchAll(db, sql: "SELECT imageHash, originalHash, thumbnailHash FROM receiptPage WHERE receiptId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM receiptPage WHERE receiptId = ?", arguments: [id])
                return rows.flatMap { [$0["imageHash"] as String?, $0["originalHash"] as String?, $0["thumbnailHash"] as String?] }.compactMap { $0 }
            }
            try removeUnreferencedBlobs(hashes)
        }
    }

    private func receiptHashes(id: EntityID, original: Bool) throws -> [String] {
        let hashes = try writer.read { db in
            try Optional<String>.fetchAll(db, sql: "SELECT \(original ? "originalHash" : "imageHash") FROM receiptPage WHERE receiptId = ? ORDER BY page", arguments: [id])
        }
        guard hashes.allSatisfy({ $0 != nil }) else { throw CocoaError(.fileReadNoSuchFile) }
        return hashes.compactMap { $0 }
    }

    public static func receipts(_ db: Database, ledgerId: EntityID) throws -> [ReceiptStatus] {
        let request = Receipt.filter(Column("ledgerId") == ledgerId.description).order(Column("createdAt").desc)
            .including(optional: Receipt.reading.forKey("reading"))
        return try ReceiptStatus.fetchAll(db, request)
    }

    public func dismissReceipt(id: EntityID) throws {
        try setReceiptDismissed(id: id, at: Date())
    }

    public func restoreReceipt(id: EntityID) throws {
        try setReceiptDismissed(id: id, at: nil)
    }

    private func setReceiptDismissed(id: EntityID, at date: Date?) throws {
        try syncWrite { db in
            guard let receipt = try Receipt.fetchOne(db, key: id.description), receipt.expenseId == nil, receipt.planId == nil else { return }
            try db.execute(sql: "UPDATE receipt SET dismissedAt = ? WHERE id = ?", arguments: [date, id.description])
            try SyncLog.touch(db, .receipt, id)
        }
    }

    public func expenseReceipts(expenseId: EntityID) throws -> [Receipt] {
        try writer.read { try Receipt.filter(Column("expenseId") == expenseId.description).fetchAll($0) }
    }
}
