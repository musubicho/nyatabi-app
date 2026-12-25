import Foundation
import GRDB
import LedgerDomain

// Where the phone was when a message was sent. It stays on this device: the chat relay copies a fixed list of tables and this is not one of them.
public struct RunLocation: Equatable, Sendable {
    public static let window: TimeInterval = 2 * 60 * 60

    public var latitude: Double
    public var longitude: Double
    public var accuracyM: Double
    public var capturedAt: Date

    public init(latitude: Double, longitude: Double, accuracyM: Double, capturedAt: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracyM = accuracyM
        self.capturedAt = capturedAt
    }

    // It stands in for where an expense or plan happened only when that was within two hours of sending.
    public func applies(to date: Date) -> Bool {
        abs(date.timeIntervalSince(capturedAt)) <= Self.window
    }
}

extension LedgerStore {
    // Only a fresh position counts (the same five minutes the agent context uses); the first one recorded for a run stays.
    public func recordRunLocation(runId: EntityID, _ location: UserLocationContext, now: Date = Date()) throws {
        guard location.status == .available, let latitude = location.latitude, let longitude = location.longitude,
              let capturedMs = location.capturedAt, latitude.isFinite, longitude.isFinite else { return }
        let capturedAt = Date(timeIntervalSince1970: capturedMs / 1000)
        guard now.timeIntervalSince(capturedAt) <= 300, capturedAt.timeIntervalSince(now) <= 60 else { return }
        try writer.write { db in
            try db.execute(sql: """
                INSERT OR IGNORE INTO agentRunLocation (runId, latitude, longitude, accuracyM, capturedAt) VALUES (?, ?, ?, ?, ?)
                """, arguments: [runId.description, latitude, longitude, location.accuracyM ?? 100, capturedAt])
        }
    }

    public func runLocation(runId: EntityID) throws -> RunLocation? {
        try writer.read { db in
            try Row.fetchOne(db, sql: "SELECT latitude, longitude, accuracyM, capturedAt FROM agentRunLocation WHERE runId = ?", arguments: [runId.description])
                .map { RunLocation(latitude: $0["latitude"], longitude: $0["longitude"], accuracyM: $0["accuracyM"], capturedAt: $0["capturedAt"]) }
        }
    }
}
