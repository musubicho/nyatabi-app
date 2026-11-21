import Foundation
import WatchConnectivity
import WidgetKit

extension WatchFootprintRecorder {
    func requestContext() {
        connected = WCSession.default.isReachable
        guard WCSession.default.activationState == .activated else { return }
        WCSession.default.sendMessage(["requestCommand": true], replyHandler: { @Sendable [weak self] reply in
            let command = reply["command"] as? Data, journey = reply["journey"] as? Data, workouts = WatchWorkoutsSetting.read(reply)
            Task { @MainActor in self?.accept(command: command, journey: journey, workouts: workouts) }
        }, errorHandler: { @Sendable error in Self.log.debug("phone unavailable: \(error.localizedDescription, privacy: .public)") })
    }

    func accept(command data: Data?, journey: Data?, workouts: Bool? = nil) {
        if let workouts {
            readWorkouts = workouts
            UserDefaults.standard.set(workouts, forKey: WatchWorkoutsSetting.key)
        }
        if let journey {
            do {
                let next = try JSONDecoder().decode(WatchJourneySnapshot.self, from: journey)
                if next.updatedAt >= snapshot.updatedAt, try WatchJourneyCache.write(next) {
                    snapshot = next
                    WidgetCenter.shared.reloadTimelines(ofKind: WatchJourneyCache.widgetKind)
                }
            } catch { failure = error.localizedDescription }
        }
        if let data {
            do {
                let next = try JSONDecoder().decode(WatchLocationCommand.self, from: data)
                if next.issuedAt >= (command?.issuedAt ?? .distantPast) {
                    command = next
                    save(next, key: "command")
                    reconcile()
                }
            } catch { failure = error.localizedDescription }
        }
        reconcile()
    }

    func refreshPendingCount() {
        do { pendingCount = try outbox.pendingCount() }
        catch { failure = error.localizedDescription }
    }

    func sendPending() {
        refreshPendingCount()
        guard WCSession.default.activationState == .activated else { return }
        do {
            let outstanding = WCSession.default.outstandingUserInfoTransfers
            let batches = Set(outstanding.compactMap { $0.userInfo["batchID"] as? String })
            for batch in try outbox.batches(excluding: batches) {
                WCSession.default.transferUserInfo(["batchID": batch.id.uuidString, "batch": batch.data])
            }
            let checkIns = Set(outstanding.compactMap { $0.userInfo["checkInID"] as? String })
            for checkIn in try outbox.checkIns() where !checkIns.contains(checkIn.id.uuidString) {
                WCSession.default.transferUserInfo(["checkInID": checkIn.id.uuidString, "checkIn": try JSONEncoder().encode(checkIn)])
            }
        } catch { failure = error.localizedDescription }
    }

    func publish(_ state: WatchLocationStatus.State) {
        self.state = state
        guard WCSession.default.activationState == .activated else { return }
        do {
            let status = WatchLocationStatus(state: state, captureID: activeCapture?.id, at: Date())
            let payload: [String: Any] = ["status": try JSONEncoder().encode(status)]
            try WCSession.default.updateApplicationContext(payload)
            if WCSession.default.isReachable {
                WCSession.default.sendMessage(payload, replyHandler: nil) { @Sendable error in
                    Self.log.debug("watch status deferred: \(error.localizedDescription, privacy: .public)")
                }
            }
        } catch { Self.log.debug("watch status deferred: \(error.localizedDescription, privacy: .public)") }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let command = session.receivedApplicationContext["command"] as? Data
        let journey = session.receivedApplicationContext["journey"] as? Data
        let workouts = WatchWorkoutsSetting.read(session.receivedApplicationContext)
        Task { @MainActor in
            // Connectivity failures must leave the cached itinerary and local recorder available.
            if let error { Self.log.debug("session activation failed: \(error.localizedDescription, privacy: .public)") }
            self.accept(command: command, journey: journey, workouts: workouts)
            self.requestContext()
            self.sendPending()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let command = applicationContext["command"] as? Data, journey = applicationContext["journey"] as? Data
        let workouts = WatchWorkoutsSetting.read(applicationContext)
        Task { @MainActor in self.accept(command: command, journey: journey, workouts: workouts) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        self.session(session, didReceiveApplicationContext: message)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let batch = (userInfo["acknowledgedBatch"] as? String).flatMap(UUID.init(uuidString:))
        let checkIn = (userInfo["acknowledgedCheckIn"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in
            do {
                if let batch { try self.outbox.acknowledge(batch) }
                if let checkIn { try self.outbox.acknowledgeCheckIn(checkIn) }
                self.refreshPendingCount()
            } catch { self.failure = error.localizedDescription }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.requestContext(); self.sendPending() }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        if let error { Self.log.debug("transfer deferred: \(error.localizedDescription, privacy: .public)") }
    }
}
