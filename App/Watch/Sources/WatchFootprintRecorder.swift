import CoreLocation
import Observation
import os
import WatchConnectivity
import WatchKit
import WidgetKit

@MainActor @Observable
final class WatchFootprintRecorder: NSObject, @preconcurrency CLLocationManagerDelegate, WCSessionDelegate {
    static let shared = WatchFootprintRecorder()
    nonisolated static let log = Logger(subsystem: "dev.innei.musubicho.watchkitapp", category: "footprints")
    var state: WatchLocationStatus.State = .off
    var count = 0
    var failure: String?
    var armed = false
    var paused = false
    var connected = false
    var pendingCount = 0
    var snapshot = WatchJourneyCache.read()
    var selectedJourneyID = UserDefaults.standard.string(forKey: "watch.selectedJourney")
    var recordingState: WatchRecordingState?
    var lastCheckIn: WatchLocationCheckIn?
    var locating = false
    var readWorkouts: Bool? = UserDefaults.standard.object(forKey: WatchWorkoutsSetting.key) as? Bool
    @ObservationIgnored let manager = CLLocationManager()
    @ObservationIgnored let outbox = WatchLocationOutbox()
    @ObservationIgnored var command: WatchLocationCommand?
    @ObservationIgnored var activity: CLBackgroundActivitySession?
    @ObservationIgnored var updates: Task<Void, Never>?
    @ObservationIgnored var expiry: Task<Void, Never>?
    @ObservationIgnored var checkInTimeout: Task<Void, Never>?
    @ObservationIgnored var captureID: UUID?
    @ObservationIgnored var lastQueued = Date.distantPast
    @ObservationIgnored var lastPoint = Date.distantPast
    @ObservationIgnored var started = false
    @ObservationIgnored var storageReady = false
    @ObservationIgnored var pendingCheckIn: (journeyID: String?, name: String?)?
    @ObservationIgnored var automaticPaused = UserDefaults.standard.bool(forKey: "paused")

    var journey: WatchJourney? { snapshot.journey(id: selectedJourneyID) }
    var localRecording: WatchRecording? { recordingState.flatMap { $0.recording.endedAt == nil ? $0.recording : nil } }
    var canRecord: Bool { snapshot.recordingAccess?.allowsRecording() == true }
    var activeCapture: WatchLocationCapture? {
        if let localRecording {
            return WatchLocationCapture(id: localRecording.id, startsAt: localRecording.startedAt, expiresAt: localRecording.expiresAt)
        }
        return command?.capture
    }

    func start() {
        guard !started else { return }
        started = true
        manager.delegate = self
        recoverStorage()
        command = restore(WatchLocationCommand.self, key: "command")
        recordingState = WatchJourneyCache.activity()
        lastCheckIn = restore(WatchLocationCheckIn.self, key: "watch.lastCheckIn")
        count = recordingState?.count ?? 0
        WCSession.default.delegate = self
        WCSession.default.activate()
        reconcile()
    }

    func foreground() {
        start()
        if !storageReady { recoverStorage() }
        reconcile()
        requestContext()
        sendPending()
    }

    func selectJourney(_ id: String) {
        selectedJourneyID = id
        UserDefaults.standard.set(id, forKey: "watch.selectedJourney")
    }

    func startRecording() {
        start()
        guard localRecording == nil else { return }
        guard canRecord else { failure = String(localized: "Footprint recording comes with Pro. Refresh your access from iPhone."); return }
        recordingState = WatchRecordingState(recording: WatchRecording(id: UUID(), journeyID: journey?.id, startedAt: Date()), paused: false, count: 0)
        count = 0
        failure = nil
        persistRecording(reloadWidget: true)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        reconcile()
    }

    func endRecording() {
        guard localRecording != nil else { return }
        recordingState?.finish()
        automaticPaused = true
        UserDefaults.standard.set(true, forKey: "paused")
        persistRecording(reloadWidget: true)
        stop(invalidate: true)
        reconcile()
    }

    func setPaused(_ value: Bool) {
        if !value, !canRecord { failure = String(localized: "Footprint recording comes with Pro. Refresh your access from iPhone."); return }
        if localRecording != nil {
            recordingState?.setPaused(value)
            persistRecording(reloadWidget: true)
        } else {
            automaticPaused = value
            UserDefaults.standard.set(value, forKey: "paused")
        }
        if !value { failure = nil }
        reconcile()
    }

    func allowLocation() {
        if localRecording != nil || pendingCheckIn != nil { manager.requestWhenInUseAuthorization() }
        else { manager.requestAlwaysAuthorization() }
    }

    func reconcile() {
        if let localRecording, localRecording.isExpired(at: Date()) { return endRecording() }
        armed = localRecording != nil || command?.armed == true
        paused = localRecording == nil ? automaticPaused : recordingState?.paused == true
        guard storageReady else { publish(.failed); return }
        guard armed else { stop(invalidate: true); publish(.off); return }
        if localRecording != nil, !canRecord {
            recordingState?.setPaused(true)
            persistRecording(reloadWidget: true)
            stop(invalidate: true)
            failure = String(localized: "Footprint recording comes with Pro. Refresh your access from iPhone.")
            publish(.paused)
            return
        }
        guard !paused else { stop(invalidate: true); publish(.paused); return }
        let authorized = manager.authorizationStatus == .authorizedAlways
            || (localRecording != nil && manager.authorizationStatus == .authorizedWhenInUse)
        guard authorized, manager.accuracyAuthorization == .fullAccuracy else {
            stop(invalidate: true)
            publish(.needsPermission)
            return
        }
        guard let capture = activeCapture, capture.expiresAt > Date() else { stop(invalidate: true); publish(.ready); return }
        if activity == nil {
            guard WKApplication.shared().applicationState == .active else { publish(.needsOpen); return }
            activity = CLBackgroundActivitySession()
        }
        scheduleExpiry(for: capture)
        guard captureID != capture.id || updates == nil else { return }
        stopUpdates()
        captureID = capture.id
        lastPoint = recordingState?.latest?.at ?? .distantPast
        lastQueued = Date()
        beginUpdates(for: capture)
        publish(.recording)
    }

    func persistRecording(reloadWidget: Bool = false) {
        do { try WatchJourneyCache.writeActivity(recordingState) }
        catch { fail(error); return }
        if reloadWidget { WidgetCenter.shared.reloadTimelines(ofKind: WatchJourneyCache.widgetKind) }
    }

    func save<T: Encodable>(_ value: T, key: String) {
        do { UserDefaults.standard.set(try JSONEncoder().encode(value), forKey: key) }
        catch { fail(error) }
    }

    private func restore<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func recoverStorage() {
        do { try outbox.recover(); storageReady = true; refreshPendingCount() }
        catch { storageReady = false; fail(error) }
    }

    func fail(_ error: Error) {
        if error is CocoaError { storageReady = false }
        updates?.cancel()
        updates = nil
        activity?.invalidate()
        activity = nil
        failure = error.localizedDescription
        Self.log.error("watch recording failed: \(error.localizedDescription, privacy: .public)")
        publish(.failed)
    }
}
