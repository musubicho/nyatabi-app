import Foundation

enum LedgerAccessError: LocalizedError {
    case locked
    var errorDescription: String? { String(localized: "Unlock the ledger before continuing.") }
}
