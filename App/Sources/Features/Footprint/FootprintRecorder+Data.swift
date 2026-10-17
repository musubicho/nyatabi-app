import Foundation
import LedgerDomain
import LedgerPersistence

struct FootprintArchive: Sendable {
    var points: [TrackPoint] = []
    var trips: [TripSpan] = []
    var cities: [LifetimeCity] = []
}

struct FootprintStorage: Sendable {
    var bytes: Int64 = 0
    var stats = FootprintStats(points: 0, first: nil)
}

extension FootprintRecorder {
    private static let simplifiedThroughKey = "footprint.simplifiedThrough"
    private static let simplifiedAtKey = "footprint.simplifiedAt"
    nonisolated private static let simplifyTolerance: Double = 10

    func archive(within range: DateInterval? = nil) async -> FootprintArchive {
        let store = self.store, trips = tripSpans()
        let range = range ?? DateInterval(start: .distantPast, end: .distantFuture)
        return await Task.detached(priority: .userInitiated) {
            FootprintArchive(points: (try? store.points(in: [range])) ?? [], trips: trips, cities: (try? store.cities()) ?? [])
        }.value
    }

    func insights(within range: DateInterval, timeZone: TimeZone) async -> (FootprintInsights, [LifetimeCity]) {
        let archive = await archive(within: range)
        return (await insights(of: archive, within: range, timeZone: timeZone), archive.cities)
    }

    func insights(of archive: FootprintArchive, within range: DateInterval, timeZone: TimeZone) async -> FootprintInsights {
        let places = places, store = store
        return await Task.detached(priority: .userInitiated) {
            FootprintInsights.make(points: archive.points, trips: archive.trips.map(\.interval), places: places, cities: archive.cities,
                                   range: range, timeZone: timeZone, assessments: (try? store.assessments(in: range)) ?? [])
        }.value
    }

    func storage() async -> FootprintStorage {
        let store = self.store, url = Self.storeURL
        return await Task.detached(priority: .userInitiated) {
            let bytes = ["", "-wal", "-shm"].compactMap { suffix in
                (try? FileManager.default.attributesOfItem(atPath: url.path + suffix))?[.size] as? Int64
            }.reduce(0, +)
            return FootprintStorage(bytes: bytes, stats: (try? store.stats()) ?? FootprintStats(points: 0, first: nil))
        }.value
    }

    func readImport(at url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> FootprintImport.Plan {
        let store = self.store
        return try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let points = try FootprintImport.parse(try Data(contentsOf: url, options: .mappedIfSafe), fileName: url.lastPathComponent, progress: progress)
            let existing = try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)])
            return FootprintImport.plan(points, existingPoints: existing, timeZone: .current)
        }.value
    }

    func saveImport(_ plan: FootprintImport.Plan, progress: @escaping @Sendable (Double) -> Void) async throws -> UUID {
        let store = self.store, batch = UUID()
        try await Task.detached(priority: .userInitiated) {
            try store.append(batches: plan.batches(atLeast: 5_000, timeZone: .current)) { progress($0 * 0.7) }
            try store.registerImport(plan.importedPoints, newKeys: plan.newKeys, id: batch) { progress(0.7 + $0 * 0.3) }
            try store.invalidateRecognition()
        }.value
        UserDefaults.standard.removeObject(forKey: Self.simplifiedThroughKey)
        UserDefaults.standard.removeObject(forKey: Self.simplifiedAtKey)
        noteImported()
        FootprintRecognition.shared.start(store: store)
        return batch
    }

    func compressionPreview(tolerance: Double) async -> Int {
        let store = self.store
        return await Task.detached(priority: .userInitiated) { (try? store.compressionPreview(tolerance: tolerance)) ?? 0 }.value
    }

    func compress(tolerance: Double) async throws -> Int {
        let store = self.store
        let removed = try await Task.detached(priority: .userInitiated) {
            let removed = try store.simplify(in: DateInterval(start: .distantPast, end: .distantFuture), tolerance: tolerance)
            try store.vacuum()
            return removed
        }.value
        noteImported()
        return removed
    }

    func simplifyIfDue(now: Date) {
        let defaults = UserDefaults.standard
        guard let cutoff = settings.simplifyAfter.cutoff(now: now),
              now.timeIntervalSince(Date(timeIntervalSince1970: defaults.double(forKey: Self.simplifiedAtKey))) > 86_400 else { return }
        let from = Date(timeIntervalSince1970: defaults.double(forKey: Self.simplifiedThroughKey))
        guard from < cutoff else { return }
        defaults.set(now.timeIntervalSince1970, forKey: Self.simplifiedAtKey)
        defaults.set(cutoff.timeIntervalSince1970, forKey: Self.simplifiedThroughKey)
        let store = self.store
        Task.detached(priority: .utility) {
            _ = try? store.simplify(in: DateInterval(start: from, end: cutoff), tolerance: Self.simplifyTolerance)
        }
    }
}
