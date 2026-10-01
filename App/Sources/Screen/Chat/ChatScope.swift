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
        case .home: "想去哪、几天、和谁…"
        case .ledger(let ledger): ledger.startsOn == nil ? "说一笔消费…" : "记一笔，或问问行程…"
        }
    }

    var subtitle: String {
        switch self {
        case .home: "首屏对话 · 所有账本"
        case .ledger: "账本对话"
        }
    }
}
