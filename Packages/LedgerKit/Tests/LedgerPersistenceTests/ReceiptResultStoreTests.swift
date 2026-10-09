import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let lunch = #"{"merchant":"小馆 7 号店","amount":"138","currency":"CNY","payer":"小雨","place":{"name":"小馆 7 号店"}}"#

private struct Fixture {
    let store: LedgerStore
    let ledger: Ledger
    let receipt: Receipt
    let conversation: Conversation
    let runId: EntityID
}

private func fixture() throws -> Fixture {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", members: ["阿林"], myName: "小雨")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "记这张小票", receiptId: receipt.id)
    return Fixture(store: store, ledger: ledger, receipt: receipt, conversation: conversation, runId: run.run.id)
}

@discardableResult
private func card(_ fixture: Fixture, kind: MessageKind = .proposal, payload: String = lunch) throws -> Message {
    try fixture.store.appendProposal(conversationId: fixture.conversation.id, payload: payload)
    return try fixture.store.writer.write { db in
        let latest = try #require(try Message.filter(Column("kind") == "proposal" && Column("agentRunId") == nil).fetchOne(db))
        try db.execute(sql: "UPDATE message SET kind = ?, agentRunId = ? WHERE id = ?",
                       arguments: [kind.rawValue, fixture.runId.description, latest.id.description])
        return try #require(try Message.fetchOne(db, key: latest.id.description))
    }
}

private func proposal(_ fixture: Fixture) throws -> Message? {
    try fixture.store.writer.read { try LedgerStore.receiptProposal($0, receiptId: fixture.receipt.id) }
}

@Test func aReceiptWithoutACardHasNoProposal() throws {
    let fixture = try fixture()
    #expect(try proposal(fixture) == nil)
    #expect(try fixture.store.writer.read { try LedgerStore.receipts($0, ledgerId: fixture.ledger.id).first?.hasProposal } == false)
}

@Test func aPendingCardIsTheReceiptsProposalUntilItIsAccepted() throws {
    let fixture = try fixture()
    let pending = try card(fixture)
    #expect(try proposal(fixture)?.id == pending.id)
    #expect(try fixture.store.writer.read { try LedgerStore.receipts($0, ledgerId: fixture.ledger.id).first?.hasProposal } == true)

    try fixture.store.acceptProposal(messageId: pending.id, ledgerId: fixture.ledger.id)
    #expect(try proposal(fixture) == nil)
}

@Test func theNewestOfSeveralPendingCardsIsShownAndOtherCardKindsAreIgnored() throws {
    let fixture = try fixture()
    let older = try card(fixture)
    let newer = try card(fixture, kind: .booking, payload: #"{"booking":{"kind":"flight","title":"MM123","startDate":"2026-11-01"}}"#)
    _ = try card(fixture, kind: .planProposal, payload: #"{"plans":[]}"#)
    #expect(older.createdAt <= newer.createdAt)
    #expect(try proposal(fixture)?.id == newer.id)
    try fixture.store.dismissProposal(messageId: newer.id)
    #expect(try proposal(fixture)?.id == older.id)
}

@Test func savingTheFormRecordsTheExpenseClosesTheReceiptAndAcceptsTheCardTogether() throws {
    let fixture = try fixture()
    let pending = try card(fixture)
    let participants = try fixture.store.participants(ledgerId: fixture.ledger.id)
    var draft = try ExpenseProposal.decode(lunch).draft(ledgerId: fixture.ledger.id, participants: participants)
    draft.lines[0].consumers = [ConsumerDraft(participants[0].id)]

    let accepted = try #require(try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id, cardId: pending.id))
    #expect(accepted.id == pending.id && accepted.proposalState == .accepted)
    let (expense, receipt, stored) = try fixture.store.writer.read { db in
        (try Expense.fetchOne(db), try Receipt.fetchOne(db, key: fixture.receipt.id.description), try Message.fetchOne(db, key: pending.id.description))
    }
    #expect(expense?.merchant == "小馆 7 号店" && expense?.placeQuery?.contains("小馆 7 号店") == true)
    #expect(receipt?.expenseId == expense?.id)
    #expect(stored?.proposalState == .accepted && stored?.expenseId == expense?.id)
    #expect(try proposal(fixture) == nil)

    #expect(throws: ProposalError.notPending) { try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id, cardId: pending.id) }
    #expect(try fixture.store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func savingTheFormForAReceiptWithoutACardStillClosesTheReceipt() throws {
    let fixture = try fixture()
    let me = try #require(try fixture.store.participants(ledgerId: fixture.ledger.id).first)
    let draft = ExpenseDraft(ledgerId: fixture.ledger.id, merchant: "便利店", occurredAt: Date(), currency: "CNY",
                             lines: [LineDraft(name: "便利店", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])],
                             payments: [PaymentDraft(me.id, amountMinor: 1200)])
    #expect(try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id) == nil)
    #expect(try fixture.store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } == 0)
}

@Test func savingTheFormRefusesWhenItsCardIsNoLongerPendingEvenIfANewerOneIs() throws {
    let fixture = try fixture()
    let older = try card(fixture)
    let participants = try fixture.store.participants(ledgerId: fixture.ledger.id)
    let draft = try ExpenseProposal.decode(lunch).draft(ledgerId: fixture.ledger.id, participants: participants)
    try fixture.store.dismissProposal(messageId: older.id)
    let newer = try card(fixture)
    #expect(throws: ProposalError.notPending) { try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id, cardId: older.id) }
    #expect(try fixture.store.writer.read { try Expense.fetchCount($0) } == 0)
    #expect(try fixture.store.writer.read { try Message.fetchOne($0, key: newer.id.description)?.proposalState } == .pending)
    #expect(try fixture.store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } == 1)
}

@Test func aFailedRunExplainsItselfBriefly() throws {
    let fixture = try fixture()
    func detail(_ status: String, _ error: String?, reply: String? = "看不清这张图") throws -> String? {
        try fixture.store.writer.write { db in
            try db.execute(sql: "UPDATE agentRun SET status = ?, error = ? WHERE id = ?", arguments: [status, error, fixture.runId.description])
            return try LedgerStore.receipts(db, ledgerId: fixture.ledger.id).first?.failureDetail(reply: reply)
        }
    }
    #expect(try detail("failed", "interrupted") == "Reading was interrupted")
    #expect(try detail("aborted", nil) == "Reading stopped")
    #expect(try detail("failed", "The Internet connection appears to be offline.") == "No internet connection. Check your connection and try again.")
    #expect(try detail("failed", "relay unavailable") == "AI is temporarily unavailable")
    #expect(try detail("failed", "serverNoResponse") == "Can't reach the server. Try again later.")
    #expect(try detail("failed", "Connection error.") == "Can't reach the server. Try again later.")
    #expect(try detail("failed", "quotaExceeded") == "This month's free AI quota is used up")
    #expect(try detail("failed", "TypeError: x is undefined") == "看不清这张图")
    #expect(try detail("complete", nil) == "看不清这张图")
}

@Test func discardingAReceiptClosesItOnEveryDeviceAndUndoReopensIt() throws {
    let fixture = try fixture()
    let peer = try replica(of: fixture.store)
    func open(_ store: LedgerStore) throws -> Int { try store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } }

    try fixture.store.dismissReceipt(id: fixture.receipt.id)
    #expect(try open(fixture.store) == 0)
    #expect(try fixture.store.harnessPendingReceiptIds(conversationId: fixture.conversation.id.description).isEmpty)
    #expect(try peer.applyRemote(delivered(try actions(fixture.store))).isEmpty)
    #expect(try open(peer) == 0)

    try fixture.store.restoreReceipt(id: fixture.receipt.id)
    #expect(try open(fixture.store) == 1)
    _ = try peer.applyRemote(delivered(try actions(fixture.store)))
    #expect(try open(peer) == 1)
}
