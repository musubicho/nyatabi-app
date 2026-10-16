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
}

private func fixture() throws -> Fixture {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", members: ["阿林"], myName: "小雨")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    return Fixture(store: store, ledger: ledger, receipt: receipt)
}

private func status(_ fixture: Fixture) throws -> ReceiptStatus {
    try #require(try fixture.store.writer.read { try LedgerStore.receipts($0, ledgerId: fixture.ledger.id).first { $0.receipt.id == fixture.receipt.id } })
}

private func read(_ fixture: Fixture, draft: String = lunch) throws {
    try fixture.store.beginReceiptReading(id: fixture.receipt.id)
    try fixture.store.finishReceiptReading(id: fixture.receipt.id, draft: draft)
}

@Test func aNewReceiptWaitsToBeReadAndLeavesNoTraceInTheChat() throws {
    let fixture = try fixture()
    #expect(try status(fixture).reading == nil)
    #expect(try status(fixture).title == "Waiting to be read")

    try fixture.store.beginReceiptReading(id: fixture.receipt.id, note: "啤酒是我的")
    #expect(try status(fixture).title == "Reading…")
    #expect(try status(fixture).reading?.note == "啤酒是我的")
    #expect(throws: AgentStoreError.busy(.receiptReading)) { try fixture.store.beginReceiptReading(id: fixture.receipt.id) }

    try fixture.store.finishReceiptReading(id: fixture.receipt.id, draft: lunch)
    #expect(try status(fixture).hasProposal)
    #expect(try status(fixture).reading?.draft == lunch)
    #expect(try status(fixture).title == "Read and waiting for you to confirm")
    #expect(try fixture.store.writer.read { try Message.fetchCount($0) + AgentRunRecord.fetchCount($0) + Conversation.fetchCount($0) } == 0)
}

@Test func aReadingThatFailsCanBeStartedAgainAndKeepsItsNote() throws {
    let fixture = try fixture()
    try fixture.store.beginReceiptReading(id: fixture.receipt.id, note: "两个人")
    try fixture.store.failReceiptReading(id: fixture.receipt.id, error: nil, reply: "这不是小票")
    #expect(try status(fixture).title == "Couldn't read it")
    #expect(try status(fixture).failureDetail == "这不是小票")
    #expect(try status(fixture).reading?.note == "两个人")

    try fixture.store.beginReceiptReading(id: fixture.receipt.id, note: "两个人")
    #expect(try status(fixture).reading?.status == .running)
    #expect(try status(fixture).reading?.reply == nil)
    try fixture.store.finishReceiptReading(id: fixture.receipt.id, draft: "{not json")
    #expect(try status(fixture).reading?.status == .failed)
    #expect(!(try status(fixture).hasProposal))
}

@Test func aLateResultNeverOverwritesAReadingThatAlreadySettled() throws {
    let fixture = try fixture()
    try read(fixture)
    try fixture.store.failReceiptReading(id: fixture.receipt.id, error: "aborted")
    try fixture.store.finishReceiptReading(id: fixture.receipt.id, draft: #"{"merchant":"x","amount":"1","currency":"CNY","payer":"小雨"}"#)
    #expect(try status(fixture).reading?.draft == lunch)
    try fixture.store.finishReceiptReading(id: EntityID(), draft: lunch)
}

@Test func aReadingInFlightWhenTheAppClosesComesBackInterruptedWithItsPhoto() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let actor = EntityID(), url = directory.appendingPathComponent("ledger.sqlite")
    var store = try LedgerStore.onDisk(at: url, actorId: actor)
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "me")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data("original".utf8), image: Data("model".utf8))
    try store.beginReceiptReading(id: receipt.id)

    store = try LedgerStore.onDisk(at: url, actorId: actor)
    let reopened = try #require(try store.writer.read { try LedgerStore.receipts($0, ledgerId: ledger.id).first })
    #expect(reopened.reading?.status == .failed && reopened.failureDetail == "Reading was interrupted")
    #expect(try store.receiptImage(id: receipt.id) == Data("original".utf8))
    try store.beginReceiptReading(id: receipt.id)
    #expect(try store.writer.read { try LedgerStore.receiptReading($0, receiptId: receipt.id)?.status } == .running)
}

@Test func onlyAnOpenReceiptWithItsPhotoCanBeRead() throws {
    let fixture = try fixture()
    try fixture.store.forgetReceiptFiles(id: fixture.receipt.id)
    #expect(throws: AgentStoreError.invalidMessage(.receiptNotReadable)) { try fixture.store.beginReceiptReading(id: fixture.receipt.id) }
    let other = try fixture.store.saveReceipt(ledgerId: fixture.ledger.id, original: Data([3]), image: Data([4]))
    try fixture.store.dismissReceipt(id: other.id)
    #expect(throws: AgentStoreError.invalidMessage(.receiptNotReadable)) { try fixture.store.beginReceiptReading(id: other.id) }
    #expect(throws: AgentStoreError.invalidMessage(.receiptNotReadable)) { try fixture.store.beginReceiptReading(id: EntityID()) }
    #expect(throws: AgentStoreError.invalidMessage(.receiptPages)) {
        try fixture.store.saveReceipt(ledgerId: fixture.ledger.id, pages: Array(repeating: ReceiptPage(original: Data([1]), image: Data([2])), count: ReceiptPage.limit + 1))
    }
}

@Test func acceptingTheReadingRecordsTheExpenseClosesTheReceiptAndCannotBookTwice() throws {
    let fixture = try fixture()
    #expect(throws: ProposalError.notPending(.receiptReadingNotReady)) { try fixture.store.acceptReceiptReading(receiptId: fixture.receipt.id) }
    try read(fixture)

    let expense = try fixture.store.acceptReceiptReading(receiptId: fixture.receipt.id)
    #expect(expense.merchant == "小馆 7 号店" && expense.placeQuery?.contains("小馆 7 号店") == true)
    #expect(try fixture.store.expenseReceipts(expenseId: expense.id).map(\.id) == [fixture.receipt.id])
    #expect(try status(fixture).reading == nil && status(fixture).title == "Recorded")
    #expect(try fixture.store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } == 0)
    #expect(try fixture.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(DISTINCT participantId) FROM lineConsumer") } == 2)

    #expect(throws: ProposalError.notPending(.receiptReadingNotReady)) { try fixture.store.acceptReceiptReading(receiptId: fixture.receipt.id) }
    #expect(throws: AgentStoreError.invalidMessage(.receiptNotReadable)) { try fixture.store.beginReceiptReading(id: fixture.receipt.id) }
    #expect(try fixture.store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func savingTheEditedFormKeepsThePlaceTheReadingFoundAndClearsIt() throws {
    let fixture = try fixture()
    try read(fixture)
    let participants = try fixture.store.participants(ledgerId: fixture.ledger.id)
    var draft = try ExpenseProposal.decode(lunch).draft(ledgerId: fixture.ledger.id, participants: participants)
    draft.lines[0].consumers = [ConsumerDraft(participants[0].id)]

    let expense = try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id)
    #expect(expense.placeQuery?.contains("小馆 7 号店") == true)
    #expect(try status(fixture).receipt.expenseId == expense.id && status(fixture).reading == nil)
    #expect(throws: ProposalError.notPending(.receiptProcessed)) { try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id) }
    #expect(try fixture.store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func savingTheFormForAReceiptThatWasNeverReadStillClosesIt() throws {
    let fixture = try fixture()
    let me = try #require(try fixture.store.participants(ledgerId: fixture.ledger.id).first)
    let draft = ExpenseDraft(ledgerId: fixture.ledger.id, merchant: "便利店", occurredAt: Date(), currency: "CNY",
                             lines: [LineDraft(name: "便利店", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])],
                             payments: [PaymentDraft(me.id, amountMinor: 1200)])
    try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id)
    #expect(try fixture.store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } == 0)
}

@Test func aReceiptScannedInsideTheFormKeepsThePlaceItWasGiven() throws {
    let fixture = try fixture()
    let me = try #require(try fixture.store.participants(ledgerId: fixture.ledger.id).first)
    let draft = ExpenseDraft(ledgerId: fixture.ledger.id, merchant: "便利店", occurredAt: Date(), currency: "CNY",
                             lines: [LineDraft(name: "便利店", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])],
                             payments: [PaymentDraft(me.id, amountMinor: 1200)])
    let expense = try fixture.store.saveReceiptExpense(draft, receiptId: fixture.receipt.id, place: PlaceHint(name: "全家", branch: "那霸店"))
    #expect(expense.placeQuery?.contains("那霸店") == true)
    #expect(try fixture.store.expenseReceipts(expenseId: expense.id).map(\.id) == [fixture.receipt.id])
}

@Test func aFailedReadingExplainsItselfBriefly() throws {
    let fixture = try fixture()
    func detail(_ error: String?, reply: String? = "看不清这张图") throws -> String? {
        try fixture.store.beginReceiptReading(id: fixture.receipt.id)
        try fixture.store.failReceiptReading(id: fixture.receipt.id, error: error, reply: reply)
        return try status(fixture).failureDetail
    }
    #expect(try detail("interrupted") == "Reading was interrupted")
    #expect(try detail("aborted") == "Reading stopped")
    #expect(try detail("The Internet connection appears to be offline.") == "No internet connection. Check your connection and try again.")
    #expect(try detail("relay unavailable") == "AI is temporarily unavailable")
    #expect(try detail("serverNoResponse") == "Can't reach the server. Try again later.")
    #expect(try detail("quotaExceeded") == "Not enough AI points")
    #expect(try detail("TypeError: x is undefined") == "看不清这张图")
    #expect(try detail(nil) == "看不清这张图")
    #expect(try detail("TypeError: x is undefined", reply: nil) == nil)
}

@Test func discardingAReceiptClosesItOnEveryDeviceAndUndoReopensItWithItsReading() throws {
    let fixture = try fixture()
    try read(fixture)
    let peer = try replica(of: fixture.store)
    func open(_ store: LedgerStore) throws -> Int { try store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: fixture.ledger.id) } }

    try fixture.store.dismissReceipt(id: fixture.receipt.id)
    #expect(try open(fixture.store) == 0)
    #expect(throws: ProposalError.notPending(.receiptReadingNotReady)) { try fixture.store.acceptReceiptReading(receiptId: fixture.receipt.id) }
    #expect(try peer.applyRemote(delivered(try actions(fixture.store))).isEmpty)
    #expect(try open(peer) == 0)

    try fixture.store.restoreReceipt(id: fixture.receipt.id)
    #expect(try open(fixture.store) == 1 && status(fixture).hasProposal)
    _ = try peer.applyRemote(delivered(try actions(fixture.store)))
    #expect(try open(peer) == 1)
    #expect(try peer.writer.read { try LedgerStore.receiptReading($0, receiptId: fixture.receipt.id) } == nil)
}
