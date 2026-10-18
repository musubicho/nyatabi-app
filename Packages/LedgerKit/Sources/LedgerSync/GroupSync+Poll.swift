import Foundation
import LedgerDomain
import LedgerPersistence

extension GroupSync {
    @discardableResult
    public func sendPoll(ledgerId: EntityID, poll: GroupPollDraft, participantId: String, senderName: String) async throws -> EntityID {
        let draft = GroupDraft(id: EntityID(), ledgerId: ledgerId, body: "", mentions: [], replyTo: nil, images: [], participantId: participantId,
                               senderName: senderName, createdAt: Date(), kind: .poll, poll: poll)
        try await request { .groupSend(msgId: $0, draft: draft, context: .current) }
        return draft.id
    }

    public func vote(ledgerId: EntityID, id: EntityID, participantId: String, optionIds: [String], onBehalfOf proxy: String? = nil) async throws {
        try await request { .groupPollVote(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, optionIds: optionIds, as: proxy) }
    }

    public func addPollOption(ledgerId: EntityID, id: EntityID, participantId: String, text: String) async throws {
        try await request { .groupPollAddOption(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, text: text) }
    }

    public func removePollOption(ledgerId: EntityID, id: EntityID, participantId: String, optionId: String) async throws {
        try await request { .groupPollRemoveOption(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, optionId: optionId) }
    }

    public func pickPollWinner(ledgerId: EntityID, id: EntityID, participantId: String, optionId: String) async throws {
        try await request { .groupPollPick(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, optionId: optionId) }
    }

    public func addPollPlaces(ledgerId: EntityID, id: EntityID, participantId: String) async throws {
        try await request { .groupPollEnrich(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, context: .current) }
    }
}
