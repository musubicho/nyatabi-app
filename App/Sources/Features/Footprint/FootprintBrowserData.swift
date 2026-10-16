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
        return Self.places(visits(in: year).filter { $0.decision == .visited })
    }

    func transitCities(in year: Int?) -> [LifetimeCity] {
        let visited = Set(visits.filter { $0.decision == .visited }.compactMap(\.cityID))
        return Self.places(visits(in: year).filter { $0.decision == .transit && !visited.contains($0.cityID ?? "") })
    }

    func isTransit(_ cityID: String) -> Bool {
        let decisions = Set(visits.filter { $0.cityID == cityID }.map(\.decision))
        return decisions.contains(.transit) && !decisions.contains(.visited)
    }

    func place(_ cityID: String) -> LifetimeCity? {
        cities.first { Self.id($0) == cityID } ?? transitCities(in: nil).first { Self.id($0) == cityID }
    }

    private static func places(_ visits: [FootprintVisit]) -> [LifetimeCity] {
        Dictionary(grouping: visits, by: { $0.cityID ?? "" }).values.compactMap { visits in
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
        FootprintCityStay.group(visits(in: year), cityID: cityID, decision: decision(cityID))
    }

    func days(cityID: String, year: Int?) -> [String] {
        let decision = decision(cityID)
        return Array(Set(visits(in: year).filter { $0.cityID == cityID && $0.decision == decision }.flatMap(\.dates)))
            .filter { year == nil || $0.hasPrefix(String(year ?? 0)) }.sorted()
    }

    func passingThroughDays(cityID: String, year: Int?) -> Int {
        guard !isTransit(cityID) else { return 0 }
        let city = visits(in: year).filter { $0.cityID == cityID }
        let visited = Set(city.filter { $0.decision == .visited }.flatMap(\.dates))
        return Set(city.filter { $0.decision == .transit }.flatMap(\.dates))
            .subtracting(visited).filter { year == nil || $0.hasPrefix(String(year ?? 0)) }.count
    }

    static func id(_ city: LifetimeCity) -> String { "\(city.countryCode)|\(city.city)" }

    func decision(_ cityID: String) -> FootprintVisit.Decision { isTransit(cityID) ? .transit : .visited }
}
