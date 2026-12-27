import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

enum GroupItem: Hashable {
    case message(EntityID)
    case typing

    static func layout(messages: [EntityID], typing: Bool) -> [GroupItem] {
        messages.map(GroupItem.message) + (typing ? [.typing] : [])
    }

    var messageId: EntityID? {
        if case let .message(id) = self { return id }
        return nil
    }
}

enum GroupAgentNotice: Equatable {
    case quota, quotaPool, signIn, cloud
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
        }
    }

    private init(toast: String? = nil, detail: String? = nil, notice: GroupAgentNotice? = nil, retryable: Bool = false) {
        self.toast = toast
        self.detail = detail
        self.notice = notice
        self.retryable = retryable
    }
}
