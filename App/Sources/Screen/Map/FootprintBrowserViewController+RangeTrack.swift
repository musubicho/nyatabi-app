import LedgerDomain
import MapKit
import UIKit

final class FootprintRangeLine: MKPolyline {}

extension FootprintBrowserViewController {
    var showsRangeTrack: Bool {
        scope == .overview && range.showsTrack(now: .now, calendar: .current)
    }

    var rangeIsOneDay: Bool { (rangeInterval?.duration ?? .infinity) <= 86_400 + 3_600 }

    func renderRangeTrack() {
        guard showsRangeTrack, let interval = rangeInterval else {
            rangeTask?.cancel()
            rangeTrackKey = nil
            rangeTrack = []
            rangeMeters = nil
            drawRangeTrack()
            return
        }
        let minute = { (date: Date) in Int(date.timeIntervalSince1970 / 60) }
        let key = "\(range.key)|\(minute(interval.start))|\(minute(interval.end))|\(recorder.revision)"
        guard key != rangeTrackKey else { drawRangeTrack(); return }
        rangeTrackKey = key
        rangeTask?.cancel()
        let store = recorder.store
        rangeTask = Task { [weak self] in
            let (segments, meters) = await Task.detached(priority: .userInitiated) { () -> ([TrackSegment], Double) in
                let points = (try? store.points(in: [interval])) ?? []
                let full = LifetimeTrack.segments(points, trips: [])
                let meters = full.reduce(0) { total, segment in total + zip(segment.points, segment.points.dropFirst()).reduce(0) { $0 + $1.0.meters(to: $1.1) } }
                return (LifetimeTrack.simplify(full, budget: 3_000), meters)
            }.value
            guard let self, !Task.isCancelled, rangeTrackKey == key else { return }
            rangeTrack = segments
            rangeMeters = meters
            drawRangeTrack()
            updateStatus()
            if fitsRangeOnLoad, !segments.isEmpty {
                fitsRangeOnLoad = false
                fitMap(animated: true)
            }
        }
    }

    func drawRangeTrack() {
        mapView.removeOverlays(mapView.overlays.filter { $0 is FootprintRangeLine })
        guard showsRangeTrack else { return }
        for segment in rangeTrack where segment.points.count > 1 {
            let coordinates = segment.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            mapView.addOverlay(FootprintRangeLine(coordinates: coordinates, count: coordinates.count), level: .aboveLabels)
        }
    }

    func rangeSummary(cities: Int, countries: Int, stays: Int) -> String {
        var parts: [String] = []
        if showsRangeTrack, let rangeMeters {
            parts.append((rangeMeters / 1_000).formatted(.number.precision(.fractionLength(rangeMeters < 10_000 ? 1 : 0))) + " " + String(localized: "km"))
        }
        parts.append(String(AttributedString(localized: "^[\(stays) stay](inflect: true)").characters))
        parts.append(String(AttributedString(localized: "^[\(cities) city](inflect: true)").characters))
        if countries > 1 { parts.append(String(AttributedString(localized: "^[\(countries) country or region](inflect: true)").characters)) }
        return parts.joined(separator: " · ")
    }

    func timelineRows(_ visits: [FootprintVisit]) -> [Row] {
        guard rangeIsOneDay else { return [] }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return visits.filter(\.hasStay).sorted { $0.startedAt < $1.startedAt }.map { visit in
            formatter.timeZone = visit.timeZone
            let city = visit.cityID.flatMap(data.place).map(displayName) ?? String(localized: "Place awaiting identification")
            return Row(id: .visit(visit.id), section: String(localized: "Timeline"), title: city,
                       subtitle: formatter.string(from: visit.startedAt, to: visit.endedAt), selectable: visit.cityID != nil, symbol: "clock")
        }
    }
}
