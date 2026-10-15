import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private struct Twins {
    let solo: LedgerStore
    let group: LedgerStore
    let ledger: EntityID
    let card: Message
    let baseline: Int
    let fence: EntityID

    func groupCard(_ kind: GroupAgentCard.Kind, tool: String, state: GroupCardState = .pending, target: EntityID? = nil) throws -> GroupMessage {
        GroupMessage(id: EntityID(), ledgerId: ledger, ordinal: 2, seq: 2, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                     senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .agentCard, body: "", mentions: [], replyTo: nil,
                     images: [], reactions: [:], createdAt: card.createdAt, editedAt: nil, deletedAt: nil,
                     agent: GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 2, triggerId: EntityID(rawValue: 1)),
                     card: GroupAgentCard(kind: kind, tool: tool, payload: try #require(card.payload), targetLedgerId: target), cardState: state)
    }

    func written() throws -> (solo: [String], group: [String]) {
        (try Self.actions(solo, after: baseline, fence: fence), try Self.actions(group, after: baseline, fence: fence))
    }

    private static func actions(_ store: LedgerStore, after baseline: Int, fence: EntityID) throws -> [String] {
        let rows = try store.writer.read { try Row.fetchAll($0, sql: "SELECT entity, entityId, payload FROM action ORDER BY rowid") }
        var aliases: [String: String] = [:]
        func mask(_ value: Any, key: String? = nil) -> Any {
            if let dictionary = value as? [String: Any] {
                return Dictionary(uniqueKeysWithValues: dictionary.keys.sorted().map { ($0, mask(dictionary[$0]!, key: $0)) })
            }
            if let array = value as? [Any] { return array.map { mask($0) } }
            if let key, ["createdAt", "updatedAt", "canceledAt"].contains(key), !(value is NSNull) { return "<time>" }
            if let text = value as? String, let id = Int64(text), id > fence.rawValue {
                if aliases[text] == nil { aliases[text] = "new-\(aliases.count)" }
                return aliases[text]!
            }
            return value
        }
        return try rows.dropFirst(baseline).map { row in
            let payload = try JSONSerialization.jsonObject(with: Data((row["payload"] as String).utf8))
            let entry = mask(["entity": row["entity"] as String, "entityId": String(row["entityId"] as Int64), "payload": payload])
            return String(decoding: try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]), as: UTF8.self)
        }
    }
}

private func twins(_ kind: MessageKind, payload: String, setup: (LedgerStore, EntityID) throws -> Void = { _, _ in }) throws -> Twins {
    let actor = EntityID()
    let solo = try LedgerStore.inMemory(actorId: actor)
    let (ledger, _) = try solo.createLedger(name: "Okinawa", currency: "JPY", startsOn: "2026-11-01", endsOn: "2026-11-06", members: ["Lin"], myName: "Yu")
    try setup(solo, ledger.id)
    let conversation = try solo.openConversation(ledgerId: ledger.id)
    try solo.appendProposal(conversationId: conversation.id, payload: payload)
    try solo.writer.write { try $0.execute(sql: "UPDATE message SET kind = ? WHERE kind = 'proposal'", arguments: [kind.rawValue]) }
    let card = try #require(try solo.writer.read { try Message.filter(Column("conversationId") == conversation.id.description).fetchOne($0) })
    let group = try LedgerStore.inMemory(actorId: actor)
    try solo.writer.backup(to: group.writer)
    let baseline = try solo.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") ?? 0 }
    return Twins(solo: solo, group: group, ledger: ledger.id, card: card, baseline: baseline, fence: EntityID())
}

private func expectSameActions(_ twins: Twins) throws {
    let (solo, group) = try twins.written()
    #expect(!solo.isEmpty)
    #expect(solo == group)
}

@Test func aGroupExpenseCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.proposal, payload: #"{"merchant":"Ramen","amount":"2400","currency":"JPY","payer":"Yu","items":[{"name":"Ramen","amount":"2400","consumers":["Yu","Lin"]}]}"#)
    let solo = try twins.solo.acceptProposal(messageId: twins.card.id, ledgerId: twins.ledger)
    let group = try twins.group.acceptGroupExpense(try twins.groupCard(.proposal, tool: "propose_expense"))
    #expect(solo.merchant == group.merchant && solo.occurredAt == group.occurredAt)
    try expectSameActions(twins)
}

@Test func aGroupRepaymentCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY","note":"cash"}"#)
    try twins.solo.acceptRepayment(messageId: twins.card.id, ledgerId: twins.ledger)
    try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment"))
    try expectSameActions(twins)
}

@Test func aGroupPlansCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.planProposal, payload: #"{"plans":[{"kind":"sight","title":"Aquarium","note":"last entry 17:30"},{"kind":"meal","title":"Soba"},{"kind":"sight","title":"Island"}]}"#)
    let solo = try twins.solo.acceptPlans(messageId: twins.card.id, ledgerId: twins.ledger, selected: [2, 0])
    let group = try twins.group.acceptGroupPlans(try twins.groupCard(.planProposal, tool: "propose_plans"), selected: [2, 0])
    #expect(solo.map(\.title) == group.map(\.title))
    try expectSameActions(twins)
}

@Test func aGroupPlanChangesCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.planChanges, payload: #"{"changes":[{"plan":"Aquarium","action":"reschedule","startDate":"2026-11-04","startTime":"10:00"},{"plan":"Island","action":"cancel"},{"plan":"Island","action":"relocate","location":"Cape Manzamo"}]}"#) { store, ledger in
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Aquarium", startDate: "2026-11-02", startTime: "13:00"))
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Island", startDate: "2026-11-03"))
    }
    let solo = try twins.solo.acceptPlanChanges(messageId: twins.card.id, ledgerId: twins.ledger, selected: [0, 1, 2])
    let group = try twins.group.acceptGroupPlanChanges(try twins.groupCard(.planChanges, tool: "propose_plan_changes"), selected: [0, 1, 2])
    #expect(solo == group && solo.count == 1)
    try expectSameActions(twins)
}

@Test func aGroupBookingCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let hotel = #"{"kind":"lodging","title":"Hotel Collective","startDate":"2026-11-01","startTime":"15:00","endDate":"2026-11-04","endTime":"11:00","confirmation":"4821"}"#
    let payment = #"{"merchant":"Hotel Collective","amount":"24000","currency":"JPY","payer":"Yu","occurred_at":"2026-10-03T21:12"}"#
    let twins = try twins(.booking, payload: #"{"plan":"Naha stay","booking":\#(hotel),"payment":\#(payment)}"#) { store, ledger in
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .lodging, title: "Naha stay", startDate: "2026-11-01", endDate: "2026-11-04"))
    }
    let solo = try twins.solo.acceptBooking(messageId: twins.card.id, ledgerId: twins.ledger)
    let group = try twins.group.acceptGroupBooking(try twins.groupCard(.booking, tool: "propose_booking"))
    #expect(solo.plan.id == group.plan.id && solo.expense?.merchant == group.expense?.merchant)
    try expectSameActions(twins)
}

@Test func onlyAPendingCardOfTheRightKindForThisLedgerCanBeAccepted() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    #expect(throws: ProposalError.notPending) { try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment", state: .accepted)) }
    #expect(throws: ProposalError.notPending) { try twins.group.acceptGroupExpense(try twins.groupCard(.repayment, tool: "propose_repayment")) }
    #expect(throws: ProposalError.notPending) {
        try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment", target: EntityID(rawValue: 9)))
    }
    var text = try twins.groupCard(.repayment, tool: "propose_repayment")
    text.kind = .text
    #expect(throws: ProposalError.notPending) { try twins.group.acceptGroupRepayment(text) }
    #expect(try twins.group.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") } == twins.baseline)
}
