import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// Invented places only: Google Maps content must not be stored in the repo.
extension DebugCardDraftChat {
    private static let places = #"""
    [{"ref":1,"placeId":"qa-1","name":"Sample Roastery","address":"1-2 Sample St","latitude":35.0040,"longitude":135.7790,"distanceM":240,"rating":4.6,"reviewCount":312,"openNow":true,"url":"https://www.google.com/maps"},
     {"ref":2,"placeId":"qa-2","name":"Example Kissa","address":"3-4 Example Ave","latitude":35.0052,"longitude":135.7771,"distanceM":510,"rating":4.4,"reviewCount":88,"openNow":true,"url":"https://www.google.com/maps"},
     {"ref":3,"placeId":"qa-3","name":"Placeholder Tea House","address":"5 Placeholder Ln","latitude":35.0021,"longitude":135.7802,"distanceM":780,"rating":4.8,"reviewCount":1204,"openNow":false,"url":"https://www.google.com/maps"}]
    """#

    static let nearbyCards: [(text: String, card: String)] = [
        ("Here is what Google Maps says about cafés nearby.",
         #"{"backend":"lite","cited":[],"summary":"Sample Roastery [1] is quiet for working; Example Kissa [2] has a long counter.","eligible":[1,2,3],"fetchedAt":1790000000000,"points":{"charged":1,"remaining":4,"resetsAt":1792000000000},"query":"cafe","status":"ok","places":\#(places)}"#),
        ("Highest rated first: Placeholder Tea House [3], then Sample Roastery [1].",
         #"{"backend":"places","cited":[3,1],"conditions":{"minRating":4.5,"sortByRating":true},"eligible":[3,1],"fetchedAt":1790000000000,"points":{"charged":5,"remaining":90,"resetsAt":1792000000000},"query":"cafe","status":"ok","places":\#(places)}"#),
        ("The nearest one is Sample Roastery [1], about 240 m away.",
         #"{"backend":"mapkit","cited":[1],"eligible":[1,2,3],"fetchedAt":1790000000000,"query":"convenience store","status":"ok","places":\#(places)}"#),
        ("Nothing nearby met all three conditions this time.",
         #"{"backend":"places","cited":[],"conditions":{"minRating":4.5,"minReviews":500,"openNow":true},"eligible":[],"fetchedAt":1790000000000,"points":{"charged":5,"remaining":85,"resetsAt":1792000000000},"query":"ramen","status":"ok","places":\#(places)}"#),
        ("Filtering by rating needs Pro.", #"{"backend":"places","cited":[],"conditions":{"openNow":true},"query":"ramen","status":"pro_required"}"#),
        ("The enhanced searches for this month are used up.", #"{"backend":"lite","cited":[],"query":"bakery","remaining":0,"resetsAt":1792000000000,"status":"quota_exceeded"}"#),
        ("", #"{"backend":"lite","cited":[1,2],"places":[{"ref":1,"placeId":"qa-1"},{"ref":2,"placeId":"qa-2"}],"status":"expired"}"#),
    ]

    func insertNearbyCards() {
        let conversationId = session.conversation.id
        let start = Date()
        try? session.store.writer.write { db in
            for (index, sample) in Self.nearbyCards.enumerated() {
                let at = start.addingTimeInterval(Double(index) * 2)
                if !sample.text.isEmpty {
                    var reply = Message.draft(conversationId: conversationId, kind: .text, payload: nil, targetLedgerId: nil)
                    reply.id = EntityID()
                    reply.text = sample.text
                    reply.status = .complete
                    reply.proposalState = nil
                    reply.createdAt = at
                    try reply.insert(db)
                }
                var card = Message.draft(conversationId: conversationId, kind: .nearbyResult, payload: sample.card, targetLedgerId: nil)
                card.id = EntityID()
                card.status = .complete
                card.proposalState = nil
                card.createdAt = at.addingTimeInterval(1)
                try card.insert(db)
            }
        }
    }

    func playNearby() {
        guard replay == nil, (try? chat.startMessage("Any good cafés nearby?")) != nil, let assistantId else { return }
        replay = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.session.showDraft(tool: "search_nearby_places", payload: #"{"query":"cafe","need":"recommend"}"#)
            try? await Task.sleep(for: .milliseconds(2500))
            guard let self, !Task.isCancelled, let sample = Self.nearbyCards.first else { return }
            _ = try? await session.store.writer.write { db in
                try db.execute(sql: "UPDATE message SET kind = 'nearbyResult', payload = ?, proposalState = NULL, status = 'complete' WHERE id = ?",
                               arguments: [sample.card, assistantId.description])
            }
            try? await Task.sleep(for: .milliseconds(1200))
            session.clearDraft()
            session.finishMockReply()
            replay = nil
        }
    }
}
