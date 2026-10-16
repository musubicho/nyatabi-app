import AppDiagnostics
import Foundation
import LedgerDomain
import Observation
import UIKit

@MainActor
@Observable
final class FootprintImporter {
    enum Phase: Equatable {
        case reading
        case saving(Double)
        case analyzing
    }

    enum Outcome {
        case imported(points: Int, days: Int, skippedPoints: Int, updatedPoints: Int)
        case failed(String)
    }

    static let shared = FootprintImporter()

    private(set) var phase: Phase?
    var outcome: Outcome?
    private(set) var analysisBatch: UUID?
    private(set) var analysisNeedsContext = false
    private(set) var analysisError: String?

    var isRunning: Bool { phase != nil }

    func start(_ url: URL, recorder: FootprintRecorder = .shared) {
        guard phase == nil else { return }
        phase = .reading
        analysisBatch = nil
        analysisNeedsContext = false
        analysisError = nil
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask(withName: "footprint-import") {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        Task {
            defer {
                phase = nil
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
            do {
                let plan = try await recorder.readImport(at: url)
                phase = .saving(0)
                let batch = try await recorder.saveImport(plan) { fraction in
                    Task { @MainActor in
                        if case .saving = FootprintImporter.shared.phase { FootprintImporter.shared.phase = .saving(fraction) }
                    }
                }
                analysisBatch = batch
                phase = .analyzing
                do { analysisNeedsContext = try await analyzeImport(batch, recorder: recorder) } catch {
                    await NetworkDiagnostics.shared.record(.init("footprint.import.analyze"), phase: "failed", error: error)
                    analysisError = error.localizedDescription
                }
                outcome = .imported(points: plan.addedPoints, days: plan.days, skippedPoints: plan.skippedPoints, updatedPoints: plan.updatedPoints)
            } catch let failure as FootprintImport.Failure {
                await NetworkDiagnostics.shared.record(.init("footprint.import"), phase: "failed", error: failure)
                outcome = .failed(String(localized: "This file has no track points \(Brand.name) can read. Try a GPX, GeoJSON or Google Maps Timeline export."))
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.import"), phase: "failed", error: error)
                outcome = .failed(error.localizedDescription)
            }
        }
    }

    private func analyzeImport(_ batch: UUID, recorder: FootprintRecorder) async throws -> Bool {
        let store = recorder.store, trips = recorder.tripSpans().map(\.interval)
        let needsContext = try await Task.detached(priority: .userInitiated) {
            let snapshot = try store.analysisSnapshot(trips: trips, batch: batch)
            let results = try FootprintClassifier.analyze(snapshot.input).filter { snapshot.batchKeys.contains($0.fix.key) }
            let fresh = results.filter { snapshot.newKeys.contains($0.fix.key) }
            try store.applyAnalysis(fresh, revision: snapshot.revision, corrections: snapshot.input.corrections)
            return results.contains {
                let value = FootprintCorrection.apply(snapshot.input.corrections, to: $0)
                return value.scene == .uncertain && [.temporary, .visit].contains(value.role)
            }
        }.value
        recorder.noteImported()
        return needsContext
    }
}
