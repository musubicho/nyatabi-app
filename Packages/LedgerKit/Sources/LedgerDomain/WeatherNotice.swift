import Foundation

public struct WeatherHour: Hashable, Sendable, Codable {
    public var start: Date
    public var chance: Double

    public init(start: Date, chance: Double) {
        self.start = start
        self.chance = chance
    }

    private enum CodingKeys: String, CodingKey { case start, chance }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .start) / 1000)
        chance = try container.decode(Double.self, forKey: .chance)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode((start.timeIntervalSince1970 * 1000).rounded(), forKey: .start)
        try container.encode(chance, forKey: .chance)
    }
}

public struct WeatherNotice: Hashable, Sendable, Codable {
    public struct Source: RawRepresentable, Hashable, Sendable, Codable {
        public static let weatherkit = Source(rawValue: "weatherkit")
        public static let qweather = Source(rawValue: "qweather")

        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }
    }

    public var id: String
    public var ledgerId: EntityID
    public var planId: EntityID
    public var alternativeId: EntityID?
    public var planTitle: String
    public var alternativeTitle: String?
    public var localDate: String
    public var windowStart: Date
    public var windowEnd: Date
    public var severity: Int
    public var resolution: String?
    public var source: Source
    public var timeZone: String?
    public var planStart: Date?
    public var hours: [WeatherHour]

    public init(id: String, ledgerId: EntityID, planId: EntityID, alternativeId: EntityID?, planTitle: String, alternativeTitle: String?,
                localDate: String, windowStart: Date, windowEnd: Date, severity: Int, resolution: String? = nil, source: Source = .weatherkit,
                timeZone: String? = nil, planStart: Date? = nil, hours: [WeatherHour] = []) {
        self.id = id
        self.ledgerId = ledgerId
        self.planId = planId
        self.alternativeId = alternativeId
        self.planTitle = planTitle
        self.alternativeTitle = alternativeTitle
        self.localDate = localDate
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.severity = severity
        self.resolution = resolution
        self.source = source
        self.timeZone = timeZone
        self.planStart = planStart
        self.hours = hours
    }

    private enum CodingKeys: String, CodingKey {
        case id, ledgerId, planId, alternativeId, planTitle, alternativeTitle, localDate, windowStart, windowEnd, severity, resolution, source, timeZone, planStart, hours
    }

    private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?

        init(from decoder: any Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        ledgerId = try container.decode(EntityID.self, forKey: .ledgerId)
        planId = try container.decode(EntityID.self, forKey: .planId)
        alternativeId = try? container.decodeIfPresent(EntityID.self, forKey: .alternativeId)
        planTitle = try container.decode(String.self, forKey: .planTitle)
        alternativeTitle = try? container.decodeIfPresent(String.self, forKey: .alternativeTitle)
        localDate = try container.decode(String.self, forKey: .localDate)
        windowStart = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .windowStart) / 1000)
        windowEnd = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .windowEnd) / 1000)
        severity = try container.decode(Int.self, forKey: .severity)
        resolution = try? container.decodeIfPresent(String.self, forKey: .resolution)
        source = (try? container.decodeIfPresent(Source.self, forKey: .source)) ?? .weatherkit
        timeZone = try? container.decodeIfPresent(String.self, forKey: .timeZone)
        planStart = (try? container.decodeIfPresent(Double.self, forKey: .planStart)).map { Date(timeIntervalSince1970: $0 / 1000) }
        hours = ((try? container.decodeIfPresent([Lossy<WeatherHour>].self, forKey: .hours)) ?? []).compactMap(\.value)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(ledgerId, forKey: .ledgerId)
        try container.encode(planId, forKey: .planId)
        try container.encodeIfPresent(alternativeId, forKey: .alternativeId)
        try container.encode(planTitle, forKey: .planTitle)
        try container.encodeIfPresent(alternativeTitle, forKey: .alternativeTitle)
        try container.encode(localDate, forKey: .localDate)
        try container.encode((windowStart.timeIntervalSince1970 * 1000).rounded(), forKey: .windowStart)
        try container.encode((windowEnd.timeIntervalSince1970 * 1000).rounded(), forKey: .windowEnd)
        try container.encode(severity, forKey: .severity)
        try container.encodeIfPresent(resolution, forKey: .resolution)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(timeZone, forKey: .timeZone)
        try container.encodeIfPresent(planStart.map { ($0.timeIntervalSince1970 * 1000).rounded() }, forKey: .planStart)
        try container.encode(hours, forKey: .hours)
    }

    public var payload: String {
        String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self)
    }

    public static func decode(_ payload: String) throws -> WeatherNotice {
        guard let notice = try? JSONDecoder().decode(WeatherNotice.self, from: Data(payload.utf8)) else { throw ProposalError.malformed(.weatherJSON) }
        return notice
    }
}
