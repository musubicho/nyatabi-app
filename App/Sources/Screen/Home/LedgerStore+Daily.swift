import LedgerDomain
import LedgerPersistence

extension LedgerStore {
    func createDaily(myName: String) throws -> Ledger {
        try createLedger(name: "日常", type: "notebook", currency: CurrencyPresets.local, myName: myName).ledger
    }
}
