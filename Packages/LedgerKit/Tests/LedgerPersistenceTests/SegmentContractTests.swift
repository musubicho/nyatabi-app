import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

struct SegmentContractTests {
    nonisolated(unsafe) static let cases: [[String: Any]] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Harness/contracts/segments.json")
        let data = try! Data(contentsOf: url)
        return (try! JSONSerialization.jsonObject(with: data) as! [String: Any])["cases"] as! [[String: Any]]
    }()

    @Test(arguments: 0..<cases.count)
    func splitsLikeTheHarness(_ index: Int) {
        let sample = Self.cases[index]
        #expect(Message.segments(sample["text"] as! String) == sample["segments"] as! [String], "\(sample["name"]!)")
    }

    @Test func projectedTextSeparatesTextBlocksWithABlankLine() {
        let message: [String: Any] = ["role": "assistant", "content": [
            ["type": "text", "text": "我先查一下。"],
            ["type": "toolCall", "id": "c1", "name": "web_search", "arguments": [:] as [String: Any]],
            ["type": "text", "text": "查到了。"],
        ]]
        #expect(AgentJSON.text(message) == "我先查一下。\n\n查到了。")
    }
}
