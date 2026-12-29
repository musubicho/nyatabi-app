import AppDiagnostics
import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import Observation
import os
import UIKit

struct TripSpan: Sendable {
    var interval: DateInterval
    var name: String
    var ledgerId: EntityID
}

struct LifetimeSummary: Sendable {
    var trips: [TripSpan] = []
    var segments: [TrackSegment] = []
    var cities: [LifetimeCity] = []
    var meters: Double = 0

    var countries: Int { Set(cities.map(\.countryCode)).count }
}

@MainActor
@Observable
final class FootprintRecorder: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = FootprintRecorder()
    private static let settingsKey = "footprint.settings"
    private static let askedAlwaysKey = "footprint.askedAlways"
    private static let citiesBackfilledKey = "footprint.citiesBackfilled"
    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "footprint")
    private static let visitRadius: CLLocationDistance = 3_000
    private static let trackSpacing: CLLocationDistance = 20
    private static let stayRetention: TimeInterval = 30 * 86_400
    private static let learnEvery: TimeInterval = 3_600
    static var storeURL: URL {
        AppServices.dataRoot.appending(path: DeveloperMode.isSandbox ? "Sandbox/Footprint" : "Footprint").appending(path: "footprint.sqlite")
    }

    private(set) var windows: [FootprintWindow] = []
    private(set) var everyday: TrackPrecision?
    private(set) var places: [FrequentPlace] = []
    private(set) var sessions: [ManualSession] = []
    private(set) var authorization: CLAuthorizationStatus
    private(set) var revision = 0
    var settings: FootprintSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
            refresh()
        }
    }

    // Opened only after DeveloperMode.prepare(), which decides between the real and the sample data folders.
    @ObservationIgnored lazy var store: FootprintStore = {
        do {
            let store = try FootprintStore.onDisk(at: Self.storeURL)
            storeIsPersistent = true
            return store
        } catch {
            Self.log.error("footprint storage unavailable: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            Self.reportOpenFailure(error)
            do { return try FootprintStore.inMemory() } catch { fatalError("in-memory footprint store unavailable: \(error)") }
        }
    }()
    @ObservationIgnored private var storeIsPersistent = false
    @ObservationIgnored fileprivate var reportedFailures: Set<String> = []

    private struct Applied: Equatable {
        var precision: TrackPrecision
        var always: Bool
        var live: Bool
        var liveShare: Bool
        var watch: Bool
        var paused: Bool
    }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var applied: Applied?
    @ObservationIgnored private var refreshedAt = Date.distantPast
    @ObservationIgnored private var activity: CLBackgroundActivitySession?
    @ObservationIgnored private var ledgerObservation: AnyDatabaseCancellable?
    @ObservationIgnored private var geocodedAt: CLLocation?
    @ObservationIgnored private var geocodeAttempt: Date?
    @ObservationIgnored private var askingForAlways = false
    @ObservationIgnored private var lastStored: CLLocation?
    @ObservationIgnored private var distances: [EntityID: (revision: Int, meters: Double)] = [:]
    @ObservationIgnored private var inBackground = UIApplication.shared.applicationState == .background
    @ObservationIgnored private var latestPhoneFix = Date.distantPast
    @ObservationIgnored private let stillness = FootprintStillness()
    @ObservationIgnored private var learnedAt = Date.distantPast
    @ObservationIgnored var outingLeftHome = false
    @ObservationIgnored var autoFineMoving = false
    @ObservationIgnored var autoFineCheckedAt = Date.distantPast

    override init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(FootprintSettings.self, from: $0) } ?? FootprintSettings()
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    func start() {
        guard !started else { return }
        started = true
        sessions = (try? store.sessions()) ?? []
        places = (try? store.places()) ?? []
        stillness.onChange = { [weak self] previous, next in self?.motionChanged(from: previous, to: next) }
        stillness.start()
        backfillCities()
        ledgerObservation = ValueObservation.tracking { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }
            .start(in: AppServices.store.writer, scheduling: .async(onQueue: .main), onError: { _ in }) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        let center = NotificationCenter.default
        for name in [UIApplication.significantTimeChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification] {
            let background = name == UIApplication.didEnterBackgroundNotification
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.inBackground = background
                    self?.refresh()
                    if !background { self?.recheckWhilePaused() }
                }
            }
        }
        WatchFootprints.shared.start()
        Task { [weak self] in
            for await _ in Observations({ BillingModel.shared.isPro }) { self?.refresh() }
        }
    }

    // Something is being recorded, which ends with the process until the app is opened again.
    var isRecording: Bool { applied != nil }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined:
            askingForAlways = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse where !UserDefaults.standard.bool(forKey: Self.askedAlwaysKey):
            UserDefaults.standard.set(true, forKey: Self.askedAlwaysKey)
            manager.requestAlwaysAuthorization()
        default:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
    }

    func startManual(ledgerId: EntityID) {
        attempt("footprint.session") { try store.startSession(ledgerId: ledgerId, at: Date()) }
        reloadSessions()
    }

    func stopManual(ledgerId: EntityID) {
        attempt("footprint.session") { try store.endSession(ledgerId: ledgerId, at: Date()) }
        reloadSessions()
    }

    func isRecordingManually(ledgerId: EntityID) -> Bool {
        FootprintPlan.recordingManually(ledgerId, sessions: sessions, pro: BillingModel.shared.isPro)
    }

    func setToday(_ precision: TrackPrecision, for ledger: Ledger) {
        settings.today[ledger.id] = DayOverride(date: LocalClock.string(Date(), in: HomePicker.zone(of: ledger)), precision: precision)
    }

    func track(for ledger: Ledger, within interval: DateInterval? = nil) -> [TrackPoint] {
        _ = revision
        return (try? store.points(in: intervals(for: ledger, within: interval))) ?? []
    }

    func hasTrack(for ledger: Ledger) -> Bool {
        _ = revision
        return (try? store.hasPoints(in: intervals(for: ledger, within: nil))) ?? false
    }

    func distance(for ledger: Ledger) -> Double {
        if let cached = distances[ledger.id], cached.revision == revision { return cached.meters }
        let meters = TrackPoint.distance(track(for: ledger))
        distances[ledger.id] = (revision, meters)
        return meters
    }

    #if DEBUG
    func debugAppend(_ points: [TrackPoint]) throws {
        try store.append(points)
        revision += 1
    }

    func debugSeed(_ points: [TrackPoint]) throws {
        guard let first = points.first, let last = points.last,
              try !store.hasPoints(in: [DateInterval(start: first.at, end: last.at)]) else { return }
        try store.append(points)
        try store.invalidateRecognition()
        noteImported()
        FootprintRecognition.shared.start(store: store)
    }
    #endif

    func noteImported() {
        revision += 1
    }

    func clearAll() {
        FootprintRecognition.shared.cancel()
        WatchFootprints.shared.discardHistory()
        attempt("footprint.clear") { try store.clearAll() }
        UserDefaults.standard.set(true, forKey: Self.citiesBackfilledKey + (DeveloperMode.isSandbox ? ".sandbox" : ""))
        revision += 1
        places = []
        reloadSessions()
    }

    func lifetime(within range: DateInterval? = nil, budget: Int) async -> LifetimeSummary {
        let store = self.store, trips = tripSpans()
        let range = range ?? DateInterval(start: .distantPast, end: .distantFuture)
        return await Task.detached(priority: .userInitiated) {
            let segments = LifetimeTrack.segments((try? store.points(in: [range])) ?? [], trips: trips.map(\.interval))
            let cities = ((try? store.cities()) ?? []).filter { $0.overlaps(range) }
            return LifetimeSummary(trips: trips, segments: LifetimeTrack.simplify(segments, budget: budget), cities: cities, meters: LifetimeTrack.distance(segments))
        }.value
    }

    func tripSpans(now: Date = Date()) -> [TripSpan] {
        let ledgers = (try? AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }) ?? []
        return ledgers.filter(\.isTrip).flatMap { ledger in
            FootprintPlan.intervals(for: ledger, sessions: sessions, now: now).map { TripSpan(interval: $0, name: ledger.name, ledgerId: ledger.id) }
        }
    }

    func refresh() {
        guard started else { return }
        refreshedAt = Date()
        let now = Date()
        let ledgers = (try? AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }) ?? []
        let cleanup = FootprintPlan.cleanup(ledgers: ledgers, sessions: sessions, now: now)
        if !cleanup.close.isEmpty || !cleanup.forget.isEmpty || !cleanup.closeOutings.isEmpty {
            for ledgerId in cleanup.close { attempt("footprint.session") { try store.endSession(ledgerId: ledgerId, at: now) } }
            for ledgerId in cleanup.forget { attempt("footprint.session") { try store.deleteSessions(ledgerId: ledgerId) } }
            for id in cleanup.closeOutings { attempt("footprint.session") { try store.endOuting(id: id, at: now) } }
            sessions = (try? store.sessions()) ?? []
        }
        let isPro = BillingModel.shared.isPro
        let trips = FootprintPlan.windows(ledgers: ledgers, sessions: sessions, settings: settings,
                                          lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, pro: isPro, now: now)
        windows = trips
        everyday = isPro ? FootprintPlan.everyday(trips: windows, settings: settings, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                  outing: FootprintPlan.activeOuting(sessions: sessions, pro: isPro, now: now), moving: autoFineMoving) : nil
        let companions = CompanionLocations.shared
        let sharing = companions.refresh(windows: trips, authorizedAlways: authorization == .authorizedAlways)
        let precision = FootprintPlan.mode(windows) ?? everyday
        let live = companions.isLiveSharing
        stillness.update(active: precision != nil && (authorization == .authorizedAlways || authorization == .authorizedWhenInUse),
                         context: MotionContext(everyday: windows.isEmpty && everyday != nil, pauseWhenStill: settings.pauseWhenStill, liveSharing: live, places: places),
                         foreground: !inBackground)
        learnPlaces(ledgers: ledgers, now: now)
        simplifyIfDue(now: now)
        apply(live ? .fine : precision ?? (sharing ? .saver : nil), live: live, liveShare: companions.hasLiveShare || outing != nil)
        if outing != nil, outingAccess == .blocked { stopOuting() }
        OutingIntentHandler.sync(FootprintPlan.activeOuting(sessions: sessions, pro: isPro, now: now)?.startsAt)
    }

    // Paused with While Using, nothing is monitored, so the app may come back somewhere new; one fix settles whether it is still in place.
    private func recheckWhilePaused() {
        guard stillness.isPaused, authorization == .authorizedWhenInUse || authorization == .authorizedAlways else { return }
        manager.requestLocation()
    }

    func reloadPlaces() {
        places = (try? store.places()) ?? []
        refresh()
    }

    private func learnPlaces(ledgers: [Ledger], now: Date) {
        guard everyday != nil, now.timeIntervalSince(learnedAt) > Self.learnEvery else { return }
        learnedAt = now
        attempt("footprint.stay") { try store.pruneStays(before: now.addingTimeInterval(-Self.stayRetention)) }
        guard settings.suggestPlaces, let stays = try? store.stays(since: now.addingTimeInterval(-PlaceLearner.lookback)) else { return }
        let trips = ledgers.filter(\.isTrip).flatMap { FootprintPlan.intervals(for: $0, sessions: sessions, now: now) }
        let found = PlaceLearner.suggest(stays: stays, places: places, tripIntervals: trips, timeZone: .current, now: now)
        guard !found.isEmpty else { return }
        for place in found { attempt("footprint.place") { try store.savePlace(place) } }
        places = (try? store.places()) ?? []
    }

    private func motionChanged(from previous: MotionState, to next: MotionState) {
        let point: GeoPoint? = switch (previous, next) {
        case (_, .still(let anchor)): anchor
        case (_, .atPlace(let id)), (.atPlace(let id), .moving): places.first { $0.id == id }?.center
        default: nil
        }
        if let point {
            attempt("footprint.track") { try store.append([TrackPoint(at: Date(), latitude: point.latitude, longitude: point.longitude, accuracy: 0, source: .visit)]) }
            lastStored = CLLocation(latitude: point.latitude, longitude: point.longitude)
            revision += 1
        }
        refresh()
    }

    private func backfillCities() {
        let key = Self.citiesBackfilledKey + (DeveloperMode.isSandbox ? ".sandbox" : "")
        guard !UserDefaults.standard.bool(forKey: key), let visits = try? AppServices.store.myVisits(), !visits.isEmpty else { return }
        for visit in visits { attempt("footprint.city") { try store.recordCity(countryCode: visit.countryCode, city: visit.city, at: visit.arrivedAt, point: GeoPoint(latitude: visit.latitude, longitude: visit.longitude)) } }
        UserDefaults.standard.set(true, forKey: key)
    }

    func reloadSessions() {
        sessions = (try? store.sessions()) ?? []
        refresh()
    }

    private func intervals(for ledger: Ledger, within interval: DateInterval?) -> [DateInterval] {
        let intervals = FootprintPlan.intervals(for: ledger, sessions: sessions, now: Date()) + ((try? store.watchIntervals(ledgerID: ledger.id)) ?? [])
        return interval.map { day in intervals.compactMap { $0.intersection(with: day) } } ?? intervals
    }

    private func apply(_ next: TrackPrecision?, live: Bool, liveShare: Bool) {
        let always = authorization == .authorizedAlways
        let paused = stillness.isPaused && !live
        let watch = WatchFootprints.shared.update(enabled: ExperimentalFeatures.shared.watchFootprints,
                                                 background: inBackground, fine: next == .fine && !paused, always: always, live: live)
        guard let next, always || authorization == .authorizedWhenInUse else { return stop() }
        let target = Applied(precision: next, always: always, live: live || !inBackground, liveShare: liveShare, watch: watch, paused: paused)
        guard target != applied else { return }
        stop()
        applied = target
        Self.log.info("recording \(next.rawValue, privacy: .public), always \(always), live share \(liveShare), watch \(watch), paused \(paused)")
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = true
        manager.allowsBackgroundLocationUpdates = always || liveShare
        manager.showsBackgroundLocationIndicator = (always && next == .fine) || liveShare
        if always {
            manager.startMonitoringSignificantLocationChanges()
            manager.startMonitoringVisits()
        }
        if liveShare { activity = CLBackgroundActivitySession() }
        if paused {
            return
        } else if next == .fine && !watch {
            manager.desiredAccuracy = target.live ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = target.live ? kCLDistanceFilterNone : Self.trackSpacing
            manager.startUpdatingLocation()
            if always, activity == nil { activity = CLBackgroundActivitySession() }
        } else if !always {
            manager.desiredAccuracy = kCLLocationAccuracyKilometer
            manager.distanceFilter = 500
            manager.startUpdatingLocation()
        }
    }

    private func stop() {
        applied = nil
        manager.stopUpdatingLocation()
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopMonitoringVisits()
        activity?.invalidate()
        activity = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedWhenInUse, askingForAlways {
            UserDefaults.standard.set(true, forKey: Self.askedAlwaysKey)
            manager.requestAlwaysAuthorization()
        }
        if authorization != .notDetermined { askingForAlways = false }
        refresh()
    }

    // iOS never resumes automatically paused updates; forgetting the applied state lets the next significant change or visit start them again.
    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        Self.log.info("location updates paused")
        applied = nil
        if let fix = stillness.lastFix { stillness.handle(.paused(fix)) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let at = locations.filter({ $0.horizontalAccuracy >= 0 }).map(\.timestamp).max() {
            latestPhoneFix = max(latestPhoneFix, at)
        }
        let source: TrackSource = applied?.precision == .fine && applied?.watch == false ? .fine : .coarse
        record(locations.filter { $0.horizontalAccuracy >= 0 }.map { ($0, source, $0.timestamp) })
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let location = CLLocation(coordinate: visit.coordinate, altitude: 0, horizontalAccuracy: visit.horizontalAccuracy, verticalAccuracy: -1, timestamp: Date())
        let center = GeoPoint(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude)
        if visit.departureDate == .distantFuture {
            stillness.handle(.visitArrived(center))
        } else {
            if visit.arrivalDate != .distantPast, started {
                attempt("footprint.stay") { try store.appendStay(Stay(arrivedAt: visit.arrivalDate, departedAt: visit.departureDate, center: center, accuracy: visit.horizontalAccuracy)) }
            }
            stillness.handle(.visitDeparted)
        }
        record([(location, .visit, visit.arrivalDate == .distantPast ? Date() : visit.arrivalDate)])
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Self.log.error("location failed: \(error.localizedDescription, privacy: .public)")
    }

    func persistWatchImport(_ operation: (FootprintStore) throws -> Bool) throws {
        let store = self.store
        guard storeIsPersistent else { throw CocoaError(.fileWriteUnknown) }
        if try operation(store) { revision += 1 }
    }

    func recordWatch(_ points: [WatchLocationPoint], batchID: String, currentCapture: Bool) throws {
        let store = self.store
        guard storeIsPersistent else { throw CocoaError(.fileWriteUnknown) }
        let inserted = try store.appendWatch(points.map {
            TrackPoint(at: $0.at, latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy, source: .watch)
        }, batchID: batchID)
        guard inserted, !points.isEmpty else { return }
        revision += 1
        // Delayed batches backfill the route, never replace a foreground or live phone fix.
        guard let latest = points.last,
              WatchLocationPolicy.canReport(currentCapture: currentCapture, background: inBackground, live: CompanionLocations.shared.isLiveSharing,
                                            watchFix: latest.at, phoneFix: latestPhoneFix, now: Date()) else { return }
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: latest.latitude, longitude: latest.longitude),
                                  altitude: 0, horizontalAccuracy: latest.accuracy, verticalAccuracy: -1, timestamp: latest.at)
        // Companion positions remain phone-owned, including requests handled by the separate push extension.
        if !windows.isEmpty { checkIn(at: location, arrivedAt: latest.at) }
    }

    private func record(_ samples: [(CLLocation, TrackSource, Date)]) {
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        guard started else { return }
        if applied == nil || Date().timeIntervalSince(refreshedAt) > 60 { refresh() }
        guard let latest = samples.last?.0 else { return }
        CompanionLocations.shared.report(latest)
        stillness.fix(GeoPoint(latitude: latest.coordinate.latitude, longitude: latest.coordinate.longitude), accuracy: latest.horizontalAccuracy)
        outingFix(GeoPoint(latitude: latest.coordinate.latitude, longitude: latest.coordinate.longitude), accuracy: latest.horizontalAccuracy)
        checkAutoFine()
        guard !windows.isEmpty || everyday != nil, !stillness.isPaused else { return }
        let spaced = samples.filter { sample in
            guard lastStored.map({ sample.1 == .visit || $0.distance(from: sample.0) >= Self.trackSpacing }) ?? true else { return false }
            lastStored = sample.0
            return true
        }
        guard !spaced.isEmpty else { return }
        attempt("footprint.track") { try store.append(spaced.map { TrackPoint(at: $0.2, latitude: $0.0.coordinate.latitude, longitude: $0.0.coordinate.longitude, accuracy: $0.0.horizontalAccuracy, source: $0.1) }) }
        revision += 1
        checkIn(at: latest, arrivedAt: samples.last?.2 ?? Date())
    }
}

extension FootprintRecorder {
    nonisolated fileprivate static func reportOpenFailure(_ error: Error) {
        Task { await NetworkDiagnostics.shared.record(.init("footprint.store.open"), phase: "failed", error: error) }
    }

    // Location callbacks retry constantly; one record per operation per launch keeps diagnostics readable.
    func attempt(_ operation: StaticString, _ body: () throws -> Void) {
        do { try body() } catch {
            guard reportedFailures.insert(operation.description).inserted else { return }
            Task { await NetworkDiagnostics.shared.record(.init(operation), phase: "failed", error: error) }
        }
    }

    // Historical recognition and new check-ins use the same naming strategy.
    private static func city(at location: CLLocation) async -> FootprintStore.CityName? {
        let point = GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        return await FootprintRecognition.lookup(point)
    }

    private func checkIn(at location: CLLocation, arrivedAt: Date) {
        if let geocodedAt, geocodedAt.distance(from: location) < Self.visitRadius { return }
        if let geocodeAttempt, Date().timeIntervalSince(geocodeAttempt) < 60 { return }
        geocodeAttempt = Date()
        let ids = windows.map(\.ledgerId.description)
        let zones = (try? AppServices.store.writer.read { try Ledger.filter(keys: ids).fetchAll($0) })?.map { ($0.id, $0.timeZone) } ?? []
        Task {
            guard let found = await Self.city(at: location) else { return }
            let city = found.city, country = found.countryCode
            geocodedAt = location
            attempt("footprint.city") {
                try self.store.recordCity(countryCode: country, city: city, at: arrivedAt,
                                          point: GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude), timeZoneIdentifier: found.timeZoneIdentifier)
            }
            revision += 1
            let store = AppServices.store
            for (ledgerId, timeZone) in zones {
                attempt("footprint.visit") {
                    _ = try store.recordVisit(VisitDraft(ledgerId: ledgerId, countryCode: country, region: nil, city: city,
                                                         latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                                         arrivedAt: arrivedAt, timeZone: timeZone))
                }
            }
        }
    }
}
