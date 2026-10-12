#if DEBUG
import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

extension PromoScene {
    static let chatScenes: [PromoScene] = [ep1Plan, ep1Adjust, ep2Say, ep2Ask, ep4Quick, fullTreat, fullCurrency]

    static let ep2Say = PromoScene(id: "ep2-say", stage: .inProgress, beat: 5, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(PromoContent.current.taxi)
    }

    static let ep2Ask = PromoScene(id: "ep2-ask", stage: .inProgress, beat: 4, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director)
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the trip screen is not on top"),
              await chat.send(PromoContent.current.foodQuestion, from: composer) != nil else { return }
        chat.status("query_expenses")
        await director.wait(0.8)
        await chat.say(PromoContent.current.foodReply, wordsPerTick: PromoContent.current.foodReplyPace, tick: 0.035)
        chat.finish()
        director.mark("receipt")
    }

    static let ep4Quick = PromoScene(id: "ep4-quick", stage: .inProgress, beat: 5, screen: .daily) { director in
        await PromoChat.begin(director).record(PromoContent.current.coffee)
    }

    static let fullTreat = PromoScene(id: "full-treat", stage: .inProgress, beat: 6, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(PromoContent.current.treat)
    }

    static let fullCurrency = PromoScene(id: "full-currency", stage: .inProgress, beat: 6, screen: .trip(.travel)) { director in
        await PromoChat.begin(director).record(PromoContent.current.souvenir)
    } setup: { store, cast in
        try store.setRates(ledgerId: cast.trip.id, PromoContent.current.souvenirRates, source: .manual)
    }
}

extension PromoChat {
    func record(_ said: PromoSaid) async {
        let record = String(localized: "Record")
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the ledger screen is not on top"),
              await send(said.prompt, from: composer) != nil,
              let id = await card("propose_expense", payload: said.payload, chunk: 6),
              await shown(record) else { return }
        await director.wait(0.35)
        guard await press(record, "confirm") else { return }
        director.mark("confirmed")
        guard await accepted(id) else { return }
        director.mark("receipt")
    }
}
#endif
