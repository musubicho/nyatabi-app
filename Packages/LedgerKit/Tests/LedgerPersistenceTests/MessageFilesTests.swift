import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func csvFile(rows: Int, name: String = "Splitwise.csv") -> AgentFile {
    let lines = ["Date,Description,Cost,Currency"] + (1...rows).map { "2026-09-\(String(format: "%02d", $0 % 28 + 1)),Item \($0),\($0)00,JPY" }
    return AgentFile(name: name, kind: .csv, data: Data(lines.joined(separator: "\n").utf8))
}

private func conversation(_ store: LedgerStore) throws -> EntityID {
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    return try store.openConversation(ledgerId: ledger.id).id
}

@Suite struct MessageFilesTests {
    @Test func sentFileReachesTheModelAsNameIdAndFirstRows() throws {
        let store = try LedgerStore.inMemory()
        let prepared = try store.beginAgentRun(conversationId: try conversation(store), text: "Import this", files: [csvFile(rows: 30)])
        let files = try store.messageFiles(messageId: prepared.run.userMessageId)
        let file = try #require(files.first)
        #expect(files.count == 1 && file.name == "Splitwise.csv" && file.kind == .csv)
        let input = try #require(prepared.inputJSON)
        #expect(input.contains("file id \(file.id.description)"))
        #expect(input.contains(#"Sheet \"Sheet1\": 31 rows, 4 columns"#))
        #expect(input.contains(#"20: [\"2026-09-20\",\"Item 19\",\"1900\",\"JPY\"]"#))
        #expect(!input.contains("Item 20\\\""))
    }

    @Test func readFilePagesASheetOfAFileInTheSameChat() throws {
        let store = try LedgerStore.inMemory()
        let prepared = try store.beginAgentRun(conversationId: try conversation(store), text: "", files: [csvFile(rows: 30)])
        let id = try #require(try store.messageFiles(messageId: prepared.run.userMessageId).first).id.description
        let run = prepared.run.id.description
        let first = try store.harnessReadFile(runId: run, arguments: ["file": id, "limit": 20])
        #expect((first["rows"] as? [[String]])?.count == 20)
        #expect(first["total_rows"] as? Int == 31 && first["next_offset"] as? Int == 20 && first["sheet"] as? String == "Sheet1")
        let last = try store.harnessReadFile(runId: run, arguments: ["file": id, "offset": 20, "limit": 500])
        #expect((last["rows"] as? [[String]])?.last == ["2026-09-03", "Item 30", "3000", "JPY"])
        #expect(last["next_offset"] == nil)
        #expect(try store.harnessReadFile(runId: run, arguments: ["file": id, "sheet": "Other"])["error"] as? String == #"No sheet "Other". Sheets: "Sheet1"."#)
        #expect(try store.harnessReadFile(runId: run, arguments: ["file": id, "limit": 501])["error"] != nil)
        #expect(try store.harnessReadFile(runId: run, arguments: ["file": "../ledger.sqlite"])["error"] != nil)
    }

    @Test func readFileCannotReachAnotherChatsFile() throws {
        let store = try LedgerStore.inMemory()
        let mine = try store.beginAgentRun(conversationId: try conversation(store), text: "", files: [csvFile(rows: 3)])
        let id = try #require(try store.messageFiles(messageId: mine.run.userMessageId).first).id.description
        let other = try store.beginAgentRun(conversationId: try conversation(store), text: "hi")
        #expect(try store.harnessReadFile(runId: other.run.id.description, arguments: ["file": id])["error"] as? String == "No file \(id) in this chat.")
    }

    @Test func unreadableOrOversizedFilesAreRefusedBeforeTheMessageIsSaved() throws {
        let store = try LedgerStore.inMemory()
        let chat = try conversation(store)
        let count = { try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM message") } }
        let before = try count()
        #expect(throws: MessageFileError.unreadable) {
            try store.beginAgentRun(conversationId: chat, text: "", files: [AgentFile(name: "a.xlsx", kind: .xlsx, data: Data("nope".utf8))])
        }
        #expect(throws: MessageFileError.tooLarge) {
            try store.beginAgentRun(conversationId: chat, text: "", files: [AgentFile(name: "a.csv", kind: .csv, data: Data(count: 10 * 1024 * 1024 + 1))])
        }
        #expect(throws: MessageFileError.tooMany) { try store.beginAgentRun(conversationId: chat, text: "", files: Array(repeating: csvFile(rows: 1), count: 4)) }
        #expect(try count() == before)
    }

    @Test func retryKeepsTheFileInTheModelMessage() throws {
        let store = try LedgerStore.inMemory()
        let chat = try conversation(store)
        let prepared = try store.beginAgentRun(conversationId: chat, text: "", files: [csvFile(rows: 3)])
        try store.finishAgentRun(conversationId: chat, runId: prepared.run.id, status: .failed, error: "HTTP 500")
        let restarted = try store.restartTurn(conversationId: chat, userMessageId: prepared.run.userMessageId, text: nil)
        #expect(try #require(restarted.inputJSON).contains("Splitwise.csv"))
    }
}
