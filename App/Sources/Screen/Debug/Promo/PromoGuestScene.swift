#if DEBUG
import UIKit

extension PromoScene {
    static let ep1InviteGuest = PromoScene(id: "ep1-invite-guest", stage: .upcoming, beat: 5, screen: .custom { _ in
        JoinNearbyViewController()
    }) { director in
        guard let join = director.require(director.top as? JoinNearbyViewController, "the Join a Nearby Trip page is not on top") else { return }
        TripView.remember(.travel, ledgerId: director.cast.trip.id)
        let navigation = director.navigation
        let trip = LedgerViewController(ledger: director.cast.trip)
        trip.loadViewIfNeeded()
        trip.view.frame = navigation.view.bounds
        trip.view.layoutIfNeeded()
        await director.wait(1)
        director.mark("touch")
        join.channel.offer = NearbyChannel.Offer(token: "promo", ledgerName: PromoSeed.tripName, inviterName: PromoSeed.myName)
        let alert = { (join.presentedViewController ?? director.navigation.presentedViewController) as? UIAlertController }
        guard await director.until(seconds: 2, { alert().map { !$0.isBeingPresented } ?? false }), let alert = alert() else {
            return director.fail("the Join alert did not open")
        }
        await director.wait(0.25)
        guard let button = director.require(alert.view.firstLabel(String(localized: "Join")), "no Join button in the alert") else { return }
        director.tap(button, "join") {
            join.channel.offer = nil
            UIView.animate(withDuration: 0.15) { alert.view.superview?.alpha = 0 }
        }
        await director.wait(0.15)
        alert.dismiss(animated: false)
        navigation.setViewControllers(Array(navigation.viewControllers.prefix(1)) + [trip], animated: true)
        guard await director.until(seconds: 2, { (director.top as? LedgerViewController)?.view.window != nil && director.navigation.transitionCoordinator == nil }) else {
            return director.fail("the trip did not open after joining")
        }
        director.mark("joined")
        await director.wait(1)
    }
}
#endif
