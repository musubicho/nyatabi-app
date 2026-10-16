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
        panel.apply(title: String(localized: "Loading recorded day…"), subtitle: nil, rows: [])
        dayTask = Task { [weak self] in
            do {
                let (points, assessments) = try await Task.detached(priority: .userInitiated) {
                    let range = DateInterval(start: start, end: end)
                    return (try store.points(in: [range]), try store.assessments(in: range))
                }.value
                let segments = await Task.detached(priority: .userInitiated) { LifetimeTrack.simplify(LifetimeTrack.segments(points, trips: []), budget: 3_000) }.value
                guard let self, dayRequest == token, !Task.isCancelled else { return }
                dayPoints = points
                dayAssessments = assessments
                daySegments = segments
                renderDay()
                renderDayMap()
                fitMap(animated: fitted)
                fitted = true
            } catch {
                guard let self, dayRequest == token else { return }
                loadedDay = nil
                panel.apply(title: String(localized: "Couldn't load this day's track."), subtitle: nil,
                            rows: [Row(id: .status, section: "", title: String(localized: "Retry"), selectable: true)])
            }
        }
    }

    var dayRuns: [[TrackPoint]] {
        var runs: [[TrackPoint]] = []
        for point in dayPoints {
            if let last = runs.last?.last, point.at.timeIntervalSince(last.at) <= LifetimeTrack.gap, point.segmentID == last.segmentID {
                runs[runs.count - 1].append(point)
            } else { runs.append([point]) }
        }
        return runs
    }

    func renderDay() {
        guard case .day(_, let date, let zoneID) = scope else { return }
        let zone = TimeZone(identifier: zoneID) ?? .gmt
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        var rows: [Row] = classificationRows()
        for (index, run) in dayRuns.enumerated() {
            guard let first = run.first, let last = run.last else { continue }
            if index > 0 {
                rows.append(Row(id: .gap(index), section: dateTitle(date, zone: zone), title: String(localized: "Unrecorded interval"),
                                subtitle: String(localized: "No route is inferred across this gap.")))
            }
            rows.append(Row(id: .boundary(index * 2), section: dateTitle(date, zone: zone), title: String(localized: "Recording started"),
                            subtitle: formatter.string(from: first.at), selectable: true, symbol: "mappin"))
            if last.at != first.at {
                rows.append(Row(id: .boundary(index * 2 + 1), section: dateTitle(date, zone: zone), title: String(localized: "Recording ended"),
                                subtitle: formatter.string(from: last.at), selectable: true, symbol: "mappin"))
            }
        }
        if rows.isEmpty { rows = [Row(id: .empty, section: "", title: String(localized: "No continuous track for this day."))] }
        let subtitle = String(localized: "Recorded points: \(dayPoints.count) · Segments: \(daySegments.count)") + " · " + zone.abbreviation(for: dayPoints.first?.at ?? .now).orEmpty
        panel.apply(title: selectedCity.map(displayName) ?? String(localized: "Recorded day"), subtitle: subtitle, rows: rows)
    }

    func focusBoundary(_ index: Int) {
        let runs = dayRuns
        guard runs.indices.contains(index / 2), let point = index.isMultiple(of: 2) ? runs[index / 2].first : runs[index / 2].last else { return }
        let center = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
        mapView.setVisibleMapRect(MKCircle(center: center, radius: 800).boundingMapRect, edgePadding: mapPadding, animated: true)
    }

    private func classificationRows() -> [Row] {
        let groups = Dictionary(grouping: dayAssessments, by: { "\($0.scene.rawValue)|\($0.role.rawValue)|\($0.evidence.rawValue)" })
        var rows = groups.keys.sorted().compactMap { key -> Row? in
            guard let value = groups[key]?.first else { return nil }
            return Row(id: .classification(key), section: String(localized: "Activity"), title: value.scene.title + " · " + value.role.title,
                       subtitle: value.evidence.title)
        }
        rows.append(Row(id: .reviewAnalysis, section: String(localized: "Activity"), title: String(localized: "Review Analysis"),
                        subtitle: dayAssessments.isEmpty ? String(localized: "This day still uses the previous classification.") : nil, selectable: true))
        return rows
    }

    func reviewDayAnalysis() {
        guard case .day(_, let date, let zone) = scope, let start = LocalClock.instant(date, "00:00", zone),
              let timeZone = TimeZone(identifier: zone) else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        panelNavigationController.pushViewController(FootprintAnalysisViewController(range: DateInterval(start: start, end: end)), animated: true)
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}
