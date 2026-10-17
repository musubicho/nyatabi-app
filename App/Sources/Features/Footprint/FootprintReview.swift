import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence
import Observation

@MainActor
@Observable
final class FootprintReview {
    enum Span: String, CaseIterable { case year, all }

    struct RulesPreview {
        var changes: [FootprintDayChange]
        var results: [FootprintAssessment]
        var snapshot: FootprintStore.AnalysisSnapshot
        var days: Int { changes.reduce(0) { $0 + $1.dates.count } }
    }

    var span = Span.year
    var showsAllDays = false
    private(set) var days: [FootprintDay] = []
    private(set) var corrections: [FootprintCorrection] = []
    private(set) var homes: [FrequentPlace] = []
    private(set) var names: [String: String] = [:]
    private(set) var rules: RulesPreview?
    private(set) var previewing = false
    private(set) var applying = false
    private(set) var loaded = false
    var error: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private let recorder: FootprintRecorder

    init(recorder: FootprintRecorder = .shared) {
        self.recorder = recorder
    }

    var interval: DateInterval {
        switch span {
        case .all: return DateInterval(start: .distantPast, end: .distantFuture)
        case .year:
            let start = Calendar.current.dateInterval(of: .year, for: .now)?.start ?? .distantPast
            return DateInterval(start: start, end: .distantFuture)
        }
    }

    func count(_ kind: FootprintScene) -> Int { days.filter { $0.kind == kind }.count }

    var needsALook: [FootprintDay] { days.filter { $0.undeterminedStays > 0 || $0.kind == .uncertain } }

    func name(at center: GeoPoint) -> String? { names[FootprintAnalysisInput.geocodeKey(center)] }

    func load() {
        loadTask?.cancel()
        let store = recorder.store, interval = interval
        loadTask = Task {
            let loaded = await Task.detached(priority: .userInitiated) { () -> ([FootprintDay], [FootprintCorrection], [FrequentPlace], [String: (FootprintStore.CityName, GeoPoint)]) in
                let days = FootprintDays.make((try? store.assessments(in: interval)) ?? [], timeZone: .current)
                let corrections = (try? store.corrections()) ?? []
                let centers = days.map(\.center) + corrections.compactMap(\.center)
                let names = Dictionary(centers.compactMap { center -> (String, (FootprintStore.CityName, GeoPoint))? in
                    let key = FootprintAnalysisInput.geocodeKey(center)
                    return (try? store.cachedCityName(key: key)).flatMap { $0 }.map { (key, ($0, center)) }
                }, uniquingKeysWith: { first, _ in first })
                return (days, corrections.sorted { $0.range.start > $1.range.start }, (try? store.places()) ?? [], names)
            }.value
            guard !Task.isCancelled else { return }
            days = loaded.0
            corrections = loaded.1
            homes = loaded.2.filter { $0.kind == .home && $0.state == .confirmed }.sorted { ($0.periods.last?.start ?? $0.createdAt) > ($1.periods.last?.start ?? $1.createdAt) }
            names = loaded.3.mapValues { FootprintPlaceNames.shared.name(countryCode: $0.0.countryCode, city: $0.0.city, at: $0.1) }
            self.loaded = true
        }
    }

    func previewRules() {
        guard rules == nil, !previewing else { return }
        previewing = true
        let store = recorder.store, trips = recorder.tripSpans().map(\.interval)
        Task {
            defer { previewing = false }
            do {
                rules = try await Task.detached(priority: .userInitiated) {
                    let snapshot = try store.analysisSnapshot(trips: trips)
                    let results = try FootprintClassifier.analyze(snapshot.input)
                    let corrections = snapshot.input.corrections
                    let before = FootprintDays.make(snapshot.previous.flatMap { FootprintCorrection.fragments(corrections, of: $0) }, timeZone: .current)
                    let after = FootprintDays.make(results.flatMap { FootprintCorrection.fragments(corrections, of: $0) }, timeZone: .current)
                    return RulesPreview(changes: FootprintDays.changes(from: before, to: after), results: results, snapshot: snapshot)
                }.value
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.review.preview"), phase: "failed", error: error)
                self.error = error.localizedDescription
            }
        }
    }

    func applyRules() {
        guard let rules, !applying else { return }
        applying = true
        let store = recorder.store
        Task {
            defer { applying = false }
            do {
                try await Task.detached(priority: .userInitiated) { try store.applyAnalysis(rules.results, snapshot: rules.snapshot) }.value
                self.rules = nil
                recorder.noteImported()
                FootprintSorting.shared.sortNew()
                load()
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.review.apply"), phase: "failed", error: error)
                self.rules = nil
                self.error = error.localizedDescription
            }
        }
    }

    func removeCorrection(_ correction: FootprintCorrection) {
        do {
            try recorder.store.deleteCorrection(id: correction.id)
            FootprintSorting.shared.resort(correction.range)
            load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
