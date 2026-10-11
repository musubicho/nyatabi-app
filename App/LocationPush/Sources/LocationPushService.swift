import CoreLocation
import UserNotifications

// CoreLocation may deliver the push on any thread; the manager lives on main so its delegate callbacks have a run loop.
final class LocationPushService: NSObject, CLLocationPushServiceExtension, CLLocationManagerDelegate, @unchecked Sendable {
    private var manager: CLLocationManager?
    private var ledgerId: String?
    private var requester: String?
    private var completion: (() -> Void)?

    func didReceiveLocationPushPayload(_ payload: [String: Any], completion: @escaping () -> Void) {
        let ledgerId = payload["ledgerId"] as? String
        let requester = payload["explicit"] as? Bool == true ? payload["requesterId"] as? String ?? "" : nil
        nonisolated(unsafe) let done = completion
        DispatchQueue.main.async { self.start(ledgerId: ledgerId, requester: requester, completion: done) }
    }

    func serviceExtensionWillTerminate() {
        DispatchQueue.main.async { self.finish() }
    }

    private func start(ledgerId: String?, requester: String?, completion: @escaping () -> Void) {
        finish()
        guard let ledgerId, CompanionShare.isReportable(ledgerId) else { return completion() }
        self.ledgerId = ledgerId
        self.requester = requester
        self.completion = completion
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.requestLocation()
        self.manager = manager
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, let ledgerId else { return finish() }
        let coordinate = location.coordinate, accuracy = location.horizontalAccuracy, at = location.timestamp
        let requester = requester
        Task {
            let shared = await CompanionShare.share(ledgerId: ledgerId, latitude: coordinate.latitude, longitude: coordinate.longitude, accuracy: accuracy, at: at)
            if shared, let requester { await Self.notifyViewed(ledgerId: ledgerId, by: requester) }
            DispatchQueue.main.async { self.finish() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        finish()
    }

    private static func notifyViewed(ledgerId: String, by requester: String) async {
        let content = UNMutableNotificationContent()
        content.title = CompanionShare.tripName(ledgerId) ?? String(localized: "Nyatabi", comment: "The app's name in this language")
        content.body = CompanionShare.personName(requester).map { String(localized: "\($0) is viewing your location. Open the map to see each other live.") }
            ?? String(localized: "A companion is viewing your location. Open the map to see each other live.")
        if LedgerLockPreferences.ids.contains(ledgerId) {
            content.body = String(localized: "Someone is viewing your shared location. Unlock the ledger to view the map.")
        }
        content.userInfo = [CompanionShare.notificationLedgerKey: ledgerId]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "companions.viewed.\(ledgerId)", content: content, trigger: nil))
    }

    private func finish() {
        let completion = self.completion
        self.completion = nil
        manager = nil
        ledgerId = nil
        requester = nil
        completion?()
    }
}
