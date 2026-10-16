import Foundation
import GRDB
import LedgerDomain

public enum LedgerExportError: LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable {
        case unknownMember = 1, expenseParts, expenseTotal, transferMember
        case memberCount, sheetBounds, cellText, formulaLength, archiveSize
    }

    case missingLedger, missingRates([String]), tooLarge(Reason), invalidData(Reason)

    public static var errorDomain: String { "LedgerPersistence.LedgerExportError" }

    public var errorCode: Int {
        switch self {
        case .missingLedger: 1
        case .missingRates: 2
        case .tooLarge(let reason): 1000 + reason.rawValue
        case .invalidData(let reason): 2000 + reason.rawValue
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missingLedger: String(localized: "The ledger no longer exists", bundle: .module)
        case .missingRates(let codes): String(localized: "Add exchange rates in ledger settings first: \(codes.formatted(.list(type: .and)))", bundle: .module)
        case .tooLarge: String(localized: "The ledger is too large for an Excel spreadsheet and can't be exported", bundle: .module)
        case .invalidData: String(localized: "The ledger data is incomplete, so an accurate spreadsheet couldn't be created", bundle: .module)
        }
    }
}

extension LedgerStore {
    // A single read transaction captures the report. No database writes or network access.
    public func exportXLSX(ledgerId: EntityID, to url: URL) throws {
        let snapshot = try writer.read { db in
            guard let ledger = try Ledger.fetchOne(db, key: ledgerId), ledger.deletedAt == nil else { throw LedgerExportError.missingLedger }
            let expenses = try Expense.filter(Column("ledgerId") == ledgerId && Column("deletedAt") == nil).order(Column("occurredAt"), Column("id")).fetchAll(db)
            let lines = try ExpenseLine.fetchAll(db, sql: "SELECT l.* FROM expenseLine l JOIN expense e ON e.id=l.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL ORDER BY l.sortOrder, l.id", arguments: [ledgerId])
            let consumers = try LineConsumer.fetchAll(db, sql: "SELECT c.* FROM lineConsumer c JOIN expenseLine l ON l.id=c.lineId JOIN expense e ON e.id=l.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL", arguments: [ledgerId])
            let payments = try ExpensePayment.fetchAll(db, sql: "SELECT p.* FROM expensePayment p JOIN expense e ON e.id=p.expenseId WHERE e.ledgerId=? AND e.deletedAt IS NULL", arguments: [ledgerId])
            let transfers = try Transfer.filter(Column("ledgerId") == ledgerId && Column("deletedAt") == nil).order(Column("occurredAt"), Column("id")).fetchAll(db)
            let people = try Participant.filter(Column("ledgerId") == ledgerId).fetchAll(db)
            let referenced = Set(consumers.map(\.participantId) + payments.map(\.participantId) + transfers.flatMap { [$0.fromParticipantId, $0.toParticipantId] })
            let members = people.filter { $0.deletedAt == nil || referenced.contains($0.id) }.sorted { $0.id.description < $1.id.description }
            guard referenced.isSubset(of: Set(members.map(\.id))) else { throw LedgerExportError.invalidData(.unknownMember) }
            return LedgerExportSnapshot(ledger: ledger, members: members, expenses: expenses, lines: lines, consumers: consumers, payments: payments, transfers: transfers,
                                        rates: try Self.fetchRates(db, ledgerId: ledgerId), receipts: try Receipt.filter(Column("ledgerId") == ledgerId).fetchAll(db))
        }
        let data = try snapshot.workbook().data()
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }
}

struct LedgerExportSnapshot {
    let ledger: Ledger
    let members: [Participant]
    let expenses: [Expense]
    let lines: [ExpenseLine]
    let consumers: [LineConsumer]
    let payments: [ExpensePayment]
    let transfers: [Transfer]
    let rates: [ExchangeRate]
    let receipts: [Receipt]

    func workbook() throws -> XLSXWorkbook { try LedgerWorkbookBuilder(self).build() }
}
