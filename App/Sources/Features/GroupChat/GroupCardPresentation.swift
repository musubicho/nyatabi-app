import Foundation
import LedgerDomain
import LedgerPersistence

struct GroupCardPresentation: Equatable {
    var state: ProposalState
    var readOnly: Bool
    var footnote: String?
    var isInvoker: Bool

    var interactive: Bool { !(readOnly && state == .pending) }
}

extension GroupCardPresentation {
    init(message: GroupMessage, userId: String?, acceptedLocally: Bool, ledgerReadOnly: Bool, people: GroupPeople) {
        isInvoker = userId != nil && message.agent?.invokedByUserId == userId
        state = switch message.cardState ?? .dismissed {
        case .accepted: .accepted
        case .dismissed: .dismissed
        case .pending: isInvoker && acceptedLocally ? .accepted : .pending
        }
        readOnly = state == .pending && (ledgerReadOnly || !isInvoker)
        footnote = isInvoker ? nil : Self.footnote(message, state: state, ledgerReadOnly: ledgerReadOnly, people: people)
    }

    private static func footnote(_ message: GroupMessage, state: ProposalState, ledgerReadOnly: Bool, people: GroupPeople) -> String? {
        let invoker = message.agent.flatMap { people.name(ofParticipant: $0.invokedBy) }
        let resolver = message.resolvedBy.flatMap(people.name(ofParticipant:)) ?? invoker
        return switch state {
        case .pending, .drafting: ledgerReadOnly ? nil : waiting(invoker)
        case .accepted: resolver.map { accepted($0, kind: message.card?.kind) }
        case .dismissed: resolver.map { String(localized: "\($0) dismissed this") }
        }
    }

    private static func waiting(_ invoker: String?) -> String {
        invoker.map { String(localized: "Waiting for \($0) to confirm") } ?? String(localized: "Waiting for confirmation")
    }

    private static func accepted(_ name: String, kind: GroupAgentCard.Kind?) -> String {
        switch kind {
        case .planProposal, .planChanges: String(localized: "\(name) confirmed this")
        case .proposal, .repayment, .booking, nil: String(localized: "\(name) recorded this")
        }
    }
}

extension GroupAgentCard.Kind {
    var preview: String {
        switch self {
        case .proposal: String(localized: "[Expense]")
        case .repayment: String(localized: "[Repayment]")
        case .planProposal, .planChanges: String(localized: "[Plan]")
        case .booking: String(localized: "[Booking]")
        }
    }
}
