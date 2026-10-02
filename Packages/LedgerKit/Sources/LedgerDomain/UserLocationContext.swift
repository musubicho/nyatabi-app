import Foundation

public struct UserLocationContext: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case available, removed, unavailable, denied }
    public struct Place: Codable, Equatable, Sendable {
        public var name: String
        public var address: String?
        public var category: String?
        public var latitude: Double
        public var longitude: Double
        public var distanceM: Double
        public var url: String?

        public init(name: String, address: String?, category: String?, latitude: Double, longitude: Double, distanceM: Double, url: String?) {
            self.name = name; self.address = address; self.category = category
            self.latitude = latitude; self.longitude = longitude; self.distanceM = distanceM; self.url = url
        }

        var socketValue: [String: any Sendable] {
            var value: [String: any Sendable] = ["name": name, "latitude": latitude, "longitude": longitude, "distanceM": distanceM]
            value["address"] = address; value["category"] = category; value["url"] = url
            return value
        }
    }

    public var status: Status
    public var latitude: Double?
    public var longitude: Double?
    public var accuracyM: Double?
    public var capturedAt: Double?
    public var nearbyPlaces: [Place]?
    public var radiusM: Double?
    public var fetchedAt: Double?

    public init(status: Status) { self.status = status }

    public var socketValue: [String: any Sendable] {
        var value: [String: any Sendable] = ["status": status.rawValue]
        value["latitude"] = latitude; value["longitude"] = longitude
        value["accuracyM"] = accuracyM; value["capturedAt"] = capturedAt
        value["nearbyPlaces"] = nearbyPlaces?.map(\.socketValue)
        value["radiusM"] = radiusM; value["fetchedAt"] = fetchedAt
        return value
    }
}
