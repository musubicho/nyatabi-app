import CoreLocation

// CoreLocation may deliver the push on any thread; the manager lives on main so its delegate callbacks have a run loop.
final class LocationPushService: NSObject, CLLocationPushServiceExtension, CLLocationManagerDelegate, @unchecked Sendable {
    private var manager: CLLocationManager?
    private var ledgerId: String?
    private var completion: (() -> Void)?

    func didReceiveLocationPushPayload(_ payload: [String: Any], completion: @escaping () -> Void) {
        let ledgerId = payload["ledgerId"] as? String
        nonisolated(unsafe) let done = completion
        DispatchQueue.main.async { self.start(ledgerId: ledgerId, completion: done) }
    }

    func serviceExtensionWillTerminate() {
        DispatchQueue.main.async { self.finish() }
    }

    private func start(ledgerId: String?, completion: @escaping () -> Void) {
        finish()
        guard let ledgerId, CompanionShare.isReportable(ledgerId) else { return completion() }
        self.ledgerId = ledgerId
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
        Task {
            _ = await CompanionShare.share(ledgerId: ledgerId, latitude: coordinate.latitude, longitude: coordinate.longitude, accuracy: accuracy, at: at)
            DispatchQueue.main.async { self.finish() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        finish()
    }

    private func finish() {
        let completion = self.completion
        self.completion = nil
        manager = nil
        ledgerId = nil
        completion?()
    }
}
