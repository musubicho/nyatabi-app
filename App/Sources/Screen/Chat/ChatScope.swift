import LedgerDomain
import LedgerPersistence

enum ChatScope {
    case home
    case ledger(Ledger)

    var ledger: Ledger? {
        if case .ledger(let ledger) = self { return ledger }
        return nil
    }

    var conversationScope: ConversationScope {
        switch self {
        case .home: .home
        case .ledger(let ledger): .ledger(ledger.id)
        }
    }

    var title: String {
        switch self {
        case .home: "Musubicho"
        case .ledger(let ledger): ledger.name
        }
    }

    var placeholder: String {
        switch self {
        case .home: String(localized: "Where to, how many days, with whom…")
        case .ledger(let ledger): ledger.archivedAt != nil ? String(localized: "Ask about expenses and balances…") : ledger.isTrip ? String(localized: "Add an expense, or ask about the trip…") : String(localized: "Add an expense, like “lunch 35”")
        }
    }

    var subtitle: String {
        switch self {
        case .home: String(localized: "Home chat")
        case .ledger(let ledger): ledger.isTrip ? String(localized: "Trip chat") : String(localized: "Ledger chat")
        }
    }
}
