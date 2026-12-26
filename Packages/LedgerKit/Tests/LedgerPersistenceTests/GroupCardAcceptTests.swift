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
        GroupMessage(id: cardId, ledgerId: ledger, ordinal: 2, seq: 2, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                     senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .agentCard, body: "", mentions: [], replyTo: nil,
                     images: [], reactions: [:], createdAt: card.createdAt, editedAt: nil, deletedAt: nil,
                     agent: GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 2, triggerId: EntityID(rawValue: 1)),
                     card: GroupAgentCard(kind: kind, tool: tool, payload: try #require(card.payload), targetLedgerId: target), cardState: state)
    }

    var cardId: EntityID { EntityID(rawValue: fence.rawValue + (1 << 30)) }

    func newEntityIds(_ store: LedgerStore) throws -> [String] {
        try store.writer.read { try Int64.fetchAll($0, sql: "SELECT entityId FROM action ORDER BY rowid") }.dropFirst(baseline).map(String.init).sorted()
    }

    func actionCount(_ store: LedgerStore) throws -> Int {
        try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") ?? 0 }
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
            if let key, ["createdAt", "updatedAt", "canceledAt", "swappedAt"].contains(key), !(value is NSNull) { return "<time>" }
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
    let group = try twins.group.acceptGroupExpense(try twins.groupCard(.proposal, tool: "propose_expense"), userId: "u1")
    #expect(solo.merchant == group.merchant && solo.occurredAt == group.occurredAt)
    try expectSameActions(twins)
}

@Test func aGroupRepaymentCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY","note":"cash"}"#)
    try twins.solo.acceptRepayment(messageId: twins.card.id, ledgerId: twins.ledger)
    try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment"), userId: "u1")
    try expectSameActions(twins)
}

@Test func aGroupPlansCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.planProposal, payload: #"{"plans":[{"kind":"sight","title":"Aquarium","note":"last entry 17:30"},{"kind":"meal","title":"Soba"},{"kind":"sight","title":"Island"}]}"#)
    let solo = try twins.solo.acceptPlans(messageId: twins.card.id, ledgerId: twins.ledger, selected: [2, 0])
    let group = try twins.group.acceptGroupPlans(try twins.groupCard(.planProposal, tool: "propose_plans"), userId: "u1", selected: [2, 0])
    #expect(solo.map(\.title) == group.map(\.title))
    try expectSameActions(twins)
}

@Test func aGroupPlanChangesCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let twins = try twins(.planChanges, payload: #"{"changes":[{"plan":"Aquarium","action":"reschedule","startDate":"2026-11-04","startTime":"10:00"},{"plan":"Island","action":"cancel"},{"plan":"Island","action":"relocate","location":"Cape Manzamo"}]}"#) { store, ledger in
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Aquarium", startDate: "2026-11-02", startTime: "13:00"))
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Island", startDate: "2026-11-03"))
    }
    let solo = try twins.solo.acceptPlanChanges(messageId: twins.card.id, ledgerId: twins.ledger, selected: [0, 1, 2])
    let group = try twins.group.acceptGroupPlanChanges(try twins.groupCard(.planChanges, tool: "propose_plan_changes"), userId: "u1", selected: [0, 1, 2])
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
    let group = try twins.group.acceptGroupBooking(try twins.groupCard(.booking, tool: "propose_booking"), userId: "u1")
    #expect(solo.plan.id == group.plan.id && solo.expense?.merchant == group.expense?.merchant)
    try expectSameActions(twins)
}

@Test func aGroupBackupCardWritesTheSameActionsAsTheOneToOneCard() throws {
    let payload = #"{"changes":[{"plan":"Market","action":"add_alternative","title":"Shuri Castle","kind":"sight","note":"if it rains","location":"Shuri Castle, Naha"},{"plan":"Island","action":"swap_alternative","alternative":"aquarium "}]}"#
    let twins = try twins(.planChanges, payload: payload) { store, ledger in
        let island = try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Island", startDate: "2026-11-03", startTime: "14:00"))
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .meal, title: "Market", startDate: "2026-11-04", startTime: "11:00"))
        var aquarium = island.draft
        aquarium.title = "Aquarium"
        try store.addPlanAlternative(planId: island.id, aquarium, place: nil, endPlace: nil)
    }
    let solo = try twins.solo.acceptPlanChanges(messageId: twins.card.id, ledgerId: twins.ledger, selected: [0, 1])
    let group = try twins.group.acceptGroupPlanChanges(try twins.groupCard(.planChanges, tool: "propose_plan_changes"), userId: "u1", selected: [0, 1])
    let plans = try twins.solo.writer.read { try LedgerStore.fetchPlans($0, ledgerId: twins.ledger) }
    let alternatives = try twins.solo.writer.read { try LedgerStore.fetchPlanAlternatives($0, ledgerId: twins.ledger) }
    let island = try #require(plans.first { $0.startDate == "2026-11-03" })
    let market = try #require(plans.first { $0.title == "Market" })
    #expect(island.title == "Aquarium")
    #expect(alternatives.first { $0.planId == island.id }?.title == "Island")
    #expect(alternatives.first { $0.planId == island.id }?.swapReason == nil)
    let added = try #require(alternatives.first { $0.planId == market.id })
    #expect(added.title == "Shuri Castle" && added.kind == .sight && added.note == "if it rains" && added.startTime == "11:00")
    // A card from before place was structured still searches its location text.
    #expect(solo == [PlanRelocation(planId: market.id, change: 0, hint: PlaceHint(name: "Shuri Castle, Naha"), alternativeId: added.id)])
    #expect(group.map(\.hint.name) == ["Shuri Castle, Naha"])
    try expectSameActions(twins)
}

@Test func onlyAPendingCardOfTheRightKindForThisLedgerCanBeAccepted() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    #expect(throws: ProposalError.notPending(.groupCardNotPending)) { try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment", state: .accepted), userId: "u1") }
    #expect(throws: ProposalError.notPending(.groupCardNotPending)) { try twins.group.acceptGroupExpense(try twins.groupCard(.repayment, tool: "propose_repayment"), userId: "u1") }
    #expect(throws: ProposalError.notPending(.groupCardNotPending)) {
        try twins.group.acceptGroupRepayment(try twins.groupCard(.repayment, tool: "propose_repayment", target: EntityID(rawValue: 9)), userId: "u1")
    }
    var text = try twins.groupCard(.repayment, tool: "propose_repayment")
    text.kind = .text
    #expect(throws: ProposalError.notPending(.groupCardNotPending)) { try twins.group.acceptGroupRepayment(text, userId: "u1") }
    #expect(try twins.group.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") } == twins.baseline)
}

@Test func acceptingTheSameCardTwiceOnOneDeviceThrowsAndWritesNothing() throws {
    let changes = try twins(.planChanges, payload: #"{"changes":[{"plan":"Aquarium","action":"cancel"}]}"#) { store, ledger in
        try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "Aquarium", startDate: "2026-11-02"))
    }
    let card = try changes.groupCard(.planChanges, tool: "propose_plan_changes")
    #expect(try !changes.group.hasAcceptedGroupCard(id: card.id))
    _ = try changes.group.acceptGroupPlanChanges(card, userId: "u1", selected: [0])
    let written = try changes.actionCount(changes.group)
    #expect(written == changes.baseline + 1)
    #expect(try changes.group.hasAcceptedGroupCard(id: card.id))
    #expect(throws: ProposalError.notPending(.groupCardAccepted)) { try changes.group.acceptGroupPlanChanges(card, userId: "u1", selected: [0]) }
    #expect(try changes.actionCount(changes.group) == written)

    let expense = try twins(.proposal, payload: #"{"merchant":"Ramen","amount":"2400","currency":"JPY","payer":"Yu"}"#)
    let expenseCard = try expense.groupCard(.proposal, tool: "propose_expense")
    try expense.group.acceptGroupExpense(expenseCard, userId: "u1")
    let afterFirst = try expense.actionCount(expense.group)
    #expect(throws: ProposalError.notPending(.groupCardAccepted)) { try expense.group.acceptGroupExpense(expenseCard, userId: "u1") }
    #expect(try expense.actionCount(expense.group) == afterFirst)
}

@Test func twoDevicesAcceptingTheSameCardCreateTheSameEntityIds() throws {
    let hotel = #"{"kind":"lodging","title":"Hotel Collective","startDate":"2026-11-01","endDate":"2026-11-04"}"#
    let payment = #"{"merchant":"Hotel Collective","amount":"24000","currency":"JPY","payer":"Yu"}"#
    let booking = try twins(.booking, payload: #"{"booking":\#(hotel),"payment":\#(payment)}"#)
    let card = try booking.groupCard(.booking, tool: "propose_booking")
    let phone = try booking.solo.acceptGroupBooking(card, userId: "u1")
    let tablet = try booking.group.acceptGroupBooking(card, userId: "u1")
    #expect(phone.plan.id == tablet.plan.id && phone.expense?.id == tablet.expense?.id)
    #expect(phone.plan.id != phone.expense?.id && phone.plan.id != card.id)
    #expect(try booking.newEntityIds(booking.solo) == booking.newEntityIds(booking.group))

    let plans = try twins(.planProposal, payload: #"{"plans":[{"kind":"sight","title":"Aquarium"},{"kind":"meal","title":"Soba"},{"kind":"sight","title":"Island"}]}"#)
    let plansCard = try plans.groupCard(.planProposal, tool: "propose_plans")
    let first = try plans.solo.acceptGroupPlans(plansCard, userId: "u1", selected: [0, 2])
    let second = try plans.group.acceptGroupPlans(plansCard, userId: "u1", selected: [2, 0])
    #expect(first.map(\.id) == second.map(\.id) && Set(first.map(\.id)).count == 2)

    let repayment = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    let repaymentCard = try repayment.groupCard(.repayment, tool: "propose_repayment")
    try repayment.solo.acceptGroupRepayment(repaymentCard, userId: "u1")
    try repayment.group.acceptGroupRepayment(repaymentCard, userId: "u1")
    #expect(try repayment.newEntityIds(repayment.solo) == repayment.newEntityIds(repayment.group))
}

@Test func onlyTheInvokerCanAcceptACard() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    let card = try twins.groupCard(.repayment, tool: "propose_repayment")
    #expect(throws: GroupCardError.notInvoker) { try twins.group.acceptGroupRepayment(card, userId: "u2") }
    #expect(try twins.actionCount(twins.group) == twins.baseline)
    #expect(try !twins.group.hasAcceptedGroupCard(id: card.id))
}

@Test func derivedIdsKeepTheBaseTimestampAndNeverCollide() {
    let base = EntityID()
    let ids = (0..<64).map { EntityID.derived(from: base, slot: $0) }
    #expect(Set(ids).count == 64 && !ids.contains(base))
    #expect(ids.allSatisfy { $0.rawValue >> 22 == base.rawValue >> 22 })
    #expect(ids == (0..<64).map { EntityID.derived(from: base, slot: $0) })
}

private func secondDevice(_ twins: Twins) throws -> LedgerStore {
    let tablet = try LedgerStore.inMemory(actorId: EntityID())
    try twins.group.writer.backup(to: tablet.writer)
    try tablet.writer.write { try $0.execute(sql: "DELETE FROM groupCardAccept") }
    return tablet
}

@Test func anotherDeviceThatAlreadySyncedTheCardsRowsReportsAlreadyAccepted() throws {
    let expense = try twins(.proposal, payload: #"{"merchant":"Ramen","amount":"2400","currency":"JPY","payer":"Yu","items":[{"name":"Ramen","amount":"2400","consumers":["Yu","Lin"]}]}"#)
    let card = try expense.groupCard(.proposal, tool: "propose_expense")
    try expense.group.acceptGroupExpense(card, userId: "u1")
    let tablet = try secondDevice(expense)
    let before = try expense.actionCount(tablet)
    #expect(try !tablet.hasAcceptedGroupCard(id: card.id))
    #expect(throws: GroupCardError.alreadyAccepted) { try tablet.acceptGroupExpense(card, userId: "u1") }
    #expect(try expense.actionCount(tablet) == before)
    #expect(try tablet.hasAcceptedGroupCard(id: card.id))
    #expect(throws: ProposalError.notPending(.groupCardAccepted)) { try tablet.acceptGroupExpense(card, userId: "u1") }

    let plans = try twins(.planProposal, payload: #"{"plans":[{"kind":"sight","title":"Aquarium"},{"kind":"meal","title":"Soba"}]}"#)
    let plansCard = try plans.groupCard(.planProposal, tool: "propose_plans")
    _ = try plans.group.acceptGroupPlans(plansCard, userId: "u1", selected: [1])
    let plansTablet = try secondDevice(plans)
    #expect(throws: GroupCardError.alreadyAccepted) { try plansTablet.acceptGroupPlans(plansCard, userId: "u1", selected: [0, 1]) }
    #expect(try plansTablet.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM plan") } == 1)

    let repayment = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    let repaymentCard = try repayment.groupCard(.repayment, tool: "propose_repayment")
    try repayment.group.acceptGroupRepayment(repaymentCard, userId: "u1")
    #expect(throws: GroupCardError.alreadyAccepted) { try secondDevice(repayment).acceptGroupRepayment(repaymentCard, userId: "u1") }
}

@Test func aDisjointPlanSelectionOnAnotherDeviceStillCountsAsAccepted() throws {
    let plans = try twins(.planProposal, payload: #"{"plans":[{"kind":"sight","title":"Aquarium"},{"kind":"meal","title":"Soba"},{"kind":"sight","title":"Island"}]}"#)
    let card = try plans.groupCard(.planProposal, tool: "propose_plans")
    _ = try plans.group.acceptGroupPlans(card, userId: "u1", selected: [2])
    let tablet = try secondDevice(plans)
    let before = try plans.actionCount(tablet)
    #expect(throws: GroupCardError.alreadyAccepted) { try tablet.acceptGroupPlans(card, userId: "u1", selected: [0, 1]) }
    #expect(try plans.actionCount(tablet) == before)
    #expect(try tablet.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM plan") } == 1)
    #expect(try tablet.hasAcceptedGroupCard(id: card.id))
}

@Test func aKeyConflictOnAnotherRowStaysADatabaseError() throws {
    let twins = try twins(.repayment, payload: #"{"from":"Lin","to":"Yu","amount":"1200","currency":"JPY"}"#)
    let card = try twins.groupCard(.repayment, tool: "propose_repayment")
    try twins.group.writer.write { db in
        try db.execute(sql: """
            CREATE TRIGGER clash BEFORE INSERT ON transfer BEGIN
              INSERT INTO groupCardAccept (cardId, ledgerId, acceptedAt) VALUES (1, 1, 0);
              INSERT INTO groupCardAccept (cardId, ledgerId, acceptedAt) VALUES (1, 1, 0);
            END
            """)
    }
    let error = try #require(throws: DatabaseError.self) { try twins.group.acceptGroupRepayment(card, userId: "u1") }
    #expect(error.extendedResultCode == .SQLITE_CONSTRAINT_PRIMARYKEY)
    #expect(try !twins.group.hasAcceptedGroupCard(id: card.id))
    #expect(try twins.actionCount(twins.group) == twins.baseline)
}

@Test func aPollExpenseTakesTheMatchedPlaceNameAndKeepsItsOwnWithoutOne() throws {
    let payload = #"{"merchant":"Dinner","amount":"2400","currency":"JPY","payer":"Yu","fromPoll":{"messageId":"9","optionId":"o2"}}"#
    let matched = try twins(.proposal, payload: payload)
    let place = Candidate(name: "Ichiran Shibuya", latitude: 35.66, longitude: 139.70, provider: "apple")
    let expense = try matched.group.acceptGroupExpense(try matched.groupCard(.proposal, tool: "propose_expense"), userId: "u1", place: place)
    #expect(expense.merchant == "Ichiran Shibuya")
    #expect(expense.placeId != nil && expense.placeQuery == nil)

    let unmatched = try twins(.proposal, payload: payload)
    let plain = try unmatched.group.acceptGroupExpense(try unmatched.groupCard(.proposal, tool: "propose_expense"), userId: "u1")
    #expect(plain.merchant == "Dinner")
    #expect(plain.placeId == nil && plain.placeQuery == nil)
}
