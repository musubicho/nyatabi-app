import AppDiagnostics
import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import MapKit
import Observation

@MainActor
@Observable
final class FootprintRecognition {
    enum Phase: Equatable { case idle, indexing, resolving(Int, Int), failed }

    static let shared = FootprintRecognition()
    private(set) var phase = Phase.idle
    private(set) var revision = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var started = false
    private static let geocoding = FootprintGeocodingQueue<FootprintStore.CityName>()

    var isRunning: Bool {
        switch phase {
        case .indexing, .resolving: true
        case .idle, .failed: false
        }
    }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        phase = .idle
        started = false
        revision += 1
    }

    func start(store: FootprintStore) {
        started = true
        task?.cancel()
        let generation = UUID()
        self.generation = generation
        phase = .indexing
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == generation {
                    task = nil
                }
            }
            do {
                await Self.geocoding.retryFailures()
                let token = try await index(store: store)
                guard !Task.isCancelled, self.generation == generation else { return }
                revision += 1
                try await resolve(store: store, token: token, generation: generation)
                guard !Task.isCancelled, self.generation == generation else { return }
                phase = .idle
                revision += 1
            } catch {
                if self.generation == generation, !Task.isCancelled { phase = .failed; revision += 1 }
            }
        }
    }

    func ensureStarted(store: FootprintStore) {
        guard !started else { return }
        start(store: store)
    }

    private func index(store: FootprintStore) async throws -> String {
        let work = Task.detached(priority: .utility) {
            let state = try store.recognitionState(), count = try store.stats().points
            let points = try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)])
            let visits = FootprintVisitDetector.detect(points)
            try Task.checkCancellation()
            _ = try store.saveDetectedVisits(visits, pointCount: count, token: state.token)
            return state.token
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func resolve(store: FootprintStore, token: String, generation: UUID) async throws {
        let visits = try await Task.detached(priority: .utility) { try store.visits() }.value
        let groups = Dictionary(grouping: visits.filter { $0.decision == .unresolved }, by: \.geocodeKey).values.sorted {
            let left = $0.contains(where: \.hasStay), right = $1.contains(where: \.hasStay)
            if left != right { return left }
            return ($0.last?.endedAt ?? .distantPast) > ($1.last?.endedAt ?? .distantPast)
        }
        for (index, group) in groups.enumerated() {
            try Task.checkCancellation()
            guard self.generation == generation, let visit = group.first else { return }
            phase = .resolving(index, groups.count)
            let cached = try store.cachedCityName(key: visit.geocodeKey)
            let name = if let cached { cached } else { await Self.lookup(visit.center) }
            try Task.checkCancellation()
            if let name {
                _ = try store.resolveVisits(key: visit.geocodeKey, name: name, token: token)
                revision += 1
            }
        }
    }

    static func lookup(_ point: GeoPoint) async -> FootprintStore.CityName? {
        let key = "visit|" + String(format: "%.2f,%.2f", point.latitude, point.longitude)
        return await geocoding.resolve(key: key, local: {
            try await mapCity(point, locale: Locale(identifier: "en_US"))
        }, fallback: {
            guard let remote = try await AppServices.relay.city(latitude: point.latitude, longitude: point.longitude) else { return nil }
            return FootprintStore.CityName(countryCode: remote.countryCode, city: remote.city, timeZoneIdentifier: nil)
        })
    }

    static func localizedCity(_ point: GeoPoint) async -> String? {
        let locale = Locale.current
        let key = "display|\(locale.identifier)|" + String(format: "%.2f,%.2f", point.latitude, point.longitude)
        let name = await geocoding.resolve(key: key, local: { try await mapCity(point, locale: locale) }, fallback: { nil })
        return name?.city
    }

    private static func mapCity(_ point: GeoPoint, locale: Locale) async throws -> FootprintStore.CityName? {
        let location = CLLocation(latitude: (point.latitude * 100).rounded() / 100, longitude: (point.longitude * 100).rounded() / 100)
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        request.preferredLocale = locale
        let operation = FootprintMapRequest(request)
        do {
            return try await withThrowingTaskGroup(of: FootprintStore.CityName?.self) { group in
                group.addTask { try await operation.city() }
                group.addTask { try await operation.timeout() }
                defer { group.cancelAll() }
                return try await group.next() ?? nil
            }
        } catch let error as MKError where error.code == .loadingThrottled {
            throw FootprintGeocodingError.throttled
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw FootprintGeocodingError.unavailable
        }
    }
}

@MainActor
private final class FootprintMapRequest {
    private let request: MKReverseGeocodingRequest

    init(_ request: MKReverseGeocodingRequest) {
        self.request = request
    }

    func city() async throws -> FootprintStore.CityName? {
        let items = try await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems })
        guard let item = items.first, let address = item.addressRepresentations,
              let city = address.cityName?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty,
              let country = address.region?.identifier, country.count == 2,
              city.caseInsensitiveCompare(address.regionName ?? "") != .orderedSame else { return nil }
        return FootprintStore.CityName(countryCode: country.uppercased(), city: city, timeZoneIdentifier: item.timeZone?.identifier)
    }

    func timeout() async throws -> FootprintStore.CityName? {
        try await Task.sleep(for: .seconds(8))
        request.cancel()
        throw URLError(.timedOut)
    }
}
