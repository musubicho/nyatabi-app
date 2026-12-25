import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

private func assistant(tool: String, args: String) throws -> String {
    let arguments = try JSONSerialization.jsonObject(with: Data(args.utf8))
    return try json(["role": "assistant", "content": [["type": "toolCall", "id": "call-0", "name": tool, "arguments": arguments]],
                     "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

// 09:05 coffee near Namba (two places), 15:20 dessert in Shinsaibashi (no place found).
private let start = 1_798_157_100_000.0
private let backfillCard = #"""
{"currency":"JPY","recorded":[{"amount":"2400","currency":"JPY","end":1798165500000,"merchant":"一兰拉面","start":1798162200000}],"stays":[{"area":"难波","end":1798159200000,"places":[{"category":"drinks","distanceM":20,"latitude":34.665,"longitude":135.5,"name":"丸福咖啡店","placeId":"A"},{"distanceM":60,"latitude":34.6652,"longitude":135.5003,"name":"Doutor","placeId":"B"}],"start":1798157100000},{"area":"心斋桥","end":1798185300000,"places":[],"start":1798183200000}]}
"""#

@Suite struct ExpenseBackfillTests {
    struct Trip {
        var store: LedgerStore
        var ledger: EntityID
        var conversation: EntityID
        var me: Participant
    }

    func trip() throws -> Trip {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "大阪", currency: "JPY", members: ["小王"], myName: "喵")
        return Trip(store: store, ledger: ledger.id, conversation: try store.openConversation(ledgerId: ledger.id).id, me: me)
    }

    // The card comes from the tool, not the model: the arguments are only the time range.
    func backfillTurn(_ trip: Trip, tool: String = "propose_backfill") throws -> EntityID {
        let args = #"{"from":"2026-12-25T00:00","to":"2026-12-25T21:00"}"#
        let run = try trip.store.beginAgentRun(conversationId: trip.conversation, text: "按足迹把今天没记的补上").run.id
        try trip.store.checkpointAgentMessage(conversationId: trip.conversation, runId: run, id: "\(run):1", payload: assistant(tool: tool, args: args))
        let outcome = try LedgerStore.toolOutcome(["text": #"{"stays":2}"#, "card": backfillCard, "cardKind": "expenseBackfill"])
        let execution = try trip.store.commitAgentTool(conversationId: trip.conversation, runId: run, assistantMessageId: "\(run):1", toolCallId: "call-0",
                                                       name: tool, arguments: args, outcome: outcome)
        return try #require(execution.proposalId)
    }

    func live(_ trip: Trip) throws -> [Expense] {
        try trip.store.writer.read { try Expense.filter(Column("ledgerId") == trip.ledger.description && Column("deletedAt") == nil).order(Column("occurredAt")).fetchAll($0) }
    }

    @Test func theToolsCardBecomesAPendingBackfillCard() throws {
        let trip = try trip()
        let id = try backfillTurn(trip)
        let card = try trip.store.expenseBackfill(messageId: id)
        #expect(card.state == .pending && card.proposal.stays.count == 2 && card.proposal.recorded.first?.merchant == "一兰拉面")
        #expect(throws: AgentStoreError.self) { _ = try backfillTurn(try self.trip(), tool: "query_expenses") }
    }

    @Test func filledRowsBecomeSpendsIPaidForEveryoneAtTheChosenPlace() throws {
        let trip = try trip()
        let id = try backfillTurn(trip)
        try trip.store.acceptExpenseBackfill(messageId: id, ledgerId: trip.ledger, entries: [
            ExpenseBackfillEntry(stay: 0, place: 0, amount: "680"), ExpenseBackfillEntry(stay: 1, place: nil, amount: "1,200"),
        ])
        let spends = try live(trip)
        #expect(spends.map(\.merchant) == ["丸福咖啡店", "心斋桥"])
        #expect(spends.map(\.category) == ["drinks", "other"])
        #expect(spends[0].occurredAt == Date(timeIntervalSince1970: start / 1000) && spends[0].placeId != nil && spends[1].placeId == nil)
        let draft = try trip.store.editableExpense(id: spends[1].id).draft
        #expect(draft.totalMinor == 1200 && draft.payments.map(\.participantId) == [trip.me.id] && draft.lines[0].consumers.count == 2)
        #expect(try trip.store.expenseBackfill(messageId: id).proposal.outcome?.created.count == 2)
    }

    @Test func aBadAmountRecordsNothing() throws {
        let trip = try trip()
        let id = try backfillTurn(trip)
        #expect(throws: ProposalError.self) {
            try trip.store.acceptExpenseBackfill(messageId: id, ledgerId: trip.ledger, entries: [
                ExpenseBackfillEntry(stay: 0, place: 0, amount: "680"), ExpenseBackfillEntry(stay: 1, place: nil, amount: "0"),
            ])
        }
        #expect(try live(trip).isEmpty && trip.store.expenseBackfill(messageId: id).state == .pending)
    }

    @Test func undoDeletesWhatTheCardRecordedUnlessItChangedSince() throws {
        let trip = try trip()
        let id = try backfillTurn(trip)
        try trip.store.acceptExpenseBackfill(messageId: id, ledgerId: trip.ledger, entries: [
            ExpenseBackfillEntry(stay: 0, place: 1, amount: "450"), ExpenseBackfillEntry(stay: 1, place: nil, amount: "900"),
        ])
        let edited = try live(trip)[1]
        let editable = try trip.store.editableExpense(id: edited.id)
        var draft = editable.draft
        draft.note = "Pablo cheesecake"
        try trip.store.updateExpense(id: edited.id, draft, expectedVersion: editable.version)
        let card = try trip.store.undoExpenseBackfill(messageId: id)
        #expect(card.proposal.outcome?.undone == true && card.proposal.outcome?.undoSkipped == [1])
        #expect(try live(trip).map(\.id) == [edited.id])
    }
}
