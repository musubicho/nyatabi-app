import LedgerDomain
import LedgerPersistence
import UIKit

struct HomeTodayFootprint: Equatable {
    enum Action: Equatable { case start, stop }

    var meters: Double
    var stays: Int
    var recordingSince: Date?
    var onWatch = false
    var action: Action?
    var segments: [TrackSegment]

    var isRecording: Bool { recordingSince != nil }

    static func make(points: [TrackPoint], stays: Int, outing: ManualSession?, watchSince: Date? = nil, canStart: Bool = false,
                     budget: Int = 300) -> HomeTodayFootprint? {
        let since = outing?.startsAt ?? watchSince
        guard !points.isEmpty || since != nil else { return nil }
        let segments = LifetimeTrack.simplify(LifetimeTrack.segments(points, trips: []), budget: budget)
        let counted = since.map { since in points.filter { $0.at >= since } } ?? points
        let action: Action? = outing != nil ? .stop : since == nil && canStart ? .start : nil
        return HomeTodayFootprint(meters: TrackPoint.distance(counted), stays: stays, recordingSince: since, onWatch: outing == nil && since != nil,
                                  action: action, segments: segments)
    }

    var title: String {
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        return isRecording ? String(localized: "Recording This Outing · \(distance)") : String(localized: "Today · \(distance)")
    }

    var subtitle: String {
        if let recordingSince {
            let minutes = Duration.seconds(max(0, Date().timeIntervalSince(recordingSince))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            return onWatch ? String(localized: "\(minutes) · on Apple Watch") : String(localized: "\(minutes) · stops when you get home")
        }
        return String(AttributedString(localized: "^[\(stays) stay](inflect: true)").characters)
    }
}

extension HomeViewController {
    static func loadTodayFootprint(now: Date = Date()) async -> HomeTodayFootprint? {
        let recorder = FootprintRecorder.shared
        let store = recorder.store, outing = recorder.outing, canStart = recorder.settings.everyday != .fine
        let start = Calendar.current.startOfDay(for: now)
        let today = DateInterval(start: start, end: max(now, start))
        return await Task.detached(priority: .utility) {
            let points = (try? store.points(in: [today])) ?? []
            let stays = FootprintTimeline.make((try? store.assessments(in: today)) ?? []).count { $0.kind == .stay }
            let watchSince = try? store.runningWatchRecording(now: now)
            return HomeTodayFootprint.make(points: points, stays: stays, outing: outing, watchSince: watchSince ?? nil, canStart: canStart)
        }.value
    }

    func reloadTodayFootprint() {
        Task { [weak self] in
            let card = await Self.loadTodayFootprint()
            guard let self, card != todayFootprint else { return }
            todayFootprint = card
            reload()
        }
    }

    func observeTodayFootprint() {
        Task { [weak self] in
            let recorder = FootprintRecorder.shared
            for await _ in Observations({ (recorder.revision, recorder.sessions) }) {
                guard let self else { return }
                reloadTodayFootprint()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func configureFootprintCell(_ cell: LifetimeCardCell) {
        guard let card = todayFootprint else { return }
        cell.backgroundConfiguration = .listCell()
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            if !state.isHighlighted && !state.isSelected { background.backgroundColor = .cardBackground }
            cell.backgroundConfiguration = background
        }
        cell.title.text = card.title
        cell.subtitle.text = card.subtitle
        cell.thumbnail.update(segments: card.segments, cities: [])
        cell.accessibilityIdentifier = "home-today-footprint"
        cell.accessibilityLabel = [card.title, card.subtitle].joined(separator: ", ")
        switch card.action {
        case .stop: cell.showAction(String(localized: "Stop"), kind: .neutral) { FootprintRecorder.shared.stopOuting() }
        case .start:
            cell.showAction(String(localized: "Record"), kind: .tint) { [weak self] in
                guard let navigation = self?.navigationController else { return }
                OutingIntentHandler.open(true, in: navigation)
            }
        case nil: cell.showAction(nil, kind: .neutral, handler: nil)
        }
    }

    func openTodayFootprint() {
        navigationController?.pushViewController(FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current)), animated: true)
    }
}
