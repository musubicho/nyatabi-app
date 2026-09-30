import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func acceptingProposalWithPlaceUpsertsAndReusesRow() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let conversation = try store.openConversation(ledgerId: ledger.id)

    let candidate = Candidate(name: "ラスカ熱海店", address: "〒413-0012", latitude: 35.09, longitude: 139.07, providerId: "mkitem-1")

    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"五味八珍","amount":"3135","currency":"JPY","payer":"innei"}"#)
    let first = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    let firstExpense = try store.acceptProposal(messageId: first.id, ledgerId: ledger.id, place: candidate)
    #expect(firstExpense.placeId != nil)

    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"五味八珍","amount":"2000","currency":"JPY","payer":"innei"}"#)
    let second = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal" && Column("id") != first.id.description).fetchOne($0) })
    let secondExpense = try store.acceptProposal(messageId: second.id, ledgerId: ledger.id, place: candidate)

    #expect(secondExpense.placeId == firstExpense.placeId)
    let placeCount = try store.writer.read { try Place.fetchCount($0) }
    #expect(placeCount == 1)
}

@Test func acceptingProposalIsAtomicWithPlace() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"x","amount":"100","currency":"JPY","payer":"ghost"}"#)
    let proposal = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })

    let candidate = Candidate(name: "店", latitude: 35.0, longitude: 139.0, providerId: "p1")
    #expect(throws: ProposalError.unknownMember("ghost")) {
        try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: candidate)
    }

    let (expenseCount, placeCount) = try store.writer.read { db in
        (try Expense.fetchCount(db), try Place.fetchCount(db))
    }
    #expect(expenseCount == 0)
    #expect(placeCount == 0)
}

@Test func unresolvedPlaceHintIsStoredAsPlaceQuery() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    try store.appendProposal(
        conversationId: conversation.id,
        payload: #"{"merchant":"五味八珍","amount":"3135","currency":"JPY","payer":"innei","place":{"name":"五味八珍","branch":"熱海店"}}"#
    )
    let proposal = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })

    let expense = try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id)
    #expect(expense.placeId == nil)
    let hint = try #require(expense.placeQuery)
    let decoded = try JSONDecoder().decode(PlaceHint.self, from: Data(hint.utf8))
    #expect(decoded.name == "五味八珍")
    #expect(decoded.branch == "熱海店")
}

@Test func setExpensePlaceAssignsAndRemoves() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "x", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 100)]
    ))

    let candidate = Candidate(name: "店", latitude: 35.0, longitude: 139.0, providerId: "p1")
    try store.setExpensePlace(expenseId: expense.id, candidate: candidate)
    let assigned = try store.writer.read { try Expense.fetchOne($0, key: expense.id.description) }
    #expect(assigned?.placeId != nil)
    #expect(assigned?.version == expense.version + 1)
    #expect(assigned?.updatedBy == store.actorId)

    // A manually selected map point has no provider ID and must replace the old place.
    let mapPoint = Candidate(name: "地图选点", latitude: 35.001, longitude: 139.002)
    try store.setExpensePlace(expenseId: expense.id, candidate: mapPoint)
    let replaced = try store.writer.read { try Expense.fetchOne($0, key: expense.id.description) }
    let placeId = try #require(replaced?.placeId)
    let savedPlace = try store.writer.read { try Place.fetchOne($0, key: placeId.description) }
    #expect(savedPlace?.name == mapPoint.name)
    #expect(savedPlace?.latitude == mapPoint.latitude)
    #expect(savedPlace?.longitude == mapPoint.longitude)
    #expect(replaced?.placeId != assigned?.placeId)

    try store.setExpensePlace(expenseId: expense.id, candidate: nil)
    let removed = try store.writer.read { try Expense.fetchOne($0, key: expense.id.description) }
    #expect(removed?.placeId == nil)
    #expect(removed?.version == expense.version + 3)
}

@Test func fetchMapPinsAggregatesExpensesAndTotal() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", settlementCurrency: "CNY", myName: "innei")
    try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.05")!], source: .manual)

    let expenseA = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "麺屋", category: "餐饮", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "x", amountMinor: 1000, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 1000)]
    ))
    let expenseB = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "麺屋 別館", category: "餐饮", occurredAt: Date().addingTimeInterval(60), currency: "JPY",
        lines: [LineDraft(name: "x", amountMinor: 2000, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 2000)]
    ))
    let candidate = Candidate(name: "麺屋 猪一", latitude: 35.0, longitude: 139.0, providerId: "p1", category: "餐饮")
    try store.setExpensePlace(expenseId: expenseA.id, candidate: candidate)
    try store.setExpensePlace(expenseId: expenseB.id, candidate: candidate)

    let pins = try store.writer.read { try LedgerStore.fetchMapPins($0, ledgerId: ledger.id) }
    #expect(pins.count == 1)
    let pin = try #require(pins.first)
    #expect(pin.expenseCount == 2)
    #expect(pin.dominantCategory == "餐饮")
    #expect(pin.total == Money(minor: 15000, currency: "CNY"))
    #expect(pin.expenses.allSatisfy { $0.payerNames == "innei" && $0.consumerCount == 1 })
}

@Test func ledgerRowsShowPlaceAndTotalsExcludeRepaymentsAcrossCurrencies() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Trip", currency: "JPY", myName: "Me")
    let friend = try store.addParticipant(ledgerId: ledger.id, name: "Friend")
    var locatedId: EntityID?
    for (currency, amount) in [("JPY", Int64(1000)), ("JPY", 2000), ("CNY", 500)] {
        let expense = try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: "Lunch", category: "餐饮", occurredAt: Date(), currency: currency,
            lines: [LineDraft(name: "Lunch", amountMinor: amount, consumers: [ConsumerDraft(me.id)])],
            payments: [PaymentDraft(me.id, amountMinor: amount)]
        ))
        if locatedId == nil {
            locatedId = expense.id
            try store.setExpensePlace(expenseId: expense.id, candidate: Candidate(name: "Cafe", latitude: 35, longitude: 139))
        }
    }
    try store.recordTransfer(ledgerId: ledger.id, from: me.id, to: friend.id, amount: Money(minor: 800, currency: "JPY"))
    let rows = try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    let located = try #require(rows.first { $0.id == locatedId })
    #expect(located.placeId != nil)
    #expect(located.placeName == "Cafe")
    #expect(located.category == "餐饮")
    #expect(rows.filter { $0.id != locatedId }.allSatisfy { $0.placeId == nil })
    #expect(LedgerRow.expenseTotals(rows) == [Money(minor: 500, currency: "CNY"), Money(minor: 3000, currency: "JPY")])
    try store.setExpensePlace(expenseId: located.id, candidate: nil)
    let updated = try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    #expect(updated.first { $0.id == located.id }?.placeId == nil)
}

@Test func gpsOnlyExpenseAppearsInListDetailAndMapUntilRemoved() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "GPS", currency: "JPY", myName: "Me")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "Lunch", occurredAt: Date(), currency: "JPY",
        location: Location(latitude: 35, longitude: 139, source: .device),
        lines: [LineDraft(name: "Lunch", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 100)]
    ))
    try store.writer.read { db throws -> Void in
        #expect(try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id).first?.placeId == expense.id)
        let detail = try #require(try LedgerStore.fetchExpenseDetail(db, expenseId: expense.id))
        let pin = try #require(try LedgerStore.fetchMapPins(db, ledgerId: ledger.id).first)
        #expect(detail.place?.id == pin.id)
        #expect(pin.place.latitude == 35 && pin.place.longitude == 139)
        #expect(pin.expenses.first?.expenseId == expense.id)
    }
    try store.setExpensePlace(expenseId: expense.id, candidate: Candidate(name: "Resolved cafe", latitude: 36, longitude: 140))
    let resolved = try store.writer.read { try LedgerStore.fetchMapPins($0, ledgerId: ledger.id) }
    #expect(resolved.count == 1)
    #expect(resolved.first?.place.name == "Resolved cafe")
    #expect(resolved.first?.place.latitude == 36)
    try store.setExpensePlace(expenseId: expense.id, candidate: nil)
    try store.writer.read { db throws -> Void in
        #expect(try LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id).first?.placeId == nil)
        #expect(try LedgerStore.fetchExpenseDetail(db, expenseId: expense.id)?.place == nil)
        #expect(try LedgerStore.fetchMapPins(db, ledgerId: ledger.id).isEmpty)
    }
}
