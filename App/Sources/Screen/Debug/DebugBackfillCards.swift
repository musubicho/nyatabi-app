import LedgerDomain
import LedgerPersistence
import UIKit

// The backfill card on the real chat page over an in-memory trip; the stays and places are made up and nothing reaches a model or Apple Maps.
@MainActor enum DebugBackfillCards {
    static let variants = ["pending", "accepted"]

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Osaka Business Trip", currency: "JPY", members: ["Wang", "Jie"], myName: "Me")
        let conversation = try store.openConversation(ledgerId: ledger.id)
        _ = try store.appendUserTurn(conversationId: conversation.id, text: "Fill in what I didn't record today from my footprint", answer: nil)
        try store.writer.write { db in
            try db.execute(sql: "UPDATE message SET text = ?, status = 'complete' WHERE conversationId = ? AND role = 'assistant' AND status = 'streaming'",
                           arguments: ["Three stays today have no expense yet. Type the amounts and untick any you didn't spend at:", conversation.id.description])
        }
        let day = Calendar.current.startOfDay(for: Date())
        func ms(_ hour: Double) -> Double { (day.addingTimeInterval(hour * 3600).timeIntervalSince1970 * 1000).rounded() }
        let card = """
            {"currency":"JPY","recorded":[{"amount":"2400","currency":"JPY","end":\(ms(13.1)),"merchant":"Ichiran Dotonbori","start":\(ms(12.2))},\
            {"amount":"1800","currency":"JPY","end":\(ms(11.5)),"merchant":"Osaka Castle","start":\(ms(10.4))}],"stays":[\
            {"area":"Namba","end":\(ms(9.67)),"places":[{"category":"drinks","distanceM":20,"latitude":34.665,"longitude":135.5,"name":"Marufuku Coffee","placeId":"A"},\
            {"category":"drinks","distanceM":70,"latitude":34.6652,"longitude":135.5004,"name":"Doutor Namba","placeId":"B"}],"start":\(ms(9.08))},\
            {"area":"Shinsaibashi","end":\(ms(15.92)),"places":[{"category":"desserts","distanceM":30,"latitude":34.672,"longitude":135.501,"name":"Pablo Shinsaibashi","placeId":"C"}],"start":\(ms(15.33))},\
            {"area":"Namba","end":\(ms(20.25)),"places":[{"category":"food","distanceM":15,"latitude":34.666,"longitude":135.502,"name":"Torikizoku Namba","placeId":"D"}],"start":\(ms(18.67))}]}
            """
        let id = try store.appendProposal(conversationId: conversation.id, payload: card, kind: .expenseBackfill)
        if variant == "accepted" {
            try store.acceptExpenseBackfill(messageId: id, ledgerId: ledger.id, entries: [
                ExpenseBackfillEntry(stay: 0, place: 0, amount: "680"), ExpenseBackfillEntry(stay: 2, place: 0, amount: "9600"),
            ])
        }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Done.", store: store)
        return ChatViewController(session: session)
    }
}
