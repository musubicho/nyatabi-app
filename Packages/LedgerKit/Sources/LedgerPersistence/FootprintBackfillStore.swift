import Foundation
import GRDB
import LedgerDomain

public struct RecordedSpend: Hashable, Sendable {
    public var occurredAt: Date
    public var merchant: String
    public var total: Money
    public var point: GeoPoint?
}

extension LedgerStore {
    // The ledger's live spends on the window's days, oldest first; a spend's point is its place's, else its own location.
    public func recordedSpends(ledgerId: EntityID, in window: DateInterval) throws -> [RecordedSpend] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT e.occurredAt, e.merchant, e.currency, (SELECT COALESCE(SUM(amountMinor), 0) FROM expenseLine WHERE expenseId = e.id) AS totalMinor,
                       COALESCE(p.latitude, e.latitude) AS lat, COALESCE(p.longitude, e.longitude) AS lon
                FROM expense e LEFT JOIN place p ON p.id = e.placeId
                WHERE e.ledgerId = ? AND e.deletedAt IS NULL AND e.occurredAt BETWEEN ? AND ? ORDER BY e.occurredAt
                """, arguments: [ledgerId.description, window.start.addingTimeInterval(-24 * 3600), window.end.addingTimeInterval(24 * 3600)])
                .map { row in
                    let lat: Double? = row["lat"], lon: Double? = row["lon"]
                    return RecordedSpend(occurredAt: row["occurredAt"], merchant: row["merchant"], total: Money(minor: row["totalMinor"], currency: row["currency"]),
                                         point: lat.flatMap { lat in lon.map { GeoPoint(latitude: lat, longitude: $0) } })
                }
        }
    }
}
