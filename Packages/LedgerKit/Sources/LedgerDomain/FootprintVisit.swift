import Foundation

public struct FootprintVisit: Hashable, Sendable, Identifiable {
    public enum Decision: String, Hashable, Sendable { case unresolved, visited, transit }

    public var id: String
    public var startedAt: Date
    public var endedAt: Date
    public var center: GeoPoint
    public var hasStay: Bool
    public var countryCode: String?
    public var city: String?
    public var timeZoneIdentifier: String?
    public var decision: Decision

    public init(id: String, startedAt: Date, endedAt: Date, center: GeoPoint, hasStay: Bool,
                countryCode: String? = nil, city: String? = nil, timeZoneIdentifier: String? = nil, decision: Decision = .unresolved) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.center = center
        self.hasStay = hasStay
        self.countryCode = countryCode
        self.city = city
        self.timeZoneIdentifier = timeZoneIdentifier
        self.decision = decision
    }

    public var cityID: String? {
        guard let countryCode, let city else { return nil }
        return "\(countryCode)|\(city)"
    }

    public var geocodeKey: String { String(format: "%.2f,%.2f", center.latitude, center.longitude) }
    public var timeZone: TimeZone { timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .gmt }

    public func overlaps(_ range: DateInterval) -> Bool { startedAt < range.end && endedAt >= range.start }

    public func isRecorded(inYear year: Int) -> Bool { dates.contains { $0.hasPrefix("\(year)-") } }

    public var dates: [String] {
        let first = LocalClock.string(startedAt, in: timeZone), last = LocalClock.string(endedAt, in: timeZone)
        guard first != last else { return [first] }
        return [first, last]
    }
}

public enum FootprintVisitDetector {
    public static func detect(_ points: [TrackPoint]) -> [FootprintVisit] {
        var visits: [String: FootprintVisit] = [:]
        var run: [TrackPoint] = []
        var startedAtBoundary = true
        func flush(includeSparse: Bool) {
            guard let first = run.first, let last = run.last else { return }
            let stay = run.count >= 3 && last.at.timeIntervalSince(first.at) >= 15 * 60
            for point in (stay || includeSparse || startedAtBoundary ? [first, last] : []) {
                let day = LocalClock.string(point.at, in: .gmt)
                let cell = "\(Int((point.latitude * 50).rounded()))|\(Int((point.longitude * 50).rounded()))"
                let id = "track|\(day)|\(cell)"
                if var visit = visits[id] {
                    visit.startedAt = min(visit.startedAt, point.at)
                    visit.endedAt = max(visit.endedAt, point.at)
                    if stay && !visit.hasStay { visit.center = first.point }
                    visit.hasStay = visit.hasStay || stay
                    visits[id] = visit
                } else {
                    visits[id] = FootprintVisit(id: id, startedAt: point.at, endedAt: point.at, center: point.point, hasStay: stay)
                }
            }
            run.removeAll(keepingCapacity: true)
        }
        for point in points {
            if let first = run.first, let last = run.last {
                let boundary = point.at.timeIntervalSince(last.at) > 30 * 60 || point.segmentID != last.segmentID
                    || floor(point.at.timeIntervalSince1970 / 86_400) != floor(last.at.timeIntervalSince1970 / 86_400)
                if boundary {
                    flush(includeSparse: true)
                    startedAtBoundary = true
                } else if first.point.meters(to: point.point) > 500 {
                    flush(includeSparse: false)
                    startedAtBoundary = false
                }
            }
            run.append(point)
        }
        flush(includeSparse: true)
        return visits.values.sorted { $0.startedAt < $1.startedAt || ($0.startedAt == $1.startedAt && $0.id < $1.id) }
    }
}

public struct FootprintCityStay: Hashable, Sendable, Identifiable {
    public var visits: [FootprintVisit]
    public var id: String { visits.first?.id ?? "" }
    public var dates: [String] { Array(Set(visits.flatMap(\.dates))).sorted() }
    public var first: Date { visits.first?.startedAt ?? .distantPast }
    public var last: Date { visits.map(\.endedAt).max() ?? .distantPast }

    public static func group(_ visits: [FootprintVisit], cityID: String, decision: FootprintVisit.Decision = .visited) -> [FootprintCityStay] {
        grouped(visits, decision: decision)[cityID] ?? []
    }

    public static func grouped(_ visits: [FootprintVisit], decision: FootprintVisit.Decision = .visited) -> [String: [FootprintCityStay]] {
        var groups: [String: [FootprintCityStay]] = [:]
        var previousCity: String?
        var previousEnd = Date.distantPast
        for visit in visits.filter({ $0.decision == decision }).sorted(by: { $0.startedAt < $1.startedAt }) {
            guard let cityID = visit.cityID else { continue }
            if previousCity == cityID, visit.startedAt.timeIntervalSince(previousEnd) <= 36 * 3_600 {
                let index = (groups[cityID]?.count ?? 1) - 1
                groups[cityID]?[index].visits.append(visit)
                previousEnd = max(previousEnd, visit.endedAt)
            } else {
                groups[cityID, default: []].append(FootprintCityStay(visits: [visit]))
                previousEnd = visit.endedAt
            }
            previousCity = visit.cityID
        }
        return groups.mapValues { $0.reversed() }
    }
}
