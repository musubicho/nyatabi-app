import Foundation
import GRDB
import LedgerDomain

public enum SyncEntity: String, Sendable, Codable, CaseIterable {
    // Case order is flush order: referenced rows get smaller action ids, so peers applying in id order never miss a foreign key.
    case ledger, exchangeRate, participant, member, place, plan, planAlternative, expense, expenseReimbursement, transfer, receipt, visit

    var table: String { rawValue }
}

public struct SyncAction: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "action"
    public var id: String
    public var ledgerId: EntityID
    public var entity: SyncEntity
    public var entityId: EntityID
    public var payload: String
    public var actorId: EntityID
    public var serverSeq: Int64?

    public init(id: String, ledgerId: EntityID, entity: SyncEntity, entityId: EntityID, payload: String, actorId: EntityID, serverSeq: Int64?) {
        self.id = id
        self.ledgerId = ledgerId
        self.entity = entity
        self.entityId = entityId
        self.payload = payload
        self.actorId = actorId
        self.serverSeq = serverSeq
    }

}

public enum SyncError: Error, Equatable, Sendable {
    case invalidAction(String)
    case fromFuture(String)
}

public enum SyncLog {
    typealias Tables = [String: [[String: DatabaseValue]]]

    public static func touch(_ db: Database, _ entity: SyncEntity, _ id: EntityID) throws {
        try createPending(db)
        try db.execute(sql: "INSERT OR IGNORE INTO syncPending (entity, entityId) VALUES (?, ?)", arguments: [entity.rawValue, id.description])
    }

    static func flush(_ db: Database, actorId: EntityID, now: Date, enforceReadOnly: Bool = true, allowCompletedLedgerChange: Bool = false) throws {
        try createPending(db)
        let pending = try Row.fetchAll(db, sql: "SELECT entity, entityId FROM syncPending ORDER BY rowid")
            .compactMap { row in SyncEntity(rawValue: row["entity"]).flatMap { entity in EntityID(row["entityId"]).map { (entity, $0) } } }
        guard !pending.isEmpty else { return }
        let rank = Dictionary(uniqueKeysWithValues: SyncEntity.allCases.enumerated().map { ($1, $0) })
        var clock = try loadClock(db)
        for (entity, id) in pending.enumerated().sorted(by: { (rank[$0.element.0, default: 0], $0.offset) < (rank[$1.element.0, default: 0], $1.offset) }).map(\.element) {
            let tables = try snapshot(db, entity, id)
            guard let ledgerId = ledgerId(of: entity, id, tables) else { throw SyncError.invalidAction("\(entity.rawValue) \(id) has no row") }
            if enforceReadOnly, let state = try SyncLedger.fetchOne(db, key: ledgerId.description)?.state, state != .active {
                throw SyncWriteError.ledgerReadOnly
            }
            if enforceReadOnly, entity == .ledger, try !LedgerStore.isOwner(db, ledgerId: ledgerId) {
                throw SyncWriteError.notOwner
            }
            if enforceReadOnly, !(entity == .ledger && allowCompletedLedgerChange),
               try Ledger.fetchOne(db, key: ledgerId.description)?.archivedAt != nil {
                throw BillingAccessError.ledgerCompleted
            }
            try SyncAction(id: clock.tick(now: now, device: actorId).id, ledgerId: ledgerId, entity: entity, entityId: id,
                           payload: try encode(tables), actorId: actorId, serverSeq: nil).insert(db)
        }
        try saveClock(db, clock)
        try db.execute(sql: "DELETE FROM syncPending")
    }

    static func backfill(_ db: Database) throws {
        for entity in SyncEntity.allCases {
            let ids = try EntityID.fetchAll(db, sql: """
                SELECT t.id FROM \(entity.table) t
                WHERE NOT EXISTS (SELECT 1 FROM action a WHERE a.entity = ? AND a.entityId = t.id)
                """, arguments: [entity.rawValue])
            for id in ids { try touch(db, entity, id) }
        }
    }

    static func apply(_ db: Database, _ action: SyncAction, now: Date) throws {
        guard try !SyncAction.exists(db, key: action.id) else { return }
        guard let hlc = HLC(action.id) else { throw SyncError.invalidAction(action.id) }
        guard hlc.physicalMs <= Int64(now.timeIntervalSince1970 * 1000) + 86_400_000 else { throw SyncError.fromFuture(action.id) }
        let tables = try decode(action.payload)
        try validate(db, action, tables)
        try action.insert(db)
        var clock = try loadClock(db)
        clock.observe(hlc, now: now)
        try saveClock(db, clock)
        let latest = try String.fetchOne(db, sql: "SELECT MAX(id) FROM action WHERE entity = ? AND entityId = ? AND \(notRefused)",
                                         arguments: [action.entity.rawValue, action.entityId.description])
        guard latest == action.id else { return }
        try materialize(db, action.entity, action.entityId, tables)
    }

    static let notRefused = "(serverSeq IS NULL OR serverSeq >= 0)"

    static func restore(_ db: Database, _ action: SyncAction) throws {
        try materialize(db, action.entity, action.entityId, try decode(action.payload))
    }

    static func retire(_ db: Database, _ entity: SyncEntity, _ id: EntityID) throws {
        let key = id.description
        if entity == .expense || entity == .transfer {
            try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = ? AND sourceId = ?", arguments: [entity.rawValue, key])
        }
        if try db.columns(in: entity.table).contains(where: { $0.name == "deletedAt" }) {
            try db.execute(sql: "UPDATE \"\(entity.table)\" SET deletedAt = ? WHERE id = ? AND deletedAt IS NULL", arguments: [Date(), key])
        } else {
            try db.execute(sql: "DELETE FROM \"\(entity.table)\" WHERE id = ?", arguments: [key])
        }
    }

    private static func createPending(_ db: Database) throws {
        try db.execute(sql: "CREATE TEMP TABLE IF NOT EXISTS syncPending (entity TEXT NOT NULL, entityId TEXT NOT NULL, PRIMARY KEY (entity, entityId))")
    }

    private static func loadClock(_ db: Database) throws -> HybridClock {
        let row = try Row.fetchOne(db, sql: "SELECT physicalMs, counter FROM syncClock WHERE id = 1")
        return HybridClock(physicalMs: row?["physicalMs"] ?? 0, counter: row?["counter"] ?? 0)
    }

    private static func saveClock(_ db: Database, _ clock: HybridClock) throws {
        try db.execute(sql: """
            INSERT INTO syncClock (id, physicalMs, counter) VALUES (1, ?, ?)
            ON CONFLICT(id) DO UPDATE SET physicalMs = excluded.physicalMs, counter = excluded.counter
            """, arguments: [clock.physicalMs, clock.counter])
    }

    static func snapshot(_ db: Database, _ entity: SyncEntity, _ id: EntityID) throws -> Tables {
        let key = id.description
        func rows(_ sql: String) throws -> [[String: DatabaseValue]] {
            try Row.fetchAll(db, sql: sql, arguments: [key]).map { row in
                Dictionary(uniqueKeysWithValues: row.columnNames.map { ($0, row[$0] as DatabaseValue) })
            }
        }
        switch entity {
        case .expense:
            return [
                "expense": try rows("SELECT * FROM expense WHERE id = ?"),
                "expenseLine": try rows("SELECT * FROM expenseLine WHERE expenseId = ? ORDER BY sortOrder, id"),
                "lineConsumer": try rows("""
                    SELECT c.* FROM lineConsumer c JOIN expenseLine l ON l.id = c.lineId
                    WHERE l.expenseId = ? ORDER BY c.lineId, c.participantId
                    """),
                "expensePayment": try rows("SELECT * FROM expensePayment WHERE expenseId = ? ORDER BY participantId"),
            ]
        default:
            return [entity.table: try rows("SELECT * FROM \(entity.table) WHERE id = ?")]
        }
    }

    // A dependency must describe the rows actually read, not a deferred remote action.
    static func matchesMaterialized(_ db: Database, _ action: SyncAction) throws -> Bool {
        func canonical(_ tables: Tables) throws -> [String: [String]] {
            try Dictionary(uniqueKeysWithValues: tables.map { table, rows in
                (table, try rows.map { try encode([table: [completeRow(db, table, $0)]]) }.sorted())
            })
        }
        return try canonical(snapshot(db, action.entity, action.entityId)) == canonical(decode(action.payload))
    }

    // Actions are full snapshots. An omitted column has its schema default (or NULL),
    // both when replaying history and when comparing it with rows after a migration.
    private static func completeRow(_ db: Database, _ table: String, _ row: [String: DatabaseValue]) throws -> [String: DatabaseValue] {
        var result = row
        for column in try db.columns(in: table) where result[column.name] == nil {
            if let expression = column.defaultValueSQL {
                let value = column.type.isEmpty ? expression : "CAST(\(expression) AS \(column.type))"
                result[column.name] = try DatabaseValue.fetchOne(db, sql: "SELECT \(value)") ?? .null
            } else {
                result[column.name] = .null
            }
        }
        return result
    }

    private static func ledgerId(of entity: SyncEntity, _ id: EntityID, _ tables: Tables) -> EntityID? {
        switch entity {
        case .ledger: tables["ledger"]?.isEmpty == false ? id : nil
        default: tables[entity.table]?.first?["ledgerId"].flatMap { EntityID.fromDatabaseValue($0) }
        }
    }

    static func encode(_ tables: Tables) throws -> String {
        let object = try tables.mapValues { rows in
            try rows.map { row in
                try row.mapValues { value -> Any in
                    switch value.storage {
                    case .null: NSNull()
                    case .int64(let int): String(int)
                    case .double(let double): double
                    case .string(let string): string
                    case .blob: throw SyncError.invalidAction("blob column")
                    }
                }
            }
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    private static func decode(_ payload: String) throws -> Tables {
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: [[String: Any]]] else {
            throw SyncError.invalidAction("payload")
        }
        return try object.mapValues { rows in
            try rows.map { row in
                try row.mapValues { value -> DatabaseValue in
                    switch value {
                    case is NSNull: .null
                    case let string as String: string.databaseValue
                    case let number as NSNumber: number.doubleValue.databaseValue
                    default: throw SyncError.invalidAction("payload value")
                    }
                }
            }
        }
    }

    private static func validate(_ db: Database, _ action: SyncAction, _ tables: Tables) throws {
        func uuid(_ row: [String: DatabaseValue], _ column: String) -> EntityID? {
            row[column].flatMap { EntityID.fromDatabaseValue($0) }
        }
        let invalid = SyncError.invalidAction(action.id)
        let ledger = action.ledgerId
        guard let roots = tables[action.entity.table], roots.count == 1, uuid(roots[0], "id") == action.entityId else { throw invalid }
        if action.entity == .ledger {
            guard action.entityId == ledger else { throw invalid }
        } else {
            guard uuid(roots[0], "ledgerId") == ledger else { throw invalid }
            let stored = try EntityID.fetchOne(db, sql: "SELECT ledgerId FROM \(action.entity.table) WHERE id = ?", arguments: [action.entityId])
            guard stored == nil || stored == ledger else { throw invalid }
        }
        guard action.entity == .expense else { return }
        let lines = tables["expenseLine"] ?? []
        let lineIds = Set(lines.compactMap { uuid($0, "id") })
        guard lineIds.count == lines.count, lines.allSatisfy({ uuid($0, "expenseId") == action.entityId }),
              (tables["expensePayment"] ?? []).allSatisfy({ uuid($0, "expenseId") == action.entityId }),
              (tables["lineConsumer"] ?? []).allSatisfy({ uuid($0, "lineId").map(lineIds.contains) == true }) else { throw invalid }
    }

    private static func materialize(_ db: Database, _ entity: SyncEntity, _ id: EntityID, _ tables: Tables) throws {
        let key = id.description
        func row(_ table: String) throws -> [String: DatabaseValue] {
            guard let row = tables[table]?.first else { throw SyncError.invalidAction("\(entity.rawValue) \(id) has no row") }
            return row
        }
        switch entity {
        case .expense:
            try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'expense' AND sourceId = ?", arguments: [key])
            try upsert(db, "expense", row("expense"))
            try db.execute(sql: "DELETE FROM expensePayment WHERE expenseId = ?", arguments: [key])
            try db.execute(sql: "DELETE FROM expenseLine WHERE expenseId = ?", arguments: [key])
            for table in ["expenseLine", "lineConsumer", "expensePayment"] {
                for row in tables[table] ?? [] { try upsert(db, table, row) }
            }
            guard let expense = try Expense.fetchOne(db, key: key), expense.deletedAt == nil else { return }
            let lines = try ExpenseLine.filter(Column("expenseId") == key).order(Column("sortOrder")).fetchAll(db)
            let consumers = try LineConsumer.filter(lines.map(\.id.description).contains(Column("lineId"))).fetchAll(db)
            let payments = try ExpensePayment.filter(Column("expenseId") == key).fetchAll(db)
            let (tx, entries) = try ExpenseBuilder.journal(for: expense, lines: lines, consumers: consumers, payments: payments)
            try tx.insert(db)
            for entry in entries { try entry.insert(db) }
        case .transfer:
            try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'transfer' AND sourceId = ?", arguments: [key])
            try upsert(db, "transfer", row("transfer"))
            guard let transfer = try Transfer.fetchOne(db, key: key), transfer.deletedAt == nil else { return }
            try LedgerStore.insertJournal(db, for: transfer)
        default:
            try upsert(db, entity.table, row(entity.table))
        }
    }

    private static func upsert(_ db: Database, _ table: String, _ row: [String: DatabaseValue]) throws {
        let row = try completeRow(db, table, row)
        let known = Set(try db.columns(in: table).map(\.name))
        let primaryKey = try db.primaryKey(table).columns
        let columns = row.keys.filter(known.contains).sorted()
        let updates = columns.filter { !primaryKey.contains($0) }.map { "\"\($0)\" = excluded.\"\($0)\"" }
        let conflict = updates.isEmpty
            ? "DO NOTHING"
            : "DO UPDATE SET " + updates.joined(separator: ", ")
        try db.execute(
            sql: """
                INSERT INTO "\(table)" (\(columns.map { "\"\($0)\"" }.joined(separator: ", "))) VALUES (\(databaseQuestionMarks(count: columns.count)))
                ON CONFLICT(\(primaryKey.map { "\"\($0)\"" }.joined(separator: ", "))) \(conflict)
                """,
            arguments: StatementArguments(columns.compactMap { row[$0] })
        )
    }
}

extension LedgerStore {
    public func syncWrite<T>(allowCompletedLedgerChange: Bool = false, _ body: (Database) throws -> T) throws -> T {
        try writer.write { db in
            let result = try body(db)
            try SyncLog.flush(db, actorId: actorId, now: clock(), allowCompletedLedgerChange: allowCompletedLedgerChange)
            return result
        }
    }

    public func syncWrite<T: Sendable>(allowCompletedLedgerChange: Bool = false, _ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        try await writer.write { [actorId, clock] db in
            let result = try body(db)
            try SyncLog.flush(db, actorId: actorId, now: clock(), allowCompletedLedgerChange: allowCompletedLedgerChange)
            return result
        }
    }

    public func applyRemote(_ actions: [SyncAction]) throws -> [SyncAction] {
        try writer.write { db in try apply(db, actions) }
    }

    // A frame covers (prevSeq, through]; what cannot apply yet is parked, so the cursor can still move to `through`.
    public func receive(ledgerId: EntityID, actions: [SyncAction], unknown: [RawSyncAction] = [], through: Int64) throws {
        try writer.write { db in
            guard try SyncLedger.exists(db, key: ledgerId.description) else { return }
            let now = clock()
            for action in actions { try SyncParking.applyOrPark(db, action, now: now) }
            for raw in unknown { try SyncParking.park(db, raw, ledgerId: ledgerId, reason: .unsupported, now: now) }
            try SyncParking.retry(db, now: now)
            try db.execute(sql: "UPDATE syncLedger SET cursor = MAX(cursor, ?) WHERE ledgerId = ?", arguments: [through, ledgerId.description])
        }
    }

    private func apply(_ db: Database, _ actions: [SyncAction]) throws -> [SyncAction] {
        var deferred: [SyncAction] = []
        for action in actions {
            do {
                try db.inSavepoint {
                    try SyncLog.apply(db, action, now: clock())
                    return .commit
                }
            } catch let error as DatabaseError where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY {
                deferred.append(action)
            } catch SyncError.fromFuture {
                deferred.append(action)
            } catch let error as DatabaseError where error.resultCode != .SQLITE_CONSTRAINT && error.resultCode != .SQLITE_MISMATCH {
                throw error
            } catch {
                // A payload this device cannot store (unknown enum from a newer app, broken peer) must not stall every later action.
                continue
            }
        }
        return deferred
    }
}
