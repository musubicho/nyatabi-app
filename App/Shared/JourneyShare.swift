import Foundation
import LedgerDomain

struct JourneyShare: Decodable, Sendable {
    struct Stop: Decodable, Sendable {
        var id: EntityID
        var name: String
        var address: String?
        var latitude: Double
        var longitude: Double

        var place: Place {
            Place(id: id, ledgerId: JourneyShare.localID, name: name, address: address, latitude: latitude, longitude: longitude,
                  provider: "shared", createdAt: .distantPast, updatedAt: .distantPast)
        }
    }

    struct Item: Decodable, Sendable {
        var id: EntityID
        var kind: PlanKind
        var title: String
        var placeId: EntityID?
        var endPlaceId: EntityID?
        var startDate: String?
        var startTime: String?
        var endDate: String?
        var endTime: String?
        var timeZone: String?
        var endTimeZone: String?

        var plan: Plan {
            let draft = PlanDraft(ledgerId: JourneyShare.localID, kind: kind, title: title, placeId: placeId, endPlaceId: endPlaceId,
                                  startDate: startDate, startTime: startTime, endDate: endDate, endTime: endTime, timeZone: timeZone, endTimeZone: endTimeZone)
            return Plan(id: id, draft: draft, createdAt: .distantPast, updatedAt: .distantPast, version: 0,
                        createdBy: JourneyShare.localID, updatedBy: JourneyShare.localID)
        }
    }

    var name: String
    var timeZone: String
    var startsOn: String?
    var endsOn: String?
    var date: String?
    var plans: [Item]
    var places: [Stop]
    // These projections are never persisted or joined to a local ledger.
    private static let localID = EntityID(rawValue: 0)

    var days: [JourneyMapDay] {
        let plans = plans.map(\.plan)
        let places = Dictionary(places.map { ($0.id, $0.place) }, uniquingKeysWith: { first, _ in first })
        var dates: [String] = []
        if let date { dates = [date] }
        else {
            if let start = startsOn, let end = endsOn, let count = LocalClock.days(from: start, to: end), (0...730).contains(count) {
                dates = (0...count).compactMap { LocalClock.adding(days: $0, to: start) }
            }
            dates = JourneyMapDay.dates(plans: plans, including: dates)
        }
        return dates.map { JourneyMapDay(date: $0, plans: plans, places: places, timeZone: timeZone) }
    }
}

enum JourneyShareLink {
    static func url(token: String) -> URL {
        // Keep this entry until an approved Clip contains the Apple-query parser.
        guard let base = URL(string: "https://\(JoinLink.host)/s/") else { preconditionFailure("invalid share host \(JoinLink.host)") }
        return base.appending(path: token)
    }

    static func token(from url: URL) -> String? {
        let value: String?
        if url.scheme == JoinLink.scheme, url.host == "journey" {
            value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value
        } else if url.scheme == "https", url.host == "appclip.apple.com", url.path == "/id",
                  url.user == nil, url.password == nil, url.port == nil {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let bundles = items.filter { $0.name == "p" }
            let journeys = items.filter { $0.name == "journey" }
            guard bundles.count == 1, bundles.first?.value == "dev.innei.musubicho.Clip", journeys.count == 1 else { return nil }
            value = journeys.first?.value
        } else if url.scheme == "https", JoinLink.isLinkHost(url.host), url.pathComponents.count == 3, url.pathComponents[1] == "s" {
            value = url.pathComponents[2]
        } else { return nil }
        guard let value, (32...128).contains(value.utf8.count), value.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        return value
    }
}
