import Foundation
import LedgerDomain
import LedgerPersistence
import Observation

@MainActor
@Observable
final class FootprintAnalysis {
    struct Group: Identifiable, Sendable {
        var id: String
        var date: String
        var range: DateInterval
        var assessment: FootprintAssessment
        var seconds: TimeInterval
        var changed: Bool
    }

    var range = DateInterval(start: .distantPast, end: .distantFuture)
    var context = FootprintContext.uncertain
    var contextWasChosen = false
    var corrections: [FootprintCorrection] = []
    var groups: [Group] = []
    var progress: Double?
    var error: String?
    var applied = false
    private(set) var results: [FootprintAssessment] = []
    private(set) var snapshot: FootprintStore.AnalysisSnapshot?
    let batch: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    private let recorder: FootprintRecorder

    init(batch: UUID? = nil, recorder: FootprintRecorder = .shared) {
        self.batch = batch
        self.recorder = recorder
    }

    var needsContext: Bool { groups.contains { $0.assessment.scene == .uncertain && [.temporary, .visit].contains($0.assessment.role) } }
    var hasConflict: Bool { FootprintCorrection.hasConflicts(corrections) }
    var changedDays: Int { Set(groups.filter(\.changed).map(\.date)).count }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        progress = nil
    }

    func analyze(reload: Bool = true) {
        cancel()
        error = nil
        applied = false
        progress = 0
        results = []
        groups = []
        let token = generation, store = recorder.store, trips = recorder.tripSpans().map(\.interval), batch = batch
        let range = range, context = context, contextWasChosen = contextWasChosen, previousSnapshot = snapshot, edits = corrections
        let report: @Sendable (Double) -> Void = { [self] fraction in
            Task { @MainActor in
                guard generation == token, progress != nil else { return }
                progress = fraction
            }
        }
        task = Task { [weak self] in
            do {
                let work = Task.detached(priority: .userInitiated) {
                    let snapshot = try reload ? store.analysisSnapshot(trips: trips, batch: batch) : previousSnapshot ?? store.analysisSnapshot(trips: trips, batch: batch)
                    let effectiveContext = contextWasChosen ? context : snapshot.context
                    var input = contextWasChosen || batch != nil ? snapshot.input(in: range, batch: batch, context: effectiveContext) : snapshot.input
                    if !reload { input.corrections = edits }
                    let results = try FootprintClassifier.analyze(input, progress: report)
                        .filter { Self.includes($0.fix, range: range, batch: batch, keys: snapshot.batchKeys) }
                    let groups = Self.makeGroups(results: results, corrections: input.corrections, snapshot: snapshot)
                    return (snapshot, results, input.corrections, groups, effectiveContext)
                }
                let (snapshot, results, corrections, groups, context) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard let self, generation == token, !Task.isCancelled else { return }
                self.snapshot = snapshot
                self.corrections = corrections
                self.context = context
                self.results = results
                self.groups = groups
                progress = nil
            } catch {
                guard let self, generation == token, !Task.isCancelled else { return }
                self.error = error.localizedDescription
                progress = nil
            }
        }
    }

    nonisolated private static func makeGroups(results: [FootprintAssessment], corrections: [FootprintCorrection],
                                               snapshot: FootprintStore.AnalysisSnapshot) -> [Group] {
        let previous = Dictionary(snapshot.previous.map { ($0.fix, $0) }, uniquingKeysWith: { first, _ in first })
        var groups: [String: Group] = [:]
        for raw in results {
            for value in FootprintCorrection.fragments(corrections, of: raw) {
                let zone = snapshot.input.timeZones[FootprintAnalysisInput.geocodeKey(value.center)].flatMap(TimeZone.init(identifier:)) ?? .gmt
                let date = LocalClock.string(value.fix.at, in: zone)
                let key = "\(date)|\(value.center.latitude)|\(value.center.longitude)|\(value.scene.rawValue)|\(value.role.rawValue)|\(value.evidence.rawValue)"
                let prior = previous[raw.fix].map { original in
                    var fragment = original
                    fragment.fix.at = value.fix.at
                    return FootprintCorrection.apply(snapshot.input.corrections, to: fragment)
                }
                let changed = prior?.scene != value.scene || prior?.role != value.role
                let end = value.fix.at.addingTimeInterval(max(0.001, value.staySeconds))
                if var group = groups[key] {
                    group.range = DateInterval(start: min(group.range.start, value.fix.at), end: max(group.range.end, end))
                    group.seconds += value.staySeconds
                    group.changed = group.changed || changed
                    groups[key] = group
                } else {
                    groups[key] = Group(id: key, date: date, range: DateInterval(start: value.fix.at, end: end), assessment: value,
                                        seconds: value.staySeconds, changed: changed)
                }
            }
        }
        return groups.values.sorted { $0.range.start < $1.range.start || ($0.range.start == $1.range.start && $0.id < $1.id) }
    }

    func apply() async throws {
        guard let snapshot, progress == nil else { throw FootprintStore.AnalysisError.outdated }
        guard snapshot.input.trips == recorder.tripSpans().map(\.interval) else { throw FootprintStore.AnalysisError.outdated }
        let store = recorder.store, results = results
        let savedCorrections = corrections, batch = batch, context = context
        let historyKeys: Set<String>? = batch == nil && contextWasChosen ? Set(results.map { $0.fix.key }) : nil
        try await Task.detached(priority: .userInitiated) {
            try store.applyAnalysis(results, revision: snapshot.revision, corrections: savedCorrections, batch: batch, context: context, historyKeys: historyKeys)
        }.value
        recorder.noteImported()
        self.snapshot = try await Task.detached(priority: .userInitiated) { try store.analysisSnapshot(trips: snapshot.input.trips, batch: batch) }.value
        corrections = self.snapshot?.input.corrections ?? savedCorrections
        applied = true
    }

    nonisolated private static func includes(_ fix: FootprintFix, range: DateInterval, batch: UUID?, keys: Set<String>) -> Bool {
        range.start <= fix.at && fix.at < range.end && (batch == nil || keys.contains(fix.key))
    }
}
