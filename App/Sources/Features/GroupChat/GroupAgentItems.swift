import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

enum GroupItem: Hashable {
    case message(EntityID)
    case suggestion(EntityID)
    case typing

    static func layout(messages: [EntityID], suggestions: [GroupSuggestion], typing: Bool, now: Date) -> [GroupItem] {
        let live = suggestions.filter { $0.expiresAt > now }
        let byTrigger = Dictionary(grouping: live, by: \.triggerId)
        let known = Set(messages)
        var items: [GroupItem] = []
        for id in messages {
            items.append(.message(id))
            items += (byTrigger[id] ?? []).map { .suggestion($0.id) }
        }
        items += live.filter { !known.contains($0.triggerId) }.map { .suggestion($0.id) }
        if typing { items.append(.typing) }
        return items
    }

    var messageId: EntityID? {
        if case let .message(id) = self { return id }
        return nil
    }
}

extension GroupSuggestion.Intent {
    var sentence: String {
        switch self {
        case .expense: String(localized: "Want me to record this expense?")
        case .plan: String(localized: "Want me to add this to the plans?")
        case .nearby: String(localized: "Want me to look up some places online?")
        case .decide: String(localized: "Can’t decide? Want me to start a poll?")
        case .question: String(localized: "Want me to answer this?")
        }
    }
}

enum GroupAgentNotice: Equatable {
    case quota, signIn, cloud
}

struct GroupAgentFeedback: Equatable {
    var toast: String?
    var detail: String?
    var notice: GroupAgentNotice?
    var retryable = false

    init(_ code: GroupAgentError.Code) {
        let blocked = String(localized: "Couldn't ask Musubi")
        switch code {
        case .quotaExceeded:
            self.init(toast: blocked, detail: AgentFailure.text("quotaExceeded"), notice: .quota)
        case .signInRequired:
            self.init(toast: blocked, detail: String(localized: "Sign in to use Musubi in group chats."), notice: .signIn)
        case .cloudRequired:
            self.init(toast: blocked, detail: String(localized: "Musubi in group chats needs Cloud AI"), notice: .cloud)
        case .busy:
            self.init(toast: String(localized: "Musubi is busy"), detail: String(localized: "Too many questions in this chat. Try again in a moment."), retryable: true)
        case .failed:
            self.init(toast: String(localized: "Musubi couldn't reply"), detail: String(localized: "No points were used. Try again."), retryable: true)
        case .suggestionExpired:
            self.init()
        }
    }

    private init(toast: String? = nil, detail: String? = nil, notice: GroupAgentNotice? = nil, retryable: Bool = false) {
        self.toast = toast
        self.detail = detail
        self.notice = notice
        self.retryable = retryable
    }
}
