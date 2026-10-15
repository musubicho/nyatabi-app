import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import os
import Observation

@MainActor final class WatchJourneySnapshotWriter {
    static let shared = WatchJourneySnapshotWriter()
    nonisolated private static let log = Logger(subsystem: "dev.innei.musubicho", category: "watch-journey")
    private var observation: AnyDatabaseCancellable?
    private var pending: Task<Void, Never>?
    private var accessObservation: Task<Void, Never>?

    func start() {
        guard observation == nil else { return }
        observation = DatabaseRegionObservation(tracking: .fullDatabase).start(
            in: AppServices.store.writer,
            onError: { @Sendable error in Self.log.error("journey observation failed: \(error, privacy: .public)") },
            onChange: { @Sendable [weak self] _ in Task { @MainActor in self?.refresh() } }
        )
        NotificationCenter.default.addObserver(forName: LedgerAccess.changed, object: nil, queue: .main) { @Sendable [weak self] _ in
            Task { @MainActor in self?.refresh(immediately: true) }
        }
        refresh(immediately: true)
        accessObservation = Task { [weak self] in
            for await _ in Observations({ Self.recordingAccess }) { self?.refresh(immediately: true) }
        }
    }

    func refresh(immediately: Bool = false) {
        pending?.cancel()
        let store = AppServices.store
        let protected = LedgerAccess.shared.protectedIds
        let access = Self.recordingAccess
        pending = Task {
            if !immediately { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            do {
                let snapshot = try await store.writer.read { db in
                    try Self.build(db, actorID: store.actorId, protected: protected, now: Date(), recordingAccess: access)
                }
                guard !Task.isCancelled else { return }
                WatchFootprints.shared.setJourneySnapshot(snapshot)
            } catch { Self.log.error("journey snapshot failed: \(error, privacy: .public)") }
        }
    }

    private static var recordingAccess: WatchRecordingAccess {
        let billing = BillingModel.shared
        guard billing.isPro else { return .init(active: false) }
        guard !DeveloperMode.isSandbox, !billing.ownsApp, billing.status?.lifetime != true else { return .init(active: true) }
        return .init(active: true, expiresAt: billing.status?.proExpiresAt)
    }

    nonisolated static func build(_ db: Database, actorID: EntityID, protected: Set<EntityID>, now: Date,
                                  recordingAccess: WatchRecordingAccess = .init(active: false)) throws -> WatchJourneySnapshot {
        let rows = try HomeRow.fetchAll(db, actorId: actorID, now: now)
            .filter { $0.ledger.isTrip && $0.ledger.deletedAt == nil && $0.ledger.archivedAt == nil && !protected.contains($0.id) }
        let sorted = rows.sorted {
            let left = $0.ledger, right = $1.ledger
            let leftRank = priority(left, at: now), rightRank = priority(right, at: now)
            if leftRank != rightRank { return leftRank < rightRank }
            if leftRank < 2 { return (left.startsOn ?? "", left.id) < (right.startsOn ?? "", right.id) }
            return (left.updatedAt, left.id) > (right.updatedAt, right.id)
        }
        var snapshot = WatchJourneySnapshot(updatedAt: now, journeys: [], recordingAccess: recordingAccess)
        for row in sorted.prefix(4) {
            let ledger = row.ledger
            let plans = try LedgerStore.fetchPlans(db, ledgerId: ledger.id)
            let places = Dictionary(uniqueKeysWithValues: try LedgerStore.fetchPlaces(db, ledgerId: ledger.id).map { ($0.id, $0) })
            let day = LocalClock.string(now, in: HomePicker.zone(of: ledger))
            let relevant = plans.filter { $0.deletedAt == nil && $0.canceledAt == nil && ($0.endDate ?? $0.startDate ?? "") >= day }
                .sorted { ($0.startDate ?? "", $0.startTime ?? "", $0.id) < ($1.startDate ?? "", $1.startTime ?? "", $1.id) }
            let journey = WatchJourney(id: ledger.id.description, name: String(ledger.name.prefix(100)), timeZone: HomePicker.zone(of: ledger).identifier,
                                       startsOn: ledger.startsOn, endsOn: ledger.endsOn,
                                       plans: relevant.prefix(32).map { plan($0, places: places, zone: HomePicker.zone(of: ledger).identifier) })
            snapshot.journeys.append(journey)
        }
        // Leave room for the recording command within WatchConnectivity's property-list payload.
        while try JSONEncoder().encode(snapshot).count > 48_000 {
            guard let index = snapshot.journeys.indices.last else { break }
            if snapshot.journeys[index].plans.isEmpty { snapshot.journeys.removeLast() }
            else { snapshot.journeys[index].plans.removeLast() }
        }
        return snapshot
    }

    nonisolated private static func priority(_ ledger: Ledger, at now: Date) -> Int {
        let day = LocalClock.string(now, in: HomePicker.zone(of: ledger))
        if let start = ledger.startsOn, let end = ledger.endsOn, start <= day, end >= day { return 0 }
        if let start = ledger.startsOn, start > day { return 1 }
        return 2
    }

    nonisolated private static func plan(_ plan: Plan, places: [EntityID: Place], zone: String) -> WatchJourneyPlan {
        let place = plan.placeId.flatMap { places[$0] }, destination = plan.endPlaceId.flatMap { places[$0] }
        return WatchJourneyPlan(id: plan.id.description, kind: WatchJourneyPlan.Kind(rawValue: plan.kind.rawValue) ?? .other,
                                title: String(plan.title.prefix(160)), localDate: plan.startDate ?? "", localTime: plan.startTime,
                                start: plan.draft.startInstant(defaultTimeZone: zone), end: plan.draft.endInstant(defaultTimeZone: zone),
                                timeZone: plan.timeZone ?? zone, place: place.map { String($0.name.prefix(160)) },
                                address: place?.address.map { String($0.prefix(240)) }, destination: destination.map { String($0.name.prefix(160)) },
                                confirmation: plan.confirmation.map { String($0.prefix(160)) }, note: plan.note.map { String($0.prefix(400)) })
    }
}
