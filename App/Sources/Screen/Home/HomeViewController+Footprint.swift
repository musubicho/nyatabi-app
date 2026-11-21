import LedgerDomain
import LedgerPersistence
import UIKit

struct HomeTodayFootprint: Equatable {
    var meters: Double
    var stays: Int
    var recordingSince: Date?
    var segments: [TrackSegment]

    var isRecording: Bool { recordingSince != nil }

    static func make(points: [TrackPoint], stays: Int, outing: ManualSession?, budget: Int = 300) -> HomeTodayFootprint? {
        guard !points.isEmpty || outing != nil else { return nil }
        let segments = LifetimeTrack.simplify(LifetimeTrack.segments(points, trips: []), budget: budget)
        let counted = outing.map { outing in points.filter { $0.at >= outing.startsAt } } ?? points
        return HomeTodayFootprint(meters: TrackPoint.distance(counted), stays: stays, recordingSince: outing?.startsAt, segments: segments)
    }

    var title: String {
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        return isRecording ? String(localized: "Recording This Outing · \(distance)") : String(localized: "Today · \(distance)")
    }

    var subtitle: String {
        if let recordingSince {
            let minutes = Duration.seconds(max(0, Date().timeIntervalSince(recordingSince))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            return String(localized: "\(minutes) · stops when you get home")
        }
        return String(AttributedString(localized: "^[\(stays) stay](inflect: true)").characters)
    }
}

extension HomeViewController {
    static func loadTodayFootprint(now: Date = Date()) async -> HomeTodayFootprint? {
        let recorder = FootprintRecorder.shared
        let store = recorder.store, outing = recorder.outing
        let start = Calendar.current.startOfDay(for: now)
        let today = DateInterval(start: start, end: max(now, start))
        return await Task.detached(priority: .utility) {
            let points = (try? store.points(in: [today])) ?? []
            let stays = FootprintTimeline.make((try? store.assessments(in: today)) ?? []).count { $0.kind == .stay }
            return HomeTodayFootprint.make(points: points, stays: stays, outing: outing)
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
        cell.showAction(card.isRecording ? String(localized: "Stop") : nil) { FootprintRecorder.shared.stopOuting() }
    }

    func openTodayFootprint() {
        navigationController?.pushViewController(FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current)), animated: true)
    }
}
