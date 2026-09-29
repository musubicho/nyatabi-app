import AgentClient
import Foundation
import LedgerDomain
@testable import LedgerPersistence
@testable import Musubicho
import Testing

@MainActor @Suite(.serialized)
struct ToolRecordings {
    @MainActor struct Session {
        let store: LedgerStore
        let prepared: PreparedAgentRun
        var turns: TurnRecorder
        var n = 0

        mutating func call(_ record: String, _ name: String, _ arguments: String, receipts: [(String, String, String)] = []) throws {
            n += 1
            let callId = "call_\(n)"
            let messageId = "\(prepared.run.id):\(n * 2)"
            try store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: messageId,
                                             payload: Recorder.assistant("", calls: [(callId, name, arguments)]))
            let execution = try turns.tool(prepared, messageId: messageId, callId: callId, name: name, arguments: arguments,
                                           receipts: receipts, record: record)
            try store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id,
                                             id: "\(prepared.run.id):\(n * 2 + 1)", payload: execution.resultJSON)
        }
    }

    @Test func ledgerTools() throws {
        let seed = try Seed()
        let store = seed.store
        let conversation = try store.openConversation(ledgerId: seed.ledger.id).id
        let receiptA = try store.saveReceipt(ledgerId: seed.ledger.id, original: tinyPNG, image: tinyPNG)
        let first = try store.beginAgentRun(conversationId: conversation, text: "记小票A", receiptId: receiptA.id)
        var used = Session(store: store, prepared: first, turns: TurnRecorder(store: store, scope: .ledger(seed.ledger)))
        try used.call("receipt-a-first", "propose_expense", #"{"amount":"1280","currency":"JPY","merchant":"ローソン","payer":"小明","receipt_id":"\#(receiptA.id)"}"#,
                      receipts: [(receiptA.id.description, conversation.description, seed.ledger.id.description)])
        try store.checkpointAgentMessage(conversationId: conversation, runId: first.run.id, id: "\(first.run.id):9", payload: Recorder.assistant("好了"))
        try store.finishAgentRun(conversationId: conversation, runId: first.run.id, status: .complete)
        let card = try store.writer.read { try Message.filter(sql: "kind = 'proposal'").fetchOne($0)! }
        _ = try store.acceptProposal(messageId: card.id, ledgerId: seed.ledger.id)
        let receiptB = try store.saveReceipt(ledgerId: seed.ledger.id, original: tinyPNG, image: tinyPNG)
        let second = try store.beginAgentRun(conversationId: conversation, text: "记小票B", receiptId: receiptB.id)
        try store.checkpointAgentMessage(conversationId: conversation, runId: second.run.id, id: "\(second.run.id):1", payload: Recorder.assistant("好"))
        try store.finishAgentRun(conversationId: conversation, runId: second.run.id, status: .complete)

        let run = try store.beginAgentRun(conversationId: conversation, text: "批量测试")
        var session = Session(store: store, prepared: run, turns: TurnRecorder(store: store, scope: .ledger(seed.ledger)))
        let receipts = [(receiptA.id.description, conversation.description, seed.ledger.id.description),
                        (receiptB.id.description, conversation.description, seed.ledger.id.description),
                        ("12345", conversation.description, seed.ledger.id.description)]
        let base = #""merchant":"便利店","currency":"JPY","payer":"小明""#
        let cases: [(String, String, String)] = [
            ("ok-basic", "propose_expense", #"{"merchant":"便利店","amount":"500","currency":"jpy","payer":" 小明 "}"#),
            ("ok-items-discount", "propose_expense", #"{"merchant":"超市","amount":"2500","currency":"JPY","payer":"小林","items":[{"name":"肉","amount":"2000","consumers":["小林","alice"]},{"name":"菜","amount":"800","quantity":3},{"name":"优惠","amount":"-300"}]}"#),
            ("ok-shares", "propose_expense", #"{"merchant":"KTV","amount":"9000","currency":"JPY","payer":"Alice","shares":[{"member":"小明","amount":"4000"},{"member":"小林","amount":"5000"}]}"#),
            ("ok-dates", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-10-02T12:30","ends_at":"2026-10-03T09:00"}"#),
            ("ok-date-only", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-10-02"}"#),
            ("ok-seconds", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-10-02T12:30:45"}"#),
            ("date-single-digits", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-10-2T9:05"}"#),
            ("ok-original", "propose_expense", #"{"merchant":"药妆","amount":"48.50","currency":"CNY","payer":"小明","original_amount":"1000","original_currency":"jpy"}"#),
            ("ok-usd-decimal", "propose_expense", #"{"merchant":"Duty Free","amount":"12.5","currency":"USD","payer":"ALICE"}"#),
            ("ok-place", "propose_expense", #"{\#(base),"amount":"980","category":"餐饮","note":"加面","place":{"name":"一兰","branch":"四条店","area":"京都 下京区"}}"#),
            ("ok-extra-key", "propose_expense", #"{\#(base),"amount":"500","foo":1}"#),
            ("ok-empty-consumers", "propose_expense", #"{\#(base),"amount":"600","consumers":[]}"#),
            ("ok-amount-spaces", "propose_expense", #"{\#(base),"amount":" 500 "}"#),
            ("ok-leading-zero", "propose_expense", #"{\#(base),"amount":"007"}"#),
            ("ok-receipt", "propose_expense", #"{\#(base),"amount":"500","receipt_id":"\#(receiptB.id)"}"#),
            ("malformed-number-amount", "propose_expense", #"{\#(base),"amount":500}"#),
            ("malformed-missing-payer", "propose_expense", #"{"merchant":"x","amount":"5","currency":"JPY"}"#),
            ("malformed-quantity-float", "propose_expense", #"{\#(base),"amount":"500","items":[{"name":"a","amount":"500","quantity":1.5}]}"#),
            ("quantity-two-point-zero", "propose_expense", #"{\#(base),"amount":"500","items":[{"name":"a","amount":"500","quantity":2.0}]}"#),
            ("unknown-member", "propose_expense", #"{"merchant":"x","amount":"500","currency":"JPY","payer":"Bob"}"#),
            ("unknown-consumer", "propose_expense", #"{\#(base),"amount":"500","consumers":["小明"," Carol "]}"#),
            ("invalid-amount-text", "propose_expense", #"{\#(base),"amount":"abc"}"#),
            ("invalid-amount-negative", "propose_expense", #"{\#(base),"amount":"-5"}"#),
            ("invalid-amount-zero", "propose_expense", #"{\#(base),"amount":"0"}"#),
            ("invalid-amount-fraction-jpy", "propose_expense", #"{\#(base),"amount":"1.5"}"#),
            ("invalid-amount-fullwidth", "propose_expense", #"{\#(base),"amount":"１２"}"#),
            ("invalid-amount-comma", "propose_expense", #"{\#(base),"amount":"1,000"}"#),
            ("invalid-amount-huge", "propose_expense", #"{\#(base),"amount":"99999999999999999999"}"#),
            ("invalid-currency", "propose_expense", #"{"merchant":"x","amount":"5","currency":"YEN","payer":"小明"}"#),
            ("invalid-currency-symbol", "propose_expense", #"{"merchant":"x","amount":"5","currency":"¥","payer":"小明"}"#),
            ("invalid-date", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"10/02"}"#),
            ("invalid-date-month", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-13-01T10:00"}"#),
            ("ends-before", "propose_expense", #"{\#(base),"amount":"500","occurred_at":"2026-10-03T10:00","ends_at":"2026-10-02T10:00"}"#),
            ("empty-items", "propose_expense", #"{\#(base),"amount":"500","items":[]}"#),
            ("empty-item-name", "propose_expense", #"{\#(base),"amount":"500","items":[{"name":"  ","amount":"500"}]}"#),
            ("zero-quantity", "propose_expense", #"{\#(base),"amount":"500","items":[{"name":"a","amount":"500","quantity":0}]}"#),
            ("item-total-mismatch", "propose_expense", #"{\#(base),"amount":"500","items":[{"name":"a","amount":"400"}]}"#),
            ("share-mismatch", "propose_expense", #"{\#(base),"amount":"500","shares":[{"member":"小明","amount":"100"}]}"#),
            ("share-duplicate", "propose_expense", #"{\#(base),"amount":"500","shares":[{"member":"小明","amount":"250"},{"member":"小明","amount":"250"}]}"#),
            ("empty-shares", "propose_expense", #"{\#(base),"amount":"500","shares":[]}"#),
            ("original-same-currency", "propose_expense", #"{\#(base),"amount":"500","original_amount":"500","original_currency":"JPY"}"#),
            ("original-invalid", "propose_expense", #"{"merchant":"x","amount":"5","currency":"CNY","payer":"小明","original_amount":"x","original_currency":"JPY"}"#),
            ("receipt-unknown", "propose_expense", #"{\#(base),"amount":"500","receipt_id":"12345"}"#),
            ("receipt-not-digits", "propose_expense", #"{\#(base),"amount":"500","receipt_id":"abc"}"#),
            ("receipt-used", "propose_expense", #"{\#(base),"amount":"500","receipt_id":"\#(receiptA.id)"}"#),
            ("repayment-ok", "propose_repayment", #"{"from":"小林","to":"小明","amount":"200","currency":"cny","note":"微信"}"#),
            ("repayment-same", "propose_repayment", #"{"from":"小明","to":" 小明","amount":"200","currency":"CNY"}"#),
            ("repayment-unknown", "propose_repayment", #"{"from":"Bob","to":"小明","amount":"200","currency":"CNY"}"#),
            ("repayment-currency", "propose_repayment", #"{"from":"小林","to":"小明","amount":"200","currency":"RMB1"}"#),
            ("repayment-amount", "propose_repayment", #"{"from":"小林","to":"小明","amount":"0","currency":"CNY"}"#),
            ("repayment-malformed", "propose_repayment", #"{"from":"小林"}"#),
            ("ledger-in-ledger-scope", "propose_ledger", #"{"name":"x","currency":"JPY","members":[]}"#),
        ]
        for (record, name, arguments) in cases { try session.call(record, name, arguments, receipts: receipts) }
        try session.turns.write("tools-ledger")
    }

    @Test func homeTools() throws {
        let seed = try Seed()
        let store = seed.store
        _ = try store.createLedger(name: "东京", currency: "JPY", myName: "小明")
        _ = try store.createLedger(name: " 东京 ", currency: "JPY", myName: "小明")
        let archived = try store.createLedger(name: "巴黎", currency: "EUR", myName: "小明").ledger
        try store.archiveLedger(id: archived.id)
        let home = try store.openConversation(scope: .home).id
        let run = try store.beginAgentRun(conversationId: home, text: "批量测试")
        var session = Session(store: store, prepared: run, turns: TurnRecorder(store: store, scope: .home))
        let expense = #""merchant":"打车","amount":"3000","currency":"JPY","payer":"小明""#
        let cases: [(String, String, String)] = [
            ("home-expense-ok", "propose_expense", #"{"ledger":"京都 2026.10",\#(expense)}"#),
            ("home-expense-spaces", "propose_expense", #"{"ledger":"  京都 2026.10 ",\#(expense)}"#),
            ("home-expense-unknown", "propose_expense", #"{"ledger":"巴黎",\#(expense)}"#),
            ("home-expense-ambiguous", "propose_expense", #"{"ledger":"东京",\#(expense)}"#),
            ("home-expense-missing", "propose_expense", #"{\#(expense)}"#),
            ("home-expense-empty", "propose_expense", #"{"ledger":"  ",\#(expense)}"#),
            ("home-expense-bad-member", "propose_expense", #"{"ledger":"京都 2026.10","merchant":"x","amount":"3","currency":"JPY","payer":"Zed"}"#),
            ("ledger-ok", "propose_ledger", #"{"name":" 冲绳 2026.10 ","currency":"JPY","members":["小林"," 阿May ","小林","小明",""],"myName":" 小明 ","startsOn":"2026-10-09","endsOn":"2026-10-12","cover":"island"}"#),
            ("ledger-lowercase-currency", "propose_ledger", #"{"name":"x","currency":"jpy","members":[]}"#),
            ("ledger-bad-settlement", "propose_ledger", #"{"name":"x","currency":"JPY","settlementCurrency":"cny","members":[]}"#),
            ("ledger-bad-date", "propose_ledger", #"{"name":"x","currency":"JPY","members":[],"startsOn":"2026-02-30"}"#),
            ("ledger-short-date", "propose_ledger", #"{"name":"x","currency":"JPY","members":[],"startsOn":"2026-2-3"}"#),
            ("ledger-start-after-end", "propose_ledger", #"{"name":"x","currency":"JPY","members":[],"startsOn":"2026-10-12","endsOn":"2026-10-09"}"#),
            ("ledger-empty-name", "propose_ledger", #"{"name":"  ","currency":"JPY","members":[]}"#),
            ("ledger-bad-cover", "propose_ledger", #"{"name":"x","currency":"JPY","members":[],"cover":"moon"}"#),
            ("ledger-malformed", "propose_ledger", #"{"name":"x"}"#),
            ("home-repayment", "propose_repayment", #"{"from":"小林","to":"小明","amount":"200","currency":"CNY"}"#),
        ]
        for (record, name, arguments) in cases { try session.call(record, name, arguments) }
        try session.turns.write("tools-home")
    }
}
