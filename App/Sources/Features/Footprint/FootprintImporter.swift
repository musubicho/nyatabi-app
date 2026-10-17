import AppDiagnostics
import Foundation
import LedgerDomain
import Observation
import UIKit

@MainActor
@Observable
final class FootprintImporter {
    enum Step: Int, CaseIterable { case read, save, sort }

    enum Phase: Equatable {
        case reading(Double?)
        case saving(Double)
        case sorting(Double)
    }

    struct Summary: Equatable {
        var points: Int
        var days: Int
        var skippedPoints: Int
        var updatedPoints: Int
        var span: DateInterval?
        var batch: UUID
        var asksTrip: Bool
    }

    enum Outcome: Equatable {
        case imported(Summary)
        case failed(String)
    }

    static let shared = FootprintImporter()

    private(set) var phase: Phase?
    private(set) var fileName: String?
    private(set) var fileSize: Int64?
    private(set) var found: (points: Int, span: DateInterval?)?
    var outcome: Outcome?
    var answeredTrip = false
    @ObservationIgnored private var background: FootprintImportBackgroundTask?

    var isRunning: Bool { phase != nil }

    var failed: Bool { if case .failed = outcome { true } else { false } }

    var fraction: Double {
        switch phase {
        case .reading(let value): 0.4 * (value ?? 0)
        case .saving(let value): 0.4 + 0.35 * value
        case .sorting(let value): 0.75 + 0.25 * value
        case nil: outcome == nil ? 0 : 1
        }
    }

    func start(_ url: URL, recorder: FootprintRecorder = .shared) {
        guard phase == nil else { return }
        phase = .reading(nil)
        outcome = nil
        found = nil
        answeredTrip = false
        fileName = url.lastPathComponent
        fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        background = FootprintImportBackgroundTask.begin(title: String(localized: "Importing footprints"))
        Task {
            defer {
                phase = nil
                background?.finish(success: outcome.map { if case .imported = $0 { true } else { false } } ?? false)
                background = nil
            }
            do {
                let plan = try await recorder.readImport(at: url) { fraction in
                    Task { @MainActor in FootprintImporter.shared.advance(.reading(fraction)) }
                }
                let times = plan.importedPoints.map(\.at)
                let span = times.min().flatMap { first in times.max().map { DateInterval(start: first, end: $0) } }
                found = (plan.importedPoints.count, span)
                advance(.saving(0))
                let batch = try await recorder.saveImport(plan) { fraction in
                    Task { @MainActor in FootprintImporter.shared.advance(.saving(fraction)) }
                }
                advance(.sorting(0))
                let asksTrip = await sort(span)
                outcome = .imported(Summary(points: plan.addedPoints, days: plan.days, skippedPoints: plan.skippedPoints, updatedPoints: plan.updatedPoints,
                                            span: span, batch: batch, asksTrip: asksTrip))
                if UIApplication.shared.applicationState != .active || !FootprintImportPresenter.isShowing {
                    Toast.show(String(localized: "Import finished"), detail: FootprintFormat.importedDays(plan.days))
                }
            } catch let failure as FootprintImport.Failure {
                await NetworkDiagnostics.shared.record(.init("footprint.import"), phase: "failed", error: failure)
                outcome = .failed(String(localized: "This file has no track points \(Brand.name) can read. Try a GPX, GeoJSON or Google Maps Timeline export."))
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.import"), phase: "failed", error: error)
                outcome = .failed(error.localizedDescription)
            }
        }
    }

    func markTrip(_ isTrip: Bool, recorder: FootprintRecorder = .shared) {
        answeredTrip = true
        guard isTrip, case .imported(let summary) = outcome else { return }
        do {
            try recorder.store.setImportContext(summary.batch, .trip)
            if let span = summary.span { FootprintSorting.shared.resort(span) }
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("footprint.import.trip"), phase: "failed", error: error) }
        }
    }

    func step(_ step: Step) -> (done: Bool, fraction: Double?) {
        switch (phase, step) {
        case (.reading(let value), .read): (false, value)
        case (.reading, _): (false, nil)
        case (.saving, .read): (true, nil)
        case (.saving(let value), .save): (false, value)
        case (.saving, .sort): (false, nil)
        case (.sorting(let value), .sort): (false, value)
        case (.sorting, _): (true, nil)
        case (nil, _): (outcome != nil, nil)
        }
    }

    private func advance(_ next: Phase) {
        guard phase != nil, Self.order(next) >= Self.order(phase) else { return }
        if case .sorting(let done) = phase, case .sorting(let value) = next, value < done { return }
        phase = next
        background?.update(fraction: fraction, subtitle: FootprintFormat.importing(next))
    }

    private static func order(_ phase: Phase?) -> Int {
        switch phase {
        case .reading: 0
        case .saving: 1
        case .sorting: 2
        case nil: 3
        }
    }

    private func sort(_ span: DateInterval?) async -> Bool {
        guard let span else { return false }
        let observer = Task {
            for await value in Observations({ FootprintSorting.shared.progress }) {
                if let value { advance(.sorting(value)) }
            }
        }
        await FootprintSorting.shared.sort(span)
        observer.cancel()
        let store = FootprintRecorder.shared.store
        return await Task.detached(priority: .userInitiated) {
            FootprintDays.make((try? store.assessments(in: span)) ?? [], timeZone: .current).contains { $0.undeterminedStays > 0 }
        }.value
    }
}
