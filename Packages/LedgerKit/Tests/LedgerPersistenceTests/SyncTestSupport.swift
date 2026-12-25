import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

private let syncTableOrder: [(String, String)] = [
    ("ledger", "id"), ("participant", "id"), ("member", "id"), ("expense", "id"), ("expenseLine", "id"),
    ("lineConsumer", "lineId, participantId"), ("expensePayment", "expenseId, participantId"),
    ("transfer", "id"), ("place", "id"), ("plan", "id"), ("planAlternative", "id"), ("expenseReimbursement", "id"), ("visit", "id"), ("receipt", "id"), ("exchangeRate", "ledgerId, currency"),
]

func syncState(_ store: LedgerStore) throws -> [String: [Row]] {
    try store.writer.read { db in
        var state: [String: [Row]] = [:]
        for (table, order) in syncTableOrder {
            state[table] = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY \(order)")
        }
        state["balances"] = try Row.fetchAll(db, sql: """
            SELECT t.ledgerId, e.participantId, e.currency, SUM(e.amountMinor) AS minor
            FROM journalEntry e JOIN journalTx t ON t.id = e.txId
            GROUP BY 1, 2, 3 HAVING minor != 0 ORDER BY 1, 2, 3
            """)
        return state
    }
}

func actions(_ store: LedgerStore) throws -> [SyncAction] {
    try store.writer.read { try SyncAction.order(Column("id")).fetchAll($0) }
}

func delivered(_ list: [SyncAction]) -> [SyncAction] {
    list.enumerated().map { index, action in
        var action = action
        action.serverSeq = Int64(index + 1)
        return action
    }
}

enum ReplicaError: Error { case unapplied([SyncEntity]) }

func replica(of store: LedgerStore) throws -> LedgerStore {
    let copy = try LedgerStore.inMemory()
    let deferred = try copy.applyRemote(delivered(try actions(store)))
    guard deferred.isEmpty else { throw ReplicaError.unapplied(deferred.map(\.entity)) }
    return copy
}

@discardableResult
func exerciseEveryWrite(_ store: LedgerStore) throws -> EntityID {
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", settlementCurrency: "CNY", members: ["neko"], myName: "innei")
    let momo = try store.addParticipant(ledgerId: ledger.id, name: "momo")
    let draft = ExpenseDraft(ledgerId: ledger.id, merchant: "晚饭", occurredAt: Date(), currency: "JPY",
                             lines: [LineDraft(name: "拉面", amountMinor: 4201, consumers: [ConsumerDraft(me.id), ConsumerDraft(momo.id, weight: 2)])],
                             payments: [PaymentDraft(me.id, amountMinor: 4201)])
    let dinner = try store.createExpense(draft)
    var edited = draft
    edited.merchant = "晚饭 2"
    edited.lines[0].amountMinor = 4500
    edited.payments[0] = PaymentDraft(momo.id, amountMinor: 4500)
    try store.updateExpense(id: dinner.id, edited, expectedVersion: dinner.version)
    let removed = try store.createExpense(draft)
    try store.deleteExpense(id: removed.id)
    let restored = try store.createExpense(draft)
    try store.deleteExpense(id: restored.id)
    try store.restoreExpense(id: restored.id)
    try store.setMyReimbursement(expenseId: dinner.id, amountMinor: 1000)
    try store.setExpensePlace(expenseId: dinner.id, candidate: Candidate(name: "Lawson", latitude: 26.2, longitude: 127.7, providerId: "p1"))
    try store.recordTransfer(ledgerId: ledger.id, from: momo.id, to: me.id, amount: Money(minor: 1000, currency: "JPY"))
    let undone = try store.recordTransfer(ledgerId: ledger.id, from: me.id, to: momo.id, amount: Money(minor: 300, currency: "JPY"))
    try store.deleteTransfer(id: undone.id)
    try store.setLedgerDates(id: ledger.id, startsOn: "2026-12-15", endsOn: "2026-12-22")
    try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")
    let hotel = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .lodging, title: "Gracery", startDate: "2026-12-15", startTime: "15:00", endDate: "2026-12-18", endTime: "11:00"))
    try store.updatePlan(id: hotel.id, hotel.draft.moved(to: "2026-12-16"))
    let booking = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "焼肉", startDate: "2026-12-16", startTime: "18:00"))
    try store.setPlanCanceled(id: booking.id, true)
    var rainy = hotel.draft
    rainy.title = "Hyatt"
    let backup = try store.addPlanAlternative(planId: hotel.id, rainy, place: nil, endPlace: nil)
    try store.updatePlanAlternative(id: backup.id, rainy, place: Candidate(name: "Hyatt Naha", latitude: 26.21, longitude: 127.68, providerId: "p3"), endPlace: nil)
    let idea = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "teamLab"))
    try store.deletePlan(id: idea.id)
    try store.recordVisit(VisitDraft(ledgerId: ledger.id, countryCode: "JP", region: "沖縄県", city: "那覇市", latitude: 26.21, longitude: 127.68, arrivedAt: Date(), timeZone: "Asia/Tokyo"))
    try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.047")!], source: .manual)
    try store.setSettlementCurrency(ledgerId: ledger.id, currency: "USD")
    try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.0067")!], source: .fetched, asOf: "2026-09-28")
    try store.archiveLedger(id: ledger.id)
    try store.unarchiveLedger(id: ledger.id)
    try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let conversation = try store.openConversation(ledgerId: ledger.id)
    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"布丁","amount":"1800","currency":"JPY","payer":"innei"}"#)
    let proposal = try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) }!
    try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: Candidate(name: "Blue Seal", latitude: 26.3, longitude: 127.8, providerId: "p2"))
    let (gone, _) = try store.createLedger(name: "聚餐", currency: "CNY", myName: "innei")
    try store.deleteLedger(id: gone.id)
    return ledger.id
}
