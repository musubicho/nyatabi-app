import LedgerDomain
import LedgerPersistence

extension LedgerStore {
    func createDaily(myName: String) throws -> Ledger {
        try createLedger(name: String(localized: "Everyday"), type: "notebook", currency: CurrencyPresets.local, myName: myName).ledger
    }
}
