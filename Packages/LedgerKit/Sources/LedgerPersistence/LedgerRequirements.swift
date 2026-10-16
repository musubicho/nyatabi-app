import Foundation
import GRDB
import LedgerDomain

public struct LedgerRequirement: Codable, Sendable, Equatable {
    public var ledgerId: String
    public var actionIds: [String]

    public init(ledgerId: String, actionIds: [String]) {
        self.ledgerId = ledgerId
        self.actionIds = actionIds
    }
}

public struct CloudLedgerRead: Sendable {
    public var value: Data
    public var requirements: [LedgerRequirement]
}

extension LedgerStore {
    // Value and dependency identities are captured in one GRDB snapshot.
    public func cloudLedgerRead(method: String, arguments: Data) throws -> CloudLedgerRead {
        let args = try JSONSerialization.jsonObject(with: arguments) as? [String] ?? []
        return try writer.read { db in
            let ids: [String]
            let value: Any
            switch method {
            case "activeLedgers":
                // Include archived/deleted ledgers in the dependency manifest so Cloud cannot resurrect them.
                // Removed/discarded local copies no longer belong to this account's Cloud scope.
                let accessible = "id NOT IN (SELECT ledgerId FROM syncLedger WHERE state != 'active')"
                ids = try String.fetchAll(db, sql: "SELECT CAST(id AS TEXT) FROM ledger WHERE \(accessible) ORDER BY id")
                value = try HarnessJSON.rows(db, "SELECT * FROM ledger WHERE \(accessible) AND deletedAt IS NULL AND archivedAt IS NULL ORDER BY createdAt DESC")
            case "ledgerFacts", "ledger":
                guard let id = args.first, let ledgerId = EntityID(id) else { throw AgentStoreError.invalidMessage(.requirementLedgerId) }
                guard try !Self.isLedgerMembershipReadOnly(db, ledgerId: ledgerId) else { throw SyncWriteError.ledgerReadOnly }
                ids = [id]
                if method == "ledgerFacts" {
                    value = orNull(try Self.harnessLedgerFacts(db, ledgerId: id))
                } else {
                    value = orNull(try HarnessJSON.row(db, "SELECT * FROM ledger WHERE id = ?", [id]))
                }
            default: throw AgentStoreError.invalidMessage(.requirementMethod)
            }
            let requirements = try ids.map { id in
                let actions = try SyncAction.fetchAll(db, sql: """
                    SELECT a.* FROM action a
                    WHERE a.ledgerId = ? AND a.id = (
                      SELECT MAX(b.id) FROM action b WHERE b.ledgerId = a.ledgerId AND b.entity = a.entity AND b.entityId = a.entityId)
                    ORDER BY a.id
                    """, arguments: [id])
                for action in actions where try action.serverSeq == -1 || !SyncLog.matchesMaterialized(db, action) {
                    throw SyncError.invalidAction(action.id)
                }
                return LedgerRequirement(ledgerId: id, actionIds: actions.map(\.id))
            }
            return CloudLedgerRead(value: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]),
                                   requirements: requirements)
        }
    }

    public func checkUploaded(_ requirements: [LedgerRequirement]) throws -> Bool {
        try writer.read { db in
            for requirement in requirements {
                for id in requirement.actionIds {
                    guard let row = try Row.fetchOne(db, sql: "SELECT serverSeq FROM action WHERE ledgerId = ? AND id = ?", arguments: [requirement.ledgerId, id]),
                          let seq: Int64 = row["serverSeq"], seq > 0 else { return false }
                }
            }
            return true
        }
    }
}
