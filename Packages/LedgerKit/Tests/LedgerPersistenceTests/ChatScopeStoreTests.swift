import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func insertV9Ledger(_ db: Database, id: UUID, name: String, actor: UUID, createdAt: Date) throws {
    try db.execute(sql: "INSERT INTO ledger (id,name,type,defaultCurrency,settlementCurrency,createdAt,updatedAt,version,createdBy,updatedBy) VALUES (?,?,'trip','JPY','CNY',?,?,1,?,?)",
                   arguments: [id.uuidString, name, createdAt, createdAt, actor.uuidString, actor.uuidString])
}

private func insertV9Conversation(_ db: Database, id: UUID, ledger: UUID, createdAt: Date, historyVersion: Int = 0) throws {
    try db.execute(sql: "INSERT INTO conversation (id,ledgerId,createdAt,updatedAt,agentHistoryVersion) VALUES (?,?,?,?,?)",
                   arguments: [id.uuidString, ledger.uuidString, createdAt, createdAt, historyVersion])
}

private func insertV9Message(_ db: Database, id: UUID, conversation: UUID, text: String, at: Date) throws {
    try db.execute(sql: "INSERT INTO message (id,conversationId,role,text,status,createdAt,updatedAt) VALUES (?,?,'user',?,'complete',?,?)",
                   arguments: [id.uuidString, conversation.uuidString, text, at, at])
}

@Test func v10MergesDuplicateLedgerConversationsAndKeepsData() throws {
    var config = Configuration()
    config.foreignKeysEnabled = true
    let queue = try DatabaseQueue(configuration: config)
    try Migrations.migrator.migrate(queue, upTo: "v9")
    let actor = UUID(), tokyo = UUID(), osaka = UUID()
    let older = UUID(), newer = UUID(), single = UUID()
    let first = UUID(), second = UUID(), third = UUID()
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    try queue.write { db in
        try insertV9Ledger(db, id: tokyo, name: "Tokyo", actor: actor, createdAt: base)
        try insertV9Ledger(db, id: osaka, name: "Osaka", actor: actor, createdAt: base)
        try insertV9Conversation(db, id: older, ledger: tokyo, createdAt: base, historyVersion: 1)
        try insertV9Conversation(db, id: newer, ledger: tokyo, createdAt: base.addingTimeInterval(60), historyVersion: 1)
        try insertV9Conversation(db, id: single, ledger: osaka, createdAt: base, historyVersion: 1)
        try insertV9Message(db, id: first, conversation: older, text: "old", at: base)
        try insertV9Message(db, id: second, conversation: newer, text: "new", at: base.addingTimeInterval(61))
        try insertV9Message(db, id: third, conversation: single, text: "osaka", at: base)
        try db.execute(sql: "INSERT INTO agentTranscript (conversationId,id,sequence,payload) VALUES (?,'t1',1,'{}')", arguments: [older.uuidString])
        try db.execute(sql: "INSERT INTO agentTranscript (conversationId,id,sequence,payload) VALUES (?,'t1',1,'{}')", arguments: [newer.uuidString])
        try db.execute(sql: "INSERT INTO agentTranscript (conversationId,id,sequence,payload) VALUES (?,'t1',1,'{}')", arguments: [single.uuidString])
        try db.execute(sql: "INSERT INTO agentToolExecution (conversationId,assistantMessageId,toolCallId,name,arguments,result,completedAt) VALUES (?,'t1','call-0','propose_expense','{}','{}',?)",
                       arguments: [older.uuidString, base])
        try db.execute(sql: "INSERT INTO agentToolExecution (conversationId,assistantMessageId,toolCallId,name,arguments,result,completedAt) VALUES (?,'t1','call-0','propose_expense','{}','{}',?)",
                       arguments: [single.uuidString, base])
    }

    _ = try LedgerStore(writer: queue, actorId: actor)

    try queue.read { db in
        let conversations = try Conversation.fetchAll(db)
        #expect(Set(conversations.map(\.id)) == [newer, single])
        #expect(conversations.allSatisfy { $0.scope == .ledger })
        #expect(try Message.fetchAll(db).filter { $0.conversationId == newer }.map(\.id).sorted { $0.uuidString < $1.uuidString } == [first, second].sorted { $0.uuidString < $1.uuidString })
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentTranscript WHERE conversationId = ?", arguments: [newer.uuidString]) == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT agentHistoryVersion FROM conversation WHERE id = ?", arguments: [newer.uuidString]) == 0)
        #expect(try Int.fetchOne(db, sql: "SELECT agentHistoryVersion FROM conversation WHERE id = ?", arguments: [single.uuidString]) == 1)
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentTranscript WHERE conversationId = ?", arguments: [single.uuidString]) == 1)
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentToolExecution WHERE conversationId = ?", arguments: [single.uuidString]) == 1)
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentToolExecution WHERE conversationId IN (?, ?)", arguments: [older.uuidString, newer.uuidString]) == 0)
    }
    #expect(throws: (any Error).self) {
        try queue.write { try insertV9Conversation($0, id: UUID(), ledger: osaka, createdAt: base) }
    }
}

@Test func homeConversationIsUniqueAndLedgerConversationsStaySeparate() throws {
    let store = try LedgerStore.inMemory()
    let (tokyo, _) = try store.createLedger(name: "Tokyo", currency: "JPY", myName: "innei")
    let (osaka, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "innei")
    let home = try store.openConversation(scope: .home)
    #expect(try store.openConversation(scope: .home).id == home.id)
    #expect(home.scope == .home && home.ledgerId == nil)
    let a = try store.openConversation(scope: .ledger(tokyo.id))
    #expect(try store.openConversation(ledgerId: tokyo.id).id == a.id)
    #expect(try store.openConversation(scope: .ledger(osaka.id)).id != a.id)
    #expect(a.scope == .ledger && a.ledgerId == tokyo.id)
}

@Test func profileIsBackfilledFromNewestLedgerOnce() throws {
    let queue = try DatabaseQueue()
    let actor = UUID()
    let first = try LedgerStore(writer: queue, actorId: actor)
    _ = try first.createLedger(name: "Old", currency: "CNY", myName: "old-me")
    _ = try first.createLedger(name: "New", currency: "CNY", myName: "innei")
    try queue.write { try $0.execute(sql: "DELETE FROM profile") }

    let reopened = try LedgerStore(writer: queue, actorId: actor)
    #expect(try reopened.profile()?.displayName == "innei")
    try reopened.setProfileName("  百合  ")
    #expect(try LedgerStore(writer: queue, actorId: actor).profile()?.displayName == "百合")
    #expect(throws: LedgerInputError.emptyName) { try reopened.setProfileName("   ") }
    #expect(try LedgerStore.inMemory().profile() == nil)
}

@Test func createLedgerAddsMeMembersNoteAndDates() throws {
    let store = try LedgerStore.inMemory()
    try store.setProfileName("innei")
    let (ledger, me) = try store.createLedger(name: "冲绳", type: "group", currency: "JPY", settlementCurrency: "CNY",
                                              note: "自驾，住那霸", startsOn: "2026-10-05", endsOn: "2026-10-09",
                                              members: ["百合", " INNEI ", "阿猫", "百合"])
    #expect(me.name == "innei")
    #expect(ledger.type == "group" && ledger.note == "自驾，住那霸")
    #expect(ledger.startsOn == "2026-10-05" && ledger.endsOn == "2026-10-09")
    let names = try store.participants(ledgerId: ledger.id).map(\.name)
    #expect(names.sorted() == ["innei", "百合", "阿猫"].sorted())
}

@Test func createLedgerNeedsAnIdentityAndValidDates() throws {
    let store = try LedgerStore.inMemory()
    #expect(throws: LedgerInputError.unknownMe) { try store.createLedger(name: "冲绳", currency: "JPY") }
    let (_, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    #expect(me.name == "innei")
    #expect(try store.profile()?.displayName == "innei")
    #expect(try store.createLedger(name: "大阪", currency: "JPY", myName: "百合").me.name == "百合")
    #expect(try store.profile()?.displayName == "innei")
    #expect(throws: LedgerInputError.invalidDates) { try store.createLedger(name: "x", currency: "JPY", startsOn: "2026-10-09", endsOn: "2026-10-05") }
    #expect(throws: LedgerInputError.invalidDates) { try store.createLedger(name: "x", currency: "JPY", startsOn: "10/05") }
}

@Test func referenceExcerptStopsAtCutoffSkipsCardsAndTruncates() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    try store.writer.write { db in
        for index in 0..<25 {
            let at = base.addingTimeInterval(Double(index))
            try Message(id: UUID(), conversationId: home.id, role: index.isMultiple(of: 2) ? .user : .assistant,
                        text: "msg\(index)", status: .complete, createdAt: at, updatedAt: at).insert(db)
        }
        let card = base.addingTimeInterval(30)
        try Message(id: UUID(), conversationId: home.id, role: .assistant, text: "", status: .complete,
                    createdAt: card, updatedAt: card, kind: .proposal, payload: "{\"merchant\":\"card\"}").insert(db)
        try Message(id: UUID(), conversationId: home.id, role: .assistant, text: "failed", status: .failed,
                    createdAt: card, updatedAt: card).insert(db)
        let late = base.addingTimeInterval(100)
        try Message(id: UUID(), conversationId: home.id, role: .user, text: "after cutoff", status: .complete,
                    createdAt: late, updatedAt: late).insert(db)
    }
    let excerpt = try #require(try store.referenceExcerpt(conversationId: home.id, until: base.addingTimeInterval(50)))
    #expect(!excerpt.contains("msg4\n") && !excerpt.contains("msg0"))
    #expect(excerpt.contains("msg5") && excerpt.contains("msg24"))
    #expect(!excerpt.contains("card") && !excerpt.contains("failed") && !excerpt.contains("after cutoff"))

    try store.writer.write { db in
        let long = String(repeating: "长", count: 5000)
        try Message(id: UUID(), conversationId: home.id, role: .user, text: long, status: .complete,
                    createdAt: base.addingTimeInterval(200), updatedAt: base.addingTimeInterval(200)).insert(db)
    }
    let truncated = try #require(try store.referenceExcerpt(conversationId: home.id, until: base.addingTimeInterval(300)))
    #expect(truncated.count <= 4000)
    #expect(try store.referenceExcerpt(conversationId: home.id, until: base) == nil)
}

@Test func referenceExcerptKeepsWholeMessagesWithinBudget() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let base = Date(timeIntervalSince1970: 1_790_000_000)
    try store.writer.write { db in
        for (index, mark) in ["A", "B", "C"].enumerated() {
            let at = base.addingTimeInterval(Double(index))
            try Message(id: UUID(), conversationId: home.id, role: .user, text: mark + String(repeating: "x", count: 1500),
                        status: .complete, createdAt: at, updatedAt: at).insert(db)
        }
    }
    let excerpt = try #require(try store.referenceExcerpt(conversationId: home.id, until: base.addingTimeInterval(10)))
    #expect(excerpt.count <= 4000)
    #expect(excerpt.hasPrefix("用户：B"))
    #expect(excerpt.contains("用户：C"))
}
