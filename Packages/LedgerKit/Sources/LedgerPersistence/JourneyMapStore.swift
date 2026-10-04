import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func journeyRouteCache(ledgerId: EntityID) throws -> JourneyRouteCache {
        let json = try writer.read { try String.fetchOne($0, sql: "SELECT json FROM journeyMapCache WHERE ledgerId = ?", arguments: [ledgerId.description]) }
        return json.flatMap { try? JSONDecoder().decode(JourneyRouteCache.self, from: Data($0.utf8)) } ?? JourneyRouteCache()
    }

    public func saveJourneyRouteCache(_ cache: JourneyRouteCache, ledgerId: EntityID) throws {
        let json = String(decoding: try JSONEncoder().encode(cache), as: UTF8.self)
        try writer.write {
            try $0.execute(sql: "INSERT INTO journeyMapCache (ledgerId, json) VALUES (?, ?) ON CONFLICT(ledgerId) DO UPDATE SET json = excluded.json",
                           arguments: [ledgerId.description, json])
        }
    }

    /// A second map opened from an expense may be estimating another date. Merge
    /// each change in the transaction so it cannot overwrite a user's mode choice.
    @discardableResult
    public func updateJourneyRouteCache(ledgerId: EntityID, _ update: @Sendable (inout JourneyRouteCache) -> Void) throws -> JourneyRouteCache {
        try writer.write { db in
            guard try Ledger.filter(Column("id") == ledgerId.description && Column("deletedAt") == nil).fetchCount(db) > 0 else { return JourneyRouteCache() }
            let json = try String.fetchOne(db, sql: "SELECT json FROM journeyMapCache WHERE ledgerId = ?", arguments: [ledgerId.description])
            var cache = json.flatMap { try? JSONDecoder().decode(JourneyRouteCache.self, from: Data($0.utf8)) } ?? JourneyRouteCache()
            let before = cache
            update(&cache)
            if before != cache {
                let next = String(decoding: try JSONEncoder().encode(cache), as: UTF8.self)
                try db.execute(sql: "INSERT INTO journeyMapCache (ledgerId, json) VALUES (?, ?) ON CONFLICT(ledgerId) DO UPDATE SET json = excluded.json", arguments: [ledgerId.description, next])
            }
            return cache
        }
    }
}
