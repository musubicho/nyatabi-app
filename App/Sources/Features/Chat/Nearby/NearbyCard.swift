import Foundation
import LedgerDomain
import LedgerPersistence

struct NearbyCard: Decodable, Equatable {
    enum Status: String, Decodable {
        case ok, unavailable, failed, expired
        case proRequired = "pro_required"
        case quotaExceeded = "quota_exceeded"
    }

    struct Points: Decodable, Equatable {
        var charged: Int
        var remaining: Int
        var resetsAt: Double?
    }

    struct Conditions: Decodable, Equatable {
        var minRating: Double?
        var minReviews: Int?
        var openNow: Bool?
        var sortByRating: Bool?
    }

    struct Place: Decodable, Equatable {
        var ref: Int
        var placeId: String
        var name: String?
        var address: String?
        var latitude: Double?
        var longitude: Double?
        var distanceM: Double?
        var rating: Double?
        var reviewCount: Int?
        var openNow: Bool?
        var url: String?
    }

    struct ConditionCount: Equatable {
        var label: String
        var count: Int
    }

    var status: Status
    var backend: String
    var query: String?
    var summary: String?
    var fetchedAt: Double?
    var conditions: Conditions?
    var points: Points?
    var eligible: [Int]?
    var cited: [Int]?
    var places: [Place]?
    var remaining: Int?
    var resetsAt: Double?

    static let radiusM: Double = 1_000

    static func decode(_ payload: String?) -> NearbyCard? {
        guard let data = payload?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(NearbyCard.self, from: data)
    }

    static func draftCost(_ arguments: String?) -> Int? {
        guard let data = arguments?.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let need = object["need"] as? String else { return nil }
        if need == "lookup" { return 0 }
        let strict = object["minRating"] != nil || object["minReviews"] != nil || object["openNow"] as? Bool == true || object["sortByRating"] as? Bool == true
        return strict ? 35 : 7
    }

    static func waitsForReply(_ message: Message, streaming: Bool) -> Bool {
        message.kind == .nearbyResult && streaming && decode(message.payload).map { $0.cited == nil } == true
    }

    var isGoogle: Bool { backend != "mapkit" }
    var isEmpty: Bool {
        guard status == .ok else { return false }
        return backend == "lite" ? (summary ?? "").isEmpty && (places ?? []).isEmpty : (eligible ?? []).isEmpty
    }

    var shown: [Place] {
        if backend == "lite" { return (places ?? []).sorted { $0.ref < $1.ref } }
        let byRef = Dictionary((places ?? []).map { ($0.ref, $0) }) { first, _ in first }
        if let cited, !cited.isEmpty { return cited.compactMap { byRef[$0] } }
        return Array((eligible ?? []).compactMap { byRef[$0] }.prefix(3))
    }

    var mapPlaces: [(candidate: Candidate, ref: Int, distanceM: Double?)] {
        shown.compactMap { place in
            guard let name = place.name, let latitude = place.latitude, let longitude = place.longitude else { return nil }
            return (Candidate(name: name, address: place.address, latitude: latitude, longitude: longitude, providerId: place.placeId), place.ref, place.distanceM)
        }
    }

    var conditionCounts: [ConditionCount] {
        let within = (places ?? []).filter { ($0.distanceM ?? .infinity) <= Self.radiusM }
        var counts = [ConditionCount(label: String(localized: "Within 1 km"), count: within.count)]
        if let minRating = conditions?.minRating {
            counts.append(.init(label: String(localized: "Rated \(minRating.formatted(.number.precision(.fractionLength(0...1)))) or higher"),
                                count: within.count { ($0.rating ?? 0) >= minRating }))
        }
        if let minReviews = conditions?.minReviews {
            counts.append(.init(label: String(localized: "\(minReviews)+ reviews"), count: within.count { ($0.reviewCount ?? 0) >= minReviews }))
        }
        if conditions?.openNow == true {
            counts.append(.init(label: String(localized: "Open now"), count: within.count { $0.openNow == true }))
        }
        return counts
    }

    var conditionLabels: [String] {
        var labels: [String] = []
        if let minRating = conditions?.minRating { labels.append(String(localized: "Rated \(minRating.formatted(.number.precision(.fractionLength(0...1)))) or higher")) }
        if let minReviews = conditions?.minReviews { labels.append(String(localized: "\(minReviews)+ reviews")) }
        if conditions?.openNow == true { labels.append(String(localized: "Open now")) }
        if conditions?.sortByRating == true { labels.append(String(localized: "Sorted by rating")) }
        return labels
    }

    static func detail(_ place: Place) -> String {
        var parts: [String] = []
        if let rating = place.rating { parts.append("★ " + rating.formatted(.number.precision(.fractionLength(1)))) }
        if let reviews = place.reviewCount { parts.append(String(localized: "\(reviews) reviews")) }
        if let open = place.openNow { parts.append(open ? String(localized: "Open now") : String(localized: "Closed now")) }
        if let distance = place.distanceM { parts.append(Measurement(value: distance, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))) }
        return parts.joined(separator: " · ")
    }
}
