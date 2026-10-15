import CoreLocation
import Foundation
import WatchKit

extension WatchFootprintRecorder {
    func beginUpdates(for capture: WatchLocationCapture) {
        updates = Task {
            do {
                for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                    guard !Task.isCancelled else { break }
                    if localRecording != nil, !canRecord { reconcile(); break }
                    guard let current = activeCapture, current.id == capture.id, current.expiresAt > Date() else {
                        stop(invalidate: true)
                        publish(.needsOpen)
                        break
                    }
                    guard let location = update.location else { continue }
                    let point = location.watchPoint
                    guard current.contains(point, now: Date()), point.at > lastPoint else { continue }
                    let pending = try outbox.append(point, captureID: capture.id, recording: localRecording)
                    lastPoint = point.at
                    if localRecording != nil {
                        recordingState?.append(point)
                        count = recordingState?.count ?? count
                        persistRecording()
                    } else { count += 1 }
                    if count == 1 || pending >= 60 || Date().timeIntervalSince(lastQueued) >= 60 {
                        try outbox.flush()
                        lastQueued = Date()
                        sendPending()
                        publish(.recording)
                    }
                }
            } catch { if !Task.isCancelled { fail(error) } }
        }
    }

    func scheduleExpiry(for capture: WatchLocationCapture) {
        expiry?.cancel()
        expiry = nil
        guard localRecording == nil else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, capture.expiresAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.stop(invalidate: true)
            self?.publish(.needsOpen)
        }
    }

    func stopUpdates() {
        updates?.cancel()
        updates = nil
        captureID = nil
        do { try outbox.flush(); sendPending() } catch { fail(error) }
    }

    func stop(invalidate: Bool) {
        expiry?.cancel()
        expiry = nil
        stopUpdates()
        if invalidate { activity?.invalidate(); activity = nil }
    }

    func checkIn(name: String? = nil) {
        guard !locating else { return }
        start()
        guard canRecord else { failure = String(localized: "Footprint recording comes with Pro. Refresh your access from iPhone."); return }
        pendingCheckIn = (journey?.id, name)
        locating = true
        failure = nil
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization(); return }
        requestCheckInLocation()
    }

    private func requestCheckInLocation() {
        guard pendingCheckIn != nil else { return }
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else {
            finishCheckIn()
            failure = String(localized: "Allow location access in Settings on Apple Watch.")
            return
        }
        guard manager.accuracyAuthorization == .fullAccuracy else {
            finishCheckIn()
            failure = String(localized: "Turn on Precise Location in Settings on Apple Watch to check in.")
            return
        }
        if let location = manager.location, (-5...30).contains(Date().timeIntervalSince(location.timestamp)), location.watchPoint.isValid {
            receiveCheckIn(location)
            return
        }
        manager.requestLocation()
        checkInTimeout?.cancel()
        checkInTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.finishCheckIn()
            self?.failure = String(localized: "Location is taking longer than expected. Try checking in again.")
        }
    }

    private func receiveCheckIn(_ location: CLLocation) {
        guard let request = pendingCheckIn, location.watchPoint.isValid,
              (-5...60).contains(Date().timeIntervalSince(location.timestamp)) else { return }
        let checkIn = WatchLocationCheckIn(id: UUID(), journeyID: request.journeyID, name: request.name, point: location.watchPoint)
        do {
            try outbox.saveCheckIn(checkIn)
            lastCheckIn = checkIn
            save(checkIn, key: "watch.lastCheckIn")
            WKInterfaceDevice.current().play(.success)
            finishCheckIn()
            sendPending()
        } catch { finishCheckIn(); failure = error.localizedDescription }
    }

    private func finishCheckIn() {
        checkInTimeout?.cancel()
        checkInTimeout = nil
        pendingCheckIn = nil
        locating = false
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard started else { return }
        reconcile()
        if pendingCheckIn != nil, manager.authorizationStatus != .notDetermined { requestCheckInLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last { receiveCheckIn(location) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard pendingCheckIn != nil else { return }
        finishCheckIn()
        failure = error.localizedDescription
    }
}

private extension CLLocation {
    var watchPoint: WatchLocationPoint {
        WatchLocationPoint(at: timestamp, latitude: coordinate.latitude, longitude: coordinate.longitude, accuracy: horizontalAccuracy)
    }
}
