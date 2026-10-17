import AppDiagnostics
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Observation
import UIKit

@MainActor
@Observable
final class FootprintSorting {
    static let shared = FootprintSorting()

    private(set) var progress: Double?
    private(set) var revision = 0
    private(set) var outdatedRules = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pending: DateInterval?
    @ObservationIgnored private var lastSorted: DateInterval?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var wantsNew = false
    @ObservationIgnored private var ledgerObservation: AnyDatabaseCancellable?
    private let recorder: FootprintRecorder

    init(recorder: FootprintRecorder = .shared) {
        self.recorder = recorder
    }

    var isRunning: Bool { progress != nil }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sortNew() }
        }
        Task { [weak self] in
            for await _ in Observations({ FootprintRecorder.shared.revision }) {
                try? await Task.sleep(for: .seconds(20))
                guard UIApplication.shared.applicationState == .active else { continue }
                self?.sortNew()
            }
        }
        ledgerObservation = ValueObservation.tracking { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }
            .start(in: AppServices.store.writer, scheduling: .async(onQueue: .main), onError: { _ in }) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkTrips() }
            }
        sortNew()
    }

    private func checkTrips() {
        let trips = recorder.tripSpans(now: .distantFuture).map(\.interval)
        let key = "footprint.sortedTrips" + (DeveloperMode.isSandbox ? ".sandbox" : "")
        let stored = UserDefaults.standard.array(forKey: key) as? [[Double]]
        UserDefaults.standard.set(trips.map { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }, forKey: key)
        let old = stored?.compactMap { $0.count == 2 ? DateInterval(start: Date(timeIntervalSince1970: $0[0]), end: Date(timeIntervalSince1970: $0[1])) : nil }
        guard let old, let changed = FootprintClassifier.changedRange(from: old, to: trips), changed.start < .now else { return }
        resort(DateInterval(start: changed.start, end: min(changed.end, .now)))
    }

    func sortNew() {
        checkTrips()
        guard task == nil else { wantsNew = true; return }
        let store = recorder.store
        Task {
            let state = await Task.detached(priority: .utility) { (try? store.unclassifiedRange(), (try? store.outdatedAssessmentCount()) ?? 0) }.value
            outdatedRules = state.1 > 0
            guard let range = state.0 ?? nil, range != lastSorted else { return }
            resort(range)
        }
    }

    func sort(_ range: DateInterval) async {
        resort(range)
        guard task != nil else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resort(_ range: DateInterval) {
        pending = pending.map { DateInterval(start: min($0.start, range.start), end: max($0.end, range.end)) } ?? range
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, let range = pending {
                pending = nil
                await run(range)
            }
            self?.task = nil
            self?.progress = nil
            for waiter in self?.waiters ?? [] { waiter.resume() }
            self?.waiters = []
            if self?.wantsNew == true {
                self?.wantsNew = false
                self?.sortNew()
            }
        }
    }

    private func run(_ range: DateInterval) async {
        let store = recorder.store, trips = recorder.tripSpans().map(\.interval)
        let target = FootprintClassifier.passRange(for: DateInterval(start: range.start, end: range.end.addingTimeInterval(1)))
        progress = 0
        let report: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in
                let sorting = FootprintSorting.shared
                if sorting.task != nil { sorting.progress = fraction }
            }
        }
        for _ in 0..<3 {
            do {
                try await Task.detached(priority: .utility) {
                    let margin = FootprintClassifier.contextMargin
                    let context = DateInterval(start: target.start.addingTimeInterval(-margin), end: target.end.addingTimeInterval(margin))
                    let snapshot = try store.analysisSnapshot(trips: trips, range: context)
                    let results = try FootprintClassifier.analyze(snapshot.input, within: target, progress: report)
                    try store.applyAnalysis(results, snapshot: snapshot)
                }.value
                lastSorted = range
                revision += 1
                recorder.noteImported()
                return
            } catch FootprintStore.AnalysisError.outdated {
                continue
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.sorting"), phase: "failed", error: error)
                return
            }
        }
    }
}
