import XCTest
import AgentClient
import LedgerDomain
import LedgerPersistence
import GRDB
@testable import Musubicho

final class DeviceTests: XCTestCase {
    @MainActor func testSwiftSDKOnDevice() async throws {
        let provider = try LoopbackProvider()
        let base = try await provider.start()
        defer { provider.close() }
        try await SDKProbe.run(base: base)
    }

    @MainActor func testChatSessionToolCardAndCancellationOnDevice() async throws {
        let provider = try LoopbackProvider()
        let base = try await provider.start()
        defer { provider.close() }
        var settings = AgentSettings(provider: .openai, model: "fixture", baseURL: base + "/v1", apiKey: "fixture-secret")
        settings.save()
        let store = AppServices.store
        let (ledger, _) = try store.createLedger(name: "Device SDK verification", currency: "USD", myName: "me")
        let session = try ChatSession(scope: .ledger(ledger))
        var runError: String?
        session.onRunError = { runError = $0 }
        try session.send("Record dinner 12.50 USD paid by me")
        try await waitUntilFinished(session)
        XCTAssertNil(runError)
        let conversationID = session.conversation.id.uuidString
        let messages = try await store.writer.read { db in
            try Message.filter(Column("conversationId") == conversationID).fetchAll(db)
        }
        let card = try XCTUnwrap(messages.first { $0.kind == .proposal })
        XCTAssertEqual(card.proposalState, .pending)
        XCTAssertTrue(messages.contains { $0.text.contains("東京") })
        XCTAssertFalse(messages.contains { $0.status == .failed })
        let before = try await store.writer.read { try Expense.filter(Column("ledgerId") == ledger.id.uuidString).fetchCount($0) }
        XCTAssertEqual(before, 0)
        // The real business action commits the pending card exactly once.
        try session.accept(card)
        let after = try await store.writer.read { try Expense.filter(Column("ledgerId") == ledger.id.uuidString).fetchCount($0) }
        XCTAssertEqual(after, 1)

        settings.baseURL = base + "/slow"
        settings.save()
        let cancellation = try ChatSession(scope: .ledger(ledger))
        let stopOnFirstSentence = store.observeMessages(conversationId: cancellation.conversation.id)
            .start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak cancellation] rows in
                if rows.contains(where: { $0.role == .assistant && $0.status == .streaming }) { cancellation?.stop() }
            }
        defer { stopOnFirstSentence.cancel() }
        let userID = try cancellation.send("cancel streaming")
        try await waitUntilFinished(cancellation)
        let status = try await store.writer.read { db in
            try AgentRunRecord.filter(Column("userMessageId") == userID.uuidString).fetchOne(db)?.status
        }
        XCTAssertEqual(status, .aborted)
        let finalMessages = try await store.writer.read { db in
            try Message.filter(Column("conversationId") == conversationID).fetchAll(db)
        }
        XCTAssertFalse(finalMessages.contains { $0.text.contains("LATE") })
    }

    @MainActor func testDeepSeekBusinessFlowOnDevice() async throws {
        let keyURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("deepseek-verification-key")
        guard FileManager.default.fileExists(atPath: keyURL.path) else {
            throw XCTSkip("No temporary live-provider credential supplied")
        }
        let key = try String(contentsOf: keyURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try FileManager.default.removeItem(at: keyURL)
        defer { Keychain.write("", account: AgentProviderKind.openai.rawValue) }
        AgentSettings(provider: .openai, model: "deepseek-flash", baseURL: "https://api.deepseek.com",
                      apiKey: key).save()
        let store = AppServices.store
        let name = "Agent Chat 真机测试 " + UUID().uuidString.prefix(8)
        let home = try ChatSession(scope: .home)
        let started = Date()
        let createID = try home.send("请创建一个新的测试账本，名称必须为「\(name)」，记账和结算币种都用 USD。我叫 me，同行成员只有 Alice。请生成新建账本卡片。")
        try await waitUntilFinished(home, seconds: 180)
        let homeID = home.conversation.id.uuidString
        let creation = try await store.writer.read { db in
            (try AgentRunRecord.filter(Column("userMessageId") == createID.uuidString).fetchOne(db),
             try Message.filter(Column("conversationId") == homeID && Column("kind") == "ledgerProposal" && Column("proposalState") == "pending").order(Column("createdAt").desc).fetchOne(db))
        }
        XCTAssertEqual(creation.0?.status, .complete, creation.0?.error ?? "No create run")
        let ledgerCard = try XCTUnwrap(creation.1)
        let ledger = try home.acceptLedger(ledgerCard)
        XCTAssertEqual(ledger.name, name)
        XCTAssertEqual(ledger.defaultCurrency, "USD")
        let participants = try store.participants(ledgerId: ledger.id)
        XCTAssertEqual(participants.count, 2)
        XCTAssertTrue(participants.contains { $0.name == "Alice" })
        print("DEVICE PASS: Agent Chat created ledger after confirmation: \(ledger.name)")

        let userID = try home.send("在刚创建的「\(name)」账本里新增一张收据：商户 Device Cafe，晚餐总额 12.50 USD，我付款，我和 Alice 均摊。请调用工具生成一张待确认卡片，然后简短回复。")
        try await waitUntilFinished(home, seconds: 180)
        let outcome = try await store.writer.read { db in
            (try AgentRunRecord.filter(Column("userMessageId") == userID.uuidString).fetchOne(db),
             try Message.filter(Column("conversationId") == homeID && Column("kind") == "proposal" && Column("targetLedgerId") == ledger.id.uuidString).fetchAll(db))
        }
        XCTAssertEqual(outcome.0?.status, .complete, outcome.0?.error ?? "No expense run")
        XCTAssertEqual(outcome.1.count, 1)
        let card = try XCTUnwrap(outcome.1.first)
        XCTAssertEqual(card.proposalState, .pending)
        let before = try await store.writer.read { try Expense.filter(Column("ledgerId") == ledger.id.uuidString).fetchCount($0) }
        XCTAssertEqual(before, 0)
        try home.accept(card)
        let expenses = try await store.writer.read { try Expense.filter(Column("ledgerId") == ledger.id.uuidString).fetchAll($0) }
        XCTAssertEqual(expenses.count, 1)
        let expense = try XCTUnwrap(expenses.first)
        XCTAssertEqual(expense.merchant, "Device Cafe")
        let payments = try await store.writer.read { try ExpensePayment.filter(Column("expenseId") == expense.id.uuidString).fetchAll($0) }
        XCTAssertEqual(payments.reduce(Int64(0)) { $0 + $1.amountMinor }, 1250)
        let messages = try await store.writer.read { try Message.filter(Column("conversationId") == homeID && Column("createdAt") >= started).order(Column("createdAt")).fetchAll($0) }
        let transcript = messages.map { "[\($0.role.rawValue) / \($0.kind.rawValue)] \($0.text)\n\($0.payload ?? "")" }.joined(separator: "\n\n")
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("live-chat-transcript.txt")
        try transcript.write(to: url, atomically: true, encoding: .utf8)
        print("PASS: live DeepSeek on physical iPhone, ChatSession streaming/tool card/confirmation persisted")
    }

    @MainActor private func waitUntilFinished(_ session: ChatSession, seconds: Int = 30) async throws {
        for _ in 0..<(seconds * 20) {
            if !session.isStreaming { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        session.stop()
        XCTFail("ChatSession did not settle within \(seconds) seconds")
    }
}
