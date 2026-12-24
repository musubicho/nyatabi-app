import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // The next user message settles every open pick card: the one it answers is accepted with the pick, the rest lapse.
    static func settleChoices(_ db: Database, _ conversationId: EntityID, answer: ChoiceAnswer?) throws {
        let pending = try Message.filter(Column("conversationId") == conversationId.description && Column("kind") == MessageKind.choice.rawValue
            && Column("proposalState") == ProposalState.pending.rawValue).fetchAll(db)
        let now = Date()
        if let answer {
            guard var card = pending.first(where: { $0.id == answer.messageId }),
                  var payload = try? AgentJSON.object(card.payload ?? ""), payload["scene"] as? String == answer.scene.rawValue
            else { throw AgentStoreError.invalidMessage(.choiceAnswer) }
            var chosen: [String: Any] = ["values": answer.values, "label": answer.label]
            if let place = answer.place { chosen["place"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(place)) }
            payload["answer"] = chosen
            card.payload = try AgentJSON.encode(payload)
            card.proposalState = .accepted
            card.updatedAt = now
            try card.update(db)
        }
        for var card in pending where card.id != answer?.messageId {
            card.proposalState = .dismissed
            card.updatedAt = now
            try card.update(db)
        }
    }
}
