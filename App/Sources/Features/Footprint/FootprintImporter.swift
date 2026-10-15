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
    }

    enum Outcome {
        case imported(points: Int, days: Int, skippedPoints: Int, updatedPoints: Int)
        case failed(String)
    }

    static let shared = FootprintImporter()

    private(set) var phase: Phase?
    var outcome: Outcome?

    var isRunning: Bool { phase != nil }

    func start(_ url: URL, recorder: FootprintRecorder = .shared) {
        guard phase == nil else { return }
        phase = .reading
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
                try await recorder.saveImport(plan) { fraction in
                    Task { @MainActor in
                        if case .saving = FootprintImporter.shared.phase { FootprintImporter.shared.phase = .saving(fraction) }
                    }
                }
                outcome = .imported(points: plan.addedPoints, days: plan.days, skippedPoints: plan.skippedPoints, updatedPoints: plan.updatedPoints)
            } catch FootprintImport.Failure.unrecognized {
                outcome = .failed(String(localized: "This file has no track points \(Brand.name) can read. Try a GPX, GeoJSON or Google Maps Timeline export."))
            } catch {
                outcome = .failed(error.localizedDescription)
            }
        }
    }
}
