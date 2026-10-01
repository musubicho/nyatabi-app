import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func createExpensePersistsAggregateAndBalances() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Japan 2026", currency: "JPY", myName: "Innei")
    let a = try store.addParticipant(ledgerId: ledger.id, name: "A")
    let guest = try store.addParticipant(ledgerId: ledger.id, name: "Guest")

    try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "焼肉 弘", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "合計", amountMinor: 3000, consumers: [ConsumerDraft(me.id), ConsumerDraft(a.id), ConsumerDraft(guest.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 3000)]
    ))

    let activity = try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    #expect(activity.count == 1)
    #expect(activity[0].totalMinor == 3000)
    #expect(activity[0].payerNames == "Innei")
    #expect(activity[0].consumerCount == 3)

    let balances = try store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledger.id) }
    let net = Dictionary(uniqueKeysWithValues: balances.map { ($0.participantId, $0.netMinor) })
    #expect(net[me.id] ?? .min == 2000)
    #expect(net[a.id] ?? .min == -1000)
    #expect(net[guest.id] ?? .min == -1000)
    #expect(balances.reduce(0) { $0 + $1.netMinor } == 0)
}

@Test func failedValidationRollsBack() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "USD", myName: "Me")
    let outsider = EntityID()
    #expect(throws: DomainError.participantNotInLedger(outsider)) {
        try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: "x", occurredAt: Date(), currency: "USD",
            lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(outsider)])],
            payments: [PaymentDraft(me.id, amountMinor: 100)]
        ))
    }
    let count = try store.writer.read { try Expense.fetchCount($0) }
    #expect(count == 0)
}

@Test func expenseDetailShowsPaymentsSharesAndConversion() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", settlementCurrency: "CNY", myName: "Innei")
    let a = try store.addParticipant(ledgerId: ledger.id, name: "A")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "麺屋 猪一", occurredAt: Date(), currency: "JPY",
        lines: [
            LineDraft(name: "ラーメン", amountMinor: 2000, consumers: [ConsumerDraft(me.id), ConsumerDraft(a.id)]),
            LineDraft(name: "ビール", amountMinor: 700, consumers: [ConsumerDraft(a.id)]),
        ],
        payments: [PaymentDraft(me.id, amountMinor: 2700, method: "card")]
    ))
    try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.043")!], source: .manual)

    let detail = try #require(try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) })
    #expect(detail.total.minor == 2700)
    #expect(detail.lines.map(\.name) == ["ラーメン", "ビール"])
    #expect(detail.payments.map(\.participantName) == ["Innei"])
    #expect(detail.payments.first?.method == "card")
    #expect(detail.shares.map(\.participantName) == ["A", "Innei"])
    #expect(detail.shares.map(\.owedMinor) == [1700, 1000])
    #expect(detail.settled(2700) == Money(minor: 11610, currency: "CNY"))
}

@Test func newLedgerCanSplitSettleAndReopen() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "ledger.sqlite")
    let actor = EntityID()
    let ledgerId: EntityID
    let meId: EntityID
    let friendId: EntityID
    do {
        let store = try LedgerStore.onDisk(at: url, actorId: actor)
        #expect(throws: (any Error).self) {
            try store.createLedger(name: " \n", currency: "CNY", myName: "Me")
        }
        #expect(throws: (any Error).self) {
            try store.createLedger(name: "Trip", currency: "CNY", myName: " \n")
        }
        #expect(try store.writer.read { try Ledger.fetchCount($0) } == 0)
        let (ledger, me) = try store.createLedger(name: " Trip \n", currency: "CNY", myName: " Me ")
        #expect(ledger.name == "Trip")
        #expect(me.name == "Me")
        #expect(throws: (any Error).self) { try store.addParticipant(ledgerId: ledger.id, name: " \n") }
        let friend = try store.addParticipant(ledgerId: ledger.id, name: " Friend ")
        #expect(friend.name == "Friend")
        ledgerId = ledger.id
        meId = me.id
        friendId = friend.id
        try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: "Dinner", occurredAt: Date(), currency: "CNY",
            lines: [LineDraft(name: "Dinner", amountMinor: 10000, consumers: [ConsumerDraft(me.id), ConsumerDraft(friend.id)])],
            payments: [PaymentDraft(me.id, amountMinor: 10000)]
        ))
        let balances = try store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledger.id) }
        #expect(balances.first { $0.participantId == me.id }?.netMinor == 5000)
        #expect(balances.first { $0.participantId == friend.id }?.netMinor == -5000)
        try store.recordTransfer(ledgerId: ledger.id, from: friend.id, to: me.id, amount: Money(minor: 5000, currency: "CNY"))
    }
    let reopened = try LedgerStore.onDisk(at: url, actorId: actor)
    #expect(Set(try reopened.participants(ledgerId: ledgerId).map(\.id)) == [meId, friendId])
    try reopened.writer.read { db throws in
        #expect(try Ledger.fetchOne(db, key: ledgerId.description)?.defaultCurrency == "CNY")
        #expect(try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == actor.description).fetchOne(db)?.participantId == meId)
        #expect(try LedgerStore.fetchLedgerRows(db, ledgerId: ledgerId).count == 2)
        #expect(try LedgerStore.fetchBalances(db, ledgerId: ledgerId).allSatisfy { $0.netMinor == 0 })
    }
}

@Test func hasLiveLedgerCountsArchivedButNotDeleted() throws {
    let store = try LedgerStore.inMemory()
    #expect(try store.hasLiveLedger() == false)
    let (ledger, _) = try store.createLedger(name: "日常", type: "notebook", currency: "CNY", myName: "小林")
    #expect(try store.hasLiveLedger())
    try store.archiveLedger(id: ledger.id)
    #expect(try store.hasLiveLedger())
    try store.deleteLedger(id: ledger.id)
    #expect(try store.hasLiveLedger() == false)
}
