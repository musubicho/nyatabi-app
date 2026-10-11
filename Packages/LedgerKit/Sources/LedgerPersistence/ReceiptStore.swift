import Foundation
import GRDB
import LedgerDomain

public struct Receipt: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var createdAt: Date
    public var expenseId: EntityID?
    public var planId: EntityID?
    public var dismissedAt: Date?

    public var isUnprocessed: Bool { expenseId == nil && planId == nil && dismissedAt == nil }

    public static let unprocessedSQL = "expenseId IS NULL AND planId IS NULL AND dismissedAt IS NULL"
    static let payloadReceiptSQL = "COALESCE(json_extract(m.payload, '$.receipt_id'), json_extract(m.payload, '$.payment.receipt_id'))"

    static func pendingCardSQL(_ receiptId: String) -> String {
        """
        FROM message m JOIN agentRun ar ON ar.id = m.agentRunId
        LEFT JOIN receiptInput ri ON ri.messageId = ar.userMessageId
        WHERE (ri.receiptId = \(receiptId) OR \(payloadReceiptSQL) = CAST(\(receiptId) AS TEXT))
            AND m.proposalState = 'pending' AND m.kind IN ('proposal', 'booking')
        """
    }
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
    static let fileNames = Set((1...limit).flatMap { [original($0), image($0)] })

    static func insert(_ db: Database, _ blobs: BlobStore, receiptId: EntityID, page: Int, image: Data, original: Data?) throws {
        let imageHash = try blobs.put(image), originalHash = try original.map { try blobs.put($0) }
        try db.execute(sql: "INSERT INTO receiptPage (receiptId, page, imageHash, imageBytes, originalHash, originalBytes) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [receiptId, page, imageHash, image.count, originalHash, original?.count])
    }
}

public struct ReceiptStatus: FetchableRecord, Sendable {
    public let receipt: Receipt
    public let runId: EntityID?
    public let runStatus: String?
    public let error: String?
    public let hasProposal: Bool
    public init(row: Row) throws {
        receipt = try Receipt(row: row)
        runId = row["runId"]
        runStatus = row["runStatus"]
        error = row["error"]
        hasProposal = row["hasProposal"]
    }
    public var title: String {
        if receipt.expenseId != nil { return String(localized: "Recorded", bundle: .module) }
        if receipt.planId != nil { return String(localized: "Plan updated", bundle: .module) }
        if hasProposal { return String(localized: "Read and waiting for you to confirm", bundle: .module) }
        if runStatus == "running" { return String(localized: "Reading…", bundle: .module) }
        if runStatus == nil { return String(localized: "Waiting to be read", bundle: .module) }
        return String(localized: "Couldn't read it", bundle: .module)
    }

    public func failureDetail(reply: String?) -> String? {
        let code = (error ?? "").lowercased()
        if code == "interrupted" { return String(localized: "Reading was interrupted", bundle: .module) }
        if runStatus == "aborted" || code == "aborted" || code.contains("cancel") { return String(localized: "Reading stopped", bundle: .module) }
        return AgentFailure.known(error) ?? reply
    }
}

extension LedgerStore {
    public static func openReceiptCount(_ db: Database, ledgerId: EntityID) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM receipt WHERE ledgerId = ? AND \(Receipt.unprocessedSQL)", arguments: [ledgerId.description]) ?? 0
    }

    public static func receiptProposal(_ db: Database, receiptId: EntityID) throws -> Message? {
        try Message.fetchOne(db, sql: "SELECT m.* \(Receipt.pendingCardSQL("?1")) ORDER BY m.createdAt DESC, m.rowid DESC LIMIT 1",
                             arguments: [receiptId])
    }

    static func proposalReceipt(_ db: Database, message: Message, receiptId: String?, ledgerId: EntityID) throws -> Receipt? {
        let attached = try Receipt.fetchOne(db, sql: "SELECT receipt.* FROM receipt JOIN receiptInput i ON i.receiptId = receipt.id JOIN agentRun r ON r.userMessageId = i.messageId WHERE r.id = ?", arguments: [message.agentRunId?.description])
        let referenced = try proposalReceipt(db, id: receiptId, conversationId: message.conversationId, ledgerId: ledgerId)
        if let attached, let referenced, attached.id != referenced.id { throw ProposalError.malformed }
        let receipt = attached ?? referenced
        if let receipt, !receipt.isUnprocessed { throw ProposalError.notPending }
        return receipt
    }

    // A model-supplied receipt must belong to both this ledger and this conversation.
    static func proposalReceipt(_ db: Database, id: String?, conversationId: EntityID, ledgerId: EntityID) throws -> Receipt? {
        guard let id else { return nil }
        guard let receiptId = EntityID(id), let receipt = try Receipt.fetchOne(db, sql: """
            SELECT r.* FROM receipt r JOIN receiptInput i ON i.receiptId = r.id
            JOIN message m ON m.id = i.messageId
            WHERE r.id = ? AND r.ledgerId = ? AND m.conversationId = ?
            LIMIT 1
            """, arguments: [receiptId, ledgerId, conversationId]) else { throw ProposalError.malformed }
        guard receipt.isUnprocessed else { throw ProposalError.notPending }
        return receipt
    }

    @discardableResult
    public func saveReceipt(ledgerId: EntityID, original: Data, image: Data) throws -> Receipt {
        try saveReceipt(ledgerId: ledgerId, pages: [ReceiptPage(original: original, image: image)])
    }

    @discardableResult
    public func saveReceipt(ledgerId: EntityID, pages: [ReceiptPage]) throws -> Receipt {
        return try withFiles {
            guard (1...ReceiptPage.limit).contains(pages.count), pages.allSatisfy({ !$0.original.isEmpty && !$0.image.isEmpty }) else { throw AgentStoreError.invalidMessage }
            let receipt = Receipt(id: EntityID(), ledgerId: ledgerId, createdAt: Date())
            let blobs = blobs
            do {
                try syncWrite { db in
                    try Self.requireActiveLedger(db, ledgerId)
                    try receipt.insert(db)
                    for (index, page) in pages.enumerated() {
                        try ReceiptPage.insert(db, blobs, receiptId: receipt.id, page: index + 1, image: page.image, original: page.original)
                    }
                    try SyncLog.touch(db, .receipt, receipt.id)
                }
            } catch {
                try? removeUnreferencedBlobs(pages.flatMap { [BlobStore.hash($0.original), BlobStore.hash($0.image)] })
                throw error
            }
            return receipt
        }
    }

    public func receiptImage(id: EntityID, original: Bool = true, page: Int = 1) throws -> Data {
        guard let hash = try receiptHashes(id: id, original: original).dropFirst(page - 1).first else { throw CocoaError(.fileReadNoSuchFile) }
        return try blobs.data(hash)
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
                let rows = try Row.fetchAll(db, sql: "SELECT imageHash, originalHash FROM receiptPage WHERE receiptId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM receiptPage WHERE receiptId = ?", arguments: [id])
                return rows.flatMap { [$0["imageHash"] as String?, $0["originalHash"] as String?] }.compactMap { $0 }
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
        try ReceiptStatus.fetchAll(db, sql: """
            SELECT receipt.*, r.id AS runId, r.status AS runStatus, r.error,
                EXISTS(SELECT 1 \(Receipt.pendingCardSQL("receipt.id"))) AS hasProposal
            FROM receipt LEFT JOIN agentRun r ON r.id = (
                SELECT ar.id FROM agentRun ar JOIN receiptInput i ON i.messageId = ar.userMessageId
                WHERE i.receiptId = receipt.id ORDER BY ar.rowid DESC LIMIT 1)
            WHERE receipt.ledgerId = ? ORDER BY receipt.createdAt DESC
            """, arguments: [ledgerId.description])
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
