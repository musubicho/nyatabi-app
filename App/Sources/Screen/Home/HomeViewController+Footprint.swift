import LedgerDomain
import LedgerPersistence
import UIKit

struct HomeTodayFootprint: Equatable {
    var meters: Double
    var recordingSince: Date
    var onWatch: Bool
    var segments: [TrackSegment]

    static func make(points: [TrackPoint], outing: ManualSession?, watchSince: Date? = nil, budget: Int = 300) -> HomeTodayFootprint? {
        guard let since = outing?.startsAt ?? watchSince else { return nil }
        let segments = LifetimeTrack.simplify(LifetimeTrack.segments(points, trips: []), budget: budget)
        return HomeTodayFootprint(meters: TrackPoint.distance(points.filter { $0.at >= since }), recordingSince: since, onWatch: outing == nil,
                                  segments: segments)
    }

    var title: String {
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        return String(localized: "Recording This Outing · \(distance)")
    }

    var subtitle: String {
        let minutes = Duration.seconds(max(0, Date().timeIntervalSince(recordingSince))).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return onWatch ? String(localized: "\(minutes) · on Apple Watch") : String(localized: "\(minutes) · stops when you get home")
    }
}

extension HomeViewController {
    static func loadTodayFootprint(now: Date = Date()) async -> HomeTodayFootprint? {
        let recorder = FootprintRecorder.shared
        let store = recorder.store, outing = recorder.outing
        let start = Calendar.current.startOfDay(for: now)
        let today = DateInterval(start: start, end: max(now, start))
        return await Task.detached(priority: .utility) {
            let watchSince = (try? store.runningWatchRecording(now: now)) ?? nil
            guard outing != nil || watchSince != nil else { return nil }
            let points = (try? store.points(in: [today])) ?? []
            return HomeTodayFootprint.make(points: points, outing: outing, watchSince: watchSince)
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
        if card.onWatch {
            cell.showAction(nil, kind: .neutral, handler: nil)
        } else {
            cell.showAction(String(localized: "Stop"), kind: .neutral) { FootprintRecorder.shared.stopOuting() }
        }
    }

    func outingMenuItems() -> [UIMenuElement] {
        let recorder = FootprintRecorder.shared
        guard recorder.settings.everyday != .fine, recorder.outing == nil, todayFootprint == nil else { return [] }
        let record = UIAction(title: String(localized: "Record This Outing"), musubi: "record.circle") { [weak self] _ in
            guard let navigation = self?.navigationController else { return }
            OutingIntentHandler.open(true, in: navigation)
        }
        record.accessibilityIdentifier = "home-record-outing"
        return [UIMenu(options: .displayInline, children: [record])]
    }

    func openTodayFootprint() {
        navigationController?.pushViewController(FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current)), animated: true)
    }
}
