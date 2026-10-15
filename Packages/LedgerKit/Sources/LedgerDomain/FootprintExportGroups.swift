import Foundation

public enum FootprintExportGroups {
    public enum Split: String, Hashable, Sendable, CaseIterable { case one, trip, month }

    public struct Trip: Hashable, Sendable {
        public var interval: DateInterval
        public var name: String

        public init(interval: DateInterval, name: String) {
            self.interval = interval
            self.name = name
        }
    }

    public struct Group: Sendable {
        public var name: String
        public var points: [TrackPoint]
    }

    public static func make(_ points: [TrackPoint], split: Split, trips: [Trip], timeZone: TimeZone, name: String, everyday: String) -> [Group] {
        switch split {
        case .one:
            return [Group(name: name, points: points)]
        case .month:
            var groups: [Group] = []
            for point in points {
                let month = "\(name) \(LocalClock.string(point.at, in: timeZone).prefix(7))"
                if groups.last?.name == month { groups[groups.count - 1].points.append(point) } else { groups.append(Group(name: month, points: [point])) }
            }
            return groups
        case .trip:
            let trips = trips.sorted { $0.interval.start < $1.interval.start }
            var buckets = Array(repeating: [TrackPoint](), count: trips.count)
            var rest: [TrackPoint] = []
            for point in points {
                if let index = trips.firstIndex(where: { $0.interval.start <= point.at && point.at < $0.interval.end }) {
                    buckets[index].append(point)
                } else {
                    rest.append(point)
                }
            }
            var seen: [String: Int] = [:]
            var groups: [Group] = zip(trips, buckets).filter { !$0.1.isEmpty }.map { trip, points in
                seen[trip.name, default: 0] += 1
                let count = seen[trip.name] ?? 1
                return Group(name: count == 1 ? trip.name : "\(trip.name) \(count)", points: points)
            }
            if !rest.isEmpty { groups.append(Group(name: everyday, points: rest)) }
            return groups
        }
    }
}
