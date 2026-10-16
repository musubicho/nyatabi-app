import Foundation
import LedgerDomain

struct ShareStampSource: Sendable {
    var name: String
    var at: Date
    var coordinate: GeoPoint
}

struct FootprintShareScene: Sendable {
    enum Kind: Sendable { case trip, range }

    var kind: Kind
    var title: String
    var detail: String
    var points: [TrackPoint]
    var stamps: [ShareStampSource]
    var zones: [PrivacyZone]
    var visited: [GeoPoint]
    var timeZone: TimeZone
    var regionCountry: String?

    var isEmpty: Bool { points.isEmpty && visited.isEmpty }

    var bases: [FootprintShareBase] {
        FootprintShareBase.allCases.filter { base in
            switch base {
            case .coastline: true
            case .contours: kind == .trip
            case .dots: kind == .range
            case .regions: kind == .range && regionCountry != nil
            }
        }
    }
}

@MainActor
extension FootprintShareScene {
    static func trip(_ trip: TrailTrip) -> FootprintShareScene {
        var seen = Set<String>()
        let stops = trip.checkIns.filter { $0.kind == .checkIn && seen.insert($0.name).inserted }
        let kilometers = (trip.meters / 1_000).formatted(.number.precision(.fractionLength(0)))
        let detail = [dateRange(trip.points, timeZone: trip.timeZone), String(localized: "\(trip.days.count) days"),
                      "\(kilometers) \(String(localized: "km"))", String(localized: "\(max(stops.count, 1)) cities")]
        return FootprintShareScene(kind: .trip, title: trip.title, detail: detail.filter { !$0.isEmpty }.joined(separator: " · "), points: trip.points,
                                   stamps: stops.map { ShareStampSource(name: $0.name, at: $0.at, coordinate: GeoPoint(latitude: $0.latitude, longitude: $0.longitude)) },
                                   zones: privateZones, visited: stops.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) },
                                   timeZone: trip.timeZone, regionCountry: nil)
    }

    static func range(_ range: DateInterval, title: String, includeEveryday: Bool, recorder: FootprintRecorder = .shared) async -> FootprintShareScene {
        let timeZone = TimeZone.current
        let archive = await recorder.archive(within: range)
        let days = await recorder.insights(of: archive, within: range, timeZone: timeZone).days
        let places = recorder.places, zones = privateZones
        return await Task.detached(priority: .userInitiated) {
            build(range, title: title, includeEveryday: includeEveryday, archive: archive, days: days, places: places, zones: zones, timeZone: timeZone)
        }.value
    }

    nonisolated private static func build(_ range: DateInterval, title: String, includeEveryday: Bool, archive: FootprintArchive,
                                          days: [String: FootprintInsights.DayKind], places: [FrequentPlace], zones: [PrivacyZone],
                                          timeZone: TimeZone) -> FootprintShareScene {
        let inRange = archive.points.filter { range.start <= $0.at && $0.at < range.end }
        let points = includeEveryday ? inRange : ShareTrack.tripDays(inRange, days: days, timeZone: timeZone)
        let tripDays = Set(days.filter { includeEveryday || $0.value == .trip }.keys)
        let touched = archive.cities.filter { city in city.visits.contains { visit in visitDays(visit, timeZone: timeZone).contains { tripDays.contains($0) } } }
            .filter { $0.overlaps(range) }
        let cities = ShareTrack.awayCities(touched, places: places)
        let meters = ShareTrack.lines(points, hiding: [], trimming: 0).reduce(0) { $0 + TrackPoint.distance($1) }
        let kilometers = (meters / 1_000).formatted(.number.precision(.fractionLength(0)))
        let countries = Set(cities.map(\.countryCode))
        let detail = ["\(kilometers) \(String(localized: "km"))", String(localized: "\(cities.count) cities"),
                      "\(countries.count) \(String(localized: "countries & regions"))", String(localized: "\(tripDays.count) days")]
        let supported = cities.map(\.countryCode).filter { ShareMapAssets.regionCountries[$0] != nil }
        let country = Dictionary(grouping: supported, by: { $0 }).max { $0.value.count < $1.value.count }?.key
        return FootprintShareScene(kind: .range, title: title, detail: detail.joined(separator: " · "), points: points,
                                   stamps: cities.sorted { $0.firstAt < $1.firstAt }.map { ShareStampSource(name: $0.city, at: $0.firstAt, coordinate: $0.center) },
                                   zones: zones, visited: cities.map(\.center), timeZone: timeZone, regionCountry: country)
    }

    private static var privateZones: [PrivacyZone] {
        let recorder = FootprintRecorder.shared
        return ShareTrack.privateZones(places: recorder.places, zones: recorder.settings.privacyZones)
    }

    private static func dateRange(_ points: [TrackPoint], timeZone: TimeZone) -> String {
        guard let first = points.first?.at, let last = points.last?.at else { return "" }
        return (first..<max(first, last)).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, timeZone: timeZone))
    }

    nonisolated private static func visitDays(_ visit: DateInterval, timeZone: TimeZone) -> [String] {
        stride(from: visit.start, through: visit.end, by: 86_400).map { LocalClock.string($0, in: timeZone) } + [LocalClock.string(visit.end, in: timeZone)]
    }
}
