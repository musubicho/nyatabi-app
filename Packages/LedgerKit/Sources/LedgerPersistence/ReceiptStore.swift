import Foundation
import GRDB
import LedgerDomain

public struct Receipt: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var createdAt: Date
    public var expenseId: EntityID?
    public var planId: EntityID?

    public var isUnprocessed: Bool { expenseId == nil && planId == nil }

    public static let unprocessedSQL = "expenseId IS NULL AND planId IS NULL"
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
        if receipt.expenseId != nil { return "已入账" }
        if receipt.planId != nil { return "已更新行程" }
        if hasProposal { return "识别好了，等你确认" }
        if runStatus == "running" { return "正在识别…" }
        if runStatus == nil { return "待识别" }
        return "没认出来"
    }

    public func failureDetail(reply: String?) -> String? {
        let code = (error ?? "").lowercased()
        if code == "interrupted" { return "识别被打断了" }
        if runStatus == "aborted" || code == "aborted" || code.contains("cancel") { return "识别已停止" }
        if ["network", "offline", "internet", "timed out", "-1009", "-1001"].contains(where: code.contains) { return "网络不可用，请联网后重试" }
        if ["unauthorized", "401", "expired"].contains(where: code.contains) { return "登录已过期，请重新登录" }
        if code.contains("quota") { return "AI 额度已用完" }
        if ["relay", "forbidden", "disabled", "server", "503", "502", "500"].contains(where: code.contains) { return "AI 暂不可用" }
        if let error, error.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return error }
        return reply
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
        guard !original.isEmpty, !image.isEmpty else { throw AgentStoreError.invalidMessage }
        let receipt = Receipt(id: EntityID(), ledgerId: ledgerId, createdAt: Date())
        let directory = receiptDirectory.appendingPathComponent(receipt.id.description)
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

    public func receiptImage(id: EntityID, original: Bool = true) throws -> Data {
        try Data(contentsOf: receiptDirectory.appendingPathComponent(id.description).appendingPathComponent(original ? "original" : "image.jpg"))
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

    public func expenseReceipts(expenseId: EntityID) throws -> [Receipt] {
        try writer.read { try Receipt.filter(Column("expenseId") == expenseId.description).fetchAll($0) }
    }
}
