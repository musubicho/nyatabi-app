import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

struct HarnessContractTests {
    nonisolated(unsafe) static let scenarios: [[String: Any]] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Harness/contracts/store.json")
        let data = try! Data(contentsOf: url)
        return (try! JSONSerialization.jsonObject(with: data) as! [String: Any])["scenarios"] as! [[String: Any]]
    }()

    static func caseName(_ error: AgentStoreError) -> String {
        String(String(describing: error).prefix { $0 != "(" })
    }

    static func substitute(_ value: Any, _ aliases: [String: String]) -> Any {
        switch value {
        case let text as String:
            let regex = try! NSRegularExpression(pattern: #"\$([A-Z][A-Z0-9]*)"#)
            var result = text
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                let name = String(text[Range(match.range(at: 1), in: text)!])
                if let replacement = aliases[name] { result.replaceSubrange(Range(match.range, in: result)!, with: replacement) }
            }
            return result
        case let array as [Any]: return array.map { substitute($0, aliases) }
        case let object as [String: Any]: return object.mapValues { substitute($0, aliases) }
        default: return value
        }
    }

    @Test(arguments: 0..<scenarios.count)
    func storeContract(_ index: Int) throws {
        let scenario = Self.scenarios[index]
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Contract", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        var aliases = ["C": conversation.description, "S1": EntityID().description, "S2": EntityID().description]
        var saved: [String: Data] = [:]
        for step in scenario["steps"] as! [[String: Any]] {
            if let alias = step["begin"] as? String {
                var outcome = "ok"
                do { aliases[alias] = try store.beginAgentRun(conversationId: conversation, text: step["text"] as! String).run.id.description }
                catch let error as AgentStoreError { outcome = Self.caseName(error) }
                #expect(outcome == (step["expect"] as? String ?? "ok"), "\(scenario["name"]!) begin")
                continue
            }
            if let alias = step["finish"] as? String {
                try store.finishAgentRun(conversationId: conversation, runId: EntityID(aliases[alias]!)!, status: .failed)
                continue
            }
            let parts = (step["call"] as! String).split(separator: ".").map(String.init)
            let arguments = try JSONSerialization.data(withJSONObject: Self.substitute(step["args"]!, aliases))
            var outcome = "ok"
            var result = Data()
            do { result = try store.harnessCall(target: parts[0], method: parts[1], arguments: arguments) }
            catch let error as AgentStoreError { outcome = Self.caseName(error) }
            #expect(outcome == step["expect"] as? String, "\(scenario["name"]!) \(step["call"]!)")
            if let name = step["save"] as? String { saved[name] = result }
            if let name = step["equals"] as? String { #expect(result == saved[name], "\(scenario["name"]!) replay") }
            if let key = step["present"] as? String {
                #expect(!((try JSONSerialization.jsonObject(with: result) as? [String: Any])?[key] is NSNull), "\(scenario["name"]!) \(key)")
            }
            if let length = step["length"] as? Int {
                #expect((try JSONSerialization.jsonObject(with: result) as? [Any])?.count == length, "\(scenario["name"]!) length")
            }
        }
    }
}
