import Foundation

// A place the agent attached to a card by ref: one the phone had already handed the model in that message.
// Apple places carry everything needed to attach them; Google places keep only their id and the centre of the search that found
// them, because the Google Maps terms allow storing nothing else.
public struct ResolvedPlace: Codable, Hashable, Sendable {
    public struct Point: Codable, Hashable, Sendable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }

        var isValid: Bool { latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude) }
    }

    public var provider: String
    public var placeId: String?
    public var name: String?
    public var address: String?
    public var latitude: Double?
    public var longitude: Double?
    public var near: Point?

    public init(provider: String, placeId: String? = nil, name: String? = nil, address: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                near: Point? = nil) {
        self.provider = provider
        self.placeId = placeId
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.near = near
    }

    public var isValid: Bool {
        guard (placeId?.count ?? 0) <= 256, (name?.count ?? 0) <= 256, (address?.count ?? 0) <= 2048 else { return false }
        switch provider {
        case "apple":
            guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let latitude, let longitude else { return false }
            return Point(latitude: latitude, longitude: longitude).isValid
        case "google":
            return placeId?.isEmpty == false && near?.isValid == true && name == nil && address == nil && latitude == nil && longitude == nil
        default:
            return false
        }
    }

    // The place to attach as it is: only an Apple place carries what a candidate needs.
    public var candidate: Candidate? {
        guard provider == "apple", isValid, let name, let latitude, let longitude else { return nil }
        return Candidate(name: name, address: address, latitude: latitude, longitude: longitude, providerId: placeId, provider: "apple")
    }

    public var googleId: String? { provider == "google" ? placeId : nil }
}
