import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
@testable import Musubicho
import Testing

let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@MainActor
struct Seed {
    let store: LedgerStore
    let ledger: Ledger
    let me: EntityID
    let kobayashi: EntityID
    let alice: EntityID

    init() throws {
        _ = Recorder.localeTag
        store = try LedgerStore.inMemory(actorId: EntityID())
        let created = try store.createLedger(name: "京都 2026.10", currency: "JPY", settlementCurrency: "CNY", note: "京都/大阪四日，住四条河原町",
                                             startsOn: "2026-10-01", endsOn: "2026-10-04", members: ["小林", "Alice"], myName: "小明")
        ledger = created.ledger
        me = created.me.id
        let people = try store.participants(ledgerId: ledger.id)
        kobayashi = people.first { $0.name == "小林" }!.id
        alice = people.first { $0.name == "Alice" }!.id
        try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.0485")!, "USD": Decimal(string: "7.10")!], source: .manual)
        let all = [me, kobayashi, alice]
        try expense("鳥貴族 四条店", "餐饮", "2026-10-01T19:30:00+09:00", "JPY",
                    [LineDraft(name: "晚饭", amountMinor: 12000, consumers: all.map { ConsumerDraft($0) })], [(me, 12000)])
        let tea = try expense("一保堂茶舗", "购物", "2026-10-02T10:05:00+09:00", "JPY", [
            LineDraft(name: "抹茶", quantity: 2, amountMinor: 3000, consumers: [ConsumerDraft(me)]),
            LineDraft(name: "扇子", amountMinor: 1500, consumers: [ConsumerDraft(alice)]),
            LineDraft(kind: .discount, name: "会员折扣", amountMinor: -500, consumers: [ConsumerDraft(me), ConsumerDraft(alice)]),
        ], [(kobayashi, 4000)])
        try store.setExpensePlace(expenseId: tea.id, candidate: Candidate(name: "一保堂茶舗", address: "京都市中京区寺町通二条上ル", latitude: 35.0141, longitude: 135.7676))
        try store.writer.write { try $0.execute(sql: "UPDATE place SET branch = '京都本店'") }
        try expense("MKタクシー", "交通", "2026-10-02T22:40:00+09:00", "JPY",
                    [LineDraft(name: "打车", amountMinor: 3000, consumers: all.map { ConsumerDraft($0) })], [(me, 1000), (alice, 2000)])
        let hotel = try expense("三井花园酒店", "住宿", "2026-10-01T15:00:00+09:00", "JPY",
                                [LineDraft(name: "三晚", amountMinor: 90000, consumers: all.map { ConsumerDraft($0) })], [(alice, 90000)],
                                endsAt: "2026-10-04T11:00:00+09:00")
        try store.setExpensePlace(expenseId: hotel.id, candidate: Candidate(name: "三井花园酒店 京都四条", latitude: 35.0034, longitude: 135.7598))
        try expense("Café Paris", "餐饮", "2026-10-03T08:15:00+09:00", "EUR",
                    [LineDraft(name: "早餐", amountMinor: 2000, consumers: [ConsumerDraft(me), ConsumerDraft(alice)])], [(me, 2000)])
        try expense("Duty Free", nil, "2026-10-04T09:00:00-07:00", "USD",
                    [LineDraft(name: "巧克力", amountMinor: 1250, consumers: [ConsumerDraft(kobayashi)])], [(kobayashi, 1250)], timeZone: "America/Los_Angeles")
        let gone = try expense("撤销的一笔", "餐饮", "2026-10-02T12:00:00+09:00", "JPY",
                               [LineDraft(name: "午饭", amountMinor: 800, consumers: [ConsumerDraft(me)])], [(me, 800)])
        try store.deleteExpense(id: gone.id)
        _ = try store.recordTransfer(ledgerId: ledger.id, from: kobayashi, to: me, amount: Money(minor: 20000, currency: "CNY"),
                                     occurredAt: instant("2026-10-03T21:00:00+09:00"), note: "微信转账")
    }

    @discardableResult
    func expense(_ merchant: String, _ category: String?, _ at: String, _ currency: String, _ lines: [LineDraft],
                 _ payments: [(EntityID, Int64)], endsAt: String? = nil, timeZone: String = "Asia/Tokyo") throws -> Expense {
        try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: instant(at),
                                             endsAt: endsAt.map(instant), timeZone: timeZone, currency: currency, lines: lines,
                                             payments: payments.map { PaymentDraft($0.0, amountMinor: $0.1) }))
    }
}

@MainActor @Suite(.serialized)
struct ConversationRecordings {
    func checkpoint(_ store: LedgerStore, _ prepared: PreparedAgentRun, _ n: Int, _ payload: String) throws -> String {
        let id = "\(prepared.run.id):\(n)"
        try store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: id, payload: payload)
        return id
    }

    func finish(_ store: LedgerStore, _ prepared: PreparedAgentRun, _ n: Int, _ text: String) throws {
        _ = try checkpoint(store, prepared, n, Recorder.assistant(text))
        try store.finishAgentRun(conversationId: prepared.run.conversationId, runId: prepared.run.id, status: .complete)
    }

    @Test func ledgerConversation() throws {
        let seed = try Seed()
        let store = seed.store
        var turns = TurnRecorder(store: store, scope: .ledger(seed.ledger))
        let conversation = try store.openConversation(ledgerId: seed.ledger.id).id

        let receipt = try store.saveReceipt(ledgerId: seed.ledger.id, original: tinyPNG, image: tinyPNG)
        let t1 = try store.beginAgentRun(conversationId: conversation, text: "记这张小票", receiptId: receipt.id)
        _ = try turns.prepare(t1, name: "t1-input")
        let arguments = #"{"amount":"1280","currency":"JPY","items":[{"amount":"360","name":"おにぎり","quantity":2},{"amount":"920","name":"お茶"}],"merchant":"ローソン 河原町店","payer":"小明","receipt_id":"\#(receipt.id)"}"#
        let call = try checkpoint(store, t1, 1, Recorder.assistant("我来生成卡片。", calls: [("call_1", "propose_expense", arguments)]))
        let execution = try turns.tool(t1, messageId: call, callId: "call_1", name: "propose_expense", arguments: arguments,
                                       receipts: [(receipt.id.description, conversation.description, seed.ledger.id.description)], record: "t1-tool")
        _ = try checkpoint(store, t1, 2, execution.resultJSON)
        _ = try turns.prepare(t1, afterTools: true, name: "t1-after-tools")
        try finish(store, t1, 3, "已生成记账卡片，确认后入账。")
        let job1 = try #require(try turns.memory(record: "t1-memory"))
        try store.completeMemoryExtraction(runId: job1.runId, candidates: [MemoryCandidate(key: "receipt.payer", text: "小票默认由小明付款", evidence: "记这张小票")])

        let t2 = try store.beginAgentRun(conversationId: conversation, text: "以后聚餐默认 AA/均摊，别再问我。参考 https://example.com/a?b=1")
        _ = try turns.prepare(t2, name: "t2-input")
        try finish(store, t2, 1, "好的，以后聚餐默认均摊。")
        let job2 = try #require(try turns.memory(record: "t2-memory"))
        try store.completeMemoryExtraction(runId: job2.runId, candidates: [MemoryCandidate(key: "dining.split", text: "聚餐默认均摊", evidence: "以后聚餐默认 AA/均摊")])

        turns.settings = Recorder.settings(.openai, images: false)
        let t3 = try store.beginAgentRun(conversationId: conversation, text: "现在谁欠谁？")
        _ = try turns.prepare(t3, name: "t3-new-session")
        try finish(store, t3, 1, "小林欠你一些。")

        try store.forgetMemory(id: "\(store.actorId)/\(seed.ledger.id)/dining.split")
        let t4 = try store.beginAgentRun(conversationId: conversation, text: "刚才那条均摊规则不要了")
        _ = try turns.prepare(t4, name: "t4-retraction")
        try finish(store, t4, 1, "已忘记。")

        let t5 = try store.beginAgentRun(conversationId: conversation, text: "Alice 请大家喝咖啡 1500 日元")
        _ = try turns.prepare(t5, name: "t5-input")
        let coffee = #"{"amount":"1500","currency":"JPY","merchant":"% Arabica","payer":"alice"}"#
        _ = try checkpoint(store, t5, 1, Recorder.assistant("", calls: [("call_9", "propose_expense", coffee)]))
        try store.finishAgentRun(conversationId: conversation, runId: t5.run.id, status: .failed, error: "interrupted")
        let resumePorts = try Recorder.ports(store)
        let resumeEnv = Recorder.env(store)
        let resumed = try #require(try store.resumeAgentRun(runId: t5.run.id))
        let stored = try store.writer.read { try Row.fetchOne($0, sql: "SELECT result FROM agentToolExecution WHERE toolCallId = 'call_9'")! }
        let result = try Recorder.json(stored["result"]) as! [String: Any]
        turns.calls.append(["name": "t5-recovered-tool", "kind": "tool", "env": resumeEnv, "ports": resumePorts,
                            "input": ["conversationId": conversation.description, "scope": "ledger", "ledgerId": seed.ledger.id.description,
                                      "name": "propose_expense", "arguments": coffee],
                            "expected": ["isError": result["isError"]!, "text": (result["content"] as! [[String: Any]])[0]["text"]!]])
        _ = try turns.prepare(resumed, name: "t5-resume-input")
        try finish(store, resumed, 1, "已生成。")
        try turns.write("ledger-conversation")
    }

    @Test func homeConversation() throws {
        let seed = try Seed()
        let store = seed.store
        var turns = TurnRecorder(store: store, scope: .home)
        let home = try store.openConversation(scope: .home).id

        let h1 = try store.beginAgentRun(conversationId: home, text: "下周和小林、阿May去冲绳，帮我建个账本")
        _ = try turns.prepare(h1, name: "h1-input")
        let ledgerArgs = #"{"cover":"island","currency":"JPY","endsOn":"2026-10-12","members":["小林","阿May","小林"],"myName":"小明","name":"冲绳 2026.10","note":"那霸+恩纳，自驾","settlementCurrency":"CNY","startsOn":"2026-10-09"}"#
        let call = try checkpoint(store, h1, 1, Recorder.assistant("", calls: [("call_l", "propose_ledger", ledgerArgs)]))
        let execution = try turns.tool(h1, messageId: call, callId: "call_l", name: "propose_ledger", arguments: ledgerArgs, record: "h1-tool")
        _ = try checkpoint(store, h1, 2, execution.resultJSON)
        _ = try turns.prepare(h1, afterTools: true, name: "h1-after-tools")
        try finish(store, h1, 3, "已生成新建账本卡片。")
        let okinawa = try store.acceptLedgerProposal(messageId: try #require(execution.proposalId), myName: "小明")

        let archived = try store.createLedger(name: "旧账本", currency: "CNY", myName: "小明").ledger
        try store.archiveLedger(id: archived.id)
        turns.defaultTargetId = okinawa.id
        let h2 = try store.beginAgentRun(conversationId: home, text: "昨天在京都 2026.10 打车 3000 日元我付的")
        _ = try turns.prepare(h2, name: "h2-input")
        try finish(store, h2, 1, "好的。")

        try store.writer.write { db in
            for index in 0..<23 {
                let key = String(format: "pref.item_%02d", index)
                let text = index == 5 ? String(repeating: "长", count: 5_990) : "偏好 \(index)：金额四舍五入到个位"
                try db.execute(sql: "INSERT INTO agentMemory VALUES (?,?,?,?,?,?,?,?,?,?,?,?)", arguments: [
                    "\(store.actorId)/user/\(key)", 1, store.actorId.description, nil, key, text, "证据", false,
                    nil, nil, Date(timeIntervalSince1970: 1_790_600_000 + Double(index)), Date(timeIntervalSince1970: 1_790_600_000 + Double(index)),
                ])
            }
        }
        turns.settings = Recorder.settings(.anthropic, images: false)
        let h3 = try store.beginAgentRun(conversationId: home, text: "今天有什么要记的？")
        _ = try turns.prepare(h3, name: "h3-memory-budget")
        try finish(store, h3, 1, "暂时没有。")

        var ledgerTurns = TurnRecorder(store: store, scope: .ledger(okinawa))
        let okinawaConversation = try store.openConversation(ledgerId: okinawa.id).id
        let l1 = try store.beginAgentRun(conversationId: okinawaConversation, text: "第一天租车 8800 日元我付的")
        _ = try ledgerTurns.prepare(l1, name: "l1-reference")
        try finish(store, l1, 1, "好的。")
        turns.calls += ledgerTurns.calls
        try turns.write("home-conversation")
    }

    @Test func homeWithoutProfile() throws {
        _ = Recorder.localeTag
        let store = try LedgerStore.inMemory(actorId: EntityID())
        var turns = TurnRecorder(store: store, scope: .home)
        let home = try store.openConversation(scope: .home).id
        let h = try store.beginAgentRun(conversationId: home, text: "你好")
        _ = try turns.prepare(h, name: "empty-home")
        try turns.write("home-empty")
    }

    @Test func compaction() throws {
        let seed = try Seed()
        let store = seed.store
        var turns = TurnRecorder(store: store, scope: .ledger(seed.ledger))
        let conversation = try store.openConversation(ledgerId: seed.ledger.id).id
        let filler = String(repeating: "京都的行程安排与消费记录 / notes ", count: 40)
        for index in 0..<8 {
            let run = try store.beginAgentRun(conversationId: conversation, text: "第 \(index) 轮：\(filler)")
            _ = try turns.prepare(run, name: "c-seed-\(index)")
            try finish(store, run, 1, "回复 \(index)：\(filler)")
        }
        let idle = try store.beginAgentRun(conversationId: conversation, text: "闲置后继续")
        try store.writer.write { try $0.execute(sql: "UPDATE agentRun SET updatedAt = ? WHERE conversationId = ?", arguments: [Date().addingTimeInterval(-31 * 60), conversation.description]) }
        _ = try turns.prepare(idle, compactionSummary: "摘要：用户在京都旅行，已记录多笔消费；卡片均已确认。", name: "c1-idle-compaction")
        try finish(store, idle, 1, "好的。")
        for index in 0..<28 {
            let run = try store.beginAgentRun(conversationId: conversation, text: "追加 \(index)：\(filler)")
            _ = try turns.prepare(run, name: "c-fill-\(index)")
            try finish(store, run, 1, "回复 \(index)：\(filler)")
        }
        let large = try store.beginAgentRun(conversationId: conversation, text: "继续")
        _ = try turns.prepare(large, compactionSummary: "摘要二：延续京都行程，含 URL https://example.com/x。", name: "c2-size-compaction")
        try finish(store, large, 1, "好的。")
        turns.calls = turns.calls.filter { ["c-seed-0", "c-seed-7", "c1-idle-compaction", "c-fill-0", "c2-size-compaction"].contains($0["name"] as? String ?? "") }
        try turns.write("compaction")
    }
}
