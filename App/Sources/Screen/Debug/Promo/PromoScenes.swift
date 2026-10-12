#if DEBUG
import UIKit

extension PromoScene {
    static let all: [PromoScene] = [smoke] + chatScenes + imageScenes + mapScenes + ledgerScenes + tripScenes

    static let smoke = PromoScene(id: "smoke", stage: .inProgress, beat: 2, screen: .trip(.travel)) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the trip screen is not on top") else { return }
        await director.type("hello", into: ledger.bottomBar)
        director.mark("done")
    }
}
#endif
