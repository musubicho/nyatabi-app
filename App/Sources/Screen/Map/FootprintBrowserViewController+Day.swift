import LedgerDomain
import MapKit
import UIKit

extension FootprintBrowserViewController {
    func loadDayIfNeeded() {
        guard case .day(_, let date, let identifier) = scope else { return }
        let key = "\(date)|\(recorder.revision)"
        guard loadedDay != key else { renderDay(); return }
        loadedDay = key
        dayTask?.cancel()
        dayRequest = UUID()
        let token = dayRequest, store = recorder.store, zone = TimeZone(identifier: identifier) ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let start = LocalClock.instant(date, "00:00", zone.identifier), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        if dayPoints.isEmpty { panel.apply(title: String(localized: "Loading recorded day…"), subtitle: nil, rows: []) }
        dayTask = Task { [weak self] in
            do {
                let (points, assessments) = try await Task.detached(priority: .userInitiated) {
                    let range = DateInterval(start: start, end: end)
                    return (try store.points(in: [range]), try store.assessments(in: range))
                }.value
                let (segments, runs) = await Task.detached(priority: .userInitiated) {
                    (LifetimeTrack.simplify(LifetimeTrack.segments(points, trips: []), budget: 3_000), DayTrackStyle.thinned(DayTrackStyle.runs(points), budget: 3_000))
                }.value
                guard let self, dayRequest == token, !Task.isCancelled else { return }
                dayPoints = points
                dayRuns = runs
                dayAssessments = assessments
                daySegments = segments
                renderDay()
                renderDayMap()
                if fittedDay != date {
                    fittedDay = date
                    fitDay(animated: false)
                }
                fitted = true
            } catch {
                guard let self, dayRequest == token else { return }
                loadedDay = nil
                panel.apply(title: String(localized: "Couldn't load this day's track."), subtitle: nil,
                            rows: [Row(id: .status, section: "", title: String(localized: "Retry"), selectable: true)])
            }
        }
    }

    var dayTimeline: [FootprintSegment] { FootprintTimeline.make(dayAssessments) }

    var dayInterval: DateInterval? {
        guard case .day(_, let date, let zone) = scope, let start = LocalClock.instant(date, "00:00", zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        return calendar.date(byAdding: .day, value: 1, to: start).map { DateInterval(start: start, end: $0) }
    }

    func renderDay() {
        guard case .day(_, let date, let zoneID) = scope else { return }
        let zone = TimeZone(identifier: zoneID) ?? .gmt
        let timeline = dayTimeline
        var rows: [Row] = []
        if let kind = FootprintDays.make(dayAssessments, timeZone: zone).first?.kind {
            rows.append(Row(id: .dayKind, section: "", title: String(localized: "This Day"), subtitle: dayReason(timeline),
                            button: kind.dayTitle,
                            buttonKind: .tint, menu: presetMenu(range: dayInterval, center: nil, home: nil)))
        }
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        for (index, segment) in timeline.enumerated() {
            let time = formatter.string(from: segment.range.start) + "\n" + formatter.string(from: segment.range.end)
            let length = Duration.seconds(segment.range.duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            switch segment.kind {
            case .gap:
                rows.append(Row(id: .segment(index), section: String(localized: "Stays and moves"), title: String(localized: "No record · \(length)"), detail: time))
            case .move:
                rows.append(Row(id: .segment(index), section: String(localized: "Stays and moves"), title: String(localized: "Moving · \(length)"), detail: time,
                                selectable: true, button: segment.presetTitle, buttonKind: .neutral,
                                menu: presetMenu(range: segment.range, center: nil, home: nil)))
            case .stay:
                rows.append(Row(id: .segment(index), section: String(localized: "Stays and moves"), title: String(localized: "Stay · \(length)"),
                                subtitle: segment.evidence.title, detail: time, selectable: true, button: segment.presetTitle,
                                buttonKind: segment.isUndetermined ? .tint : .neutral, menu: presetMenu(range: segment.range, center: segment.center, home: segment.center)))
            }
        }
        if rows.isEmpty { rows = [Row(id: .empty, section: "", title: String(localized: "No continuous track for this day."))] }
        let stays = timeline.filter { $0.kind == .stay }.count
        let distance = LifetimeTrack.distance(daySegments) / 1_000
        let subtitle = distance.formatted(.number.precision(.fractionLength(distance < 10 ? 1 : 0))) + " " + String(localized: "km") + " · "
            + String(AttributedString(localized: "^[\(stays) stay](inflect: true)").characters)
        panel.apply(title: selectedCity.map(displayName) ?? dateTitle(date, zone: zone), subtitle: subtitle, rows: rows)
        renderTimeline()
    }

    private func dayReason(_ timeline: [FootprintSegment]) -> String? {
        timeline.filter { $0.kind == .stay }.max { $0.range.duration < $1.range.duration }?.evidence.title
    }

    func presetMenu(range: DateInterval?, center: GeoPoint?, home: GeoPoint?) -> UIMenu? {
        guard let range else { return nil }
        let presets = FootprintPreset.allCases.compactMap { preset -> UIAction? in
            if preset == .home {
                guard let home else { return nil }
                return UIAction(title: preset.title, musubi: "house") { [weak self] _ in self?.addHome(at: home, from: range.start) }
            }
            return UIAction(title: preset.title, musubi: preset.symbol) { [weak self] _ in
                self?.correct(FootprintCorrection(range: range, center: center, radius: 200, scene: preset.scene, role: preset.role))
            }
        }
        let automatic = UIAction(title: FootprintPreset.automaticTitle, musubi: "sparkles") { [weak self] _ in self?.clearCorrections(range: range, center: center) }
        return UIMenu(title: center == nil ? String(localized: "What was this day?") : String(localized: "What was this?"),
                      children: [UIMenu(options: .displayInline, children: presets), automatic])
    }

    private func correct(_ correction: FootprintCorrection) {
        let store = recorder.store
        let replaced = FootprintCorrection.covered(by: correction.range, at: correction.center, in: (try? store.corrections()) ?? [])
        do {
            for old in replaced { try store.deleteCorrection(id: old.id) }
            try store.saveCorrection(correction)
        } catch {
            for old in replaced { try? store.saveCorrection(old) }
            let alert = UIAlertController(title: String(localized: "Couldn't change this"), message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            panelNavigationController.present(alert, animated: true)
            return
        }
        changed(correction.range)
        Toast.show(String(localized: "Marked as \(correction.presetTitle)")) { [weak self] in
            try store.deleteCorrection(id: correction.id)
            for old in replaced { try store.saveCorrection(old) }
            self?.changed(correction.range)
        }
    }

    private func clearCorrections(range: DateInterval, center: GeoPoint?) {
        let store = recorder.store
        let removed = FootprintCorrection.covered(by: range, at: center, in: (try? store.corrections()) ?? [])
        for old in removed { try? store.deleteCorrection(id: old.id) }
        guard !removed.isEmpty else { return }
        changed(range)
    }

    private func changed(_ range: DateInterval) {
        loadedDay = nil
        FootprintSorting.shared.resort(range)
        recorder.noteImported()
    }

    private func addHome(at center: GeoPoint, from start: Date) {
        let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: center, radius: 150, origin: .pinned, state: .confirmed, createdAt: start)
        panelNavigationController.pushViewController(HomePeriodViewController(home: home, isNew: true), animated: true)
    }

    func focusSegment(_ index: Int) {
        let timeline = dayTimeline
        guard timeline.indices.contains(index) else { return }
        let segment = timeline[index]
        let center = CLLocationCoordinate2D(latitude: segment.center.latitude, longitude: segment.center.longitude)
        mapView.setVisibleMapRect(MKCircle(center: center, radius: 800).boundingMapRect, edgePadding: mapPadding, animated: true)
    }
}

extension FootprintBrowserViewController {
    static func day(_ date: String) -> FootprintBrowserViewController {
        FootprintBrowserViewController(scope: .day("", date, TimeZone.current.identifier))
    }
}

extension FootprintSegment {
    var presetTitle: String {
        if scene == .uncertain, role != .transit { return FootprintScene.uncertain.dayTitle }
        let correction = FootprintCorrection(range: range, scene: role == .transit ? nil : scene, role: role)
        return FootprintPreset(correction)?.title ?? (role == .transit ? FootprintPreset.passingThrough.title : scene.dayTitle)
    }
}

extension FootprintPreset {
    var symbol: String {
        switch self {
        case .home: "house"
        case .regularPlace: "mappin"
        case .trip: "airplane"
        case .passingThrough: "tram.fill"
        }
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}
