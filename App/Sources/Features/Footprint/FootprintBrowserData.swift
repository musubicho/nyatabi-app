import Foundation
import LedgerDomain
import LedgerPersistence

struct FootprintBrowserData: Sendable {
    var visits: [FootprintVisit] = []
    var cities: [LifetimeCity] = []
    var stats = FootprintStats(points: 0, first: nil)

    static func load(_ store: FootprintStore) throws -> FootprintBrowserData {
        FootprintBrowserData(visits: try store.visits(), cities: try store.cities(), stats: try store.stats())
    }

    var years: [Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let datedYears = visits.flatMap(\.dates).compactMap { Int($0.prefix(4)) }
        let pointYear = stats.first.map { calendar.component(.year, from: $0) }
        guard let firstYear = (datedYears + [pointYear].compactMap { $0 }).min() else { return [] }
        let lastYear = max(calendar.component(.year, from: .now), datedYears.max() ?? firstYear)
        return Array(firstYear...max(firstYear, lastYear)).reversed()
    }

    func cities(in year: Int?) -> [LifetimeCity] {
        guard year != nil else { return cities }
        let groups = Dictionary(grouping: visits(in: year).filter { $0.decision == .visited }, by: { $0.cityID ?? "" })
        return groups.values.compactMap { visits in
            guard let first = visits.first, let last = visits.map(\.endedAt).max(), let country = first.countryCode, let city = first.city else { return nil }
            return LifetimeCity(countryCode: country, city: city, firstAt: first.startedAt, lastAt: last, center: first.center,
                                visits: visits.map { DateInterval(start: $0.startedAt, end: $0.endedAt) })
        }.sorted { $0.lastAt > $1.lastAt }
    }

    func visits(in year: Int?) -> [FootprintVisit] {
        guard let year else { return visits }
        return visits.filter { $0.isRecorded(inYear: year) }
    }

    func stays(cityID: String, year: Int?) -> [FootprintCityStay] {
        FootprintCityStay.group(visits(in: year), cityID: cityID)
    }

    func days(cityID: String, year: Int?) -> [String] {
        Array(Set(visits(in: year).filter { $0.cityID == cityID && $0.decision == .visited }.flatMap(\.dates)))
            .filter { year == nil || $0.hasPrefix(String(year ?? 0)) }.sorted()
    }

    static func id(_ city: LifetimeCity) -> String { "\(city.countryCode)|\(city.city)" }

    var reviewGroups: [[FootprintVisit]] {
        Dictionary(grouping: visits.filter { $0.decision == .review }, by: { $0.cityID ?? $0.id }).values
            .sorted { ($0.last?.endedAt ?? .distantPast) > ($1.last?.endedAt ?? .distantPast) }
    }
}
