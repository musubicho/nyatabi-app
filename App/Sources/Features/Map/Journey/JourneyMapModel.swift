import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import Observation

@MainActor @Observable
final class JourneyMapModel {
    private(set) var ledger: Ledger
    private(set) var days: [JourneyMapDay] = []
    private(set) var plans: [Plan] = []
    private(set) var places: [EntityID: Place] = [:]
    private(set) var expenses: [LedgerRow] = []
    private(set) var readOnly = false
    private(set) var cache = JourneyRouteCache()
    private(set) var error: String?
    private(set) var loadingDates: Set<String> = []
    private(set) var failedLegs: Set<String> = []
    private(set) var visits: [Visit] = []
    private(set) var actorNames: [EntityID: String] = [:]
    let store: LedgerStore
    let preferencePrefix: String
    @ObservationIgnored private var observation: AnyDatabaseCancellable?
    @ObservationIgnored private var cacheObservation: AnyDatabaseCancellable?
    @ObservationIgnored private var visitObservation: AnyDatabaseCancellable?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var demand: [String: Int] = [:]
    @ObservationIgnored var onDaysChange: (() -> Void)?

    init(ledger: Ledger, store: LedgerStore = AppServices.store) {
        self.ledger = ledger
        self.store = store
        preferencePrefix = "journey-map.\(DeveloperMode.isSandbox ? "sandbox" : "main").\(ledger.id)"
        cache = (try? store.journeyRouteCache(ledgerId: ledger.id)) ?? JourneyRouteCache()
        let ledgerId = ledger.id
        observation = ValueObservation.tracking { db in
            try (Ledger.fetchOne(db, key: ledgerId), LedgerStore.fetchPlans(db, ledgerId: ledgerId),
                 LedgerStore.fetchPlaces(db, ledgerId: ledgerId), LedgerStore.fetchLedgerRows(db, ledgerId: ledgerId),
                 LedgerStore.isLedgerReadOnly(db, ledgerId: ledgerId))
        }.start(in: store.writer, scheduling: .immediate, onError: { [weak self] error in
            self?.error = NetworkFailure.message(error)
        }) { [weak self] ledger, plans, places, rows, readOnly in
            guard let self else { return }
            guard let ledger, ledger.deletedAt == nil else {
                days = []; self.plans = []; expenses = []; self.places = [:]; self.readOnly = true
                for task in tasks.values { task.cancel() }; tasks.removeAll(); loadingDates = []
                return
            }
            self.ledger = ledger
            self.plans = plans
            self.places = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
            expenses = rows.filter { $0.kind == .expense }
            self.readOnly = readOnly
            error = nil
            let journey = Journey(ledger: ledger, rows: rows, plans: plans)
            let dates = JourneyMapDay.dates(plans: plans, including: journey?.days.map(\.date) ?? [])
            let next = dates.map { JourneyMapDay(date: $0, plans: plans, places: self.places, timeZone: ledger.timeZone ?? TimeZone.current.identifier) }
            let changed = Set(next.filter { day in days.first(where: { $0.date == day.date }) != day }.map(\.date))
                .union(days.map(\.date).filter { !dates.contains($0) })
            days = next
            let legs = next.flatMap(\.legs)
            persist { $0.prune(keeping: legs) }
            for date in changed {
                tasks.removeValue(forKey: date)?.cancel()
                loadingDates.remove(date)
                if demand[date, default: 0] > 0 { load(date) }
            }
            if !changed.isEmpty { onDaysChange?() }
        }
        visitObservation = ValueObservation.tracking { db in
            let names = try Row.fetchAll(db, sql: "SELECT m.actorId, p.name FROM member m JOIN participant p ON p.id = m.participantId WHERE m.ledgerId = ?",
                                         arguments: [ledgerId.description]).map { (row: Row) in (row["actorId"] as EntityID, row["name"] as String) }
            return (try LedgerStore.fetchVisits(db, ledgerId: ledgerId), names)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] visits, names in
            self?.visits = visits
            self?.actorNames = Dictionary(names, uniquingKeysWith: { first, _ in first })
        }
        cacheObservation = ValueObservation.tracking { db in
            try String.fetchOne(db, sql: "SELECT json FROM journeyMapCache WHERE ledgerId = ?", arguments: [ledgerId.description])
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] json in
            let loaded = json.flatMap { try? JSONDecoder().decode(JourneyRouteCache.self, from: Data($0.utf8)) } ?? JourneyRouteCache()
            if self?.cache != loaded { self?.cache = loaded }
        }
    }

    var ideas: [Plan] { plans.filter { $0.startDate == nil && $0.canceledAt == nil && $0.deletedAt == nil }.sorted { $0.id < $1.id } }
    func day(_ date: String) -> JourneyMapDay? { days.first { $0.date == date } }

    func initialDate(explicit: String? = nil) -> String? {
        let dates = days.map(\.date)
        if let explicit, dates.contains(explicit) { return explicit }
        if let saved = UserDefaults.standard.string(forKey: preferencePrefix + ".date") {
            if saved == "overview" { return nil }
            if dates.contains(saved) { return saved }
        }
        let today = LocalClock.string(.now, in: TimeZone(identifier: ledger.timeZone ?? "") ?? .current)
        if let start = ledger.startsOn, let end = ledger.endsOn {
            if start <= today && today <= end { return today }
            return today < start ? start : end
        }
        return dates.first
    }

    func remember(_ date: String?) { UserDefaults.standard.set(date ?? "overview", forKey: preferencePrefix + ".date") }

    func expenseDate(_ row: LedgerRow) -> String {
        if let id = row.planId, let plan = plans.first(where: { $0.id == id }), let date = plan.startDate { return date }
        return LocalClock.string(row.occurredAt, in: TimeZone(identifier: row.timeZone) ?? .current)
    }

    func linkedExpenses(_ planId: EntityID) -> [LedgerRow] { expenses.filter { $0.planId == planId } }

    func mode(_ leg: JourneyMapDay.Leg) -> TravelMode? { cache.mode(for: leg) }
    func estimate(_ leg: JourneyMapDay.Leg) -> JourneyRouteCache.Estimate? { cache.estimates[leg.cacheKey] }

    func groundTravelTime(_ day: JourneyMapDay) -> TimeInterval? {
        let ground = day.legs.filter { $0.transport == nil }
        guard !ground.isEmpty, day.conflicts.isEmpty,
              day.legs.count == day.events.filter({ $0.instant != nil }).count - 1 else { return nil }
        let times = ground.compactMap { leg in mode(leg).flatMap { estimate(leg)?.times[$0] } }
        return times.count == ground.count ? times.reduce(0, +) : nil
    }

    func choose(_ mode: TravelMode, for leg: JourneyMapDay.Leg) {
        persist { $0.choices[leg.preferenceKey] = mode }
    }

    /// Each visible mini-map and the full screen leases a date. Reused list cells
    /// share requests, and disappearing cells release work rather than prefetching the trip.
    func acquire(_ date: String) {
        demand[date, default: 0] += 1
        load(date)
    }

    func release(_ date: String) {
        demand[date] = max(0, demand[date, default: 0] - 1)
        if demand[date] == 0 {
            tasks.removeValue(forKey: date)?.cancel()
            loadingDates.remove(date)
        }
    }

    func refresh(_ date: String) {
        tasks.removeValue(forKey: date)?.cancel()
        for leg in day(date)?.legs ?? [] { cache.estimates.removeValue(forKey: leg.cacheKey); failedLegs.remove(leg.id) }
        load(date)
    }

    private func load(_ date: String) {
        guard tasks[date] == nil, let day = day(date) else { return }
        let legs = day.legs.filter { $0.transport == nil && cache.estimates[$0.cacheKey]?.isFresh() != true }
        guard !legs.isEmpty else { return }
        loadingDates.insert(date)
        tasks[date] = Task { [weak self] in
            for leg in legs {
                guard !Task.isCancelled, let from = leg.from.place, let to = leg.to.place else { break }
                let start = CLLocation(latitude: from.latitude, longitude: from.longitude)
                let end = CLLocation(latitude: to.latitude, longitude: to.longitude)
                let arrival = leg.to.instant.flatMap { $0 > .now ? $0 : nil }
                var estimate = JourneyRouteCache.Estimate()
                var failed = false
                for mode in TravelLeg.modesToRequest(distance: start.distance(from: end)) {
                    guard !Task.isCancelled else { return }
                    switch await PlanRouteLoader.eta(mode, from: start, to: end, arrival: arrival) {
                    case .time(let seconds): estimate.times[mode] = seconds
                    case .noRoute: estimate.noRoute.insert(mode)
                    case .failed: failed = true
                    }
                }
                guard !Task.isCancelled, let self,
                      self.day(date)?.legs.contains(where: { $0.cacheKey == leg.cacheKey }) == true else { return }
                if failed { failedLegs.insert(leg.id) } else { failedLegs.remove(leg.id) }
                // Partial failures remain stale and retry when the date is reopened.
                estimate.complete = !failed
                if !estimate.times.isEmpty || !estimate.noRoute.isEmpty {
                    let result = estimate
                    persist { $0.estimates[leg.cacheKey] = result }
                }
            }
            guard !Task.isCancelled, let self else { return }
            tasks.removeValue(forKey: date)
            loadingDates.remove(date)
        }
    }

    private func persist(_ update: @Sendable (inout JourneyRouteCache) -> Void) {
        update(&cache)
        if let saved = try? store.updateJourneyRouteCache(ledgerId: ledger.id, update) { cache = saved }
    }
}
