import CoreLocation
import Foundation

@MainActor
final class ReceiptCaptureLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var samples: [CLLocation] = []
    private var active = false

    func start() {
        active = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func stop() {
        active = false
        manager.stopUpdatingLocation()
    }

    func location(at capturedAt: Date) -> CLLocation? {
        samples.filter { ReceiptPhotoMetadata.usable($0, at: capturedAt) }
            .min { abs($0.timestamp.timeIntervalSince(capturedAt)) < abs($1.timestamp.timeIntervalSince(capturedAt)) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard active else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        default: manager.stopUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard active else { return }
        samples.append(contentsOf: locations.filter { ReceiptPhotoMetadata.usable($0, at: Date()) })
        samples = Array(samples.suffix(300))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A receipt remains usable when GPS is unavailable; transient failures may recover while the camera is open.
    }

    isolated deinit { manager.stopUpdatingLocation() }
}
