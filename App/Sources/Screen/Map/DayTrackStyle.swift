import LedgerDomain
import MapKit

enum DayTrackStyle {
    struct Run: Equatable {
        var fine: Bool
        var points: [GeoPoint]
    }

    static func isFine(_ source: TrackSource) -> Bool {
        switch source {
        case .fine, .watch, .workout, .imported: true
        case .coarse, .visit: false
        }
    }

    static func runs(_ points: [TrackPoint]) -> [Run] {
        var runs: [Run] = []
        var previous: TrackPoint?
        for point in points {
            let fine = isFine(point.source)
            defer { previous = point }
            guard let last = previous, point.at.timeIntervalSince(last.at) <= LifetimeTrack.gap, point.segmentID == last.segmentID else {
                runs.append(Run(fine: fine, points: [point.point]))
                continue
            }
            if runs[runs.count - 1].fine == fine {
                runs[runs.count - 1].points.append(point.point)
            } else if fine {
                runs[runs.count - 1].points.append(point.point)
                runs.append(Run(fine: true, points: [point.point]))
            } else {
                runs.append(Run(fine: false, points: [last.point, point.point]))
            }
        }
        return runs
    }

    static func thinned(_ runs: [Run], budget: Int) -> [Run] {
        let total = runs.map(\.points.count).reduce(0, +)
        guard total > budget else { return runs }
        let step = Int((Double(total) / Double(budget)).rounded(.up))
        return runs.map { run in
            guard run.points.count > 2 else { return run }
            var kept = stride(from: 0, to: run.points.count - 1, by: step).map { run.points[$0] }
            kept.append(run.points[run.points.count - 1])
            return Run(fine: run.fine, points: kept)
        }
    }
}

extension DayTimelineLayout {
    static let labelledStay: TimeInterval = 15 * 60

    static func showsLabel(kind: FootprintSegment.Kind, duration: TimeInterval) -> Bool {
        kind == .stay && duration >= labelledStay
    }

    static func neighbours(of index: Int, in kinds: [FootprintSegment.Kind]) -> (previous: Int?, next: Int?) {
        let previous = kinds.indices.last { $0 < index && kinds[$0] != .gap }
        let next = kinds.indices.first { $0 > index && kinds[$0] != .gap }
        return (previous, next)
    }
}

final class FootprintDayLine: MKPolyline {
    var fine = true
}
