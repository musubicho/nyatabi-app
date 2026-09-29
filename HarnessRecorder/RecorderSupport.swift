import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
@testable import Musubicho

func orNull(_ value: Any?) -> Any { value ?? NSNull() }

enum Recorder {
    static let regionTimeZones = ["CN": "Asia/Shanghai", "US": "America/Los_Angeles", "JP": "Asia/Tokyo"]

    static let localeTag: String = {
        let region = Locale.current.region?.identifier ?? "US"
        let zone = regionTimeZones[region] ?? "UTC"
        setenv("TZ", zone, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = TimeZone(identifier: zone)!
        precondition(TimeZone.current.identifier == zone, "time zone override failed: \(TimeZone.current.identifier)")
        return Locale.current.identifier(.bcp47)
    }()

    static var directory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Packages/Harness/fixtures/\(localeTag)")
    }

    static func write(_ name: String, _ value: [String: Any]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: directory.appending(path: "\(name).json"))
    }

    static func env(_ store: LedgerStore, now: Date = Date()) -> [String: Any] {
        _ = localeTag
        return ["now": now.timeIntervalSince1970 * 1000, "locale": Locale.current.identifier(.bcp47),
                "timeZone": TimeZone.current.identifier, "actorId": store.actorId.description]
    }

    static func json(_ string: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(string.utf8), options: [.fragmentsAllowed])
    }

    static func encodable<T: Encodable>(_ value: T) throws -> Any {
        try json(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
    }

    static func settings(_ provider: AgentProviderKind = .anthropic, images: Bool = true) -> AgentSettings {
        AgentSettings(provider: provider, model: provider == .anthropic ? "claude-opus-5" : "deepseek-chat",
                      baseURL: provider == .anthropic ? "https://api.openai.com/v1" : "https://api.deepseek.com/v1",
                      apiKey: "test-key", readsImages: images)
    }

    static func ledgerFacts(_ store: LedgerStore) throws -> [String: Any] {
        let ids = try store.writer.read { try String.fetchAll($0, sql: "SELECT id FROM ledger") }
        return Dictionary(uniqueKeysWithValues: try ids.map { ($0, orNull(try store.harnessLedgerFacts(ledgerId: $0))) })
    }

    static func ports(_ store: LedgerStore, receipts: [(String, String, String)] = [], transcripts: Bool = true) throws -> [String: Any] {
        let conversations = try store.writer.read { try String.fetchAll($0, sql: "SELECT id FROM conversation") }
        let ledgerIds = try store.writer.read { try String.fetchAll($0, sql: "SELECT id FROM ledger") }
        var references: [String: Any] = [:]
        for id in conversations {
            guard let row = try store.harnessConversation(id: id), let ref = row["referenceConversationId"] as? String,
                  let until = row["referenceUntil"] as? String else { continue }
            references["\(ref)|\(until)"] = try store.harnessReferenceMessages(conversationId: ref, until: until)
        }
        var memories: [String: Any] = ["user": try store.harnessMemories(ledgerId: nil)]
        for id in ledgerIds { memories[id] = try store.harnessMemories(ledgerId: id) }
        return [
            "ledgerFacts": try ledgerFacts(store),
            "activeLedgers": try store.harnessActiveLedgers(),
            "ledgers": Dictionary(uniqueKeysWithValues: try ledgerIds.map { ($0, orNull(try store.harnessLedger(id: $0))) }),
            "profile": orNull(try store.harnessProfile()),
            "conversations": Dictionary(uniqueKeysWithValues: try conversations.map { ($0, orNull(try store.harnessConversation(id: $0))) }),
            "pendingReceiptIds": Dictionary(uniqueKeysWithValues: try conversations.map { ($0, try store.harnessPendingReceiptIds(conversationId: $0)) }),
            "receipts": Dictionary(uniqueKeysWithValues: try receipts.map { ("\($0.0)|\($0.1)|\($0.2)", orNull(try store.harnessReceipt(id: $0.0, conversationId: $0.1, ledgerId: $0.2))) }),
            "referenceMessages": references,
            "proposalCards": Dictionary(uniqueKeysWithValues: try conversations.map { ($0, try store.harnessProposalCards(conversationId: $0)) }),
            "memories": memories,
            "messages": !transcripts ? [:] : Dictionary(uniqueKeysWithValues: try conversations.map { id in
                let ids = try store.agentTranscript(conversationId: EntityID(id)!).map(\.id)
                return (id, try store.harnessMessages(conversationId: id, ids: ids))
            }),
        ]
    }

    static func assistant(_ text: String, calls: [(id: String, name: String, arguments: String)] = [], stop: String? = nil) -> String {
        var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
        for call in calls {
            content.append(["type": "toolCall", "id": call.id, "name": call.name,
                            "arguments": try! JSONSerialization.jsonObject(with: Data(call.arguments.utf8))])
        }
        let payload: [String: Any] = ["role": "assistant", "content": content, "stopReason": stop ?? (calls.isEmpty ? "stop" : "toolUse"),
                                      "api": "anthropic-messages", "provider": "anthropic", "model": "claude-opus-5",
                                      "usage": ["input": 10, "output": 5, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 15,
                                                "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]],
                                      "timestamp": Date().timeIntervalSince1970 * 1000]
        return String(decoding: try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
    }

    static func toolResult(_ execution: AgentToolExecution) -> String { execution.resultJSON }
}
