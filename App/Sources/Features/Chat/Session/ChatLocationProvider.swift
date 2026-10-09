import AppDiagnostics
import CoreLocation
import LedgerDomain
import MapKit
import os
import UIKit

@MainActor
final class ChatLocationProvider: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = ChatLocationProvider()
    private static let sharingKey = "chat.shareLocation"
    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.sharingKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.sharingKey) }
    }
    private let manager = CLLocationManager()
    private var sample: CheckedContinuation<CLLocation?, Never>?
    private var sampleTimeout: Task<Void, Never>?
    private var collecting: Task<UserLocationContext, Never>?
    private var cached: (location: CLLocation, context: UserLocationContext)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func automatic() async -> UserLocationContext {
        guard isEnabled else { return UserLocationContext(status: .removed) }
        let result = await collect()
        return isEnabled ? result : UserLocationContext(status: .removed)
    }

    func requestOnce(from presenter: UIViewController) async -> UserLocationContext {
        guard presenter.viewIfLoaded?.window != nil, UIApplication.shared.applicationState == .active else { return UserLocationContext(status: .unavailable) }
        if !isEnabled {
            guard presenter.presentedViewController == nil else { return UserLocationContext(status: .unavailable) }
            let consent = LocationConsent()
            let allowed = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    consent.continuation = continuation
                    guard !Task.isCancelled else { return consent.finish(false) }
                    let alert = UIAlertController(title: String(localized: "Use your location this time?"), message: String(localized: "Your current location and nearby restaurants and cafés are sent to the current AI service, only for this answer."), preferredStyle: .alert)
                    consent.alert = alert
                    alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel) { _ in consent.finish(false) })
                    alert.addAction(UIAlertAction(title: String(localized: "Allow Once"), style: .default) { _ in consent.finish(true) })
                    presenter.present(alert, animated: true)
                }
            } onCancel: { Task { @MainActor in consent.finish(false) } }
            guard allowed, !Task.isCancelled else { return UserLocationContext(status: .denied) }
        }
        return await collect()
    }

    func collect() async -> UserLocationContext {
        if let collecting { return await collecting.value }
        let task = Task { await self.capture() }
        collecting = task
        let result = await task.value
        collecting = nil
        return result
    }

    private func capture() async -> UserLocationContext {
        guard manager.authorizationStatus != .denied, manager.authorizationStatus != .restricted else {
            cached = nil
            return UserLocationContext(status: .unavailable)
        }
        let location = await withCheckedContinuation { continuation in
            sample = continuation
            let awaitingPermission = manager.authorizationStatus == .notDetermined
            sampleTimeout = Task {
                do { try await Task.sleep(for: .seconds(awaitingPermission ? 30 : 5)) } catch { return }
                finishSample(nil)
            }
            if awaitingPermission { manager.requestWhenInUseAuthorization() }
            else { manager.requestLocation() }
        }
        guard let location else {
            cached = nil
            return UserLocationContext(status: .unavailable)
        }
        if let cached, Self.canReuse(cached.location, for: location, now: Date()) { return cached.context }
        var result = UserLocationContext(status: .available)
        result.latitude = location.coordinate.latitude; result.longitude = location.coordinate.longitude
        result.accuracyM = location.horizontalAccuracy
        result.capturedAt = location.timestamp.timeIntervalSince1970 * 1000
        let radius: CLLocationDistance = 1_000
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = String(localized: "restaurants", comment: "Apple Maps search keyword for nearby places")
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        request.regionPriority = .required
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.restaurant, .cafe, .bakery])
        let search = MKLocalSearch(request: request)
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            search.cancel()
        }
        defer { timeout.cancel() }
        let trace = NetworkDiagnostics.Request("maps.nearby")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let response = try await search.start()
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            result.nearbyPlaces = response.mapItems.compactMap { item -> UserLocationContext.Place? in
                guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
                let coordinate = item.location.coordinate
                let distance = item.location.distance(from: location)
                guard distance.isFinite, distance <= radius else { return nil }
                let category: String? = switch item.pointOfInterestCategory {
                case .restaurant: "restaurant"
                case .cafe: "cafe"
                case .bakery: "bakery"
                default: nil
                }
                let url = item.url.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.absoluteString.count <= 2000 ? $0.absoluteString : nil }
                let address = item.address?.fullAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                return .init(name: String(name.prefix(200)), address: address.flatMap { $0.isEmpty ? nil : String($0.prefix(500)) }, category: category, latitude: coordinate.latitude,
                             longitude: coordinate.longitude, distanceM: distance.rounded(), url: url)
            }.sorted { $0.distanceM < $1.distanceM }.prefix(10).map { $0 }
            result.radiusM = radius
            result.fetchedAt = Date().timeIntervalSince1970 * 1000
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            let error = error as NSError
            Logger(subsystem: "dev.innei.musubicho", category: "location").notice("Nearby lookup failed: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
        }
        cached = (location, result)
        return result
    }

    static func canReuse(_ previous: CLLocation, for current: CLLocation, now: Date) -> Bool {
        abs(now.timeIntervalSince(previous.timestamp)) <= 60
            && current.distance(from: previous) < max(100, max(previous.horizontalAccuracy, current.horizontalAccuracy))
            && max(previous.horizontalAccuracy, current.horizontalAccuracy) < max(1, min(previous.horizontalAccuracy, current.horizontalAccuracy)) * 2
    }

    private func finishSample(_ location: CLLocation?) {
        let continuation = sample
        sample = nil
        sampleTimeout?.cancel(); sampleTimeout = nil
        manager.stopUpdatingLocation()
        continuation?.resume(returning: location)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard sample != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .denied, .restricted: finishSample(nil)
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last { CLLocationCoordinate2DIsValid($0.coordinate) && $0.horizontalAccuracy.isFinite && $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 100_000
            && abs($0.timestamp.timeIntervalSinceNow) <= 60 }
        if let location { finishSample(location) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finishSample(nil) }
}

@MainActor
private final class LocationConsent {
    var continuation: CheckedContinuation<Bool, Never>?
    weak var alert: UIAlertController?
    func finish(_ allowed: Bool) {
        let continuation = continuation
        self.continuation = nil
        alert?.dismiss(animated: true)
        continuation?.resume(returning: allowed)
    }
}
