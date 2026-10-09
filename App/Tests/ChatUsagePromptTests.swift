import LedgerDomain
import XCTest
@testable import Nyatabi

@MainActor
final class ChatUsagePromptTests: XCTestCase {
    private func row(_ run: String, _ kind: String, _ prompt: String? = nil, _ response: String? = nil) -> UsageRow {
        UsageRow(runId: run, kind: kind, input: 0, cacheRead: 0, cacheWrite: 0, output: 0, requestInput: 0, requestCacheRead: 0,
                 requestCacheWrite: 0, searches: 0, cold: false, costMicros: nil, ttftMs: nil, durationMs: nil, createdAt: .now, prompt: prompt, response: response)
    }

    func testServerRowsTakeDevicePromptsInOrderPerRunAndKind() {
        let server = [row("1", "turn"), row("1", "jev"), row("1", "turn"), row("2", "turn"), row("1", "turn")]
        let device = [row("1", "turn", "a", "ra"), row("1", "turn", "b", "rb"), row("2", "turn", "c")]
        let merged = ChatUsage.withPrompts(server, from: device)
        XCTAssertEqual(merged.map(\.prompt), ["a", nil, "b", "c", nil])
        XCTAssertEqual(merged.map(\.response), ["ra", nil, "rb", nil, nil])
    }
}
