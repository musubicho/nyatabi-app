import Foundation
import LedgerDomain

public struct CompanionFix: Hashable, Sendable, Codable {
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    public var at: Date
    public var live: Bool

    public init(latitude: Double, longitude: Double, accuracy: Double, at: Date, live: Bool = false) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.at = at
        self.live = live
    }
}

extension CompanionFix {
    init?(latitude: Double?, longitude: Double?, accuracy: Double?, at: String?, live: Bool?) {
        guard let latitude, let longitude, let at,
              let date = try? Date(at, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) else { return nil }
        self.init(latitude: latitude, longitude: longitude, accuracy: accuracy ?? 0, at: date, live: live ?? false)
    }

    public var wireTimestamp: String { at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
}

public struct CompanionUpdate: Hashable, Sendable {
    public let ledgerId: EntityID
    public let deviceId: EntityID
    public let fix: CompanionFix?

    public init(ledgerId: EntityID, deviceId: EntityID, fix: CompanionFix?) {
        self.ledgerId = ledgerId
        self.deviceId = deviceId
        self.fix = fix
    }
}

public struct ChatTransfer: Hashable, Sendable {
    public let id: String
    public let deviceId: EntityID

    public init(id: String, deviceId: EntityID) {
        self.id = id
        self.deviceId = deviceId
    }
}
