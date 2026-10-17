import AppDiagnostics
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
    nonisolated private static let liveInterval: TimeInterval = 5
    private static let refreshWait: Duration = .seconds(10)
    private static let fixLifetime: TimeInterval = 24 * 3_600
    static let locateTimeout: Duration = .seconds(30)

    enum Locate: Equatable { case waiting, unreachable, failed, cooldown, limitReached }

    struct Companion: Identifiable, Hashable {
        var id: EntityID
        var name: String
        var avatar: String?
        var fix: CompanionFix?
    }

    private(set) var fixes: [EntityID: [EntityID: CompanionFix]] = [:]
    private(set) var locating: [EntityID: Locate] = [:]
    private(set) var sharing: [EntityID: Bool] = [:]
    private(set) var refreshing: Set<EntityID> = []
    private(set) var ownFixes: [EntityID: CompanionFix] = [:]
    @ObservationIgnored private var reportable: Set<EntityID> = []
    @ObservationIgnored private var reported: [EntityID: (location: CLLocation, at: Date)] = [:]
    @ObservationIgnored private var stopping: Set<EntityID> = []
    private var history: [EntityID: [EntityID: CompanionFixHistory]] = [:]
    @ObservationIgnored private let pushManager = CLLocationManager()
    @ObservationIgnored private var pushState: PushState = .idle
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private(set) lazy var sources = makeSources()

    private enum PushState { case idle, registering, registered }

    private func makeSources() -> CompanionLive {
        CompanionLive(isSharing: { [weak self] in self?.isSharing($0) ?? false },
                      stopReporting: { [weak self] in self?.stop($0) },
                      liveStop: { try await AppServices.group.liveStop(ledgerId: $0, id: $1) },
                      changed: { FootprintRecorder.shared.refresh() })
    }

    func start() {
        CompanionShare.relayBaseURL = AppServices.relayBaseURL
        CompanionShare.syncToken(UserDefaults.standard.string(forKey: RelayClient.tokenKey))
        followLiveLocations()
    }

    private func followLiveLocations() {
        guard following == nil else { return }
        let rows = AppServices.groupStore.liveLocations(sentFrom: AppServices.actorId)
        following = Task { [weak self] in
            do {
                for try await messages in rows { self?.sources.follow(messages) }
            } catch {
                Self.log.error("live location rows unavailable: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("companion.rows"), phase: "failed", error: error) }
            }
        }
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
        if let fix = update.fix { remember(fix, ledgerId: update.ledgerId, deviceId: update.deviceId) }
    }

    func lastFix(ledgerId: EntityID, deviceId: EntityID, atOrBefore date: Date) -> CompanionFix? {
        history[ledgerId]?[deviceId]?.last(atOrBefore: date)
    }

    private func remember(_ fix: CompanionFix, ledgerId: EntityID, deviceId: EntityID) {
        history[ledgerId, default: [:]][deviceId, default: CompanionFixHistory()].record(fix)
    }

    func reset(_ ledgerId: EntityID?) {
        if let ledgerId { fixes[ledgerId] = nil } else { fixes = [:] }
    }

    func forgetAccount() {
        fixes = [:]
        ownFixes = [:]
        history = [:]
    }

    static func coordinates(of companions: [Companion], focus: Set<EntityID>) -> [CLLocationCoordinate2D] {
        let located = companions.filter { $0.fix != nil }
        let focused = located.filter { focus.contains($0.id) }
        return (focused.isEmpty ? located : focused).compactMap(\.fix).map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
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
            if !sources.isSharingLive(ledgerId) {
                reportable.remove(ledgerId)
                CompanionShare.setReportable(Set(reportable.map(\.description)))
                stop(ledgerId)
            }
            FootprintRecorder.shared.refresh()
        }
    }

    func locate(ledgerId: EntityID, deviceId: EntityID) {
        guard locating[deviceId] != .waiting else { return }
        locating[deviceId] = .waiting
        let requested = fixes[ledgerId]?[deviceId]?.at
        Task {
            let result: LocateResult
            do { result = try await AppServices.relay.locate(ledgerId: ledgerId, deviceId: deviceId) } catch {
                Self.log.error("locate failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("companion.locate"), phase: "failed", error: error) }
                locating[deviceId] = .failed
                return
            }
            switch result {
            case .sent: break
            case .unreachable: locating[deviceId] = .unreachable; return
            case .cooldown: locating[deviceId] = .cooldown; return
            case .limitReached: locating[deviceId] = .limitReached; return
            }
            try? await Task.sleep(for: Self.locateTimeout)
            if locating[deviceId] == .waiting, fixes[ledgerId]?[deviceId]?.at == requested { locating[deviceId] = .unreachable }
        }
    }

    var live: Set<EntityID> { sources.ledgers }

    var isLiveSharing: Bool { !live.isDisjoint(with: reportable) }

    var hasLiveShare: Bool { !reportable.isDisjoint(with: sources.shares.keys) }

    func isLiveSharing(_ ledgerId: EntityID) -> Bool { live.contains(ledgerId) && reportable.contains(ledgerId) }

    func setLive(_ on: Bool, ledgerId: EntityID) {
        guard on != sources.watching.contains(ledgerId) else { return }
        sources.watch(on, ledgerId: ledgerId)
        if on {
            reported[ledgerId] = nil
            refreshCompanions(in: ledgerId)
            CompanionRoute.requestNotificationsIfNeeded()
        }
        FootprintRecorder.shared.refresh()
    }

    func stopLive(ledgerId: EntityID) async throws {
        try await sources.stop(ledgerId: ledgerId)
    }

    private func refreshCompanions(in ledgerId: EntityID) {
        guard refreshing.insert(ledgerId).inserted else { return }
        Task {
            defer { refreshing.remove(ledgerId) }
            guard let woken = try? await AppServices.relay.refreshLocations(ledgerId: ledgerId), woken > 0 else { return }
            try? await Task.sleep(for: Self.refreshWait)
        }
    }

    func refresh(windows: [FootprintWindow], authorizedAlways: Bool) -> Bool {
        let synced = Set(((try? AppServices.store.syncLedgers()) ?? []).filter { $0.state == .active }.map(\.ledgerId))
        let next = Self.reportable(windows: Set(windows.map(\.ledgerId)), shares: Set(sources.shares.keys), synced: synced,
                                   isSharing: isSharing, hasCompanions: { !self.companions(in: $0).isEmpty })
        for ledgerId in reportable.subtracting(next) where reported[ledgerId] != nil { stop(ledgerId) }
        reportable = next
        CompanionShare.setReportable(Set(next.map(\.description)))
        publishDirectory(for: next)
        CompanionShare.syncToken(UserDefaults.standard.string(forKey: RelayClient.tokenKey))
        for ledgerId in CompanionShare.pendingStops.compactMap(EntityID.init) {
            if sources.isSharingLive(ledgerId) { CompanionShare.pendingStops.remove(ledgerId.description) } else { stop(ledgerId) }
        }
        if authorizedAlways, !next.isEmpty { registerLocationPushIfNeeded() }
        return !next.isEmpty
    }

    static func reportable(windows: Set<EntityID>, shares: Set<EntityID>, synced: Set<EntityID>,
                           isSharing: (EntityID) -> Bool, hasCompanions: (EntityID) -> Bool) -> Set<EntityID> {
        windows.filter(isSharing).union(shares).filter { synced.contains($0) && hasCompanions($0) }
    }

    func report(_ location: CLLocation) {
        guard !AppServices.relay.compatibility.requiresUpgrade else { return }
        for ledgerId in reportable {
            let live = live.contains(ledgerId)
            guard Self.shouldReport(location, last: reported[ledgerId], now: Date(), live: live) else { continue }
            reported[ledgerId] = (location, Date())
            let fix = CompanionFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                                   at: location.timestamp, live: live)
            ownFixes[ledgerId] = fix
            remember(fix, ledgerId: ledgerId, deviceId: AppServices.actorId)
            Task {
                do {
                    try await AppServices.relay.shareLocation(ledgerId: ledgerId, fix: fix)
                    if !isSharing(ledgerId), !sources.isSharingLive(ledgerId) { stop(ledgerId) }
                } catch {
                    Self.log.error("share failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                    Task { await NetworkDiagnostics.shared.record(.init("companion.share"), phase: "failed", error: error) }
                    reported[ledgerId] = nil
                }
            }
        }
    }

    nonisolated static func shouldReport(_ location: CLLocation, last: (location: CLLocation, at: Date)?, now: Date, live: Bool = false) -> Bool {
        guard now.timeIntervalSince(location.timestamp) < reportInterval else { return false }
        guard let last else { return true }
        if live { return now.timeIntervalSince(last.at) >= liveInterval }
        return now.timeIntervalSince(last.at) >= reportInterval || last.location.distance(from: location) >= reportDistance
    }

    private func publishDirectory(for ledgerIds: Set<EntityID>) {
        let ids = ledgerIds.map(\.description)
        let trips = (try? AppServices.store.writer.read { try Ledger.filter(keys: ids).fetchAll($0) }) ?? []
        let people = ledgerIds.flatMap(companions(in:)).map { ($0.id.description, $0.name) }
        CompanionShare.setDirectory(people: Dictionary(people, uniquingKeysWith: { first, _ in first }),
                                    trips: Dictionary(trips.map { ($0.id.description, $0.name) }, uniquingKeysWith: { first, _ in first }))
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
                Self.log.error("stop sharing failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("companion.stop"), phase: "failed", error: error) }
            }
        }
    }

    private func registerLocationPushIfNeeded() {
        guard !AppServices.relay.compatibility.requiresUpgrade else { return }
        guard pushState == .idle, pushManager.authorizationStatus == .authorizedAlways,
              let configured = Bundle.main.object(forInfoDictionaryKey: "APNsEnvironment") as? String,
              let environment = PushEnvironment(rawValue: configured) else { return }
        pushState = .registering
        pushManager.startMonitoringLocationPushes { @Sendable data, error in
            Task { @MainActor in
                let locations = CompanionLocations.shared
                guard let data else {
                    let ns = error.map { $0 as NSError }
                    Self.log.error("location push unavailable: \(ns?.domain ?? "none", privacy: .public) \(ns?.code ?? 0, privacy: .public)")
                    Task { await NetworkDiagnostics.shared.record(.init("companion.push"), phase: "failed", error: error) }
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
