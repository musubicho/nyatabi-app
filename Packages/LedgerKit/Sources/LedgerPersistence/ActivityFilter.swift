import Foundation
import LedgerDomain

public struct ActivityFilter: Hashable, Sendable {
    public static let uncategorized = ""

    public var payers: Set<EntityID> = []
    public var consumers: Set<EntityID> = []
    public var categories: Set<String> = []
    public var day: DateComponents?
    public var mineOnly = false
    public var query = ""

    public init() {}

    public var isActive: Bool {
        !payers.isEmpty || !consumers.isEmpty || !categories.isEmpty || day != nil || mineOnly || !trimmedQuery.isEmpty
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func matches(_ row: ActivityRow, me: EntityID?) -> Bool {
        let payerIds = Set(row.payerIds)
        let consumerIds = Set(row.consumerIds)
        if !payers.isEmpty && payers.isDisjoint(with: payerIds) { return false }
        if !consumers.isEmpty && consumers.isDisjoint(with: consumerIds) { return false }
        if !categories.isEmpty {
            guard row.kind == .expense, categories.contains(row.category ?? Self.uncategorized) else { return false }
        }
        if let day, row.day != day { return false }
        if mineOnly, let me, !payerIds.contains(me) && !consumerIds.contains(me) { return false }
        let query = trimmedQuery
        if !query.isEmpty {
            let fields = [row.merchant, row.placeName, row.placeBranch, row.payerNames].compactMap { $0 }
            guard fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return false }
        }
        return true
    }

    public struct Summary: Hashable, Sendable {
        public var count: Int
        public var total: Money
        public var approximate: Bool
        public var missingRates: [String]
    }

    public static func summary(_ rows: [ActivityRow], rates: [String: Decimal], target: String) -> Summary {
        var total: Int64 = 0
        var approximate = false
        var missing = Set<String>()
        for row in rows where row.kind == .expense {
            if row.currency == target {
                total += row.totalMinor
            } else if let rate = rates[row.currency] {
                total += row.total.converted(to: target, rate: rate).minor
                approximate = true
            } else if row.totalMinor != 0 {
                missing.insert(row.currency)
            }
        }
        return Summary(count: rows.count, total: Money(minor: total, currency: target), approximate: approximate, missingRates: missing.sorted())
    }
}
