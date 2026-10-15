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
            if cached == nil { try await Task.sleep(for: .seconds(1.1)) }
        }
    }

    static func lookup(_ point: GeoPoint) async -> FootprintStore.CityName? {
        let remote = try? await AppServices.relay.city(latitude: point.latitude, longitude: point.longitude)
        let location = CLLocation(latitude: (point.latitude * 100).rounded() / 100, longitude: (point.longitude * 100).rounded() / 100)
        var mapped: FootprintStore.CityName?
        var timeZoneIdentifier: String?
        if let request = MKReverseGeocodingRequest(location: location) {
            request.preferredLocale = Locale(identifier: "en_US")
            let items = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems })
            timeZoneIdentifier = items?.first?.timeZone?.identifier
            if let address = items?.first?.addressRepresentations,
               let city = address.cityName, let country = address.region?.identifier,
               city.caseInsensitiveCompare(address.regionName ?? "") != .orderedSame {
                mapped = FootprintStore.CityName(countryCode: country, city: city, timeZoneIdentifier: timeZoneIdentifier)
            }
        }
        if let remote {
            return FootprintStore.CityName(countryCode: remote.countryCode, city: remote.city, timeZoneIdentifier: timeZoneIdentifier)
        }
        return mapped
    }
}
