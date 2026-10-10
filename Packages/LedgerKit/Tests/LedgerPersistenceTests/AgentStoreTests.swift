import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let proposalArgs = #"{"merchant":"晚饭","amount":"12.50","currency":"USD","payer":"me"}"#
private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}
private func object(_ text: String) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
}
private func assistant(_ args: [String] = [], text: String = "", stop: String = "toolUse", tool: String = "propose_expense") throws -> String {
    var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
    content += try args.enumerated().map { ["type": "toolCall", "id": "call-\($0.offset)", "name": tool, "arguments": try object($0.element)] }
    return try json(["role": "assistant", "content": content, "api": "openai-completions", "provider": "openai", "model": "fixture",
                     "stopReason": stop, "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}
private func setup(_ store: LedgerStore) throws -> (EntityID, EntityID, PreparedAgentRun) {
    let (ledger, _) = try store.createLedger(name: "Test", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let prepared = try store.beginAgentRun(conversationId: conversation.id, text: "晚饭 12.50")
    return (ledger.id, conversation.id, prepared)
}
private func tool(_ store: LedgerStore, _ prepared: PreparedAgentRun, index: Int = 0, args: String = proposalArgs, name: String = "propose_expense",
                  rejection: String? = nil, recoveredRunId: EntityID? = nil) throws -> AgentToolExecution {
    let kinds: [String: MessageKind] = ["propose_repayment": .repayment, "propose_plans": .planProposal, "propose_plan_changes": .planChanges]
    let kind = kinds[name] ?? .proposal
    return try store.commitAgentTool(conversationId: prepared.run.conversationId, runId: prepared.run.id,
                                     assistantMessageId: prepared.run.id.description + ":1", toolCallId: "call-\(index)", name: name, arguments: args,
                                     outcome: rejection.map { .rejected($0) } ?? .accepted(kind, targetLedgerId: nil), recoveredRunId: recoveredRunId)
}

@Test func failedRunWithoutTextOffersDurableRetry() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .failed, error: "HTTP 401")
    let messages = try store.writer.read { db in
        try Message.filter(Column("conversationId") == conversation.description).fetchAll(db)
    }
    let failure = try #require(messages.first { $0.role == .assistant })
    #expect(failure.status == .failed)
    #expect(failure.error == "HTTP 401")
    #expect(failure.agentRunId == prepared.run.id)
    let resumed = try #require(try store.resumeAgentRun(runId: prepared.run.id))
    #expect(resumed.inputJSON == nil)
}

@Test func agentToolDeliveryIsAtomicAndConcurrentDuplicatesReturnSameCard() async throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    let input = try object(#require(prepared.inputJSON))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: input["id"] as! String, payload: json(input["message"]!))
    #expect(try store.agentTranscript(conversationId: conversation).count == 1)
    let assistantId = prepared.run.id.description + ":1"
    let payload = try assistant([proposalArgs])
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: assistantId, payload: payload)
    let cards = try await withThrowingTaskGroup(of: EntityID.self) { group in
        for _ in 0..<4 { group.addTask { try #require(try tool(store, prepared).proposalId) } }
        var cards: [EntityID] = []
        for try await card in group { cards.append(card) }
        return cards
    }
    #expect(Set(cards).count == 1)
    let result = try tool(store, prepared)
    #expect(try await store.writer.read { try Expense.fetchCount($0) } == 0)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":2", payload: result.resultJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":3", payload: assistant(text: "待确认", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    #expect(try await store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 1)
    #expect(try store.agentTranscript(conversationId: conversation).map(\.sequence) == [1, 2, 3, 4])
    let proposalId = try #require(result.proposalId)
    try store.acceptProposal(messageId: proposalId, ledgerId: ledger)
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: proposalId, ledgerId: ledger) }
    #expect(try await store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func itemizedToolCreatesOneCardAndAcceptsOneExpense() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    try store.addParticipant(ledgerId: ledger, name: "willow")
    let args = #"{"merchant":"麵屋優光","amount":"2580","currency":"JPY","payer":"me","items":[{"name":"拉面","amount":"1250","consumers":["me"]},{"name":"淡竹","amount":"900","consumers":["willow"]},{"name":"饺子","amount":"430","consumers":["me","willow"]}]}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([args]))
    let card = try #require(try tool(store, prepared, args: args).proposalId)
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 1)
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 0)
    let expense = try store.acceptProposal(messageId: card, ledgerId: ledger)
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
    let lines = try store.writer.read { try ExpenseLine.filter(Column("expenseId") == expense.id.description).order(Column("sortOrder")).fetchAll($0) }
    #expect(lines.map(\.name) == ["拉面", "淡竹", "饺子"])
    #expect(lines.map(\.amountMinor) == [1250, 900, 430])
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: card, ledgerId: ledger) }
}

@Test func toolRecordFailureRollsBackCardAndAllowsSafeRetry() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([proposalArgs]))
    try store.writer.write { try $0.execute(sql: "CREATE TRIGGER fail_tool BEFORE INSERT ON agentToolExecution BEGIN SELECT RAISE(ABORT, 'disk full'); END") }
    #expect(throws: (any Error).self) { try tool(store, prepared) }
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 0)
    try store.writer.write { try $0.execute(sql: "DROP TRIGGER fail_tool") }
    #expect(try tool(store, prepared).proposalId != nil)
}

@Test func diskReopenRepairsCommittedToolsAndDoesNotRepeatUserOrCard() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("ledger.sqlite")
    let actor = EntityID()
    let saved: (EntityID, EntityID, EntityID) = try autoreleasepool {
        let store = try LedgerStore.onDisk(at: path, actorId: actor)
        let (_, conversation, prepared) = try setup(store)
        try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                        id: prepared.run.id.description + ":1", payload: assistant([proposalArgs, proposalArgs]))
        #expect(throws: AgentStoreError.invalidMessage) { try tool(store, prepared, index: 1) }
        let card = try #require(try tool(store, prepared).proposalId)
        // Commit card 1, but lose its JS reply. Tool 2 has not executed yet.
        return (conversation, prepared.run.id, card)
    }
    let reopened = try LedgerStore.onDisk(at: path, actorId: actor)
    #expect(try reopened.writer.read { try AgentRunRecord.fetchOne($0, key: saved.1.description)?.status } == .interrupted)
    let retryable = { try reopened.writer.read { try Message.filter(Column("agentRunId") == saved.1.description && Column("status") == "failed").fetchCount($0) } }
    #expect(try retryable() == 1)
    let recovered = try #require(try reopened.resumeAgentRun(runId: saved.1))
    #expect(recovered.inputJSON == nil)
    let original = PreparedAgentRun(run: AgentRunRecord(id: saved.1, conversationId: saved.0, userMessageId: recovered.run.userMessageId,
                                                        status: .interrupted, createdAt: Date(), updatedAt: Date()), historyJSON: "[]", inputJSON: nil)
    for index in 0..<2 { _ = try tool(reopened, original, index: index, recoveredRunId: recovered.run.id) }
    let roles = try reopened.agentTranscript(conversationId: saved.0).map { try object($0.payload)["role"] as! String }
    #expect(roles == ["user", "assistant", "toolResult", "toolResult"])
    let cards = try reopened.writer.read { try Message.filter(Column("kind") == "proposal").fetchAll($0) }
    #expect(cards.count == 2)
    #expect(cards.contains { $0.id == saved.2 })
    #expect(try reopened.writer.read { try Message.filter(Column("role") == "user").fetchCount($0) } == 1)
    #expect(try retryable() == 0)
    #expect(throws: AgentStoreError.busy) { try reopened.resumeAgentRun(runId: saved.1) }
}

@Test func partialAssistantIsKeptForDisplayButExcludedFromResumedContext() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.updateAgentText(conversationId: conversation, runId: prepared.run.id, messageId: prepared.run.id.description + ":1", text: "部分回复")
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant(text: "部分回复", stop: "aborted"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .aborted)
    let recovered = try #require(try store.resumeAgentRun(runId: prepared.run.id))
    #expect(!recovered.historyJSON.contains("部分回复"))
    #expect(try store.writer.read { try Message.filter(Column("text") == "部分回复").fetchOne($0)?.status } == .failed)
    #expect(throws: AgentStoreError.staleRun) {
        try store.updateAgentText(conversationId: conversation, runId: prepared.run.id, messageId: prepared.run.id.description + ":1", text: "late")
    }
}

@Test func badToolsAreDurableErrorsAndCannotTargetAnotherLedger() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let bad = proposalArgs.replacingOccurrences(of: "\"me\"", with: "\"ghost\"")
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([bad]))
    let failure = try tool(store, prepared, args: bad, rejection: "找不到成员「ghost」")
    #expect(failure.isError && failure.proposalId == nil)
    #expect(failure.errorMessage?.contains("ghost") == true)
    #expect(throws: AgentStoreError.identityConflict) { try tool(store, prepared, args: proposalArgs) }
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 0)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":2", payload: failure.resultJSON)
    let (other, _) = try store.createLedger(name: "Other", currency: "USD", myName: "me")
    let otherConversation = try store.openConversation(ledgerId: other.id)
    #expect(throws: AgentStoreError.staleRun) {
        try store.commitAgentTool(conversationId: otherConversation.id, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                  toolCallId: "call-0", name: "propose_expense", arguments: bad, outcome: .rejected("x"))
    }
    try store.appendProposal(conversationId: conversation, payload: proposalArgs)
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: card.id, ledgerId: other.id) }
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 0)
}

@Test func runOwnershipMessageIdentityAndToolOrderAreEnforced() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    #expect(throws: AgentStoreError.busy) { try store.beginAgentRun(conversationId: conversation, text: "concurrent") }
    let id = prepared.run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: id, payload: assistant([proposalArgs]))
    #expect(throws: AgentStoreError.identityConflict) {
        try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: id, payload: assistant(text: "changed", stop: "stop"))
    }
    #expect(throws: AgentStoreError.needsRecovery) { try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete) }
    #expect(throws: AgentStoreError.invalidMessage) {
        try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":3", payload: assistant(text: "skipped tool", stop: "stop"))
    }
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .failed)
    #expect(throws: AgentStoreError.needsRecovery) { try store.beginAgentRun(conversationId: conversation, text: "next") }
}

@Test func legacyImportIsOnceOnlyAndFinalCheckpointNeedsNoModelRetry() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Old", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let (_, oldAssistant) = try store.appendUserTurn(conversationId: conversation.id, text: "old")
    try store.updateAssistantTurn(messageId: oldAssistant.id, text: "old answer", status: .complete)
    try store.appendProposal(conversationId: conversation.id, payload: proposalArgs)
    let prepared = try store.beginAgentRun(conversationId: conversation.id, text: "new")
    #expect(prepared.historyJSON.contains("Earlier expense card"))
    #expect(!prepared.historyJSON.contains("toolCall"))
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant(text: "finished", stop: "stop"))
    // Simulate process exit after the final checkpoint but before the terminal status write.
    let reopened = try LedgerStore(writer: store.writer, actorId: store.actorId)
    #expect(try reopened.resumeAgentRun(runId: prepared.run.id) == nil)
    #expect(try reopened.writer.read { try AgentRunRecord.fetchOne($0, key: prepared.run.id.description)?.status } == .complete)
    let next = try reopened.beginAgentRun(conversationId: conversation.id, text: "next")
    #expect(try reopened.agentTranscript(conversationId: conversation.id).count == 6)
    #expect(next.historyJSON.contains("old answer"))
}

@Test func repaymentToolCreatesCardAndAcceptRecordsTransfer() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    _ = try store.addParticipant(ledgerId: ledger, name: "willow")
    let args = #"{"from":"me","to":"willow","amount":"20","currency":"USD","note":"微信"}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([args], tool: "propose_repayment"))
    let card = try #require(try tool(store, prepared, args: args, name: "propose_repayment").proposalId)
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.description)?.kind } == .repayment)
    #expect(try store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledger) }.isEmpty)

    try store.acceptRepayment(messageId: card, ledgerId: ledger)
    let net = Dictionary(uniqueKeysWithValues: try store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledger) }.map { ($0.participantName, $0.netMinor) })
    #expect(net == ["me": 2000, "willow": -2000])
    #expect(throws: ProposalError.notPending) { try store.acceptRepayment(messageId: card, ledgerId: ledger) }

    #expect(try tool(store, prepared, args: args, name: "propose_repayment").proposalId == card)
}

@Test func planToolCreatesCardAndAcceptAddsOnlyTheSelectedPlans() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    let args = #"{"plans":[{"kind":"sight","title":"美ら海水族馆","note":"最后入馆 17:30"},{"kind":"sight","title":"古宇利岛"},{"kind":"meal","title":"きしもと食堂"}]}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([args], tool: "propose_plans"))
    let card = try #require(try tool(store, prepared, args: args, name: "propose_plans").proposalId)
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.description)?.kind } == .planProposal)

    let added = try store.acceptPlans(messageId: card, ledgerId: ledger, selected: [0, 2])
    #expect(added.map(\.title) == ["美ら海水族馆", "きしもと食堂"])
    #expect(added[0].note == "最后入馆 17:30")
    #expect(try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger) }.map(\.title).sorted() == ["きしもと食堂", "美ら海水族馆"])
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.description)?.proposalState } == .accepted)
    #expect(throws: ProposalError.notPending) { try store.acceptPlans(messageId: card, ledgerId: ledger, selected: [1]) }
}

@Test func planChangesCardAppliesOnlyTheSelectedChanges() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    try store.setLedgerDates(id: ledger, startsOn: "2027-01-08", endsOn: "2027-01-12")
    let aquarium = try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "美ら海水族馆", startDate: "2027-01-10", startTime: "13:00"))
    let stay = try store.createPlan(PlanDraft(ledgerId: ledger, kind: .lodging, title: "恩纳住宿", startDate: "2027-01-10", endDate: "2027-01-12"))
    let island = try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "古宇利岛", startDate: "2027-01-11"))
    let castle = try store.createPlan(PlanDraft(ledgerId: ledger, kind: .sight, title: "首里城", startDate: "2027-01-09", note: "早上人少"))
    try store.setPlanCanceled(id: castle.id, true)
    let args = #"{"changes":[{"plan":"美ら海水族馆","action":"reschedule","startDate":"2027-01-11","startTime":"10:00"},{"plan":"恩纳住宿","action":"reschedule","startDate":"2027-01-09"},{"plan":"古宇利岛","action":"cancel"},{"plan":"首里城","action":"restore"},{"plan":"首里城","action":"edit_note","note":" "},{"plan":"古宇利岛","action":"relocate","location":"万座毛"}]}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([args], tool: "propose_plan_changes"))
    let card = try #require(try tool(store, prepared, args: args, name: "propose_plan_changes").proposalId)
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.description)?.kind } == .planChanges)

    let relocations = try store.acceptPlanChanges(messageId: card, ledgerId: ledger, selected: [0, 1, 3, 5])
    let plans = Dictionary(uniqueKeysWithValues: try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger) }.map { ($0.id, $0) })
    #expect(plans[aquarium.id]?.startDate == "2027-01-11" && plans[aquarium.id]?.startTime == "10:00")
    #expect(plans[stay.id]?.startDate == "2027-01-09" && plans[stay.id]?.endDate == "2027-01-11")
    #expect(plans[island.id]?.canceledAt == nil)
    #expect(plans[castle.id]?.canceledAt == nil && plans[castle.id]?.note == "早上人少")
    #expect(relocations == [PlanRelocation(planId: island.id, location: "万座毛")])
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.description)?.proposalState } == .accepted)
    #expect(throws: ProposalError.notPending) { try store.acceptPlanChanges(messageId: card, ledgerId: ledger, selected: [2]) }
}

@Test(arguments: ["search_chat_history", "read_chat_history", "get_current_location", "query_expenses", "get_expense", "calculate"]) func readToolResultIsStoredWithoutACard(tool: String) throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let args = #"{"before":"12"}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                    id: prepared.run.id.description + ":1", payload: assistant([args], tool: tool))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                              toolCallId: "call-0", name: tool, arguments: args, outcome: .read("<reference_messages>\nNo messages.\n</reference_messages>"))
    #expect(!execution.isError && execution.proposalId == nil)
    #expect(execution.resultJSON.contains("No messages."))
    let pending = try store.harnessPendingCalls(conversationId: conversation.description)
    #expect(pending.first?["committedResultJSON"] as? String == execution.resultJSON)
    let recovered = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id,
        assistantMessageId: prepared.run.id.description + ":1", toolCallId: "call-0", name: tool, arguments: args,
        outcome: .read("new data must not replace the original"), recoveredRunId: prepared.run.id)
    #expect(recovered.resultJSON == execution.resultJSON)
    #expect(try store.harnessPendingCalls(conversationId: conversation.description).isEmpty)
    #expect(try store.writer.read { try Message.filter(sql: "kind != 'text'").fetchCount($0) } == 0)
    #expect(throws: AgentStoreError.identityConflict) {
        try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                  toolCallId: "call-0", name: "propose_expense", arguments: args, outcome: .read("x"))
    }
}

@Test func repaymentRejectsSamePerson() throws {
    #expect(throws: ProposalError.samePerson) {
        try RepaymentProposal.decode(#"{"from":"a","to":"A","amount":"1","currency":"USD"}"#).resolve(participants: [(EntityID(), "a")])
    }
}

@Test func photoIsSentWithItsTurnAndReplacedInLaterHistory() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Test", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let photo = Data([0xFF, 0xD8, 0xFF, 0x01])
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    let input = try object(prepared.inputJSON ?? "")
    let blocks = try #require((input["message"] as? [String: Any])?["content"] as? [[String: Any]])
    #expect(blocks.count == 1)
    #expect(blocks[0]["data"] as? String == photo.base64EncodedString())
    #expect(try store.messageImages(messageId: prepared.run.userMessageId) == [photo])

    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id,
                                     id: prepared.run.userMessageId.description, payload: try json(input["message"]!))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .failed, error: "HTTP 500")
    let resumed = try #require(try store.resumeAgentRun(runId: prepared.run.id))
    #expect(resumed.historyJSON.replacingOccurrences(of: "\\/", with: "/").contains(photo.base64EncodedString()))
    try store.checkpointAgentMessage(conversationId: conversation, runId: resumed.run.id, id: resumed.run.id.description + ":1", payload: try assistant(text: "ok", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: resumed.run.id, status: .complete)

    let next = try store.beginAgentRun(conversationId: conversation, text: "thanks")
    #expect(!next.historyJSON.contains(photo.base64EncodedString()))
    #expect(next.historyJSON.contains("A photo the user sent"))
}

@Test func receiptSurvivesRestartAndRetryCannotBookTwice() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let actor = EntityID()
    let url = directory.appendingPathComponent("ledger.sqlite")
    var store = try LedgerStore.onDisk(at: url, actorId: actor)
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "me")
    let original = Data("original receipt".utf8), image = Data("model image".utf8)
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: original, image: image)
    store = try LedgerStore.onDisk(at: url, actorId: actor)
    #expect(try store.receiptImage(id: receipt.id) == original)
    #expect(try store.writer.read { try LedgerStore.receipts($0, ledgerId: ledger.id).first?.runId } == nil)
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let first = try store.beginAgentRun(conversationId: conversation.id, text: "receipt", receiptId: receipt.id)
    // Reopening marks the unfinished network request interrupted, without losing its image.
    store = try LedgerStore.onDisk(at: url, actorId: actor)
    let pending = try #require(try store.writer.read { try LedgerStore.receipts($0, ledgerId: ledger.id).first })
    #expect(pending.runStatus == "interrupted")
    let resumed = try #require(try store.resumeAgentRun(runId: first.run.id))
    #expect(resumed.historyJSON.contains(image.base64EncodedString()))
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: resumed.run.id,
                                    id: resumed.run.id.description + ":1", payload: assistant([proposalArgs, proposalArgs]))
    let execution = try tool(store, resumed)
    let card = try #require(execution.proposalId)
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: resumed.run.id,
                                    id: resumed.run.id.description + ":2", payload: execution.resultJSON)
    let duplicate = try #require(try tool(store, resumed, index: 1).proposalId)
    #expect(try store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: ledger.id) } == 1)
    let expense = try store.acceptProposal(messageId: card, ledgerId: ledger.id)
    #expect(try store.writer.read { try LedgerStore.openReceiptCount($0, ledgerId: ledger.id) } == 0)
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: duplicate, ledgerId: ledger.id) }
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: card, ledgerId: ledger.id) }
    #expect(try store.expenseReceipts(expenseId: expense.id).map(\.id) == [receipt.id])
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
    #expect(try store.receiptImage(id: receipt.id) == original)
}

@Test func everyReceiptPageGoesToTheModelInOrder() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Daily", currency: "CNY", myName: "me")
    let pages = (1...3).map { ReceiptPage(original: Data([UInt8($0)]), image: Data("page \($0)".utf8)) }
    let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: pages)
    #expect(try store.receiptImages(id: receipt.id, original: false) == pages.map(\.image))
    let run = try store.beginAgentRun(conversationId: try store.openConversation(ledgerId: ledger.id).id, text: "receipt", receiptId: receipt.id)
    let input = try #require(run.inputJSON)
    let encoded = pages.map { input.range(of: $0.image.base64EncodedString())?.lowerBound }
    #expect(encoded.allSatisfy { $0 != nil })
    #expect(encoded.compactMap { $0 } == encoded.compactMap { $0 }.sorted())
    #expect(throws: AgentStoreError.invalidMessage) {
        try store.saveReceipt(ledgerId: ledger.id, pages: Array(repeating: pages[0], count: ReceiptPage.limit + 1))
    }
}

@Test func missingReceiptFileDoesNotCreateAgentRun() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try LedgerStore.onDisk(at: directory.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "USD", myName: "me")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    try FileManager.default.removeItem(at: store.receiptDirectory.appendingPathComponent(receipt.id.description).appendingPathComponent("image.jpg"))
    let conversation = try store.openConversation(ledgerId: ledger.id)
    #expect(throws: (any Error).self) { try store.beginAgentRun(conversationId: conversation.id, text: "receipt", receiptId: receipt.id) }
    #expect(try store.writer.read { try AgentRunRecord.fetchCount($0) } == 0)
    #expect(try store.receiptImage(id: receipt.id) == Data([1]))
}

@Test func receiptClarificationKeepsAttachmentAndRejectsForeignReferences() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Receipt clarification", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
    let first = try store.beginAgentRun(conversationId: conversation.id, text: "他的午饭", receiptId: receipt.id)
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: first.run.id,
                                    id: first.run.id.description + ":1", payload: assistant(text: "具体是谁？", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation.id, runId: first.run.id, status: .complete)
    let followup = try store.beginAgentRun(conversationId: conversation.id, text: "是我")
    var payload = try object(proposalArgs)
    payload["receipt_id"] = receipt.id.description
    let args = try json(payload)
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: followup.run.id,
                                    id: followup.run.id.description + ":1", payload: assistant([args, args]))
    let execution = try tool(store, followup, args: args)
    let card = try #require(execution.proposalId)
    #expect(try store.writer.read { try LedgerStore.receipts($0, ledgerId: ledger.id).first?.hasProposal } == true)
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: followup.run.id,
                                    id: followup.run.id.description + ":2", payload: execution.resultJSON)
    let duplicate = try #require(try tool(store, followup, index: 1, args: args).proposalId)
    let expense = try store.acceptProposal(messageId: card, ledgerId: ledger.id)
    #expect(try store.expenseReceipts(expenseId: expense.id).map(\.id) == [receipt.id])
    #expect(throws: ProposalError.notPending) { try store.acceptProposal(messageId: duplicate, ledgerId: ledger.id) }
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
    let foreign = try store.saveReceipt(ledgerId: ledger.id, original: Data([3]), image: Data([4]))
    #expect(throws: ProposalError.malformed) {
        try store.writer.read { try LedgerStore.proposalReceipt($0, id: foreign.id.description, conversationId: conversation.id, ledgerId: ledger.id) }
    }
    #expect(throws: ProposalError.malformed) {
        try store.writer.read { try LedgerStore.proposalReceipt($0, id: receipt.id.description, conversationId: EntityID(), ledgerId: ledger.id) }
    }
}

@Test func compactedSealLeavesACompactionMessageBeforeTheRunsUserMessage() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.harnessSealContext([
        "runId": prepared.run.id.description, "boundary": "input", "sessionId": EntityID().description, "compacted": true,
        "newSession": ["configurationKey": "k", "systemPrompt": "p", "coveredSequence": 4, "summary": "之前聊了五轮。"],
        "entries": [Any](), "contributions": [Any](),
    ])
    let messages = try store.writer.read { try Message.filter(Column("conversationId") == conversation.description).order(Column("createdAt")).fetchAll($0) }
    #expect(messages.map(\.kind) == [.compaction, .text])
    #expect(messages.first?.role == .assistant)
    #expect(messages.first?.agentRunId == prepared.run.id)
}

@Test func photoBytesLiveInFilesAndSnapshotsKeepOnlyTheReference() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Test", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let photo = Data([0xFF, 0xD8, 0xFF, 0x02])
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    let input = try object(prepared.inputJSON ?? "")
    let imageId = try #require(((input["message"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["imageId"] as? String)
    #expect(try Data(contentsOf: store.attachmentDirectory.appendingPathComponent(imageId)) == photo)

    try store.harnessSealContext([
        "runId": prepared.run.id.description, "boundary": "input", "sessionId": EntityID().description,
        "newSession": ["configurationKey": "k", "systemPrompt": "p", "coveredSequence": 0, "summary": ""],
        "entries": [input], "contributions": [Any](),
    ])
    let snapshot = try #require(try store.writer.read { try String.fetchOne($0, sql: "SELECT snapshot FROM contextRequest") })
    #expect(snapshot.contains(imageId))
    #expect(!snapshot.contains(photo.base64EncodedString()))

    let loaded = try store.harnessLoadContext(runId: prepared.run.id.description, afterTools: false)
    #expect(try json(loaded["existing"]!).replacingOccurrences(of: "\\/", with: "/").contains(photo.base64EncodedString()))

    try Data([0]).write(to: store.attachmentDirectory.appendingPathComponent(imageId))
    #expect(throws: AgentStoreError.invalidMessage) { try store.messageImages(messageId: prepared.run.userMessageId) }
}

@Test func storedPhotoBlobsMoveToFilesOnUpgrade() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let queue = try DatabaseQueue()
    try Migrations.migrator(attachmentDirectory: directory).migrate(queue, upTo: "billing-access-v1")
    let photo = Data([0xFF, 0xD8, 0x03])
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO conversation (id, scope, createdAt, updatedAt) VALUES (1, 'home', 0, 0);
            INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (2, 1, 'user', '', 'complete', 0, 0);
            """)
        try db.execute(sql: "INSERT INTO messageImage (id, messageId, mimeType, data, createdAt) VALUES (3, 2, 'image/jpeg', ?, 0)", arguments: [photo])
    }
    let store = try LedgerStore(writer: queue, actorId: EntityID(), attachmentDirectory: directory)
    #expect(try store.messageImages(messageId: EntityID(rawValue: 2)) == [photo])
    #expect(try Data(contentsOf: directory.appendingPathComponent("3")) == photo)
}

@Test func restartingTheLatestTurnRemovesItsReplyAndCardsButKeepsTheMessageAndRecordedExpenses() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, conversation, prepared) = try setup(store)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: assistant([proposalArgs]))
    let result = try tool(store, prepared)
    let card = try #require(result.proposalId)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: result.resultJSON)
    try store.updateAgentText(conversationId: conversation, runId: prepared.run.id, messageId: prepared.run.id.description + ":3", text: "记好了")
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":3",
                                     payload: assistant(text: "记好了", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    try store.acceptProposal(messageId: card, ledgerId: ledger)
    try store.writer.write { db in
        try db.execute(sql: "INSERT INTO contextSession(id, conversationId, configurationKey, systemPrompt, createdAt) VALUES (?, ?, 'k', 's', ?)",
                       arguments: [EntityID().description, conversation.description, Date()])
    }

    let restarted = try store.restartTurn(conversationId: conversation, userMessageId: prepared.run.userMessageId, text: "晚饭 13.00")

    let messages = try store.writer.read { try Message.filter(Column("conversationId") == conversation.description).fetchAll($0) }
    #expect(messages.map(\.id) == [prepared.run.userMessageId])
    #expect(messages.first?.text == "晚饭 13.00")
    #expect(messages.first?.agentRunId == restarted.run.id)
    #expect(restarted.run.userMessageId == prepared.run.userMessageId && restarted.run.id != prepared.run.id)
    #expect(try store.writer.read { try AgentRunRecord.fetchAll($0) }.map(\.id) == [restarted.run.id])
    #expect(try store.agentTranscript(conversationId: conversation).map(\.id) == [prepared.run.userMessageId.description])
    #expect(try #require(restarted.inputJSON).contains("13.00"))
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM contextSession") } == 0)
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 1)
}

@Test func onlyTheLatestIdleTurnCanBeRestarted() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, first) = try setup(store)
    #expect(throws: AgentStoreError.busy) { try store.restartTurn(conversationId: conversation, userMessageId: first.run.userMessageId, text: nil) }
    try store.finishAgentRun(conversationId: conversation, runId: first.run.id, status: .failed, error: "HTTP 500")
    let second = try store.beginAgentRun(conversationId: conversation, text: "再来一单")
    try store.finishAgentRun(conversationId: conversation, runId: second.run.id, status: .failed, error: "HTTP 500")
    #expect(throws: AgentStoreError.cannotResume) { try store.restartTurn(conversationId: conversation, userMessageId: first.run.userMessageId, text: nil) }
    #expect(throws: AgentStoreError.invalidMessage) { try store.restartTurn(conversationId: conversation, userMessageId: second.run.userMessageId, text: "  ") }
    let retried = try store.restartTurn(conversationId: conversation, userMessageId: second.run.userMessageId, text: nil)
    #expect(try store.writer.read { try Message.filter(Column("status") == "failed").fetchAll($0) }.map(\.agentRunId) == [first.run.id])
    #expect(retried.inputJSON?.contains("再来一单") == true)
}
