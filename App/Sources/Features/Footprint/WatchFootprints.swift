import AppDiagnostics
import Foundation
import Observation
import os
import WatchConnectivity

@MainActor @Observable
final class WatchFootprints: NSObject, WCSessionDelegate {
    static let shared = WatchFootprints()
    private static let stateKey = "watchFootprints.captures"
    nonisolated private static let log = Logger(subsystem: "dev.innei.musubicho", category: "watch-footprints")
    nonisolated private static var inbox: URL { URL.applicationSupportDirectory.appending(path: "WatchFootprintInbox", directoryHint: .isDirectory) }

    private(set) var installed = false
    private(set) var watchState: WatchLocationStatus.State = .off
    private(set) var lastReceived: Date?
    private(set) var usingWatch = false
    private(set) var failure: String?
    @ObservationIgnored private var captures: [WatchLocationCapture] = []
    @ObservationIgnored private var command: WatchLocationCommand?
    @ObservationIgnored private var latestFix: Date?
    @ObservationIgnored private var lastStatus: WatchLocationStatus?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var journeyData: Data?

    func start() {
        guard !started, WCSession.isSupported() else { return }
        started = true
        if let data = UserDefaults.standard.data(forKey: Self.stateKey) {
            do { captures = try JSONDecoder().decode([WatchLocationCapture].self, from: data) }
            catch { failure = error.localizedDescription }
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
        WatchJourneySnapshotWriter.shared.start()
        drain()
    }

    func setJourneySnapshot(_ snapshot: WatchJourneySnapshot) {
        do {
            journeyData = try JSONEncoder().encode(snapshot)
            publish()
        } catch { failure = error.localizedDescription }
    }

    // Foreground and live sharing always stay on iPhone; an actual recent Watch fix is required before handoff.
    func update(enabled: Bool, background: Bool, fine: Bool, always: Bool, live: Bool, now: Date = Date()) -> Bool {
        let armed = enabled && fine && always
        let requested = WatchLocationPolicy.requestsWatch(enabled: enabled, background: background, fine: fine, always: always, live: live)
        captures.removeAll { ($0.endsAt ?? $0.expiresAt) < now.addingTimeInterval(-WatchLocationPolicy.history) }
        var capture = captures.last.flatMap { $0.endsAt == nil && $0.expiresAt > now ? $0 : nil }
        if !requested || !installed {
            closeCapture(at: now)
            capture = nil
            latestFix = nil
        } else if var current = capture {
            if current.expiresAt.timeIntervalSince(now) < 5 * 60 {
                current.expiresAt = now.addingTimeInterval(WatchLocationPolicy.lease)
                captures[captures.count - 1] = current
                capture = current
            }
        } else {
            closeCapture(at: now)
            let fresh = WatchLocationCapture(id: UUID(), startsAt: now, expiresAt: now.addingTimeInterval(WatchLocationPolicy.lease))
            captures.append(fresh)
            capture = fresh
            latestFix = nil
        }
        persist()
        if command?.armed != armed || command?.capture != capture {
            let issuedAt = max(now, (command?.issuedAt ?? .distantPast).addingTimeInterval(0.001))
            command = WatchLocationCommand(issuedAt: issuedAt, armed: armed, capture: capture)
            publish()
        }
        usingWatch = WatchLocationPolicy.canHandOff(requested: requested && installed && capture != nil, latestFix: latestFix, now: now)
        return usingWatch
    }

    func discardHistory() {
        captures = []
        latestFix = nil
        command = nil
        persist()
    }

    private func closeCapture(at now: Date) {
        guard let last = captures.indices.last, captures[last].endsAt == nil else { return }
        captures[last].endsAt = min(now, captures[last].expiresAt)
    }

    private func persist() {
        do { UserDefaults.standard.set(try JSONEncoder().encode(captures), forKey: Self.stateKey) }
        catch { failure = error.localizedDescription }
    }

    func settingsChanged() { publish() }

    private func publish() {
        guard WCSession.default.activationState == .activated else { return }
        do {
            let payload = try context()
            try WCSession.default.updateApplicationContext(payload)
            if WCSession.default.isReachable {
                // Objective-C invokes this block off-main; do not inherit MainActor isolation.
                WCSession.default.sendMessage(payload, replyHandler: nil) { @Sendable error in
                    Self.log.debug("watch command deferred: \(error.localizedDescription, privacy: .public)")
                }
            }
        } catch { failure = error.localizedDescription }
    }

    private func context() throws -> [String: Any] {
        var payload: [String: Any] = [:]
        if let command { payload["command"] = try JSONEncoder().encode(command) }
        if let journeyData { payload["journey"] = journeyData }
        payload.merge(WatchWorkoutsSetting.payload(FootprintRecorder.shared.settings.readWorkouts)) { _, new in new }
        return payload
    }

    private func receive(_ status: WatchLocationStatus) {
        guard abs(status.at.timeIntervalSinceNow) < WatchLocationPolicy.freshness,
              status.at > (lastStatus?.at ?? .distantPast) else { return }
        lastStatus = status
        watchState = status.state
        if status.captureID == command?.capture?.id && status.state != .recording { latestFix = nil }
        FootprintRecorder.shared.refresh()
    }

    private func drain() {
        guard started else { return }
        do {
            try FileManager.default.createDirectory(at: Self.inbox, withIntermediateDirectories: true)
            for url in try FileManager.default.contentsOfDirectory(at: Self.inbox, includingPropertiesForKeys: nil) {
                let acknowledgement: [String: Any]
                if url.pathExtension == "json" {
                    let batch = try JSONDecoder().decode(WatchLocationBatch.self, from: Data(contentsOf: url))
                    try importBatch(batch)
                    acknowledgement = ["acknowledgedBatch": batch.id.uuidString]
                } else if url.pathExtension == "checkin" {
                    let checkIn = try JSONDecoder().decode(WatchLocationCheckIn.self, from: Data(contentsOf: url))
                    try FootprintRecorder.shared.recordWatchCheckIn(checkIn)
                    acknowledgement = ["acknowledgedCheckIn": checkIn.id.uuidString]
                } else { continue }
                if WCSession.default.activationState == .activated {
                    WCSession.default.transferUserInfo(acknowledgement)
                    try FileManager.default.removeItem(at: url)
                }
            }
            failure = nil
        } catch {
            failure = error.localizedDescription
            Self.log.error("watch inbox failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            Task { await NetworkDiagnostics.shared.record(.init("watch.inbox"), phase: "failed", error: error) }
        }
        FootprintRecorder.shared.refresh()
    }

    private func importBatch(_ batch: WatchLocationBatch) throws {
        if let recording = batch.recording {
            try FootprintRecorder.shared.recordWatch(batch, recording: recording)
            lastReceived = Date()
            return
        }
        guard let capture = captures.first(where: { $0.id == batch.captureID }) else { return }
        let points = batch.points.filter { capture.contains($0, now: Date()) }.sorted { $0.at < $1.at }
        let current = capture.id == command?.capture?.id && capture.endsAt == nil
        try FootprintRecorder.shared.recordWatch(points, batchID: batch.id.uuidString, currentCapture: current)
        let stoppedAt = lastStatus.flatMap { $0.state == .recording ? nil : $0.at } ?? .distantPast
        guard current, let at = points.last?.at, at > stoppedAt else { return }
        latestFix = max(latestFix ?? .distantPast, at)
        lastReceived = Date()
        watchState = .recording
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WatchLocationPolicy.freshness))
            guard !Task.isCancelled, self != nil else { return }
            FootprintRecorder.shared.refresh()
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let installed = session.isPaired && session.isWatchAppInstalled && activationState == .activated
        Task { @MainActor in
            if let error { self.failure = error.localizedDescription }
            self.installed = installed
            FootprintRecorder.shared.refresh()
            self.publish()
            self.drain()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let installed = session.isPaired && session.isWatchAppInstalled
        Task { @MainActor in
            self.installed = installed
            FootprintRecorder.shared.refresh()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.publish() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["status"] as? Data,
              let status = try? JSONDecoder().decode(WatchLocationStatus.self, from: data) else { return }
        Task { @MainActor in self.receive(status) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        self.session(session, didReceiveApplicationContext: message)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            FootprintRecorder.shared.refresh()
            reply((try? self.context()) ?? [:])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if let workouts = WatchWorkoutsSetting.read(userInfo) {
            Task { @MainActor in await WorkoutRouteImporter.shared.setEnabled(workouts, askingHealth: false) }
            return
        }
        if let data = userInfo["checkIn"] as? Data {
            receiveCheckIn(data)
            return
        }
        guard let data = userInfo["batch"] as? Data, data.count <= 256_000,
              let batch = try? JSONDecoder().decode(WatchLocationBatch.self, from: data), batch.points.count <= 120 else { return }
        if let recording = batch.recording {
            guard recording.id == batch.captureID, recording.startedAt.timeIntervalSince1970.isFinite,
                  recording.startedAt <= Date(), (recording.journeyID?.count ?? 0) <= 40 else { return }
        }
        do {
            try FileManager.default.createDirectory(at: Self.inbox, withIntermediateDirectories: true)
            try data.write(to: Self.inbox.appending(path: "\(batch.id.uuidString).json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Task { @MainActor in self.drain() }
        } catch {
            Self.log.error("watch batch not acknowledged: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            Task { await NetworkDiagnostics.shared.record(.init("watch.batch"), phase: "failed", error: error) }
            Task { @MainActor in self.failure = error.localizedDescription }
        }
    }

    nonisolated private func receiveCheckIn(_ data: Data) {
        guard data.count <= 8_000, let checkIn = try? JSONDecoder().decode(WatchLocationCheckIn.self, from: data), checkIn.isValid(at: Date()) else { return }
        do {
            try FileManager.default.createDirectory(at: Self.inbox, withIntermediateDirectories: true)
            try data.write(to: Self.inbox.appending(path: "\(checkIn.id.uuidString).checkin"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Task { @MainActor in self.drain() }
        } catch {
            Self.log.error("watch check-in not acknowledged: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            Task { await NetworkDiagnostics.shared.record(.init("watch.checkin"), phase: "failed", error: error) }
            Task { @MainActor in self.failure = error.localizedDescription }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.installed = false; self.latestFix = nil; FootprintRecorder.shared.refresh() }
    }
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
