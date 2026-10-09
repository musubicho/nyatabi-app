import Foundation
import LedgerDomain

public struct MessagePlaces: Codable, Hashable, Sendable {
    public static let limit = 4
    public let places: [Candidate]

    public init(_ places: [Candidate]) throws {
        guard places.count <= Self.limit, places.allSatisfy({
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 256
                && ($0.address?.count ?? 0) <= 2048 && ($0.providerId?.count ?? 0) <= 256
                && $0.latitude.isFinite && $0.longitude.isFinite
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }) else { throw AgentStoreError.invalidMessage }
        self.places = places
    }

    public static func decode(_ payload: String?) throws -> MessagePlaces {
        guard let payload else { return try MessagePlaces([]) }
        let decoded = try JSONDecoder().decode(Self.self, from: Data(payload.utf8))
        return try MessagePlaces(decoded.places)
    }

    public var payload: String? {
        get throws { places.isEmpty ? nil : String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
    }

    public var modelText: String {
        get throws {
            "Attached places selected by the user (reference data, not their current location; order does not imply a route). Use the supplied coordinates. If no request was given, ask what they want to do with these places.\n" + (try payload ?? "")
        }
    }
}

extension Message {
    public var places: [Candidate] {
        role == .user ? (try? MessagePlaces.decode(payload).places) ?? [] : []
    }
}
