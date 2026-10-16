import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func dinner(_ ledger: Ledger, payer: EntityID, consumers: [EntityID], amount: Int64 = 3000) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledger.id, merchant: "晚饭", category: "food", occurredAt: .now, currency: ledger.defaultCurrency,
                 lines: [LineDraft(name: "晚饭", amountMinor: amount, consumers: consumers.map { ConsumerDraft($0) })],
                 payments: [PaymentDraft(payer, amountMinor: amount)])
}

private func nets(_ store: LedgerStore, _ ledger: Ledger) throws -> [String: Int64] {
    let settlement = try store.writer.read { try LedgerStore.fetchSettlement($0, ledgerId: ledger.id) }
    return Dictionary(uniqueKeysWithValues: settlement.rows.filter { $0.net.minor != 0 }.map { ($0.participantName, $0.net.minor) })
}

private func person(_ store: LedgerStore, _ ledger: Ledger, _ name: String) throws -> Participant {
    try #require(try store.participants(ledgerId: ledger.id).first { $0.name == name })
}

private func join(_ store: LedgerStore, _ ledger: Ledger, name: String, actor: EntityID) throws -> Participant {
    let participant = try store.addParticipant(ledgerId: ledger.id, name: name)
    try store.writer.write { db in
        try Member(id: EntityID(), ledgerId: ledger.id, participantId: participant.id, actorId: actor, role: .editor,
                   createdAt: .now, updatedAt: .now, version: 1, createdBy: actor, updatedBy: actor).insert(db)
    }
    return participant
}

private func twoLedgers(sourceMembers: [String] = ["Rin"], targetMembers: [String] = ["Rin"]) throws -> (LedgerStore, Ledger, Participant, Ledger, Participant) {
    let store = try LedgerStore.inMemory()
    let (source, me) = try store.createLedger(name: "Osaka", currency: "JPY", members: sourceMembers, myName: "me")
    let (target, targetMe) = try store.createLedger(name: "Tokyo", currency: "JPY", members: targetMembers, myName: "me")
    return (store, source, me, target, targetMe)
}

@Test func movingRecreatesTheExpenseInTheTargetLedger() throws {
    let (store, source, me, target, targetMe) = try twoLedgers()
    let rin = try person(store, source, "Rin"), targetRin = try person(store, target, "Rin")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, rin.id]))
    let moved = try store.moveExpense(id: expense.id, to: target.id)

    #expect(moved.previousId == expense.id)
    #expect(throws: ExpenseStoreError.notFound(.edit)) { try store.editableExpense(id: expense.id) }
    let draft = try store.editableExpense(id: moved.newId).draft
    #expect(draft.ledgerId == target.id && draft.merchant == "晚饭" && draft.category == "food")
    #expect(draft.payments.map(\.participantId) == [targetMe.id])
    #expect(Set(draft.lines[0].consumers.map(\.participantId)) == [targetMe.id, targetRin.id])
    #expect(try nets(store, source).isEmpty)
    #expect(try nets(store, target) == ["me": 1500, "Rin": -1500])
    #expect(try store.participants(ledgerId: target.id).count == 2)
}

@Test func peopleWithAnAccountAreMatchedEvenUnderAnotherName() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: [], targetMembers: [])
    let actor = EntityID()
    let here = try join(store, source, name: "Kenta", actor: actor), there = try join(store, target, name: "健太", actor: actor)
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, here.id]))
    #expect(try store.moveTargets(expenseId: expense.id).first?.missingNames == [])
    let moved = try store.moveExpense(id: expense.id, to: target.id)
    #expect(try store.editableExpense(id: moved.newId).draft.lines[0].consumers.map(\.participantId).contains(there.id))
    #expect(try store.participants(ledgerId: target.id).count == 2)
}

@Test func peopleMissingFromTheTargetJoinItAsGuests() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: ["Rin", "Aoi"], targetMembers: ["rin"])
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    let rin = try person(store, source, "Rin"), aoi = try person(store, source, "Aoi")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, rin.id, aoi.id]))
    let option = try #require(try store.moveTargets(expenseId: expense.id).first)
    #expect(option.ledger.id == target.id && option.missingNames == ["Aoi"] && option.blocked == nil && option.memberCount == 2 && !option.needsRate)
    let plan = try store.movePlan(expenseId: expense.id, to: target.id)
    #expect(plan.needsConfirmation && plan.people.map(\.name) == ["me", "Rin", "Aoi"])
    #expect(plan.people.map(\.isInTarget) == [true, true, false] && plan.people.map(\.pays) == [true, false, false])

    try store.moveExpense(id: expense.id, to: target.id)
    let people = try store.participants(ledgerId: target.id)
    #expect(people.count == 3)
    let (other, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    let again = try store.createExpense(dinner(other, payer: try person(store, other, "me").id, consumers: [try person(store, other, "me").id]))
    #expect(try store.moveTargets(expenseId: again.id).first { $0.ledger.id == target.id }?.memberCount == 2)
    #expect(people.first { $0.name == "Aoi" }?.isGuest == true)
    #expect(try nets(store, target) == ["me": 2000, "rin": -1000, "Aoi": -1000])
}

@Test func aTargetWithTwoPeopleOfTheSameNameIsBlocked() throws {
    let (store, source, me, target, _) = try twoLedgers()
    try store.addParticipant(ledgerId: target.id, name: "rin")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, try person(store, source, "Rin").id]))
    #expect(try store.moveTargets(expenseId: expense.id).first?.blocked == .ambiguousName("Rin"))
    #expect(throws: ProposalError.ambiguousMember("Rin")) { try store.moveExpense(id: expense.id, to: target.id) }
    #expect(try store.editableExpense(id: expense.id).draft.ledgerId == source.id)
}

@Test func someoneWhoOnlySharesByWeightCanBeLeftOut() throws {
    let (store, source, me, target, targetMe) = try twoLedgers(sourceMembers: ["Rin", "Aoi"], targetMembers: ["Rin"])
    let rin = try person(store, source, "Rin"), aoi = try person(store, source, "Aoi")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, rin.id, aoi.id]))
    #expect(try store.movePlan(expenseId: expense.id, to: target.id).people.map(\.canLeaveOut) == [false, false, true])

    let moved = try store.moveExpense(id: expense.id, to: target.id, leavingOut: [aoi.id])
    let draft = try store.editableExpense(id: moved.newId).draft
    #expect(draft.totalMinor == 3000 && draft.lines[0].consumers.count == 2)
    #expect(try store.participants(ledgerId: target.id).count == 2)
    #expect(try nets(store, target) == ["me": 1500, "Rin": -1500])
    #expect(draft.payments.map(\.participantId) == [targetMe.id])
}

@Test func payersExactSharesAndSoleConsumersCannotBeLeftOut() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: ["Rin", "Aoi"], targetMembers: [])
    let rin = try person(store, source, "Rin"), aoi = try person(store, source, "Aoi")
    var draft = dinner(source, payer: rin.id, consumers: [])
    draft.lines = [
        LineDraft(name: "a", amountMinor: 1000, splitRule: .exact, consumers: [ConsumerDraft(me.id, exactMinor: 400), ConsumerDraft(aoi.id, exactMinor: 600)]),
        LineDraft(name: "b", amountMinor: 2000, consumers: [ConsumerDraft(me.id)]),
    ]
    let exact = try store.createExpense(draft)
    #expect(try store.movePlan(expenseId: exact.id, to: target.id).people.map(\.canLeaveOut) == [false, false, false])
    #expect(throws: ExpenseMoveError.cannotLeaveOut) { try store.moveExpense(id: exact.id, to: target.id, leavingOut: [aoi.id]) }

    let alone = try store.createExpense(dinner(source, payer: me.id, consumers: [aoi.id]))
    #expect(try store.movePlan(expenseId: alone.id, to: target.id).people.first { $0.name == "Aoi" }?.canLeaveOut == false)
    #expect(throws: ExpenseMoveError.cannotLeaveOut) { try store.moveExpense(id: alone.id, to: target.id, leavingOut: [aoi.id]) }
    #expect(try store.participants(ledgerId: target.id).count == 1)
}

@Test func thePlanLinkIsDroppedAndReported() throws {
    let store = try LedgerStore.inMemory()
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    let (source, me) = try store.createLedger(name: "Okinawa", currency: "JPY", startsOn: "2027-01-08", endsOn: "2027-01-12", myName: "me")
    let (target, _) = try store.createLedger(name: "Tokyo", currency: "JPY", startsOn: "2027-03-01", endsOn: "2027-03-05", myName: "me")
    let (plain, _) = try store.createLedger(name: "Home", type: "general", currency: "JPY", myName: "me")
    let plan = try store.createPlan(PlanDraft(ledgerId: source.id, kind: .sight, title: "Aquarium", startDate: "2027-01-10", startTime: "13:00"))
    var draft = dinner(source, payer: me.id, consumers: [me.id])
    draft.planId = plan.id
    draft.occurredAt = try #require(ISO8601DateFormatter().date(from: "2027-01-10T04:00:00Z"))
    draft.timeZone = "Asia/Tokyo"
    let expense = try store.createExpense(draft)

    let preview = try store.movePlan(expenseId: expense.id, to: target.id)
    #expect(preview.unlinkedPlanTitle == "Aquarium" && preview.isOutsideTripDates && preview.needsConfirmation)
    #expect(try store.movePlan(expenseId: expense.id, to: plain.id).isOutsideTripDates == false)
    let moved = try store.moveExpense(id: expense.id, to: target.id)
    #expect(try store.editableExpense(id: moved.newId).draft.planId == nil)
}

@Test func aMoveWithEveryoneAndNoPlanNeedsNoConfirmation() throws {
    let (store, source, me, target, _) = try twoLedgers()
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, try person(store, source, "Rin").id]))
    let plan = try store.movePlan(expenseId: expense.id, to: target.id)
    #expect(!plan.needsConfirmation && plan.settlementEstimate == nil && plan.unlinkedPlanTitle == nil)
}

@Test func theAmountKeepsItsCurrencyAndIsEstimatedInTheTargets() throws {
    let store = try LedgerStore.inMemory()
    let (source, me) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "me")
    let (target, _) = try store.createLedger(name: "Home", currency: "CNY", myName: "me")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id], amount: 2000))
    #expect(try store.moveTargets(expenseId: expense.id).first?.needsRate == true)
    #expect(try store.movePlan(expenseId: expense.id, to: target.id).settlementEstimate == nil)
    try store.setRates(ledgerId: target.id, ["JPY": Decimal(string: "0.05")!], source: .manual)
    #expect(try store.movePlan(expenseId: expense.id, to: target.id).settlementEstimate == Money(minor: 10000, currency: "CNY"))
    #expect(try store.moveTargets(expenseId: expense.id).first?.needsRate == false)
    let moved = try store.moveExpense(id: expense.id, to: target.id)
    let draft = try store.editableExpense(id: moved.newId).draft
    #expect(draft.currency == "JPY" && draft.totalMinor == 2000)
}

@Test func thePlaceIsReusedOrCopiedIntoTheTarget() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: [], targetMembers: [])
    let cafe = Candidate(name: "Cafe", address: "1-2-3", latitude: 34.7, longitude: 135.5, providerId: "cafe-1")
    let first = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id]))
    let second = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id]))
    try store.setExpensePlace(expenseId: first.id, candidate: cafe)
    try store.setExpensePlace(expenseId: second.id, candidate: cafe)

    let movedFirst = try store.moveExpense(id: first.id, to: target.id)
    let movedSecond = try store.moveExpense(id: second.id, to: target.id)
    let places = try store.writer.read { try LedgerStore.fetchPlaces($0, ledgerId: target.id) }
    #expect(places.count == 1 && places.first?.name == "Cafe" && places.first?.address == "1-2-3")
    let ids = try store.writer.read { db in
        try [movedFirst.newId, movedSecond.newId].map { try Expense.fetchOne(db, key: $0.description)?.placeId }
    }
    #expect(ids == [places.first?.id, places.first?.id])
}

@Test func receiptsFollowTheExpenseWithoutCopyingFiles() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: [], targetMembers: [])
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id]))
    let saved = try store.saveReceipt(ledgerId: source.id, original: Data(count: 40), image: Data([9]))
    try store.writer.write { try $0.execute(sql: "UPDATE receipt SET expenseId = ? WHERE id = ?", arguments: [expense.id, saved.id]) }
    let receipt = try #require(try store.expenseReceipts(expenseId: expense.id).first)
    let files = try FileManager.default.contentsOfDirectory(atPath: store.blobDirectory.path).count

    let moved = try store.moveExpense(id: expense.id, to: target.id)
    let copy = try #require(try store.expenseReceipts(expenseId: moved.newId).first)
    #expect(copy.id != receipt.id && copy.ledgerId == target.id && copy.createdAt == receipt.createdAt)
    #expect(try store.receiptImage(id: copy.id) == Data(count: 40))
    #expect(try store.receiptImage(id: copy.id, original: false) == Data([9]))
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.blobDirectory.path).count == files)
    #expect(try store.expenseReceipts(expenseId: expense.id).map(\.id) == [receipt.id])

    let originals = try store.receiptOriginals()
    #expect(originals.map(\.id) == [copy.id] && originals.first?.ledgerName == "Tokyo" && originals.first?.byteCount == 40)
    try store.undoMove(moved)
    #expect(try store.receiptOriginals().map(\.id) == [receipt.id])
}

@Test func undoingAMoveRestoresTheOriginal() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: ["Rin", "Aoi"], targetMembers: ["Rin"])
    let rin = try person(store, source, "Rin"), aoi = try person(store, source, "Aoi")
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, rin.id, aoi.id]))
    let before = try nets(store, source)
    let moved = try store.moveExpense(id: expense.id, to: target.id)
    try store.undoMove(moved)

    #expect(try nets(store, source) == before)
    #expect(try nets(store, target).isEmpty)
    #expect(try store.editableExpense(id: expense.id).draft.lines[0].consumers.count == 3)
    #expect(throws: ExpenseStoreError.notFound(.edit)) { try store.editableExpense(id: moved.newId) }
    #expect(throws: ExpenseStoreError.notFound(.softDelete)) { try store.undoMove(moved) }
}

@Test func movesIntoOrOutOfLedgersThatCannotChangeAreRefused() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: [], targetMembers: [])
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    let (done, _) = try store.createLedger(name: "Done", currency: "JPY", myName: "me")
    let (left, _) = try store.createLedger(name: "Left", currency: "JPY", myName: "me")
    try store.archiveLedger(id: done.id)
    try store.markShared(ledgerId: left.id)
    try store.writer.write { try $0.execute(sql: "UPDATE syncLedger SET state = 'removed' WHERE ledgerId = ?", arguments: [left.id]) }
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id]))

    let options = try store.moveTargets(expenseId: expense.id)
    #expect(Dictionary(uniqueKeysWithValues: options.map { ($0.ledger.name, $0.blocked) }) == ["Tokyo": nil, "Done": .completed, "Left": .readOnly])
    #expect(throws: (any Error).self) { try store.moveExpense(id: expense.id, to: done.id) }
    #expect(throws: (any Error).self) { try store.moveExpense(id: expense.id, to: left.id) }
    #expect(throws: ExpenseMoveError.sameLedger) { try store.moveExpense(id: expense.id, to: source.id) }
    #expect(try store.editableExpense(id: expense.id).draft.ledgerId == source.id)

    try store.archiveLedger(id: source.id)
    #expect(throws: (any Error).self) { try store.moveExpense(id: expense.id, to: target.id) }
}

@Test func aMoveIsLoggedInBothLedgers() throws {
    let (store, source, me, target, _) = try twoLedgers(sourceMembers: ["Aoi"], targetMembers: [])
    let expense = try store.createExpense(dinner(source, payer: me.id, consumers: [me.id, try person(store, source, "Aoi").id]))
    let before = try actions(store).count
    let moved = try store.moveExpense(id: expense.id, to: target.id)
    let logged = try actions(store).dropFirst(before)
    #expect(logged.filter { $0.ledgerId == source.id }.map(\.entityId) == [expense.id])
    #expect(logged.filter { $0.ledgerId == target.id }.map(\.entity) == [.participant, .expense])
    #expect(logged.last { $0.ledgerId == target.id }?.entityId == moved.newId)

    let copy = try replica(of: store)
    #expect(try nets(copy, source).isEmpty)
    #expect(try nets(copy, target) == ["me": 1500, "Aoi": -1500])
}
