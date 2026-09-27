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

    var subtitle: String {
        switch self {
        case .home: "首屏对话 · 所有账本"
        case .ledger: "账本对话"
        }
    }
}
