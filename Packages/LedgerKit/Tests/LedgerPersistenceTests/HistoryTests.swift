import Darwin
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func historyMessage(_ store: LedgerStore, _ conversation: EntityID, _ text: String, at: Double,
                            kind: MessageKind = .text, payload: String? = nil, status: MessageStatus = .complete) throws -> Message {
    let message = Message(id: EntityID(), conversationId: conversation, role: .user, text: text, status: status,
                          createdAt: Date(timeIntervalSince1970: at), updatedAt: Date(timeIntervalSince1970: at), kind: kind, payload: payload)
    try store.writer.write { try message.insert($0) }
    return message
}
private func historyMatches(_ value: [String: Any]) -> [String] {
    (value["matches"] as? [[String: Any]] ?? []).compactMap { $0["message_id"] as? String }
}
private func historyError(_ value: [String: Any]) -> String? { (value["error"] as? [String: Any])?["code"] as? String }

@Test func historySearchKeepsCJKKeywordsNamesAndCurrencyLiteral() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home)
    let first = try historyMessage(store, conversation.id, "京都酒店早餐 １２００ ＣＮＹ 星野リゾート", at: 1)
    _ = try historyMessage(store, conversation.id, "大阪早餐 1200 USD", at: 2)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Find earlier details").run
    let result = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["京都 早餐", "1200 cny"], "match": "all"])
    #expect(historyMatches(result) == [first.id.description])
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["星野リゾート"]])) == [first.id.description])
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["京都 早餐"], "mode": "literal"])).isEmpty)
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["' OR 1=1 --"]])).isEmpty)
}

@Test func historyScopeAndOriginCutoffExcludeOtherChatsAndCurrentInput() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let before = try historyMessage(store, home.id, "Origin hotel", at: 1)
    _ = try historyMessage(store, home.id, "Later hotel", at: 3)
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    try store.writer.write { try $0.execute(sql: "UPDATE conversation SET referenceConversationId=?,referenceUntil=? WHERE id=?", arguments: [home.id.description, Date(timeIntervalSince1970: 2), conversation.id.description]) }
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Current hotel").run
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hotel"]])).isEmpty)
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["scope": "origin", "queries": ["hotel"]])) == [before.id.description])
    #expect(historyError(try store.harnessChatHistory(runId: run.id.description, operation: "read", arguments: ["anchor_message_id": before.id.description])) == "scope_unavailable")
    try store.writer.write { try $0.execute(sql: "UPDATE member SET deletedAt=? WHERE ledgerId=?", arguments: [Date(), ledger.id.description]) }
    #expect(historyError(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hotel"]])) == "scope_unavailable")
}

@Test func historyCursorSurvivesNewerMessagesButRejectsChangedHistoryAndQuery() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home)
    let first = try historyMessage(store, conversation.id, "Hotel one", at: 1)
    let second = try historyMessage(store, conversation.id, "Hotel two", at: 2)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Find hotels").run
    let initial = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hotel"], "limit": 1])
    #expect(historyMatches(initial) == [second.id.description])
    let cursor = try #require(initial["next_cursor"] as? String)
    _ = try historyMessage(store, conversation.id, "Hotel after the run", at: Date().timeIntervalSince1970 + 5)
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hotel"], "limit": 1, "cursor": cursor])) == [first.id.description])
    #expect(historyError(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["different"], "limit": 1, "cursor": cursor])) == "invalid_arguments")
    try store.writer.write { try $0.execute(sql: "UPDATE message SET text='Corrected' WHERE id=?", arguments: [first.id.description]) }
    #expect(historyError(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hotel"], "limit": 1, "cursor": cursor])) == "cursor_expired")
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["corrected"]])) == [first.id.description])
    try store.writer.write { try $0.execute(sql: "DELETE FROM message WHERE id=?", arguments: [first.id.description]) }
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["corrected"]])).isEmpty)
}

@Test func historyReadKeepsAnchorAndContinuesLongUnicodeMessage() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home)
    _ = try historyMessage(store, conversation.id, String(repeating: "before", count: 3000), at: 1)
    let text = String(repeating: "🧳京都", count: 9000)
    let anchor = try historyMessage(store, conversation.id, text, at: 2)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Read").run
    var page = try store.harnessChatHistory(runId: run.id.description, operation: "read", arguments: ["anchor_message_id": anchor.id.description])
    #expect(page["previous_cursor"] is String)
    var result = ""
    var pages = 0
    while true {
        let messages = try #require(page["messages"] as? [[String: Any]])
        #expect(messages.contains { $0["message_id"] as? String == anchor.id.description })
        #expect(messages.reduce(0) { $0 + ($1["text"] as? String ?? "").unicodeScalars.count } <= 12000)
        result += messages.filter { $0["message_id"] as? String == anchor.id.description }.compactMap { $0["text"] as? String }.joined()
        pages += 1
        guard let cursor = page["next_cursor"] as? String else { break }
        #expect(pages < 5)
        page = try store.harnessChatHistory(runId: run.id.description, operation: "read", arguments: ["cursor": cursor])
    }
    #expect(result == text)
}

@Test func historyExcludesIncompleteAndInternalMessagesAndFindsCardValues() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home)
    _ = try historyMessage(store, conversation.id, "hidden", at: 1, kind: .compaction)
    _ = try historyMessage(store, conversation.id, "hidden", at: 2, status: .failed)
    let card = try historyMessage(store, conversation.id, "", at: 3, kind: .booking, payload: #"{"title":"Kyoto Hotel","amount":"1200","currency":"JPY","ledgerId":"secret-id"}"#)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Find").run
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["hidden", "secret-id"]])).isEmpty)
    #expect(historyMatches(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["Kyoto 1200 JPY"]])) == [card.id.description])
    #expect(historyError(try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["Kyoto"], "limit": true])) == "invalid_arguments")
}

@Test func historySearchBenchmarkOnCurrentDevice() throws {
    for count in [1000, 10_000] {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let preparedAt = Date()
        try store.writer.write { db in
            for index in 0..<count {
                let text = "京都 朝食 coffee ¥1200 JPY. Star hotel ロビー集合。訂正: Alice paid, Bob did not. Message \(index) " + (index == 0 ? "rare-anchor" : "")
                try Message(id: EntityID(), conversationId: conversation.id, role: .user, text: text, status: .complete,
                            createdAt: Date(timeIntervalSince1970: Double(index + 1)), updatedAt: Date(timeIntervalSince1970: Double(index + 1))).insert(db)
            }
        }
        let prepareMs = Date().timeIntervalSince(preparedAt) * 1000
        let run = try store.beginAgentRun(conversationId: conversation.id, text: "Search benchmark").run
        let before = try store.writer.read { try Int.fetchOne($0, sql: "SELECT page_count*page_size FROM pragma_page_count(),pragma_page_size()")! }
        var measurements: [[String: Any]] = []
        for (name, query, expected) in [("frequent", "京都 朝食", 20), ("rare", "rare-anchor", 1), ("absent", "missing-needle", 0)] {
            var elapsed: [Double] = []
            for _ in 0..<10 {
                let start = Date()
                let result = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": [query], "limit": 20])
                elapsed.append(Date().timeIntervalSince(start) * 1000)
                #expect(historyMatches(result).count == expected)
            }
            let ordered = elapsed.sorted()
            measurements.append(["case": name, "samples_ms": elapsed, "p50_ms": ordered[4], "p95_ms": ordered[9]])
        }
        let after = try store.writer.read { try Int.fetchOne($0, sql: "SELECT page_count*page_size FROM pragma_page_count(),pragma_page_size()")! }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let report: [String: Any] = ["process_peak_rss_bytes": usage.ru_maxrss, "messages": count, "prepare_ms": prepareMs, "database_bytes_before": before, "database_bytes_after": after,
                                     "queries": measurements, "os": ProcessInfo.processInfo.operatingSystemVersionString]
        print("HISTORY_BENCHMARK " + String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
