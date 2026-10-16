import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func encode(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

private func call(_ store: LedgerStore, conversation: EntityID, tool: String, args: [String: Any], target: EntityID? = nil) throws -> AgentToolExecution {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "go")
    let assistant: [String: Any] = [
        "role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
        "content": [["type": "toolCall", "id": "call-0", "name": tool, "arguments": args]],
        "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                  "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]],
    ]
    let id = prepared.run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: id, payload: try encode(assistant))
    let kind: MessageKind = tool == "propose_ledger" ? .ledgerProposal : tool == "propose_repayment" ? .repayment : .proposal
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: id, toolCallId: "call-0",
                                              name: tool, arguments: try encode(args), outcome: .accepted(kind, targetLedgerId: target))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: execution.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    return execution
}

private struct World {
    let store: LedgerStore
    let okinawa: Ledger
    let osaka: Ledger
    let home: Conversation

    init(pro: Bool = false) throws {
        store = try LedgerStore.inMemory()
        if pro { try store.setBillingAccess(proExpiresAt: .distantFuture) }
        try store.setProfileName("innei")
        okinawa = try store.createLedger(name: "冲绳", currency: "JPY", members: ["百合"]).ledger
        osaka = try store.createLedger(name: "大阪", currency: "JPY").ledger
        home = try store.openConversation(scope: .home)
    }

    func message(_ id: EntityID?) throws -> Message {
        let id = try #require(id)
        return try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
    }
}

private var ramen: [String: Any] { ["merchant": "拉面", "amount": "1800", "currency": "JPY", "payer": "innei", "consumers": ["innei", "百合"], "ledger": "冲绳"] }

@Test func homeExpenseCardAcceptsIntoItsTargetLedger() throws {
    let w = try World()
    let execution = try call(w.store, conversation: w.home.id, tool: "propose_expense", args: ramen, target: w.okinawa.id)
    #expect(!execution.isError)
    let card = try w.message(execution.proposalId)
    #expect(card.kind == .proposal && card.targetLedgerId == w.okinawa.id)
    let expense = try w.store.acceptProposal(messageId: card.id, ledgerId: w.okinawa.id)
    #expect(expense.ledgerId == w.okinawa.id)
}

@Test func acceptingLedgerProposalCreatesLedgerOnceWithReference() throws {
    let w = try World(pro: true)
    let proposal: [String: Any] = ["name": "京都 2026.11", "note": "赏枫", "currency": "JPY", "settlementCurrency": "CNY",
                                   "members": ["百合", "阿猫"], "startsOn": "2026-11-20", "endsOn": "2026-11-23"]
    let execution = try call(w.store, conversation: w.home.id, tool: "propose_ledger", args: proposal)
    let ledger = try w.store.acceptLedgerProposal(messageId: #require(execution.proposalId))
    #expect(ledger.name == "京都 2026.11" && ledger.note == "赏枫" && ledger.settlementCurrency == "CNY" && ledger.startsOn == "2026-11-20")
    #expect(Set(try w.store.participants(ledgerId: ledger.id).map(\.name)) == ["innei", "百合", "阿猫"])
    let card = try w.message(execution.proposalId)
    #expect(card.proposalState == .accepted && card.targetLedgerId == ledger.id)
    let conversation = try w.store.openConversation(scope: .ledger(ledger.id))
    #expect(conversation.referenceConversationId == w.home.id && conversation.referenceUntil != nil)
    #expect(throws: ProposalError.notPending(.ledgerProposalCard)) { try w.store.acceptLedgerProposal(messageId: #require(execution.proposalId)) }
}

@Test func acceptingTripProposalSetsItsTimeZoneAndUnbookedStays() throws {
    let w = try World(pro: true)
    let proposal: [String: Any] = ["name": "冲绳 2027", "currency": "JPY", "members": ["百合"], "startsOn": "2027-01-08", "endsOn": "2027-01-12",
                                   "timeZone": "Asia/Tokyo",
                                   "stays": [["area": "那霸", "checkIn": "2027-01-08", "checkOut": "2027-01-10"], ["area": "恩纳", "checkIn": "2027-01-10", "checkOut": "2027-01-12"]]]
    let execution = try call(w.store, conversation: w.home.id, tool: "propose_ledger", args: proposal)
    let ledger = try w.store.acceptLedgerProposal(messageId: #require(execution.proposalId))
    #expect(ledger.timeZone == "Asia/Tokyo")
    let plans = try w.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }.sorted { ($0.startDate ?? "") < ($1.startDate ?? "") }
    #expect(plans.map(\.title) == ["那霸", "恩纳"])
    #expect(plans.allSatisfy { $0.kind == .lodging && $0.placeId == nil && $0.confirmation == nil && $0.startTime == nil })
    #expect(plans.map(\.startDate) == ["2027-01-08", "2027-01-10"] && plans.map(\.endDate) == ["2027-01-10", "2027-01-12"])
}

@Test func acceptingLedgerProposalWithoutIdentityNeedsAName() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let execution = try call(store, conversation: home.id, tool: "propose_ledger", args: ["name": "冲绳", "currency": "JPY", "members": ["百合"], "myName": "innei"])
    _ = try store.acceptLedgerProposal(messageId: #require(execution.proposalId))
    #expect(try store.profile()?.displayName == "innei")

    let bare = try LedgerStore.inMemory()
    let bareHome = try bare.openConversation(scope: .home)
    let second = try call(bare, conversation: bareHome.id, tool: "propose_ledger", args: ["name": "冲绳", "currency": "JPY", "members": []])
    #expect(throws: LedgerInputError.unknownMe) { try bare.acceptLedgerProposal(messageId: #require(second.proposalId)) }
    _ = try bare.acceptLedgerProposal(messageId: #require(second.proposalId), myName: "百合")
    #expect(try bare.profile()?.displayName == "百合")
}

@Test func homeCardTargetCanChangeButMustStayValid() throws {
    let w = try World()
    let execution = try call(w.store, conversation: w.home.id, tool: "propose_expense", args: ramen, target: w.okinawa.id)
    let id = try #require(execution.proposalId)
    try w.store.setProposalTarget(messageId: id, ledgerId: w.osaka.id)
    #expect(try w.message(id).targetLedgerId == w.osaka.id)
    #expect(throws: ProposalError.unknownMember("百合")) { try w.store.acceptProposal(messageId: id, ledgerId: w.osaka.id) }
    try w.store.setProposalTarget(messageId: id, ledgerId: w.okinawa.id)
    try w.store.archiveLedger(id: w.okinawa.id)
    #expect(throws: ProposalError.ledgerUnavailable(.inactiveLedger)) { try w.store.acceptProposal(messageId: id, ledgerId: w.okinawa.id) }
    #expect(throws: ProposalError.ledgerUnavailable(.inactiveLedger)) { try w.store.setProposalTarget(messageId: id, ledgerId: w.okinawa.id) }
}

@Test func storedProfileWinsOverModelSuppliedName() throws {
    let w = try World(pro: true)
    let execution = try call(w.store, conversation: w.home.id, tool: "propose_ledger", args: ["name": "京都", "currency": "JPY", "members": ["百合"], "myName": "我"])
    let ledger = try w.store.acceptLedgerProposal(messageId: #require(execution.proposalId))
    #expect(Set(try w.store.participants(ledgerId: ledger.id).map(\.name)) == ["innei", "百合"])
}

@Test func resumedRunNeverTurnsUnknownToolsIntoCards() throws {
    let w = try World()
    let chat = try w.store.openConversation(scope: .ledger(w.okinawa.id))
    let prepared = try w.store.beginAgentRun(conversationId: chat.id, text: "go")
    let args: [String: Any] = ["merchant": "拉面", "amount": "1800", "currency": "JPY", "payer": "innei"]
    let assistant: [String: Any] = [
        "role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
        "content": [["type": "toolCall", "id": "call-0", "name": "delete_everything", "arguments": args]],
        "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                  "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]],
    ]
    try w.store.checkpointAgentMessage(conversationId: chat.id, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: try encode(assistant))
    try w.store.finishAgentRun(conversationId: chat.id, runId: prepared.run.id, status: .failed, error: "boom")
    let resumed = try #require(try w.store.resumeAgentRun(runId: prepared.run.id))
    #expect(throws: AgentStoreError.identityConflict) {
        try w.store.commitAgentTool(conversationId: chat.id, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                    toolCallId: "call-0", name: "delete_everything", arguments: try encode(args),
                                    outcome: .accepted(.proposal, targetLedgerId: nil), recoveredRunId: resumed.run.id)
    }
    let rejected = try w.store.commitAgentTool(conversationId: chat.id, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                               toolCallId: "call-0", name: "delete_everything", arguments: try encode(args),
                                               outcome: .rejected("卡片内容无法解析"), recoveredRunId: resumed.run.id)
    #expect(rejected.isError && rejected.proposalId == nil)
    let cards = try w.store.writer.read { try Message.filter(Column("conversationId") == chat.id.description && Column("kind") != "text").fetchCount($0) }
    #expect(cards == 0)
}

@Test func newLedgerCardSupersedesPendingOne() throws {
    let w = try World()
    let first = try call(w.store, conversation: w.home.id, tool: "propose_ledger", args: ["name": "京都", "currency": "JPY", "members": ["百合"]])
    #expect(try w.message(first.proposalId).proposalState == .pending)
    let second = try call(w.store, conversation: w.home.id, tool: "propose_ledger", args: ["name": "京都", "currency": "JPY", "members": ["百合", "阿猫"]])
    #expect(try w.message(first.proposalId).proposalState == .dismissed)
    #expect(try w.message(second.proposalId).proposalState == .pending)
}
