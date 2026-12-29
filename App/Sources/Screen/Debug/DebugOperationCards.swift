import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// tools.run's messages on the real chat page over an in-memory trip, one deeplink per state (-debug-open open-operation:<variant>).
// "done" really marked the trip done, so its Undo reopens it.
@MainActor enum DebugOperationCards {
    static let variants = ["done", "settled", "undone", "undo-failed", "confirm", "confirmed"]

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto Trip", currency: "JPY", startsOn: "2027-01-12", endsOn: "2027-01-16", myName: "Me")
        let conversation = try store.openConversation(ledgerId: ledger.id)
        var clock = Date().addingTimeInterval(-600)
        func add(_ role: MessageRole, _ text: String = "", kind: MessageKind = .text, payload: [String: Any]? = nil, state: ProposalState? = nil) throws {
            let json = try payload.map { String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) }
            var message = Message.draft(conversationId: conversation.id, kind: kind, payload: json, targetLedgerId: kind == .text ? nil : ledger.id)
            clock = clock.addingTimeInterval(5)
            message.id = EntityID()
            message.role = role
            message.text = text
            message.status = .complete
            message.proposalState = state
            message.createdAt = clock
            message.updatedAt = clock
            try store.writer.write { try message.insert($0) }
        }
        if variant.hasPrefix("confirm") {
            try add(.user, "Delete this trip, we never went")
            var payload: [String: Any] = ["v": 1, "id": "ledger.delete", "args": [String: Any]()]
            if variant == "confirmed" { payload["done"] = ["summary": "Deleted Kyoto Trip", "line": "Deleted “Kyoto Trip”", "at": "2027-01-16T10:00:00Z"] }
            try add(.assistant, kind: .operationProposal, payload: payload, state: variant == "confirmed" ? .accepted : .pending)
            try add(.assistant, "Confirm on the card to delete it; you can undo that from Home.")
        } else {
            try add(.user, "We're back, mark Kyoto as done")
            try store.archiveLedger(id: ledger.id)
            let version = try store.writer.read { try Ledger.fetchOne($0, key: ledger.id.description)?.version } ?? 0
            var payload: [String: Any] = ["v": 1, "id": "ledger.markDone", "args": [String: Any](), "summary": "Marked Kyoto Trip as done",
                                          "line": String(localized: "Marked “\(ledger.name)” as done"), "result": [String: Any](),
                                          "undo": ["ledger": ledger.id.description, "version": version]]
            if variant == "undo-failed" { payload["undoFailed"] = String(localized: "It has changed since, so it can't be undone here.") }
            let state: ProposalState = switch variant {
            case "settled", "undo-failed": .accepted
            case "undone": .dismissed
            default: .pending
            }
            try add(.assistant, kind: .operationDone, payload: payload, state: state)
            try add(.assistant, "Done, Kyoto is read-only now. Undo it if that was early.")
            if variant == "settled" { try add(.user, "Thanks!") }
        }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Got it.", store: store)
        return ChatViewController(session: session)
    }
}
