#if DEBUG
import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

extension PromoScene {
    static let chatScenes: [PromoScene] = [ep1Plan, ep1Adjust, ep2Say, ep2Ask, ep4Quick, fullTreat, fullCurrency]

    static let ep2Say = PromoScene(id: "ep2-say", stage: .inProgress, beat: 5, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(
            "Taxi 2,400, I paid",
            payload: #"{"merchant":"Taxi","amount":"2400","currency":"JPY","payer":"Innei","category":"transit"}"#
        )
    }

    static let ep2Ask = PromoScene(id: "ep2-ask", stage: .inProgress, beat: 4, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director)
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the trip screen is not on top"),
              await chat.send("How much on food so far?", from: composer) != nil else { return }
        chat.status("query_expenses")
        await director.wait(0.8)
        await chat.say("""
            You've spent **¥48,600** on food so far.

            - Day 1 · ¥20,400: station bento, Pontocho dinner
            - Day 2 · ¥25,500: Ramen Kazan, matcha parfait, kaiseki
            - Day 3 · ¥2,700: Morning Bakery
            """, wordsPerTick: 3, tick: 0.035)
        chat.finish()
        director.mark("receipt")
    }

    static let ep4Quick = PromoScene(id: "ep4-quick", stage: .inProgress, beat: 5, screen: .daily) { director in
        await PromoChat.begin(director).record(
            "coffee 5.40",
            payload: #"{"merchant":"Coffee","amount":"5.40","currency":"USD","payer":"Innei","consumers":["Innei"],"category":"drinks"}"#
        )
    }

    static let fullTreat = PromoScene(id: "full-treat", stage: .inProgress, beat: 6, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(
            "Dinner ¥9,600, I'll treat everyone",
            payload: #"{"merchant":"Dinner","amount":"9600","currency":"JPY","payer":"Innei","category":"food","treat":{"by":"Innei"}}"#
        )
    }

    static let fullCurrency = PromoScene(id: "full-currency", stage: .inProgress, beat: 6, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(
            "Souvenir 25 USD",
            payload: #"{"merchant":"Souvenir","amount":"25","currency":"USD","payer":"Innei","consumers":["Innei"],"category":"souvenirs"}"#
        )
    } setup: { store, cast in
        try store.setRates(ledgerId: cast.trip.id, ["USD": 150], source: .manual)
    }
}

extension PromoChat {
    func record(_ prompt: String, payload: String) async {
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the ledger screen is not on top"),
              await send(prompt, from: composer) != nil,
              let id = await card("propose_expense", payload: payload, chunk: 6),
              await shown("Record") else { return }
        await director.wait(0.35)
        guard await press("Record", "confirm") else { return }
        director.mark("confirmed")
        guard await accepted(id) else { return }
        director.mark("receipt")
    }
}
#endif
