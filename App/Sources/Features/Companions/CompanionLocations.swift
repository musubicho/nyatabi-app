import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import Observation
import os

@MainActor @Observable
final class CompanionLocations {
    static let shared = CompanionLocations()
    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "companions")
    nonisolated private static let reportInterval: TimeInterval = 300
    nonisolated private static let reportDistance: CLLocationDistance = 500
    private static let fixLifetime: TimeInterval = 24 * 3_600
    static let locateTimeout: Duration = .seconds(30)

    enum Locate: Equatable { case waiting, unreachable, failed }

    struct Companion: Identifiable, Hashable {
        var id: EntityID
        var name: String
        var avatar: String?
        var fix: CompanionFix?
    }

    private(set) var fixes: [EntityID: [EntityID: CompanionFix]] = [:]
    private(set) var locating: [EntityID: Locate] = [:]
    private(set) var sharing: [EntityID: Bool] = [:]
    @ObservationIgnored private var reportable: Set<EntityID> = []
    @ObservationIgnored private var reported: [EntityID: (location: CLLocation, at: Date)] = [:]
    @ObservationIgnored private var stopping: Set<EntityID> = []
    @ObservationIgnored private let pushManager = CLLocationManager()
    @ObservationIgnored private var pushState: PushState = .idle

    private enum PushState { case idle, registering, registered }

    func start() {
        CompanionShare.relayBaseURL = AppServices.relayBaseURL
        CompanionShare.syncToken(UserDefaults.standard.string(forKey: RelayClient.tokenKey))
    }

    // Runs before the engine connects: the relay replays shared locations right after connecting, and an unset handler drops them.
    nonisolated static func listen(to sync: SyncEngine) async {
        await sync.onCompanionLocation { update in Task { @MainActor in CompanionLocations.shared.apply(update) } }
        await sync.onCompanionReset { ledgerId in Task { @MainActor in CompanionLocations.shared.reset(ledgerId) } }
    }

    func apply(_ update: CompanionUpdate) {
        var ledger = fixes[update.ledgerId] ?? [:]
        ledger[update.deviceId] = update.fix
        fixes[update.ledgerId] = ledger
        locating[update.deviceId] = nil
    }

    func reset(_ ledgerId: EntityID?) {
        if let ledgerId { fixes[ledgerId] = nil } else { fixes = [:] }
    }

    func companions(in ledgerId: EntityID) -> [Companion] {
        let cutoff = Date().addingTimeInterval(-Self.fixLifetime)
        let fixes = (self.fixes[ledgerId] ?? [:]).filter { $0.value.at > cutoff }
        let me = AppServices.actorId
        let rows = (try? AppServices.store.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.actorId, p.name, p.avatar FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.deletedAt IS NULL AND p.deletedAt IS NULL ORDER BY p.createdAt
                """, arguments: [ledgerId.description])
        }) ?? []
        return rows.compactMap { row -> Companion? in
            let actorId: EntityID = row["actorId"]
            guard actorId != me else { return nil }
            return Companion(id: actorId, name: row["name"], avatar: row["avatar"], fix: fixes[actorId])
        }
    }

    func isSharing(_ ledgerId: EntityID) -> Bool {
        sharing[ledgerId] ?? CompanionShare.isSharing(ledgerId.description)
    }

    func setSharing(_ on: Bool, ledgerId: EntityID) {
        CompanionShare.setSharing(on, ledgerId: ledgerId.description)
        sharing[ledgerId] = on
        reported[ledgerId] = nil
        if on {
            CompanionShare.pendingStops.remove(ledgerId.description)
            FootprintRecorder.shared.refresh()
        } else {
            reportable.remove(ledgerId)
            CompanionShare.setReportable(Set(reportable.map(\.description)))
            stop(ledgerId)
        }
    }

    func locate(ledgerId: EntityID, deviceId: EntityID) {
        guard locating[deviceId] != .waiting else { return }
        locating[deviceId] = .waiting
        let requested = fixes[ledgerId]?[deviceId]?.at
        Task {
            let sent: Bool
            do { sent = try await AppServices.relay.locate(ledgerId: ledgerId, deviceId: deviceId) } catch {
                Self.log.error("locate failed: \(String(describing: error), privacy: .public)")
                locating[deviceId] = .failed
                return
            }
            guard sent else { locating[deviceId] = .unreachable; return }
            try? await Task.sleep(for: Self.locateTimeout)
            if locating[deviceId] == .waiting, fixes[ledgerId]?[deviceId]?.at == requested { locating[deviceId] = .unreachable }
        }
    }

    func refresh(windows: [FootprintWindow], authorizedAlways: Bool) -> Bool {
        let synced = Set(((try? AppServices.store.syncLedgers()) ?? []).filter { $0.state == .active }.map(\.ledgerId))
        let next = Set(windows.map(\.ledgerId).filter { synced.contains($0) && isSharing($0) && !companions(in: $0).isEmpty })
        for ledgerId in reportable.subtracting(next) where reported[ledgerId] != nil { stop(ledgerId) }
        reportable = next
        CompanionShare.setReportable(Set(next.map(\.description)))
        CompanionShare.syncToken(UserDefaults.standard.string(forKey: RelayClient.tokenKey))
        for ledgerId in CompanionShare.pendingStops.compactMap(EntityID.init) { stop(ledgerId) }
        if authorizedAlways, !next.isEmpty { registerLocationPushIfNeeded() }
        return !next.isEmpty
    }

    func report(_ location: CLLocation) {
        for ledgerId in reportable {
            guard Self.shouldReport(location, last: reported[ledgerId], now: Date()) else { continue }
            reported[ledgerId] = (location, Date())
            let fix = CompanionFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy, at: location.timestamp)
            Task {
                do {
                    try await AppServices.relay.shareLocation(ledgerId: ledgerId, fix: fix)
                    if !isSharing(ledgerId) { stop(ledgerId) }
                } catch {
                    Self.log.error("share failed: \(String(describing: error), privacy: .public)")
                    reported[ledgerId] = nil
                }
            }
        }
    }

    nonisolated static func shouldReport(_ location: CLLocation, last: (location: CLLocation, at: Date)?, now: Date) -> Bool {
        guard now.timeIntervalSince(location.timestamp) < reportInterval else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last.at) >= reportInterval || last.location.distance(from: location) >= reportDistance
    }

    private func stop(_ ledgerId: EntityID) {
        reported[ledgerId] = nil
        CompanionShare.pendingStops.insert(ledgerId.description)
        guard stopping.insert(ledgerId).inserted else { return }
        Task {
            defer { stopping.remove(ledgerId) }
            do {
                try await AppServices.relay.stopSharingLocation(ledgerId: ledgerId)
                CompanionShare.pendingStops.remove(ledgerId.description)
            } catch RelayError.forbidden, RelayError.membershipRemoved, RelayError.gone {
                CompanionShare.pendingStops.remove(ledgerId.description)
            } catch {
                Self.log.error("stop sharing failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func registerLocationPushIfNeeded() {
        guard pushState == .idle, pushManager.authorizationStatus == .authorizedAlways,
              let configured = Bundle.main.object(forInfoDictionaryKey: "APNsEnvironment") as? String,
              let environment = PushEnvironment(rawValue: configured) else { return }
        pushState = .registering
        pushManager.startMonitoringLocationPushes { @Sendable data, error in
            Task { @MainActor in
                let locations = CompanionLocations.shared
                guard let data else {
                    Self.log.error("location push unavailable: \(String(describing: error), privacy: .public)")
                    locations.pushState = .idle
                    return
                }
                let token = data.map { String(format: "%02x", $0) }.joined()
                do {
                    try await AppServices.relay.registerLocationPush(token: token, environment: environment)
                    CompanionShare.syncToken(UserDefaults.standard.string(forKey: RelayClient.tokenKey))
                    locations.pushState = .registered
                } catch {
                    locations.pushState = .idle
                }
            }
        }
    }
}
