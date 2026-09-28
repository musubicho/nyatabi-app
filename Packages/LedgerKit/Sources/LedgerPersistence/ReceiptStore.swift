import Foundation
import GRDB

public struct Receipt: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    public var id: UUID
    public var ledgerId: UUID
    public var createdAt: Date
    public var expenseId: UUID?
    public static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
}

public struct ReceiptStatus: FetchableRecord, Sendable {
    public let receipt: Receipt
    public let runId: UUID?
    public let runStatus: String?
    public let error: String?
    public let hasProposal: Bool
    public init(row: Row) throws {
        receipt = try Receipt(row: row)
        runId = (row["runId"] as String?).flatMap(UUID.init(uuidString:))
        runStatus = row["runStatus"]
        error = row["error"]
        hasProposal = row["hasProposal"]
    }
    public var title: String {
        if receipt.expenseId != nil { return "已入账" }
        if hasProposal { return "待确认入账" }
        if runStatus == "running" { return "正在识别" }
        if runStatus == nil { return "待识别" }
        return "待重试 · 查看识别结果"
    }
}

extension LedgerStore {
    @discardableResult
    public func saveReceipt(ledgerId: UUID, original: Data, image: Data) throws -> Receipt {
        guard !original.isEmpty, !image.isEmpty else { throw AgentStoreError.invalidMessage }
        let receipt = Receipt(id: UUID(), ledgerId: ledgerId, createdAt: Date())
        let directory = receiptDirectory.appendingPathComponent(receipt.id.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try original.write(to: directory.appendingPathComponent("original"), options: .atomic)
            try image.write(to: directory.appendingPathComponent("image.jpg"), options: .atomic)
            try syncWrite { db in
                try Self.requireActiveLedger(db, ledgerId)
                try receipt.insert(db)
                try SyncLog.touch(db, .receipt, receipt.id)
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return receipt
    }

    public func receiptImage(id: UUID, original: Bool = true) throws -> Data {
        try Data(contentsOf: receiptDirectory.appendingPathComponent(id.uuidString).appendingPathComponent(original ? "original" : "image.jpg"))
    }

    public static func receipts(_ db: Database, ledgerId: UUID) throws -> [ReceiptStatus] {
        try ReceiptStatus.fetchAll(db, sql: """
            SELECT receipt.*, r.id AS runId, r.status AS runStatus, r.error,
                EXISTS(SELECT 1 FROM message m JOIN agentRun ar ON ar.id = m.agentRunId
                    JOIN receiptInput ri ON ri.messageId = ar.userMessageId
                    WHERE ri.receiptId = receipt.id AND m.proposalState = 'pending') AS hasProposal
            FROM receipt LEFT JOIN agentRun r ON r.id = (
                SELECT ar.id FROM agentRun ar JOIN receiptInput i ON i.messageId = ar.userMessageId
                WHERE i.receiptId = receipt.id ORDER BY ar.rowid DESC LIMIT 1)
            WHERE receipt.ledgerId = ? ORDER BY receipt.createdAt DESC
            """, arguments: [ledgerId.uuidString])
    }

    public func expenseReceipts(expenseId: UUID) throws -> [Receipt] {
        try writer.read { try Receipt.filter(Column("expenseId") == expenseId.uuidString).fetchAll($0) }
    }
}
