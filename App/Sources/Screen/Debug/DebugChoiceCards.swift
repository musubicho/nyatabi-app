import LedgerDomain
import LedgerPersistence
import UIKit

// Pick cards on the real chat page over an in-memory trip; replies are canned, nothing reaches a model.
@MainActor enum DebugChoiceCards {
    static let variants = ["place", "place-answered", "place-dismissed"]

    static let placeCard = #"{"scene":"place","question":"Where are you right now?","center":{"latitude":35.0007,"longitude":135.7790},"places":[{"ref":1,"placeId":"debug-arabica","name":"% Arabica Kyoto Higashiyama","address":"87-5 Hoshinocho, Higashiyama Ward, Kyoto","latitude":35.0010,"longitude":135.7806,"distanceM":40},{"ref":2,"placeId":"debug-yasaka","name":"Yasaka Pagoda (Hokan-ji)","address":"388 Yasakakamimachi, Higashiyama Ward, Kyoto","latitude":34.9986,"longitude":135.7794,"distanceM":130},{"ref":3,"placeId":"debug-starbucks","name":"Starbucks Ninenzaka Yasaka Chaya","address":"349 Masuyacho, Higashiyama Ward, Kyoto","latitude":34.9981,"longitude":135.7811,"distanceM":210}]}"#

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto 2026.11", currency: "JPY", startsOn: "2026-11-20", endsOn: "2026-11-23", myName: "Me")
        let conversation = try store.openConversation(ledgerId: ledger.id)
        var clock = Date().addingTimeInterval(-600)
        func add(_ role: MessageRole, _ text: String = "", kind: MessageKind = .text, payload: String? = nil, state: ProposalState? = nil) throws -> Message {
            var message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: nil)
            clock = clock.addingTimeInterval(5)
            message.id = EntityID()
            message.role = role
            message.text = text
            message.status = .complete
            message.proposalState = state
            message.createdAt = clock
            message.updatedAt = clock
            try store.writer.write { try message.insert($0) }
            return message
        }
        _ = try add(.user, "Record where I am right now")
        _ = try add(.assistant, "There are a few places nearby. Which one are you at? Just tap it.")
        let state: ProposalState = variant.hasSuffix("dismissed") ? .dismissed : .pending
        let card = try add(.assistant, kind: .choice, payload: placeCard, state: state)
        if variant == "place-answered", let choice = ChoiceCard.decode(placeCard) {
            let answer = try choice.answer(messageId: card.id, place: choice.places[0])
            _ = try store.appendUserTurn(conversationId: conversation.id, text: String(localized: "I'm here"), answer: answer)
            try store.writer.write { db in
                try db.execute(sql: "UPDATE message SET text = ?, status = 'complete' WHERE conversationId = ? AND role = 'assistant' AND status = 'streaming'",
                               arguments: ["Got it, you're at % Arabica Kyoto Higashiyama. Want me to log the coffee too?", conversation.id.description])
            }
        }
        if state == .dismissed { _ = try add(.user, "Never mind, the first one") }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Got it, I know where you are now.", store: store)
        return ChatViewController(session: session)
    }
}
