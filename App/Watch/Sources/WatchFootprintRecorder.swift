import CoreLocation
import Observation
import os
import WatchConnectivity
import WatchKit

@MainActor @Observable
final class WatchFootprintRecorder: NSObject, @preconcurrency CLLocationManagerDelegate, WCSessionDelegate {
    static let shared = WatchFootprintRecorder()
    nonisolated private static let log = Logger(subsystem: "dev.innei.musubicho.watchkitapp", category: "footprints")
    private(set) var state: WatchLocationStatus.State = .off
    private(set) var count = 0
    private(set) var failure: String?
    private(set) var armed = false
    private(set) var paused = UserDefaults.standard.bool(forKey: "paused")
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let outbox = WatchLocationOutbox()
    @ObservationIgnored private var command: WatchLocationCommand?
    @ObservationIgnored private var activity: CLBackgroundActivitySession?
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var captureID: UUID?
    @ObservationIgnored private var lastQueued = Date.distantPast
    @ObservationIgnored private var lastPoint: Date = .distantPast
    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        manager.delegate = self
        do { try outbox.recover() } catch { fail(error) }
        if let data = UserDefaults.standard.data(forKey: "command") {
            command = try? JSONDecoder().decode(WatchLocationCommand.self, from: data)
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
        reconcile()
    }

    func foreground() {
        start()
        reconcile()
        guard WCSession.default.activationState == .activated else { return }
        WCSession.default.sendMessage(["requestCommand": true], replyHandler: { @Sendable reply in
            guard let data = reply["command"] as? Data else { return }
            Task { @MainActor in self.accept(data) }
        }, errorHandler: { @Sendable error in Self.log.debug("phone unavailable: \(error.localizedDescription, privacy: .public)") })
        sendPending()
    }

    func allowLocation() { manager.requestAlwaysAuthorization() }

    func setPaused(_ value: Bool) {
        paused = value
        UserDefaults.standard.set(value, forKey: "paused")
        reconcile()
    }

    private func accept(_ data: Data) {
        do {
            let next = try JSONDecoder().decode(WatchLocationCommand.self, from: data)
            guard next.issuedAt >= (command?.issuedAt ?? .distantPast) else { return }
            command = next
            UserDefaults.standard.set(data, forKey: "command")
            reconcile()
        } catch { fail(error) }
    }

    private func reconcile() {
        armed = command?.armed == true
        guard armed else { stop(invalidate: true); publish(.off); return }
        guard !paused else { stop(invalidate: true); publish(.paused); return }
        guard manager.authorizationStatus == .authorizedAlways, manager.accuracyAuthorization == .fullAccuracy else {
            stop(invalidate: true)
            publish(.needsPermission)
            return
        }
        // A new background activity must start while the Watch app is visible; the phone keeps recording until it does.
        if activity == nil {
            guard WKApplication.shared().applicationState == .active else { stop(invalidate: false); publish(.needsOpen); return }
            activity = CLBackgroundActivitySession()
        }
        guard let capture = command?.capture, capture.expiresAt > Date() else {
            stop(invalidate: false)
            publish(.ready)
            return
        }
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, capture.expiresAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.stop(invalidate: true)
            self?.publish(.needsOpen)
        }
        guard captureID != capture.id || updates == nil else { return }
        stopUpdates()
        captureID = capture.id
        lastPoint = .distantPast
        lastQueued = Date()
        count = 0
        updates = Task {
            do {
                for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                    guard !Task.isCancelled else { break }
                    guard let current = command?.capture, current.id == capture.id, current.expiresAt > Date() else {
                        stop(invalidate: true)
                        publish(.needsOpen)
                        break
                    }
                    guard let location = update.location else { continue }
                    let point = WatchLocationPoint(at: location.timestamp, latitude: location.coordinate.latitude,
                                                   longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy)
                    guard current.contains(point, now: Date()), point.at > lastPoint else { continue }
                    let pending = try outbox.append(point, captureID: capture.id)
                    lastPoint = point.at
                    count += 1
                    if count == 1 || pending >= 60 || Date().timeIntervalSince(lastQueued) >= 60 {
                        try outbox.flush()
                        lastQueued = Date()
                        sendPending()
                        publish(.recording)
                    }
                }
            } catch { fail(error) }
        }
        publish(.recording)
    }

    private func stopUpdates() {
        updates?.cancel()
        updates = nil
        captureID = nil
        do { try outbox.flush(); sendPending() } catch { fail(error) }
    }

    private func stop(invalidate: Bool) {
        expiry?.cancel()
        expiry = nil
        stopUpdates()
        if invalidate { activity?.invalidate(); activity = nil }
    }

    private func sendPending() {
        guard WCSession.default.activationState == .activated else { return }
        do {
            let outstanding = Set(WCSession.default.outstandingUserInfoTransfers.compactMap { $0.userInfo["batchID"] as? String })
            for batch in try outbox.batches() where !outstanding.contains(batch.id.uuidString) {
                WCSession.default.transferUserInfo(["batchID": batch.id.uuidString, "batch": batch.data])
            }
        } catch { fail(error) }
    }

    private func publish(_ state: WatchLocationStatus.State) {
        self.state = state
        guard WCSession.default.activationState == .activated else { return }
        do {
            let status = WatchLocationStatus(state: state, captureID: command?.capture?.id, at: Date())
            let payload: [String: Any] = ["status": try JSONEncoder().encode(status)]
            try WCSession.default.updateApplicationContext(payload)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(payload, replyHandler: nil) { @Sendable error in
                    Self.log.debug("watch status deferred: \(error.localizedDescription, privacy: .public)")
                }
            }
        } catch { failure = error.localizedDescription }
    }

    private func fail(_ error: Error) {
        updates?.cancel()
        updates = nil
        activity?.invalidate()
        activity = nil
        failure = error.localizedDescription
        Self.log.error("watch recording failed: \(error.localizedDescription, privacy: .public)")
        publish(.failed)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { reconcile() }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["command"] as? Data
        Task { @MainActor in
            if let error { self.fail(error); return }
            if let data { self.accept(data) }
            self.foreground()
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["command"] as? Data else { return }
        Task { @MainActor in self.accept(data) }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        self.session(session, didReceiveApplicationContext: message)
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let value = userInfo["acknowledgedBatch"] as? String, let id = UUID(uuidString: value) else { return }
        Task { @MainActor in
            do { try self.outbox.acknowledge(id) } catch { self.fail(error) }
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.foreground() }
    }
    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        if let error { Task { @MainActor in self.failure = error.localizedDescription } }
    }
}
