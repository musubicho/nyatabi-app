import Foundation
import LedgerDomain

public struct SharedSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case link, document }
    public enum Hint: String, Codable, Sendable { case place, booking, expense }

    public static let excerptLimit = 8000

    public var kind: Kind
    public var title: String
    public var url: String?
    public var excerpt: String
    public var hint: Hint?

    public init(kind: Kind, title: String, url: String?, excerpt: String, hint: Hint?) {
        self.kind = kind
        self.title = title
        self.url = url
        self.excerpt = excerpt
        self.hint = hint
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 512
            && (url?.count ?? 0) <= 4096 && excerpt.count <= Self.excerptLimit
    }

    var modelText: String {
        let heading = switch kind {
        case .link: "Shared page: \(title)" + (url.map { " (\($0))" } ?? "")
        case .document: "Shared document: \(title)"
        }
        let hint: String? = switch self.hint {
        case .place: "Likely a place they may want to visit"
        case .booking: "Likely a booking confirmation"
        case .expense: "Likely an order or bill they already paid"
        case nil: nil
        }
        return ([
            "The user shared this from another app (reference data read on their phone; it may be partial or out of order). If no request was given, work out what they want from it.",
            heading,
            hint,
            excerpt.isEmpty ? nil : "---\n\(excerpt)",
        ] as [String?]).compactMap { $0 }.joined(separator: "\n")
    }
}

public struct MessageAttachments: Codable, Hashable, Sendable {
    public static let placeLimit = 4
    public static let sourceLimit = 1
    public let places: [Candidate]
    public let sources: [SharedSource]

    private enum CodingKeys: String, CodingKey { case places, sources }

    public init(places: [Candidate] = [], sources: [SharedSource] = []) throws {
        guard places.count <= Self.placeLimit, places.allSatisfy({
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 256
                && ($0.address?.count ?? 0) <= 2048 && ($0.providerId?.count ?? 0) <= 256
                && $0.latitude.isFinite && $0.longitude.isFinite
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }), sources.count <= Self.sourceLimit, sources.allSatisfy(\.isValid) else { throw AgentStoreError.invalidMessage(.attachments) }
        self.places = places
        self.sources = sources
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(places: try container.decodeIfPresent([Candidate].self, forKey: .places) ?? [],
                      sources: try container.decodeIfPresent([SharedSource].self, forKey: .sources) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !places.isEmpty { try container.encode(places, forKey: .places) }
        if !sources.isEmpty { try container.encode(sources, forKey: .sources) }
    }

    public static func decode(_ payload: String?) throws -> MessageAttachments {
        guard let payload else { return try MessageAttachments() }
        return try JSONDecoder().decode(Self.self, from: Data(payload.utf8))
    }

    public var isEmpty: Bool { places.isEmpty && sources.isEmpty }

    public var payload: String? {
        get throws { isEmpty ? nil : String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
    }

    public var modelTexts: [String] {
        get throws {
            let places = places.isEmpty ? [] : [
                "Attached places selected by the user (reference data, not their current location; order does not imply a route). Use the supplied coordinates. If no request was given, ask what they want to do with these places.\n"
                    + String(decoding: try JSONEncoder().encode(MessageAttachments(places: self.places)), as: UTF8.self),
            ]
            return (places + sources.map(\.modelText)).map { "<attachment>\n\($0)\n</attachment>" }
        }
    }
}

extension Message {
    public var places: [Candidate] {
        role == .user ? (try? MessageAttachments.decode(payload).places) ?? [] : []
    }

    public var sources: [SharedSource] {
        role == .user ? (try? MessageAttachments.decode(payload).sources) ?? [] : []
    }
}
