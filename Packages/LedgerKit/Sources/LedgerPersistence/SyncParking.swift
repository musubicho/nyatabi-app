import Foundation
import GRDB
import LedgerDomain

public enum ParkReason: String, Sendable, Codable {
    case dependency, future, unsupported
}

public struct RawSyncAction: Hashable, Sendable {
    public var id: String
    public var entity: String
    public var entityId: EntityID
    public var actorId: EntityID
    public var payload: String
    public var serverSeq: Int64

    public init(id: String, entity: String, entityId: EntityID, actorId: EntityID, payload: String, serverSeq: Int64) {
        self.id = id
        self.entity = entity
        self.entityId = entityId
        self.actorId = actorId
        self.payload = payload
        self.serverSeq = serverSeq
    }
}

public struct ParkedAction: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "syncParked"
    public var actionId: String
    public var ledgerId: EntityID
    public var entity: String
    public var entityId: EntityID
    public var actorId: EntityID
    public var serverSeq: Int64?
    public var payload: String
    public var reason: ParkReason
    public var appBuild: String
    public var parkedAt: Date
}

enum SyncParking {
    static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""

    static func applyOrPark(_ db: Database, _ action: SyncAction, now: Date) throws {
        guard let reason = try attempt(db, action, now: now) else { return }
        try park(db, RawSyncAction(id: action.id, entity: action.entity.rawValue, entityId: action.entityId, actorId: action.actorId,
                                   payload: action.payload, serverSeq: action.serverSeq ?? 0), ledgerId: action.ledgerId, reason: reason, now: now)
    }

    static func park(_ db: Database, _ raw: RawSyncAction, ledgerId: EntityID, reason: ParkReason, now: Date) throws {
        guard try !SyncAction.exists(db, key: raw.id) else { return }
        try ParkedAction(actionId: raw.id, ledgerId: ledgerId, entity: raw.entity, entityId: raw.entityId, actorId: raw.actorId,
                         serverSeq: raw.serverSeq, payload: raw.payload, reason: reason, appBuild: build, parkedAt: now).save(db)
    }

    // Retries until a pass applies nothing; an unsupported row only gets another chance after the app build changes.
    static func retry(_ db: Database, now: Date) throws {
        var progressed = true
        while progressed {
            progressed = false
            for parked in try ParkedAction.order(Column("actionId")).fetchAll(db) {
                if parked.reason == .unsupported, parked.appBuild == build { continue }
                guard let entity = SyncEntity(rawValue: parked.entity) else { continue }
                let action = SyncAction(id: parked.actionId, ledgerId: parked.ledgerId, entity: entity, entityId: parked.entityId,
                                        payload: parked.payload, actorId: parked.actorId, serverSeq: parked.serverSeq)
                if let reason = try attempt(db, action, now: now) {
                    if reason != parked.reason || parked.appBuild != build {
                        var updated = parked
                        updated.reason = reason
                        updated.appBuild = build
                        try updated.update(db)
                    }
                } else {
                    try parked.delete(db)
                    progressed = true
                }
            }
        }
    }

    private static func attempt(_ db: Database, _ action: SyncAction, now: Date) throws -> ParkReason? {
        do {
            try db.inSavepoint {
                try SyncLog.apply(db, action, now: now)
                return .commit
            }
            return nil
        } catch let error as DatabaseError where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY {
            return .dependency
        } catch SyncError.fromFuture {
            return .future
        } catch let error as DatabaseError where error.resultCode != .SQLITE_CONSTRAINT && error.resultCode != .SQLITE_MISMATCH {
            throw error
        } catch {
            return .unsupported
        }
    }
}

extension LedgerStore {
    public func parkedActions() throws -> [ParkedAction] {
        try writer.read { try ParkedAction.order(Column("actionId")).fetchAll($0) }
    }

    public func parkedActionCount() throws -> Int {
        try writer.read { try ParkedAction.fetchCount($0) }
    }

    public func retryParked() throws {
        try writer.write { try SyncParking.retry($0, now: clock()) }
    }
}
