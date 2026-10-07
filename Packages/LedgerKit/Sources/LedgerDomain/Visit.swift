import Foundation

public struct VisitDraft: Hashable, Sendable {
    public var ledgerId: EntityID
    public var countryCode: String
    public var region: String?
    public var city: String
    public var latitude: Double
    public var longitude: Double
    public var arrivedAt: Date
    public var timeZone: String?

    public init(ledgerId: EntityID, countryCode: String, region: String?, city: String, latitude: Double, longitude: Double, arrivedAt: Date, timeZone: String?) {
        self.ledgerId = ledgerId
        self.countryCode = countryCode
        self.region = region
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
        self.arrivedAt = arrivedAt
        self.timeZone = timeZone
    }
}

// Append-only: every arrival is its own row and is never edited, so concurrent arrivals from companions never overwrite each other under LWW.
public struct Visit: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var countryCode: String
    public var region: String?
    public var city: String
    public var latitude: Double
    public var longitude: Double
    public var arrivedAt: Date
    public var timeZone: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var version: Int64
    public var createdBy: EntityID
    public var updatedBy: EntityID

    public init(id: EntityID, draft: VisitDraft, createdAt: Date, version: Int64, createdBy: EntityID) {
        self.id = id
        self.ledgerId = draft.ledgerId
        self.countryCode = draft.countryCode
        self.region = draft.region
        self.city = draft.city
        self.latitude = draft.latitude
        self.longitude = draft.longitude
        self.arrivedAt = draft.arrivedAt
        self.timeZone = draft.timeZone
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.version = version
        self.createdBy = createdBy
        self.updatedBy = createdBy
    }
}

public struct CityVisit: Hashable, Sendable {
    public var countryCode: String
    public var region: String?
    public var city: String
    public var latitude: Double
    public var longitude: Double
    public var arrivedAt: Date
    public var firstBy: EntityID
    public var visitors: Set<EntityID>
}

public struct VisitSummary: Hashable, Sendable {
    public var cities: [CityVisit]
    public var countryCount: Int

    public init(_ visits: [Visit]) {
        var byCity: [String: CityVisit] = [:]
        for visit in visits where visit.deletedAt == nil {
            let key = "\(visit.countryCode)|\(visit.region ?? "")|\(visit.city)"
            guard var city = byCity[key] else {
                byCity[key] = CityVisit(countryCode: visit.countryCode, region: visit.region, city: visit.city, latitude: visit.latitude,
                                        longitude: visit.longitude, arrivedAt: visit.arrivedAt, firstBy: visit.createdBy, visitors: [visit.createdBy])
                continue
            }
            city.visitors.insert(visit.createdBy)
            if visit.arrivedAt < city.arrivedAt {
                city.arrivedAt = visit.arrivedAt
                city.firstBy = visit.createdBy
            }
            byCity[key] = city
        }
        cities = byCity.values.sorted { $0.arrivedAt < $1.arrivedAt }
        countryCount = Set(cities.map(\.countryCode)).count
    }
}
