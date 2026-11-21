import CoreLocation
import LedgerDomain
import UIKit
import WidgetKit

@MainActor
enum OutingIntentHandler {
    private static var lastState: Date??

    static func install() {
        RecordOutingIntent.handler = { turnOn in
            let recorder = FootprintRecorder.shared
            let route = OutingIntentRoute.decide(turnOn: turnOn, pro: BillingModel.shared.isPro, alwaysAuthorized: recorder.authorization == .authorizedAlways)
            switch route {
            case .start: recorder.startOuting()
            case .stop: recorder.stopOuting()
            case .paywall, .permission: break
            }
            return route
        }
    }

    static func open(_ turnOn: Bool, in navigation: UINavigationController) {
        let recorder = FootprintRecorder.shared
        navigation.popToRootViewController(animated: false)
        switch OutingIntentRoute.decide(turnOn: turnOn, pro: BillingModel.shared.isPro, alwaysAuthorized: recorder.authorization == .authorizedAlways) {
        case .paywall: navigation.present(PaywallViewController(context: .settings(.pro)), animated: true)
        case .permission:
            recorder.requestPermission()
            recorder.startOuting()
            navigation.pushViewController(FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current)), animated: true)
        case .start:
            recorder.startOuting()
            navigation.pushViewController(FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current)), animated: true)
        case .stop: recorder.stopOuting()
        }
    }

    static func sync(_ outing: Date?) {
        let recorder = FootprintRecorder.shared
        OutingActivityController.shared.sync(outing: recorder.outing, inTrip: !recorder.windows.isEmpty)
        guard lastState != .some(outing) else { return }
        lastState = .some(outing)
        OutingControlState.write(startedAt: outing)
        ControlCenter.shared.reloadControls(ofKind: OutingControlState.kind)
    }
}
