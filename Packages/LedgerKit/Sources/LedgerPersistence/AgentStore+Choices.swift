import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // The next user message settles every open pick card and show_card card: the one it answers is accepted with the answer, the rest
    // lapse. A card stays open only until the chat moves on; so does a direct operation's undo.
    static func settleChoices(_ db: Database, _ conversationId: EntityID, answer: ChoiceAnswer?) throws {
        let pending = try Message.filter(Column("conversationId") == conversationId.description
            && [MessageKind.choice.rawValue, MessageKind.uiCard.rawValue].contains(Column("kind"))
            && Column("proposalState") == ProposalState.pending.rawValue).fetchAll(db)
        let now = Date()
        if let answer {
            guard var card = pending.first(where: { $0.id == answer.messageId }), var payload = try? AgentJSON.object(card.payload ?? "") else {
                throw AgentStoreError.invalidMessage(.choiceAnswer)
            }
            switch card.kind {
            case .uiCard:
                guard answer.scene == .card, let values = try? AgentJSON.object(answer.values[0]) else { throw AgentStoreError.invalidMessage(.choiceAnswer) }
                payload["submitted"] = ["values": values, "summary": answer.label, "at": ISO8601DateFormatter().string(from: now)] as [String: Any]
            default:
                guard payload["scene"] as? String == answer.scene.rawValue else { throw AgentStoreError.invalidMessage(.choiceAnswer) }
                var chosen: [String: Any] = ["values": answer.values, "label": answer.label]
                if let place = answer.place { chosen["place"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(place)) }
                payload["answer"] = chosen
            }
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
        // A direct operation can be undone only until the chat moves on: then it stays done.
        try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE conversationId = ? AND kind = ? AND proposalState = 'pending'",
                       arguments: [now, conversationId.description, MessageKind.operationDone.rawValue])
    }
}
