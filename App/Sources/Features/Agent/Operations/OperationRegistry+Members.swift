import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

// People in a ledger, as Ledger Settings and Invite do it. Adding a person has no undo: the app has no way to remove one either.
// Removing a device, leaving and revoking links go through the relay, like their screens.
extension OperationRegistry {
    static let memberOperations: [String: Operation] = [
        "member.add": Operation(layer: .data, run: { args, context in
            let ledger = try context.ledger()
            let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if try participant(named: name, context) != nil {
                throw OperationError.nothingToDo("\(name) is already in “\(ledger.name)”.")
            }
            try context.store.addParticipant(ledgerId: ledger.id, name: name)
            return OperationOutcome(summary: "Added \(name) to \(ledger.name)", line: String(localized: "Added \(name) to “\(ledger.name)”"))
        }),
        "member.makeCompanion": Operation(layer: .data, run: { args, context in
            let person = try named(args, context)
            guard person.isGuest else { throw OperationError.nothingToDo("\(person.name) already shares costs.") }
            try context.store.setParticipantGuest(id: person.id, isGuest: false)
            return OperationOutcome(summary: "\(person.name) is now a companion", line: String(localized: "\(person.name) is now a companion"))
        }),
        "member.remove": Operation(layer: .app, run: { args, context in
            let ledger = try context.ledger()
            let person = try named(args, context)
            guard try context.store.isOwner(ledgerId: ledger.id) else { throw OperationError.invalid("Only the ledger's creator can do this.") }
            // Every device the person joined on: a phone and an iPad are two members of one participant.
            let devices = try devices(of: person, in: ledger, context)
            guard !devices.isEmpty else { throw OperationError.nothingToDo("\(person.name) hasn't joined on a device.") }
            guard !devices.contains(context.store.actorId) else { throw OperationError.invalid("That's you; leave the ledger instead.") }
            for device in devices { try await AppServices.relay.removeMember(ledgerId: ledger.id, deviceId: device) }
            return OperationOutcome(summary: "Removed \(person.name) from \(ledger.name)", line: String(localized: "Removed \(person.name) from “\(ledger.name)”"))
        }),
        "member.leave": Operation(layer: .app, run: { _, context in
            let ledger = try context.ledger()
            try await AppServices.sync.leave(ledgerId: ledger.id)
            return OperationOutcome(summary: "Left \(ledger.name)", line: String(localized: "Left “\(ledger.name)”"))
        }),
        "member.revokeInviteLinks": Operation(layer: .app, run: { _, context in
            let ledger = try context.ledger()
            guard try context.store.isOwner(ledgerId: ledger.id) else { throw OperationError.invalid("Only the ledger's creator can do this.") }
            try await AppServices.relay.revokeInvites(ledgerId: ledger.id)
            return OperationOutcome(summary: "Stopped the invite links of \(ledger.name)", line: String(localized: "Old invite links stopped"))
        }),
    ]

    private static func devices(of person: Participant, in ledger: Ledger, _ context: OperationContext) throws -> [EntityID] {
        try context.store.writer.read { db in
            try EntityID.fetchAll(db, sql: "SELECT actorId FROM member WHERE ledgerId = ? AND participantId = ? AND deletedAt IS NULL",
                                  arguments: [ledger.id.description, person.id.description])
        }
    }

    private static func participant(named name: String, _ context: OperationContext) throws -> Participant? {
        let ledger = try context.ledger()
        let people = try context.store.writer.read { db in
            try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).fetchAll(db)
        }
        let matches = people.filter { $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
        guard matches.count <= 1 else { throw OperationError.invalid("Two people are called \(name) here; change it in Ledger Settings.") }
        return matches.first
    }

    private static func named(_ args: [String: Any], _ context: OperationContext) throws -> Participant {
        let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let person = try participant(named: name, context) else { throw OperationError.invalid("No one called \(name) is in this ledger.") }
        return person
    }
}
