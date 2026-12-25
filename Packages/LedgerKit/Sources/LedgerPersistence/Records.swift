import GRDB
import LedgerDomain

extension Ledger: FetchableRecord, PersistableRecord {
}

extension Participant: FetchableRecord, PersistableRecord {
}

extension Member: FetchableRecord, PersistableRecord {
}

extension Expense: FetchableRecord, PersistableRecord {
}

extension ExpenseLine: FetchableRecord, PersistableRecord {
}

extension LineConsumer: FetchableRecord, PersistableRecord {
}

extension ExpensePayment: FetchableRecord, PersistableRecord {
}

extension ExpenseReimbursement: FetchableRecord, PersistableRecord {
}

extension Transfer: FetchableRecord, PersistableRecord {
}

extension JournalTx: FetchableRecord, PersistableRecord {
}

extension JournalEntry: FetchableRecord, PersistableRecord {
}

extension ExchangeRate: FetchableRecord, PersistableRecord {
}

extension Place: FetchableRecord, PersistableRecord {
}

extension Plan: FetchableRecord, PersistableRecord {
}

extension Visit: FetchableRecord, PersistableRecord {
}

extension PlanAlternative: FetchableRecord, PersistableRecord {
}

extension EntityID: DatabaseValueConvertible {
    public var databaseValue: DatabaseValue { rawValue.databaseValue }

    public static func fromDatabaseValue(_ dbValue: DatabaseValue) -> EntityID? {
        switch dbValue.storage {
        case .int64(let value): EntityID(rawValue: value)
        case .string(let text): EntityID(text)
        default: nil
        }
    }
}
