import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor enum DebugGroupAgentCards {
    struct Sample {
        var caption: String
        var configuration: GroupAgentCardConfiguration
    }

    @MainActor private struct Scene {
        let store: LedgerStore
        let ledger: Ledger
        let people: GroupPeople
        let ids: [String: String]
        let model = GroupCardModel { _, _, _ in }
        let me = GroupIdentity(deviceId: EntityID(rawValue: 9_300_001), userId: "catalog-me")
        var next: Int64 = 9_300_500

        mutating func card(_ kind: GroupAgentCard.Kind, _ tool: String, _ payload: String, by invoker: String, state: GroupCardState = .pending) -> GroupMessage {
            next += 1
            let id = EntityID()
            let participant = ids[invoker] ?? invoker
            return GroupMessage(id: id, ledgerId: ledger.id, ordinal: next, seq: next, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                                senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .agentCard, body: "", mentions: [],
                                replyTo: nil, images: [], reactions: [:], createdAt: .now, editedAt: nil, deletedAt: nil,
                                agent: GroupAgentInfo(invokedBy: participant, invokedByUserId: "catalog-\(invoker)", points: 15, triggerId: EntityID(rawValue: next)),
                                card: GroupAgentCard(kind: kind, tool: tool, payload: payload), cardState: state,
                                resolvedBy: state == .pending ? nil : participant)
        }

        func accepted(_ message: GroupMessage, by invoker: String, write: (LedgerStore, GroupMessage, String) throws -> Void) -> GroupMessage {
            try? write(store, message, "catalog-\(invoker)")
            var resolved = message
            resolved.cardState = .accepted
            resolved.resolvedBy = ids[invoker]
            return resolved
        }

        func sample(_ caption: String, _ message: GroupMessage) -> Sample? {
            let shown = GroupCardPresentation(message: message, userId: me.userId, acceptedLocally: (try? store.hasAcceptedGroupCard(id: message.id)) ?? false,
                                              ledgerReadOnly: false, people: people)
            let factory = GroupCardFactory(store: store, ledger: ledger, model: model)
            guard let card = factory.configuration(message, presentation: shown, events: GroupCardEvents()) else { return nil }
            let invocation = message.agent.map { GroupRow.Invocation(invoker: people.name(ofParticipant: $0.invokedBy), points: $0.points, triggerId: $0.triggerId) }
            return Sample(caption: caption, configuration: GroupAgentCardConfiguration(card: card, invocation: invocation?.footnote, interactive: shown.interactive))
        }
    }

    static func samples() -> [Sample] {
        guard var scene = try? scene() else { return [] }
        let lunch = #"{"merchant":"Ramen Kagetsu","amount":"6000","currency":"JPY","payer":"innei","category":"food","items":[{"name":"Ramen set","amount":"6000","consumers":["innei","Mika","Shiro"]}]}"#
        let taxi = #"{"merchant":"MK Taxi","amount":"3600","currency":"JPY","payer":"Mika","category":"transit","items":[{"name":"Taxi","amount":"3600","consumers":["innei","Mika","Shiro"]}]}"#
        let repay = #"{"from":"Shiro","to":"innei","amount":"2000","currency":"JPY","note":"Lunch"}"#
        let plans = #"{"plans":[{"kind":"sight","title":"Arashiyama bamboo grove","startDate":"2026-11-03","startTime":"08:30"},{"kind":"meal","title":"Yudofu lunch","startDate":"2026-11-03","startTime":"12:00"}]}"#
        let changes = #"{"changes":[{"plan":"Fushimi Inari","action":"reschedule","startDate":"2026-11-04","startTime":"07:00"}]}"#
        let hotel = #"{"booking":{"kind":"lodging","title":"Hotel Kanra","startDate":"2026-11-02","endDate":"2026-11-05","confirmation":"KX-4821"},"payment":{"merchant":"Hotel Kanra","amount":"84000","currency":"JPY","payer":"innei"}}"#
        let acceptedTaxi = scene.accepted(scene.card(.proposal, "propose_expense", taxi, by: "mika"), by: "mika") { store, card, user in
            try store.acceptGroupExpense(card, userId: user)
        }
        let acceptedChanges = scene.accepted(scene.card(.planChanges, "propose_plan_changes", changes, by: "me"), by: "me") { store, card, user in
            _ = try store.acceptGroupPlanChanges(card, userId: user, selected: [0])
        }
        return [
            scene.sample("Expense · pending, you invoked", scene.card(.proposal, "propose_expense", lunch, by: "me")),
            scene.sample("Expense · pending, Mika invoked", scene.card(.proposal, "propose_expense", lunch, by: "mika")),
            scene.sample("Expense · accepted by Mika", acceptedTaxi),
            scene.sample("Expense · dismissed by Mika", scene.card(.proposal, "propose_expense", taxi, by: "mika", state: .dismissed)),
            scene.sample("Repayment · pending, you invoked", scene.card(.repayment, "propose_repayment", repay, by: "me")),
            scene.sample("Plans · pending, Mika invoked", scene.card(.planProposal, "propose_plans", plans, by: "mika")),
            scene.sample("Plan changes · accepted by you", acceptedChanges),
            scene.sample("Booking · pending, you invoked", scene.card(.booking, "propose_booking", hotel, by: "me")),
        ].compactMap { $0 }
    }

    private static func scene() throws -> Scene {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: "2026-11-02", endsOn: "2026-11-06", members: ["Mika", "Shiro"], myName: "innei")
        _ = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Fushimi Inari", startDate: "2026-11-04", startTime: "09:00"))
        let participants = try store.participants(ledgerId: ledger.id)
        let byName = Dictionary(participants.map { ($0.name, $0.id.description) }, uniquingKeysWith: { $1 })
        let people = GroupPeople(participants: Dictionary(participants.map { ($0.id.description, $0) }, uniquingKeysWith: { $1 }), me: me.id.description)
        return Scene(store: store, ledger: ledger, people: people, ids: ["me": me.id.description, "mika": byName["Mika"] ?? "", "shiro": byName["Shiro"] ?? ""])
    }
}
