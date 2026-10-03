import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func integrityReportFlagsDriftAndUnbalancedJournal() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me")
    let friend = try store.addParticipant(ledgerId: ledger.id, name: "Friend")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "Ramen", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "Ramen", amountMinor: 2000, consumers: [ConsumerDraft(me.id), ConsumerDraft(friend.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 2000)]
    ))
    try store.recordTransfer(ledgerId: ledger.id, from: friend.id, to: me.id, amount: Money(minor: 1000, currency: "JPY"), occurredAt: Date())
    try store.setRates(ledgerId: ledger.id, ["USD": 150], source: .manual)

    let clean = try store.integrityReport()
    #expect(clean.sqlite.isEmpty && clean.foreignKeys == 0 && clean.unbalancedTransactions == 0)
    #expect(clean.syncDrift.isEmpty)

    try store.writer.write { db in
        try db.execute(sql: "UPDATE expense SET merchant = 'Udon' WHERE id = ?", arguments: [expense.id.description])
        try db.execute(sql: "UPDATE journalEntry SET amountMinor = amountMinor + 1 WHERE participantId = ? AND lineId IS NULL", arguments: [me.id.description])
    }
    let report = try store.integrityReport()
    #expect(report.syncDrift == ["expense \(expense.id)"])
    #expect(report.unbalancedTransactions == 2)
}
