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

    func cities(in range: DateInterval?) -> [LifetimeCity] {
        guard range != nil else { return cities }
        return Self.places(visits(in: range).filter { $0.decision == .visited })
    }

    func transitCities(in range: DateInterval?) -> [LifetimeCity] {
        let visited = Set(visits.filter { $0.decision == .visited }.compactMap(\.cityID))
        return Self.places(visits(in: range).filter { $0.decision == .transit && !visited.contains($0.cityID ?? "") })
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

    func visits(in range: DateInterval?) -> [FootprintVisit] {
        guard let range else { return visits }
        return visits.filter { $0.overlaps(range) }
    }

    func stays(cityID: String, range: DateInterval?) -> [FootprintCityStay] {
        FootprintCityStay.group(visits(in: range), cityID: cityID, decision: decision(cityID))
    }

    func days(cityID: String, range: DateInterval?) -> [String] {
        let decision = decision(cityID)
        return Array(Set(visits(in: range).filter { $0.cityID == cityID && $0.decision == decision }.flatMap { $0.dates(in: range) })).sorted()
    }

    func passingThroughDays(cityID: String, range: DateInterval?) -> Int {
        guard !isTransit(cityID) else { return 0 }
        let city = visits(in: range).filter { $0.cityID == cityID }
        let visited = Set(city.filter { $0.decision == .visited }.flatMap { $0.dates(in: range) })
        return Set(city.filter { $0.decision == .transit }.flatMap { $0.dates(in: range) }).subtracting(visited).count
    }

    static func dates(of stay: FootprintCityStay, in range: DateInterval?) -> [String] {
        Array(Set(stay.visits.flatMap { $0.dates(in: range) })).sorted()
    }

    static func id(_ city: LifetimeCity) -> String { "\(city.countryCode)|\(city.city)" }

    func decision(_ cityID: String) -> FootprintVisit.Decision { isTransit(cityID) ? .transit : .visited }
}
