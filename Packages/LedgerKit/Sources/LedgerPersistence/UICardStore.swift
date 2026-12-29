import Foundation
import GRDB
import LedgerDomain

// What the app records on a show_card card while the user works it: the bound settings they changed (the model reads them in <cards>
// on the next turn, and the frozen card lists them) and the card's last tree and hooks, so it reopens where they left it.
extension LedgerStore {
    public func recordUICardChange(messageId: EntityID, setting: String, from old: String?, to new: String, at now: Date = Date()) throws {
        try updatePendingUICard(messageId, at: now) { payload in
            var changes = payload["changes"] as? [[String: Any]] ?? []
            // One line per setting: from the value before the card first changed it, to the latest.
            let first = changes.first { $0["id"] as? String == setting }?["from"] ?? old ?? NSNull()
            changes.removeAll { $0["id"] as? String == setting }
            if (first as? String) != new { changes.append(["id": setting, "from": first, "to": new, "at": ISO8601DateFormatter().string(from: now)]) }
            payload["changes"] = changes
        }
    }

    public func saveUICardState(messageId: EntityID, tree: Any, hooks: Any, at now: Date = Date()) throws {
        try updatePendingUICard(messageId, at: now) { payload in
            payload["tree"] = tree
            payload["hooks"] = hooks
        }
    }

    private func updatePendingUICard(_ messageId: EntityID, at now: Date, _ change: (inout [String: Any]) throws -> Void) throws {
        try writer.write { db in
            guard var message = try Message.fetchOne(db, key: messageId.description), message.kind == .uiCard, message.proposalState == .pending,
                  var payload = try? AgentJSON.object(message.payload ?? "") else { throw ProposalError.notPending(.uiCard) }
            try change(&payload)
            message.payload = try AgentJSON.encode(payload)
            message.updatedAt = now
            try message.update(db)
        }
    }
}
