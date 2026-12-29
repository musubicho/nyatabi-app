import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

// Plans, as the itinerary's menus do them. Canceling keeps the plan (struck through) and is direct; deleting is a confirm card.
extension OperationRegistry {
    static let planOperations: [String: Operation] = [
        "plan.cancel": Operation(layer: .data, run: { args, context in
            try setCanceled(true, args, context)
        }, undo: { record, context in
            try revertCanceled(false, record, context)
        }),
        "plan.restore": Operation(layer: .data, run: { args, context in
            try setCanceled(false, args, context)
        }, undo: { record, context in
            try revertCanceled(true, record, context)
        }),
        "plan.delete": Operation(layer: .data, run: { args, context in
            let plan = try plan(args, context)
            try context.store.deletePlan(id: plan.id)
            return OperationOutcome(summary: "Deleted the plan \(plan.title)", line: String(localized: "Deleted “\(plan.title)”"), undo: ["plan": plan.id.description])
        }, undo: { record, context in
            guard let id = (record["plan"] as? String).flatMap(EntityID.init) else { throw OperationError.changedSince }
            try context.store.restorePlan(id: id)
        }),
    ]

    private static func setCanceled(_ canceled: Bool, _ args: [String: Any], _ context: OperationContext) throws -> OperationOutcome {
        let plan = try plan(args, context)
        guard (plan.canceledAt != nil) != canceled else {
            if canceled { throw OperationError.nothingToDo("“\(plan.title)” is already canceled.") }
            throw OperationError.nothingToDo("“\(plan.title)” isn't canceled.")
        }
        try context.store.setPlanCanceled(id: plan.id, canceled)
        let after = try self.plan(["plan": plan.id.description], context)
        return canceled
            ? OperationOutcome(summary: "Canceled the plan \(plan.title)", line: String(localized: "Canceled “\(plan.title)”"),
                               undo: ["plan": plan.id.description, "version": after.version])
            : OperationOutcome(summary: "Restored the plan \(plan.title)", line: String(localized: "Restored “\(plan.title)”"),
                               undo: ["plan": plan.id.description, "version": after.version])
    }

    private static func revertCanceled(_ canceled: Bool, _ record: [String: Any], _ context: OperationContext) throws {
        let plan = try plan(record, context)
        guard (record["version"] as? NSNumber)?.int64Value == plan.version else { throw OperationError.changedSince }
        try context.store.setPlanCanceled(id: plan.id, canceled)
    }

    private static func plan(_ args: [String: Any], _ context: OperationContext) throws -> Plan {
        let ledger = try context.ledger()
        let id = (args["plan"] as? String).flatMap(EntityID.init)
        guard let id, let plan = try context.store.writer.read({ try Plan.fetchOne($0, key: id.description) }), plan.ledgerId == ledger.id,
              plan.deletedAt == nil else { throw OperationError.invalid("That plan isn't in this trip.") }
        return plan
    }
}
